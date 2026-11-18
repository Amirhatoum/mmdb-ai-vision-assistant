import 'dart:async';

import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'natural_speech_output_provider.dart';
import 'offline_speech_recognizer.dart';
import 'speech_output_provider.dart';

enum VoiceInteractionState {
  idle,
  listening,
  transcribing,
  understanding,
  speaking,
  error,
}

/// Keeps the most useful nonempty recognition hypothesis for Android engines
/// that emit partial words and then stop without a final result.
class SpeechTranscriptAccumulator {
  String _best = '';
  bool _submitted = false;

  String get best => _best;
  bool get submitted => _submitted;

  String record(String value) {
    final clean = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.runes.length > _best.runes.length) {
      _best = clean;
    }
    return clean;
  }

  String? takeFinal(String value) {
    if (_submitted) return null;
    final clean = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) return null;
    _submitted = true;
    return clean;
  }

  String? takeBest() {
    if (_submitted || _best.runes.length < 2) return null;
    _submitted = true;
    return _best;
  }

  void reset() {
    _best = '';
    _submitted = false;
  }
}

class SpeechService {
  SpeechService({
    SpeechOutputProvider? outputProvider,
    SpeechOutputProvider? naturalOutputProvider,
    OfflineSpeechRecognizer? offlineSpeechRecognizer,
  }) : _output = outputProvider ?? FlutterTtsSpeechOutputProvider(),
       _naturalOutput =
           naturalOutputProvider ?? ElevenLabsSpeechOutputProvider(),
       _offlineInput = offlineSpeechRecognizer ?? OfflineSpeechRecognizer();

  final stt.SpeechToText _speech = stt.SpeechToText();
  final SpeechOutputProvider _output;
  final SpeechOutputProvider _naturalOutput;
  final OfflineSpeechRecognizer _offlineInput;
  final SpeechTranscriptAccumulator _transcript = SpeechTranscriptAccumulator();

  Timer? _recognitionFinalizationTimer;
  bool _recognitionReady = false;
  bool _recognitionSessionActive = false;
  bool _closed = false;
  int _recognitionGeneration = 0;
  int _outputGeneration = 0;
  DateTime? _recognitionStartedAt;
  String _recognitionLanguage = 'en';

  void Function(String message)? _onRecognitionError;
  void Function(String status)? _onRecognitionStatus;
  void Function(String transcript, bool isFinal)? _onTranscript;
  void Function(String question)? _onQuestion;

  bool get isListening => _speech.isListening || _offlineInput.isListening;
  bool get muted => _output.muted;

  // Only use this method when microphone input is required.
  Future<void> initialize() async {
    if (_recognitionReady) return;
    if (_closed) throw StateError('Speech service has been closed.');

    final available = await _speech.initialize(
      onError: (error) {
        _handleRecognitionError(error.errorMsg);
      },
      onStatus: _handleRecognitionStatus,
    );

    if (!available) {
      throw StateError(
        _recognitionLanguage.startsWith('ar')
            ? 'التعرّف على الكلام غير متاح أو تم رفض إذن الميكروفون. يمكنك كتابة سؤالك أدناه.'
            : 'Speech recognition is unavailable or microphone permission was denied. You can type your question below.',
      );
    }

    _recognitionReady = true;
  }

  Future<void> listen({
    required String language,
    required void Function(String question) onQuestion,
    void Function(String transcript, bool isFinal)? onTranscript,
    void Function(String status)? onStatus,
    void Function(String message)? onError,
  }) async {
    if (_closed) throw StateError('Speech service is closed.');
    await stopSpeaking();
    if (isListening || _recognitionSessionActive) await stopListening();

    try {
      await _offlineInput.listen(
        language: language,
        onStatus: (status) => onStatus?.call(status),
        onResult: (transcript) {
          onTranscript?.call(transcript, true);
          onStatus?.call('understanding');
          onQuestion(transcript);
        },
        onError: (message) => onError?.call(message),
        onUnavailable: (_) => _listenWithPhoneFallback(
          language: language,
          onQuestion: onQuestion,
          onTranscript: onTranscript,
          onStatus: onStatus,
          onError: onError,
        ),
      );
    } catch (_) {
      await _listenWithPhoneFallback(
        language: language,
        onQuestion: onQuestion,
        onTranscript: onTranscript,
        onStatus: onStatus,
        onError: onError,
      );
    }
  }

