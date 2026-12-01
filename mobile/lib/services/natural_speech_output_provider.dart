import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'development_config_service.dart';
import 'speech_output_provider.dart';

abstract interface class SpeechAudioPlayer {
  Future<void> play(Uint8List audio);
  Future<void> stop();
  Future<void> dispose();
}

class AudioPlayersSpeechAudioPlayer implements SpeechAudioPlayer {
  AudioPlayersSpeechAudioPlayer({AudioPlayer? player})
    : _player = player ?? AudioPlayer();

  final AudioPlayer _player;
  Completer<void>? _playback;
  bool _configured = false;

  /// Speech is played as assistant guidance that ducks other audio but does
  /// not take exclusive focus, so wake-word and barge-in capture keep running.
  static final AudioContext speechAudioContext = AudioContext(
    android: const AudioContextAndroid(
      contentType: AndroidContentType.speech,
      usageType: AndroidUsageType.assistanceNavigationGuidance,
      audioFocus: AndroidAudioFocus.gainTransientMayDuck,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playAndRecord,
      options: const {
        AVAudioSessionOptions.defaultToSpeaker,
        AVAudioSessionOptions.duckOthers,
      },
    ),
  );

  @override
  Future<void> play(Uint8List audio) async {
    await stop();
    if (!_configured) {
      await _player.setAudioContext(speechAudioContext);
      _configured = true;
    }
    // Full volume for every answer, also after a lowered (ducked) one.
    await _player.setVolume(1.0);
    final playback = Completer<void>();
    _playback = playback;
    final completion = _player.onPlayerComplete.first.then((_) {
      if (!playback.isCompleted) playback.complete();
    });
    unawaited(completion.catchError((_) {}));
    await _player.play(BytesSource(audio), mode: PlayerMode.mediaPlayer);
    // stop() completes the playback early, so an interrupted answer never
    // waits for a completion event that the player will not send.
    await playback.future.timeout(const Duration(minutes: 2), onTimeout: () {});
    if (identical(_playback, playback)) _playback = null;
  }

  bool get isPlaying => _playback != null;

