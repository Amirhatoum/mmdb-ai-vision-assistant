import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

abstract interface class SpeechOutputProvider {
  bool get muted;

  Future<void> speak(String message, {String language = 'en'});
  Future<void> setMuted(bool value);
  Future<void> stop();
  Future<void> dispose();
}

/// Immediate on-device output used for warnings and as the offline fallback.
/// Gender of Google's Android TTS voices, from the voice code in the name
/// ("en-us-x-iom-local" is male). null when unknown.
String? googleVoiceGender(String name) {
  final match = RegExp(r'-x-([a-z]{3})-').firstMatch(name.toLowerCase());
  if (match == null) return null;
  const female = {
    'sfg',
    'iob',
    'iog',
    'tpc',
    'tpf',
    'gba',
    'gbc',
    'gbg',
    'arc',
    'are',
    'cxx',
  };
  const male = {'iol', 'iom', 'tpd', 'gbb', 'gbd', 'rjs', 'ard', 'arz'};
  final code = match.group(1);
  if (female.contains(code)) return 'female';
  if (male.contains(code)) return 'male';
  return null;
}

class FlutterTtsSpeechOutputProvider implements SpeechOutputProvider {
  /// 'male' or 'female': the phone voice then matches the natural voice, so
  /// the assistant keeps one voice when the natural voice is unavailable.
  String? preferredGender;

  FlutterTtsSpeechOutputProvider({FlutterTts? engine})
    : _tts = engine ?? FlutterTts();

  final FlutterTts _tts;
  Future<void>? _setup;
  bool _closed = false;
  bool _muted = false;
  int _generation = 0;

  @override
  bool get muted => _muted;

  Future<void> _ensureReady() async {
    if (_closed) throw StateError('Speech output has been closed.');
    final setup = _setup ??= _configure();
    try {
      await setup;
    } catch (_) {
      _setup = null;
      rethrow;
    }
  }

  Future<void> _configure() async {
    _tts.setStartHandler(() => debugPrint('TTS: Playback started'));
    _tts.setCompletionHandler(() => debugPrint('TTS: Playback completed'));
    _tts.setCancelHandler(() => debugPrint('TTS: Playback cancelled'));
    _tts.setErrorHandler((_) => debugPrint('TTS: Engine reported an error.'));
    await _tts.awaitSpeakCompletion(true);
    await _tts.setVolume(1.0);
    await _tts.setSpeechRate(0.45);
    await _tts.setPitch(1.0);
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _tts.setAudioAttributesForNavigation();
      await _tts.setQueueMode(0);
    }
  }

  static String _normalizeLocale(String value) =>
      value.replaceAll('_', '-').toLowerCase();

  static List<String> languageCandidates(String language) =>
      language.toLowerCase().startsWith('ar')
      ? const ['ar-LB', 'ar-SA', 'ar-EG', 'ar']
      : const ['en-US', 'en-GB', 'en'];

  Future<String> _selectLanguage(String language, int generation) async {
    final candidates = languageCandidates(language);
    String? selectedLanguage;
    for (final candidate in candidates) {
      final available = await _tts.isLanguageAvailable(candidate);
      if (available == true || available == 1) {
        selectedLanguage = candidate;
        break;
      }
    }
    if (selectedLanguage == null) {
      throw StateError(
        'No installed text-to-speech voice for '
        '${language.startsWith('ar') ? 'Arabic' : 'English'}. '
        'Enable that language in the device speech settings.',
      );
    }
    if (generation != _generation) return selectedLanguage;

    await _tts.setLanguage(selectedLanguage);
    if (generation != _generation) return selectedLanguage;
    try {
      final rawVoices = await _tts.getVoices;
      if (rawVoices is List) {
        Map<String, String>? selectedVoice;
        var selectedScore = -1;
        for (final candidate in candidates) {
          for (final raw in rawVoices) {
            if (raw is! Map) continue;
            final locale = raw['locale']?.toString() ?? '';
            final name = raw['name']?.toString() ?? '';
            if (name.isEmpty ||
                _normalizeLocale(locale) != _normalizeLocale(candidate)) {
              continue;
            }
            // Matching gender first, then an offline voice.
            final score =
                (preferredGender != null &&
                        googleVoiceGender(name) == preferredGender
                    ? 2
                    : 0) +
                (name.contains('local') ? 1 : 0);
            if (score > selectedScore) {
              selectedScore = score;
              selectedVoice = {'name': name, 'locale': locale};
            }
          }
          if (selectedVoice != null) break;
        }
        if (selectedVoice != null && generation == _generation) {
          await _tts.setVoice(selectedVoice);
        }
      }
    } catch (_) {
      debugPrint('TTS: Voice inventory unavailable; using language fallback.');
    }
    return selectedLanguage;
  }

  @override
  Future<void> speak(String message, {String language = 'en'}) async {
    final cleanText = message.trim();
    if (cleanText.isEmpty || _muted) return;

    final generation = ++_generation;
    await _ensureReady();
    await _tts.stop();
    if (_closed || _muted || generation != _generation) return;
    final selectedLanguage = await _selectLanguage(language, generation);
    if (_closed || _muted || generation != _generation) return;

    debugPrint(
      'TTS: Speaking ${cleanText.runes.length} characters using '
      '$selectedLanguage',
    );
    final result = await _tts.speak(cleanText);
    if (generation != _generation) return;
    if (result == false || result == 0) {
      throw StateError('The device text-to-speech engine rejected playback.');
    }
  }

  @override
  Future<void> setMuted(bool value) async {
    _muted = value;
    if (value) await stop();
  }

  @override
  Future<void> stop() async {
    _generation++;
    await _tts.stop();
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _generation++;
    await _tts.stop();
  }
}
