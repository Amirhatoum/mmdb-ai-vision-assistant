import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

class SpeechService {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();

  Future<void>? _ttsSetup;
  bool _recognitionReady = false;
  bool _closed = false;

  bool get isListening => _speech.isListening;

  // TTS and microphone speech recognition are independent features.
  // Reading a sign aloud must not require microphone permission.
  Future<void> _ensureTtsReady() async {
    if (_closed) {
      throw StateError('Speech service has been closed.');
    }

    final setup = _ttsSetup ??= _configureTts();

    try {
      await setup;
    } catch (_) {
      _ttsSetup = null;
      rethrow;
    }
  }

  Future<void> _configureTts() async {
    _tts.setStartHandler(() {
      debugPrint('TTS: Playback started');
    });
    _tts.setCompletionHandler(() {
      debugPrint('TTS: Playback completed');
    });
    _tts.setErrorHandler((error) {
      debugPrint('TTS: Engine error: $error');
    });

    await _tts.awaitSpeakCompletion(true);
    await _tts.setVolume(1.0);
    await _tts.setSpeechRate(0.45);
    await _tts.setPitch(1.0);

    debugPrint('TTS: Initialized');
  }

  // Only use this method when microphone input is required.
  Future<void> initialize({void Function(String message)? onError}) async {
    await _ensureTtsReady();
    if (_recognitionReady) return;

    final available = await _speech.initialize(
      onError: (error) {
        onError?.call(error.errorMsg);
      },
    );

    if (!available) {
      throw StateError(
        'Speech recognition is unavailable or microphone permission was denied.',
      );
    }

    _recognitionReady = true;
  }

  Future<void> listen({
    required String language,
    required void Function(String question) onQuestion,
  }) async {
    if (_closed) {
      throw StateError('Speech service is closed.');
    }

    if (!_recognitionReady) {
      await initialize();
    }

    await _tts.stop();

    final locales = await _speech.locales();
    final prefix = language.startsWith('ar') ? 'ar' : 'en';
    final preferred = prefix == 'ar' ? 'ar-LB' : 'en-US';

    stt.LocaleName? selected;

    for (final locale in locales) {
      if (locale.localeId.replaceAll('_', '-').toLowerCase() ==
          preferred.toLowerCase()) {
        selected = locale;
        break;
      }
    }

    if (selected == null) {
      for (final locale in locales) {
        if (locale.localeId.toLowerCase().startsWith(prefix)) {
          selected = locale;
          break;
        }
      }
    }

    if (selected == null) {
      throw StateError('No $prefix speech recognition locale is available.');
    }

    if (_speech.isListening) {
      await _speech.stop();
    }

    await _speech.listen(
      onResult: (result) {
        if (_closed || !result.finalResult) return;

        final question = result.recognizedWords.trim();
        if (question.isNotEmpty) {
          onQuestion(question);
        }
      },
      listenOptions: stt.SpeechListenOptions(
        localeId: selected.localeId,
        listenFor: const Duration(seconds: 20),
        pauseFor: const Duration(seconds: 3),
        partialResults: false,
        cancelOnError: true,
      ),
    );
  }

  Future<void> stopListening() async {
    if (_speech.isListening) {
      await _speech.stop();
    }
  }

  Future<void> speak(String message, {String language = 'en'}) async {
    final cleanText = message.trim();
    if (cleanText.isEmpty) return;

    await _ensureTtsReady();
    await stopListening();
    await _tts.stop();

    final candidates = language.startsWith('ar')
        ? <String>['ar-LB', 'ar-SA', 'ar-EG', 'ar']
        : <String>['en-US', 'en-GB', 'en'];

    String? supportedLanguage;
    for (final candidate in candidates) {
      final available = await _tts.isLanguageAvailable(candidate);
      if (available == true || available == 1) {
        supportedLanguage = candidate;
        break;
      }
    }

    if (supportedLanguage == null) {
      throw StateError(
        'No installed text-to-speech voice for ${language.startsWith('ar') ? 'Arabic' : 'English'}. '
        'Enable the language in Android Text-to-speech settings.',
      );
    }

    await _tts.setLanguage(supportedLanguage);

    debugPrint(
      'TTS: Speaking ${cleanText.runes.length} characters '
      'using $supportedLanguage',
    );

    final result = await _tts.speak(cleanText);
    if (result == false || result == 0) {
      throw StateError('Android text-to-speech engine rejected playback.');
    }
  }

  Future<void> stopSpeaking() async {
    await _tts.stop();
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    await _speech.cancel();
    await _tts.stop();
  }
}
