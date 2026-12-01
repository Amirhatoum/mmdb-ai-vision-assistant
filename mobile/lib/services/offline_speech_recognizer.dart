import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'auth_service.dart';
import 'barge_in_listener.dart' show wavFromPcm16;
import 'development_config_service.dart';
import 'hands_free_watchdog.dart' show voiceTrace;
import 'speech_turn_filter.dart';

class OfflineRecognitionUnavailable implements Exception {
  final String message;

  const OfflineRecognitionUnavailable(this.message);

  @override
  String toString() => message;
}

/// Captures one bounded utterance, endpoints it locally using microphone
/// amplitude, and sends the transient WAV to the authenticated whisper.cpp
/// backend. The temporary file is deleted after every outcome.
class OfflineSpeechRecognizer {
  /// The user's choice to have Arabic speech transcribed by ElevenLabs
  /// (the server only does it for Arabic and falls back to Whisper).
  static bool cloudArabicSpeech = false;

  OfflineSpeechRecognizer({
    http.Client? client,
    AuthService? authService,
    DevelopmentConfigService? developmentConfigService,
    this.endpoint,
    this.maximumUtterance = maximumSpeechDuration,
    this.endOfSpeechSilence = const Duration(milliseconds: 900),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _authService = authService ?? AuthService(),
       _developmentConfigService =
           developmentConfigService ?? DevelopmentConfigService.instance;

  static const _configuredEndpoint = String.fromEnvironment(
    'MMDB_TRANSCRIPTION_URL',
  );
  static const _configuredSignalingUrl = String.fromEnvironment(
    'MMDB_SIGNALING_URL',
  );
  static const _allowInsecureHttp = bool.fromEnvironment(
    'MMDB_ALLOW_INSECURE_HTTP',
    defaultValue: false,
  );
  static const _maximumBytes = 2 * 1024 * 1024;
  static const maximumSpeechDuration = Duration(seconds: 12);

  /// Optional on-phone check run on every captured utterance before it is
  /// sent for transcription. When it returns a command text, that text is
  /// the result and the server is not asked (fast English Start/Stop).
  Future<String?> Function(Uint8List wav)? localCommandSpotter;

  /// With a saved voiceprint: only the owner's questions (and start/stop
  /// heard during a question) are used. Anyone else's speech is dropped on
  /// the phone, before it is sent anywhere (null: anyone).
  Future<bool> Function(Uint8List pcm16)? questionSpeakerGate;

  /// Hears start/stop phrases WHILE the question is recorded: the recording
  /// is read as it grows (every 100 ms) and a phrase acts at once, without
  /// waiting for the end of the sentence or for the server.
  LiveCommandListener? Function()? liveCommandListener;

  /// Called once per turn, the moment the person starts speaking (used to
  /// start looking at the picture while they are still asking).
  void Function()? onSpeechStarted;
  LiveCommandListener? _live;
  int _liveOffset = 44;

  final http.Client _client;
  final bool _ownsClient;
  final AuthService _authService;
  final DevelopmentConfigService _developmentConfigService;
  final Uri? endpoint;

  /// Longest captured utterance before it is transcribed. Barge-in capture
  /// uses short windows: while an answer plays the microphone hears that
  /// answer continuously, so a 12 s window delayed any interruption until
  /// after the answer had finished.
  final Duration maximumUtterance;

  /// Trailing silence that ends an utterance.
  final Duration endOfSpeechSilence;

  AudioRecorder? _recorder;
  Timer? _endpointTimer;
  File? _temporaryAudio;
  DateTime? _startedAt;
  DateTime? _speechStartedAt;

  /// The person started speaking in the current listening turn.
  bool get speechInProgress => _listening && _speechStartedAt != null;
  DateTime? _lastSpeechAt;
  bool _listening = false;
  bool _finishing = false;
  bool _disposed = false;
  int _generation = 0;

  bool get isListening => _listening;

  /// Capturing, or transcribing an utterance that was already captured.
  bool get isBusy => _listening || _finishing;

  static Uri endpointFromSignaling(Uri signaling) {
    if (!signaling.hasScheme || !signaling.hasAuthority) {
      throw StateError('The backend signaling URL is invalid.');
    }
    return signaling.resolve('/api/v1/transcriptions');
  }

  Future<Uri> _resolveEndpoint() async {
    if (endpoint case final configured?) return configured;
    if (_configuredEndpoint.trim().isNotEmpty) {
      return Uri.parse(_configuredEndpoint.trim());
    }
    if (_configuredSignalingUrl.trim().isNotEmpty) {
      return endpointFromSignaling(Uri.parse(_configuredSignalingUrl.trim()));
    }
    final development = await _developmentConfigService.load();
    return endpointFromSignaling(Uri.parse(development.signalingUrl));
  }

  static void validateEndpoint(Uri endpoint) {
    if (!endpoint.hasAuthority ||
        (endpoint.scheme != 'https' && endpoint.scheme != 'http')) {
      throw StateError('The offline transcription endpoint is invalid.');
    }
    if (endpoint.scheme == 'http' &&
        !localDevelopmentBuild &&
        !_allowInsecureHttp) {
      throw StateError('Release builds require HTTPS transcription.');
    }
  }

  static String requestLanguage(String language) {
    final normalized = language.trim().toLowerCase();
    if (normalized == 'auto') return 'auto';
    return normalized.startsWith('ar') ? 'ar' : 'en';
  }

  static String requestContext(String context) =>
      context.trim().toLowerCase() == 'wake' ? 'wake' : 'question';

  static String noSpeechMessage(String language) =>
      requestLanguage(language) == 'ar'
      ? 'لم يتم التعرّف على كلام. حاول مجدداً أو اكتب سؤالك.'
      : 'No speech was recognized. Try again or type your question.';

  Future<void> listen({
    required String language,
    String context = 'question',
    required void Function(String transcript) onResult,
    required void Function(String status) onStatus,
    required void Function(String message) onError,
    required Future<void> Function(Object error) onUnavailable,
  }) async {
    if (_disposed) throw StateError('Offline speech recognizer is closed.');
    await stop();
    final recorder = _recorder ??= AudioRecorder();
    if (!await recorder.hasPermission()) {
      throw StateError('Microphone permission was denied.');
    }
    if (!await recorder.isEncoderSupported(AudioEncoder.wav)) {
      throw const OfflineRecognitionUnavailable(
        'This device cannot capture 16 kHz WAV audio.',
      );
    }

    final generation = ++_generation;
    final directory = await getTemporaryDirectory();
    final file = File(
      '${directory.path}/mmdb-speech-${DateTime.now().microsecondsSinceEpoch}.wav',
    );
    _temporaryAudio = file;
    _startedAt = DateTime.now();
    _speechStartedAt = null;
    _lastSpeechAt = null;
    _finishing = false;
    _listening = true;
    _live?.close();
    _live = liveCommandListener?.call();
    _liveOffset = 44;
    onStatus('listening');

    try {
      await recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
          autoGain: true,
          echoCancel: true,
          noiseSuppress: true,
          // Never pause on audio-focus changes: a paused recorder emits no
          // callback, so the turn would wait silently. Playback of answers
          // and alerts is coordinated by the app itself.
          audioInterruption: AudioInterruptionMode.none,
        ),
        path: file.path,
      );
      _endpointTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        unawaited(
          _checkEndpoint(
            generation: generation,
            language: language,
            context: context,
            onResult: onResult,
            onStatus: onStatus,
            onError: onError,
            onUnavailable: onUnavailable,
          ),
        );
      });
    } catch (_) {
      _listening = false;
      await _deleteTemporaryAudio();
      rethrow;
    }
  }

  Future<void> _checkEndpoint({
    required int generation,
    required String language,
    required String context,
    required void Function(String transcript) onResult,
    required void Function(String status) onStatus,
    required void Function(String message) onError,
    required Future<void> Function(Object error) onUnavailable,
  }) async {
    if (!_listening || _finishing || generation != _generation) return;
    final now = DateTime.now();
    final started = _startedAt ?? now;
    final elapsed = now.difference(started);
    if (await _spotLive(generation, context, onResult)) return;
    try {
      final amplitude = await _recorder!.getAmplitude();
      if (amplitude.current >= -42) {
        if (_speechStartedAt == null) {
          _speechStartedAt = now;
          onSpeechStarted?.call();
        }
        _lastSpeechAt = now;
      }
      final hasSpeech = _speechStartedAt != null;
      final speechLength = hasSpeech
          ? now.difference(_speechStartedAt!)
          : Duration.zero;
      final trailingSilence = _lastSpeechAt == null
          ? Duration.zero
          : now.difference(_lastSpeechAt!);
      if (!hasSpeech && elapsed >= const Duration(seconds: 6)) {
        await _finish(
          generation: generation,
          language: language,
          context: context,
          noSpeech: true,
          onResult: onResult,
          onStatus: onStatus,
          onError: onError,
          onUnavailable: onUnavailable,
        );
      } else if (hasSpeech &&
          (speechLength >= maximumUtterance ||
              (speechLength >= const Duration(milliseconds: 450) &&
                  trailingSilence >= endOfSpeechSilence))) {
        await _finish(
          generation: generation,
          language: language,
          context: context,
          noSpeech: false,
          onResult: onResult,
          onStatus: onStatus,
          onError: onError,
          onUnavailable: onUnavailable,
        );
      } else if (elapsed >= const Duration(seconds: 25)) {
        await _finish(
          generation: generation,
          language: language,
          context: context,
          noSpeech: !hasSpeech,
          onResult: onResult,
          onStatus: onStatus,
          onError: onError,
          onUnavailable: onUnavailable,
        );
      }
    } catch (error) {
      await _failUnavailable(generation, error, onUnavailable);
    }
  }

  Future<void> _finish({
    required int generation,
    required String language,
    required String context,
    required bool noSpeech,
    required void Function(String transcript) onResult,
    required void Function(String status) onStatus,
    required void Function(String message) onError,
    required Future<void> Function(Object error) onUnavailable,
  }) async {
    if (_finishing || generation != _generation) return;
    _finishing = true;
    _endpointTimer?.cancel();
    _endpointTimer = null;
    _listening = false;
    _live?.close();
    _live = null;
    try {
      final path = await _recorder?.stop();
      if (generation != _generation) return;
      final finishedAt = DateTime.now();
      voiceTrace('utterance end context=$context noSpeech=$noSpeech');
      if (noSpeech || path == null) {
        onError(noSpeechMessage(language));
        return;
      }
      final recorded = await File(path).readAsBytes();
      // Only the spoken part goes on: silence before the person spoke was
      // recorded too and cost seconds in both the command check and Whisper.
      final started = _startedAt;
      final spokeAt = _speechStartedAt;
      final lastSpoke = _lastSpeechAt;
      final wav = started != null && spokeAt != null && lastSpoke != null
          ? trimWavToSpeech(
              recorded,
              speechStart: spokeAt.difference(started),
              speechEnd: lastSpoke.difference(started),
            )
          : recorded;
      final gate = questionSpeakerGate;
      if (gate != null && context == 'question' && wav.length > 44) {
        final owner = await gate(Uint8List.sublistView(wav, 44));
        if (generation != _generation) return;
        if (!owner) {
          voiceTrace('question ignored: not the owner voice');
          onError(noSpeechMessage(language));
          return;
        }
      }
      // Whisper starts at once; the on-phone command check runs meanwhile
      // and wins when it hears "start/stop assistant".
      final transcription = transcribeWav(
        wav,
        language: language,
        context: context,
        onStatus: onStatus,
      );
      final spotter = localCommandSpotter;
      if (spotter != null) {
        String? command;
        try {
          command = await spotter(wav);
        } catch (_) {
          command = null;
        }
        if (generation != _generation) {
          transcription.ignore();
          return;
        }
        if (command != null) {
          transcription.ignore();
          voiceTrace(
            'spotted locally context=$context command="$command" '
            'ms=${DateTime.now().difference(finishedAt).inMilliseconds}',
          );
          onResult(command.toLowerCase());
          return;
        }
      }
      final transcript = await transcription;
      voiceTrace(
        'transcribed context=$context language=$language '
        'ms=${DateTime.now().difference(finishedAt).inMilliseconds} '
        'audio=${(wav.length - 44) ~/ 32}ms of ${(recorded.length - 44) ~/ 32}ms '
        'text="${transcript ?? ''}"',
      );
      if (transcript == null) {
        onError(noSpeechMessage(language));
        return;
      }
      onResult(transcript);
    } catch (error) {
      if (generation == _generation) await onUnavailable(error);
    } finally {
      await _deleteTemporaryAudio();
      _finishing = false;
    }
  }

  /// Sends one captured 16 kHz mono WAV to the authenticated whisper.cpp
  /// backend. Returns null when no usable speech was recognised.
  Future<String?> transcribeWav(
    List<int> wav, {
    required String language,
    String context = 'question',
    void Function(String status)? onStatus,
  }) async {
    if (wav.length <= 44 || wav.length > _maximumBytes) {
      throw const OfflineRecognitionUnavailable(
        'Captured speech was empty or too long.',
      );
    }
    onStatus?.call('transcribing');
    final endpoint = await _resolveEndpoint();
    validateEndpoint(endpoint);
    final authorization = await _authService.authorizationHeaderAsync();
    final response = await _client
        .post(
          endpoint,
          headers: {
            'Authorization': authorization,
            'Content-Type': 'audio/wav',
            'Accept': 'application/json',
            'X-MMDB-Speech-Language': requestLanguage(language),
            'X-MMDB-Speech-Context': requestContext(context),
            if (cloudArabicSpeech) 'X-MMDB-Cloud-Speech': 'true',
          },
          body: wav,
        )
        .timeout(const Duration(seconds: 55));
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw AuthService.responseError(response.body);
    }
    if (response.statusCode != 200) {
      throw const OfflineRecognitionUnavailable(
        'The local whisper.cpp service is unavailable.',
      );
    }
    final payload = jsonDecode(response.body);
    if (payload is! Map<String, dynamic> ||
        !const {'whisper.cpp', 'elevenlabs'}.contains(payload['provider']) ||
        payload['text'] is! String) {
      throw const FormatException('Invalid transcription response');
    }
    final rawTranscript = (payload['text'] as String).trim().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    final transcript = SpeechTurnFilter.sanitize(rawTranscript);
    if (transcript == null || transcript.runes.length > 1800) return null;
    return transcript;
  }

  Future<void> _failUnavailable(
    int generation,
    Object error,
    Future<void> Function(Object error) onUnavailable,
  ) async {
    if (_finishing || generation != _generation) return;
    _finishing = true;
    await stop();
    await onUnavailable(error);
    _finishing = false;
  }

  Future<void> _deleteTemporaryAudio() async {
    final file = _temporaryAudio;
    _temporaryAudio = null;
    if (file != null && await file.exists()) {
      try {
        await file.delete();
      } catch (_) {
        // The OS can briefly retain an audio handle; no path is persisted.
      }
    }
  }

  /// Feeds what was recorded since the last tick to the live listener.
  /// Returns true when it heard start/stop and the turn was ended with it.
  Future<bool> _spotLive(
    int generation,
    String context,
    void Function(String transcript) onResult,
  ) async {
    final live = _live;
    final file = _temporaryAudio;
    if (live == null || file == null) return false;
    try {
      final length = await file.length();
      if (length - _liveOffset < 640) return false;
      final reader = await file.open();
      try {
        await reader.setPosition(_liveOffset);
        final bytes = await reader.read((length - _liveOffset) & ~1);
        _liveOffset += bytes.length;
        final command = live.feed(bytes);
        if (command == null ||
            generation != _generation ||
            _finishing ||
            !_listening) {
          return false;
        }
        final gate = questionSpeakerGate;
        if (gate != null && context == 'question') {
          // The last 2.5 s of the recording: the command just said.
          final start = math.max(44, length - 80000) & ~1;
          await reader.setPosition(start);
          final recent = await reader.read((length - start) & ~1);
          final owner = await gate(recent);
          if (generation != _generation || _finishing || !_listening) {
            return false;
          }
          if (!owner) {
            voiceTrace('live command ignored: not the owner voice');
            return false;
          }
        }
        voiceTrace(
          'spotted live context=$context command="$command" '
          'ms=${DateTime.now().difference(_startedAt ?? DateTime.now()).inMilliseconds}',
        );
        _finishing = true;
        _endpointTimer?.cancel();
        _endpointTimer = null;
        _listening = false;
        _live = null;
        live.close();
        try {
          await _recorder?.stop();
        } catch (_) {}
        await _deleteTemporaryAudio();
        _finishing = false;
        onResult(command.toLowerCase());
        return true;
      } finally {
        await reader.close();
      }
    } catch (_) {
      // The file may not be readable while recording on some phones: the
      // check at the end of the utterance still runs.
      return false;
    }
  }

  Future<void> stop() async {
    _generation++;
    _endpointTimer?.cancel();
    _endpointTimer = null;
    _listening = false;
    _live?.close();
    _live = null;
    try {
      if (await (_recorder?.isRecording() ?? Future.value(false))) {
        await _recorder?.cancel();
      }
    } catch (_) {
      // The platform can stop capture before Dart receives the interruption.
    }
    await _deleteTemporaryAudio();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    await _recorder?.dispose();
    _recorder = null;
    if (_ownsClient) _client.close();
  }
}