  /// Lowers the answer while the person speaking over it is checked against
  /// the owner's voiceprint, so the check hears their voice, not the answer.
  Future<bool> setDucked(bool ducked) async {
    if (_playback == null) return false;
    try {
      await _player.setVolume(ducked ? 0.08 : 1.0);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stop() async {
    final playback = _playback;
    _playback = null;
    if (playback != null && !playback.isCompleted) playback.complete();
    await _player.stop();
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _player.dispose();
  }
}

/// Authenticated cloud playback for requested answers only. The caller keeps
/// urgent warnings on phone TTS and performs the phone-TTS fallback.
class ElevenLabsSpeechOutputProvider implements SpeechOutputProvider {
  ElevenLabsSpeechOutputProvider({
    http.Client? client,
    SpeechAudioPlayer? player,
    AuthService? authService,
    DevelopmentConfigService? developmentConfigService,
    this.endpoint,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _player = player ?? AudioPlayersSpeechAudioPlayer(),
       _authService = authService ?? AuthService(),
       _developmentConfigService =
           developmentConfigService ?? DevelopmentConfigService.instance;

  static const String _configuredSpeechUrl = String.fromEnvironment(
    'MMDB_SPEECH_URL',
  );
  static const String _configuredSignalingUrl = String.fromEnvironment(
    'MMDB_SIGNALING_URL',
  );
  static const bool _allowInsecureHttp = bool.fromEnvironment(
    'MMDB_ALLOW_INSECURE_HTTP',
    defaultValue: false,
  );
  static const int _maximumAudioBytes = 5 * 1024 * 1024;

  final http.Client _client;
  final bool _ownsClient;
  final SpeechAudioPlayer _player;
  final AuthService _authService;
  final DevelopmentConfigService _developmentConfigService;
  final Uri? endpoint;

  bool _muted = false;
  bool _closed = false;
  int _generation = 0;

  @override
  bool get muted => _muted;

  static Uri endpointFromSignaling(Uri signaling) {
    if (!signaling.hasScheme || !signaling.hasAuthority) {
      throw StateError('The backend signaling URL is invalid.');
    }
    return signaling.resolve('/api/v1/speech');
  }

  Future<Uri> _resolveEndpoint() async {
    if (endpoint case final configured?) return configured;
    if (_configuredSpeechUrl.trim().isNotEmpty) {
      return Uri.parse(_configuredSpeechUrl.trim());
    }
    if (_configuredSignalingUrl.trim().isNotEmpty) {
      return endpointFromSignaling(Uri.parse(_configuredSignalingUrl.trim()));
    }
    final development = await _developmentConfigService.load();
    return endpointFromSignaling(Uri.parse(development.signalingUrl));
  }

  void _validateEndpoint(Uri endpoint) {
    if (!endpoint.hasAuthority ||
        (endpoint.scheme != 'https' && endpoint.scheme != 'http')) {
      throw StateError('The natural speech endpoint is invalid.');
    }
    if (endpoint.scheme == 'http' &&
        !localDevelopmentBuild &&
        !_allowInsecureHttp) {
      throw StateError('Release builds require HTTPS natural speech.');
    }
  }

  /// Splits a long answer at sentence ends so every part fits one natural
  /// speech request. Long answers keep the same voice instead of falling
  /// back to the phone voice.
  static List<String> chunksForSpeech(String text, {int limit = 600}) {
    final clean = text.trim();
    if (clean.runes.length <= limit) return [clean];
    final sentences = RegExp(r'[^.!?؟\n]+[.!?؟]*\s*')
        .allMatches(clean)
        .map((m) => m.group(0)!)
        .toList();
    final chunks = <String>[];
    var current = StringBuffer();
    void flush() {
      final value = current.toString().trim();
      if (value.isNotEmpty) chunks.add(value);
      current = StringBuffer();
    }

    for (var sentence in sentences) {
      while (sentence.runes.length > limit) {
        flush();
        final runes = sentence.runes.toList();
        var cut = limit;
        final space = String.fromCharCodes(runes.take(limit)).lastIndexOf(' ');
        if (space > limit ~/ 2) cut = space;
        chunks.add(String.fromCharCodes(runes.take(cut)).trim());
        sentence = String.fromCharCodes(runes.skip(cut));
      }
      if (current.toString().runes.length + sentence.runes.length > limit) {
        flush();
      }
      current.write(sentence);
    }
    flush();
    return chunks;
  }

  @override
  Future<void> speak(
    String message, {
    String language = 'en',
    bool cacheable = false,
  }) async {
    final text = message.trim();
    if (text.isEmpty || _muted) return;
    if (_closed) throw StateError('Natural speech output has been closed.');
    final generation = ++_generation;
    final chunks = chunksForSpeech(text);
    for (var index = 0; index < chunks.length; index++) {
      if (_closed || _muted || generation != _generation) return;
      try {
        await _speakChunk(chunks[index], language, generation, cacheable);
      } catch (_) {
        // Only the first part may fall back to the phone voice; after the
        // person heard part of the answer in this voice, stop instead of
        // switching voices mid-answer.
        if (index == 0) rethrow;
        return;
      }
    }
  }

  Future<void> _speakChunk(
    String text,
    String language,
    int generation,
    bool cacheable,
  ) async {
    final normalizedLanguage = language.toLowerCase().startsWith('ar')
        ? 'ar'
        : 'en';
    final endpoint = await _resolveEndpoint();
    _validateEndpoint(endpoint);
    final authorization = await _authService.authorizationHeaderAsync();
    if (_closed || _muted || generation != _generation) return;

    final request = http.Request('POST', endpoint)
      ..headers['Authorization'] = authorization
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] = 'audio/mpeg'
      ..body = jsonEncode({
        'text': text,
        'language': normalizedLanguage,
        if (cacheable) 'cacheable': true,
      });
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw AuthService.responseError(await response.stream.bytesToString());
    }
    if (response.statusCode == 429) {
      await response.stream.drain<void>();
      throw const NaturalVoiceBudgetExhausted();
    }
    if (response.statusCode != 200) {
      await response.stream.drain<void>();
      throw StateError(
        response.statusCode == 503
            ? 'Natural voice is not enabled on the server.'
            : 'Natural voice is temporarily unavailable.',
      );
    }
    final contentType = response.headers['content-type']?.toLowerCase() ?? '';
    if (!contentType.startsWith('audio/mpeg') &&
        !contentType.startsWith('audio/mp3')) {
      await response.stream.drain<void>();
      throw StateError('The server returned unsupported speech audio.');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      builder.add(chunk);
      if (builder.length > _maximumAudioBytes) {
        throw StateError('The natural speech response is too large.');
      }
      if (_closed || _muted || generation != _generation) return;
    }
    final audio = builder.takeBytes();
    if (audio.isEmpty) {
      throw StateError('The natural speech response was empty.');
    }
    if (_closed || _muted || generation != _generation) return;
    try {
      await _player.play(audio);
    } catch (_) {
      // Once audio was handed to the player the person may already have
      // heard the answer. Never let a late player error trigger the phone
      // TTS fallback, which would say the same answer a second time.
    }
  }

  @override
  Future<void> setMuted(bool value) async {
    _muted = value;
    if (value) await stop();
  }

  /// Lowers (or restores) the answer that is playing; false when no natural
  /// answer is playing or the player cannot change its volume.
  Future<bool> setDucked(bool ducked) async {
    final player = _player;
    if (player is AudioPlayersSpeechAudioPlayer) {
      return player.setDucked(ducked);
    }
    return false;
  }

  @override
  Future<void> stop() async {
    _generation++;
    await _player.stop();
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _generation++;
    await _player.stop();
    await _player.dispose();
    if (_ownsClient) _client.close();
  }
}

/// The server's daily natural-voice character budget is used up.
class NaturalVoiceBudgetExhausted implements Exception {
  const NaturalVoiceBudgetExhausted();

  @override
  String toString() => 'The daily natural-voice budget is used up.';
}
