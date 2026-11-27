import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'auth_service.dart';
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
  OfflineSpeechRecognizer({
    http.Client? client,
    AuthService? authService,
    DevelopmentConfigService? developmentConfigService,
    this.endpoint,
    this.maximumUtterance = maximumSpeechDuration,
    this.endOfSpeechSilence = const Duration(milliseconds: 1200),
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
    try {
      final amplitude = await _recorder!.getAmplitude();
      if (amplitude.current >= -42) {
        _speechStartedAt ??= now;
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
    try {
      final path = await _recorder?.stop();
      if (generation != _generation) return;
      final finishedAt = DateTime.now();
      voiceTrace('utterance end context=$context noSpeech=$noSpeech');
      if (noSpeech || path == null) {
        onError(noSpeechMessage(language));
        return;
      }
      final wav = await File(path).readAsBytes();
      final spotter = localCommandSpotter;
      if (spotter != null) {
        String? command;
        try {
          command = await spotter(wav);
        } catch (_) {
          command = null;
        }
        if (generation != _generation) return;
        if (command != null) {
          voiceTrace(
            'spotted locally context=$context command="$command" '
            'ms=${DateTime.now().difference(finishedAt).inMilliseconds}',
          );
          onResult(command.toLowerCase());
          return;
        }
      }
      final transcript = await transcribeWav(
        wav,
        language: language,
        context: context,
        onStatus: onStatus,
      );
      voiceTrace(
        'transcribed context=$context language=$language '
        'ms=${DateTime.now().difference(finishedAt).inMilliseconds} '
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
        payload['provider'] != 'whisper.cpp' ||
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

  Future<void> stop() async {
    _generation++;
    _endpointTimer?.cancel();
    _endpointTimer = null;
    _listening = false;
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