  Future<void> _listenWithPhoneFallback({
    required String language,
    required void Function(String question) onQuestion,
    void Function(String transcript, bool isFinal)? onTranscript,
    void Function(String status)? onStatus,
    void Function(String message)? onError,
  }) async {
    if (_closed) throw StateError('Speech service is closed.');

    _recognitionLanguage = language.startsWith('ar') ? 'ar' : 'en';
    if (!_recognitionReady) await initialize();

    await stopSpeaking();
    if (_speech.isListening || _recognitionSessionActive) {
      await stopListening();
    }

    final locales = await _speech.locales();
    final prefix = _recognitionLanguage;
    final preferred = prefix == 'ar' ? 'ar-LB' : 'en-US';
    stt.LocaleName? selected;

    for (final locale in locales) {
      if (_normalizeLocale(locale.localeId) == _normalizeLocale(preferred)) {
        selected = locale;
        break;
      }
    }
    selected ??= locales.cast<stt.LocaleName?>().firstWhere(
      (locale) =>
          locale != null &&
          _normalizeLocale(locale.localeId).startsWith('$prefix-'),
      orElse: () => null,
    );

    if (selected == null) {
      throw StateError(
        prefix == 'ar'
            ? 'لغة عربية للتعرّف على الكلام غير مثبّتة على هذا الهاتف. ثبّت حزمة العربية أو استخدم السؤال المكتوب.'
            : 'No English speech-recognition locale is installed on this phone. Install an English language pack or type the question.',
      );
    }

    _recognitionFinalizationTimer?.cancel();
    _transcript.reset();
    _onRecognitionStatus = onStatus;
    _onRecognitionError = onError;
    _onTranscript = onTranscript;
    _onQuestion = onQuestion;
    _recognitionSessionActive = true;
    _recognitionStartedAt = DateTime.now();
    final generation = ++_recognitionGeneration;
    onStatus?.call('listening');

    try {
      await _speech.listen(
        onResult: (result) => _handleRecognitionResult(result, generation),
        listenOptions: stt.SpeechListenOptions(
          localeId: selected.localeId,
          listenFor: const Duration(seconds: 25),
          pauseFor: const Duration(seconds: 3),
          partialResults: true,
          cancelOnError: true,
          contextualPhrases: const [
            'MMDB Vision',
            'read this sign',
            'what can you see',
          ],
        ),
      );
    } catch (_) {
      if (generation == _recognitionGeneration) {
        _recognitionSessionActive = false;
      }
      rethrow;
    }
  }

  static String _normalizeLocale(String value) =>
      value.replaceAll('_', '-').toLowerCase();

  void _handleRecognitionResult(
    SpeechRecognitionResult result,
    int generation,
  ) {
    if (_closed ||
        !_recognitionSessionActive ||
        generation != _recognitionGeneration) {
      return;
    }

    final clean = _transcript.record(result.recognizedWords);
    if (clean.isNotEmpty) {
      _onTranscript?.call(clean, result.finalResult);
      if (!result.finalResult) {
        _onRecognitionStatus?.call('transcribing');
      }
    }

    if (result.finalResult && clean.isNotEmpty) {
      _submitRecognizedQuestion(_transcript.takeFinal(clean), generation);
    }
  }

  void _handleRecognitionStatus(String status) {
    if (!_recognitionSessionActive || _closed) return;

    if (status == 'listening') {
      _onRecognitionStatus?.call('listening');
      return;
    }
    if (status == 'done' || status == 'notListening') {
      _schedulePartialFallback(_recognitionGeneration);
    }
  }

  void _handleRecognitionError(String code) {
    if (!_recognitionSessionActive || _closed) return;

    final normalized = code.toLowerCase();
    if ((normalized.contains('no_match') ||
            normalized.contains('speech_timeout')) &&
        _transcript.best.isNotEmpty) {
      _schedulePartialFallback(_recognitionGeneration);
      return;
    }

    _recognitionFinalizationTimer?.cancel();
    _recognitionSessionActive = false;
    _onRecognitionError?.call(_friendlyRecognitionError(code));
  }