/// Cuts a 16 kHz mono PCM16 WAV to the spoken part, with [margin] on both
/// sides (the recorder starts a little after [speechStart] is measured
/// from). Returns [wav] unchanged when it cannot be parsed.
Uint8List trimWavToSpeech(
  Uint8List wav, {
  required Duration speechStart,
  required Duration speechEnd,
  Duration margin = const Duration(milliseconds: 500),
}) {
  // Find the "data" chunk (usually at byte 36, but not always).
  var dataOffset = -1;
  var dataLength = 0;
  for (var index = 12; index + 8 <= wav.length && index < 512; index++) {
    if (wav[index] == 0x64 &&
        wav[index + 1] == 0x61 &&
        wav[index + 2] == 0x74 &&
        wav[index + 3] == 0x61) {
      dataOffset = index + 8;
      dataLength = ByteData.sublistView(
        wav,
        index + 4,
        index + 8,
      ).getUint32(0, Endian.little);
      break;
    }
  }
  if (dataOffset < 0) return wav;
  final available = wav.length - dataOffset;
  if (dataLength <= 0 || dataLength > available) dataLength = available;
  const bytesPerMillisecond = 32;
  var from = (speechStart - margin).inMilliseconds * bytesPerMillisecond;
  var to = (speechEnd + margin).inMilliseconds * bytesPerMillisecond;
  from = from.clamp(0, dataLength) & ~1;
  to = to.clamp(from, dataLength) & ~1;
  // Not worth it for less than half a second saved.
  if (dataLength - (to - from) < 500 * bytesPerMillisecond) return wav;
  return wavFromPcm16(
    Uint8List.sublistView(wav, dataOffset + from, dataOffset + to),
  );
}

/// A start/stop listener fed with raw 16 kHz mono PCM16 as it is recorded.
abstract class LiveCommandListener {
  /// Returns 'START ASSISTANT' / 'STOP ASSISTANT' once heard, else null.
  String? feed(Uint8List pcm16);

  void close();
}