  void _schedulePartialFallback(int generation) {
    _recognitionFinalizationTimer?.cancel();
    final elapsed = DateTime.now().difference(
      _recognitionStartedAt ?? DateTime.now(),
    );
    final minimumDelay = const Duration(milliseconds: 650) - elapsed;
    final delay = minimumDelay.isNegative
        ? const Duration(milliseconds: 450)
        : minimumDelay + const Duration(milliseconds: 450);

    _recognitionFinalizationTimer = Timer(delay, () {
      if (_closed ||
          !_recognitionSessionActive ||
          generation != _recognitionGeneration) {
        return;
      }

      final best = _transcript.takeBest();
      if (best != null) {
        _onTranscript?.call(best, true);
        _submitRecognizedQuestion(best, generation);
        return;
      }

      _recognitionSessionActive = false;
      _onRecognitionError?.call(
        _recognitionLanguage == 'ar'
            ? 'لم يتم التعرّف على كلام. تحقق من الميكروفون، ثم حاول مجدداً أو اكتب سؤالك.'
            : 'No speech was recognized. Check the microphone, then try again or type your question.',
      );
    });
  }

  void _submitRecognizedQuestion(String? question, int generation) {
    if (question == null ||
        !_recognitionSessionActive ||
        generation != _recognitionGeneration) {
      return;
    }

    _recognitionFinalizationTimer?.cancel();
    _recognitionSessionActive = false;
    _onRecognitionStatus?.call('understanding');
    _onQuestion?.call(question);
  }

  Future<void> stopListening() async {
    _recognitionGeneration++;
    _recognitionFinalizationTimer?.cancel();
    _recognitionSessionActive = false;
    _transcript.reset();
    await _offlineInput.stop();
    if (_speech.isListening) {
      await _speech.cancel();
    }
  }

  String _friendlyRecognitionError(String code) {
    final normalized = code.toLowerCase();
    final arabic = _recognitionLanguage == 'ar';
    if (normalized.contains('permission')) {
      return arabic
          ? 'تم رفض إذن الميكروفون. فعّله من إعدادات التطبيق، أو اكتب سؤالك.'
          : 'Microphone permission was denied. Enable it in Android app settings, or type your question.';
    }
    if (normalized.contains('no_match') ||
        normalized.contains('speech_timeout')) {
      return arabic
          ? 'لم يتم التعرّف على كلام. حاول في مكان أهدأ أو اكتب سؤالك.'
          : 'No speech was recognized. Try again in a quieter place or type your question.';
    }
    if (normalized.contains('network')) {
      return arabic
          ? 'تحتاج خدمة التعرّف على الكلام إلى اتصال بالشبكة أو حزمة لغة تعمل دون إنترنت.'
          : 'The device speech service needs a network connection or an offline language pack.';
    }
    if (normalized.contains('busy')) {
      return arabic
          ? 'خدمة التعرّف على الكلام مشغولة. انتظر لحظة ثم حاول مجدداً.'
          : 'The speech recognizer is busy. Wait a moment and try again.';
    }
    return arabic
        ? 'فشل التعرّف على الكلام. يمكنك كتابة سؤالك. الرمز: $code'
        : 'Speech recognition failed. You can type your question. Code: $code';
  }

  Future<void> speak(
    String message, {
    String language = 'en',
    bool preferNatural = false,
  }) async {
    final generation = ++_outputGeneration;
    await stopListening();
    if (preferNatural) {
      try {
        await _naturalOutput.speak(message, language: language);
        return;
      } catch (_) {
        if (generation != _outputGeneration || _closed) return;
        // Natural voice is optional and paid. A missing key, budget limit, or
        // network failure must degrade immediately to the installed phone TTS.
      }
    }
    if (generation != _outputGeneration || _closed) return;
    await _output.speak(message, language: language);
  }

  Future<void> setMuted(bool value) async {
    await Future.wait([
      _output.setMuted(value),
      _naturalOutput.setMuted(value),
    ]);
  }

  Future<void> stopSpeaking() async {
    _outputGeneration++;
    await Future.wait([_output.stop(), _naturalOutput.stop()]);
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _recognitionGeneration++;
    _outputGeneration++;
    _recognitionFinalizationTimer?.cancel();
    _recognitionSessionActive = false;
    await _speech.cancel();
    await Future.wait([
      _offlineInput.dispose(),
      _output.dispose(),
      _naturalOutput.dispose(),
    ]);
  }
}
