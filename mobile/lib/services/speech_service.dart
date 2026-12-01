import 'dart:async';
import 'dart:typed_data';

import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'barge_in_listener.dart';
import 'best_effort_cleanup.dart';
import 'hands_free_watchdog.dart' show voiceTrace;
import 'natural_speech_output_provider.dart';
import 'offline_speech_recognizer.dart';
import 'speech_output_provider.dart';
import 'speech_turn_filter.dart';
import 'voice_barge_in_policy.dart';
import 'voice_language_policy.dart';

enum VoiceInteractionState {
  idle,
  listening,
  transcribing,
  understanding,
  speaking,
  error,
}

typedef PhoneSpeechFallback = Future<void> Function({
  required String language,
  required void Function(String question) onQuestion,
  void Function(String transcript, bool isFinal)? onTranscript,
  void Function(String status)? onStatus,
  void Function(String message)? onError,
});

/// Keeps the most useful nonempty recognition hypothesis for Android engines
/// that emit partial words and then stop without a final result.
class SpeechTranscriptAccumulator {
  String _best = '';
  bool _submitted = false;

  String get best => _best;
  bool get submitted => _submitted;

  String record(String value) {
    final clean = SpeechTurnFilter.sanitize(value) ?? '';
    if (clean.runes.length > _best.runes.length) {
      _best = clean;
    }
    return clean;
  }

  String? takeFinal(String value) {
    if (_submitted) return null;
    final clean = SpeechTurnFilter.sanitize(value);
    if (clean == null) return null;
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
    BargeInCapture? bargeInCapture,
    this.phoneSpeechFallback,
    this.phoneFallbackStartupTimeout = const Duration(seconds: 8),
  }) : _output = outputProvider ?? FlutterTtsSpeechOutputProvider(),
       _naturalOutput =
           naturalOutputProvider ?? ElevenLabsSpeechOutputProvider(),
       _offlineInput = offlineSpeechRecognizer ?? OfflineSpeechRecognizer(),
       _bargeIn = bargeInCapture ?? BargeInListener() {
    final bargeIn = _bargeIn;
    final natural = _naturalOutput;
    if (bargeIn is BargeInListener &&
        natural is ElevenLabsSpeechOutputProvider) {
      bargeIn.onDuck = natural.setDucked;
    }
  }

  final stt.SpeechToText _speech = stt.SpeechToText();
  final SpeechOutputProvider _output;
  final SpeechOutputProvider _naturalOutput;
  final OfflineSpeechRecognizer _offlineInput;
  final BargeInCapture _bargeIn;
  Completer<String?>? _pendingInterruption;
  final PhoneSpeechFallback? phoneSpeechFallback;
  final Duration phoneFallbackStartupTimeout;
  final SpeechTranscriptAccumulator _transcript = SpeechTranscriptAccumulator();

  Timer? _recognitionFinalizationTimer;
  bool _recognitionReady = false;
  bool _recognitionSessionActive = false;
  bool _closed = false;
  int _recognitionGeneration = 0;
  int _outputGeneration = 0;

  /// The one voice setting for the whole app: when true every message
  /// (answers, weather, signs, status, alerts) uses the natural voice and
  /// the phone voice is only the fallback when that fails. Call sites do not
  /// choose a voice themselves.
  bool naturalVoicePreferred = false;

  /// Set when the server's daily natural-voice budget is used up: until the
  /// next UTC day every message uses the phone voice, so the assistant does
  /// not switch voices between cached and new phrases.
  DateTime? _naturalSuspendedUntil;

  /// Only the owner's voice may interrupt an answer (null: anyone may).
  set speakerGate(Future<bool> Function(Uint8List pcm16)? value) {
    final bargeIn = _bargeIn;
    if (bargeIn is BargeInListener) bargeIn.speakerGate = value;
  }

  /// Strict owner check on a lowered answer: only the owner interrupts
  /// (null: [speakerGate] alone decides).
  set ownerVoiceGate(Future<bool> Function(Uint8List pcm16)? value) {
    final bargeIn = _bargeIn;
    if (bargeIn is BargeInListener) bargeIn.ownerGate = value;
  }

  /// Only the owner's questions are answered (null: anyone's).
  set questionSpeakerGate(Future<bool> Function(Uint8List pcm16)? value) {
    _offlineInput.questionSpeakerGate = value;
  }

  /// Gender of the natural voice; the phone voice is chosen to match it.
  set phoneVoiceGender(String? value) {
    final output = _output;
    if (output is FlutterTtsSpeechOutputProvider) {
      output.preferredGender = value == 'male' || value == 'female'
          ? value
          : null;
    }
  }

  /// On-phone Start/Stop check run on each recorded utterance (questions
  /// and speech over an answer) before server transcription.
  set localCommandSpotter(Future<String?> Function(Uint8List wav)? value) {
    _localCommandSpotter = value;
    _offlineInput.localCommandSpotter = value;
  }

  Future<String?> Function(Uint8List wav)? _localCommandSpotter;

  /// The person started speaking a question.
  set onQuestionSpeechStarted(void Function()? value) {
    _offlineInput.onSpeechStarted = value;
  }

  /// Start/stop heard live while a question is recorded.
  set liveCommandListener(LiveCommandListener? Function()? value) {
    _offlineInput.liveCommandListener = value;
  }

  /// Transcribes one short captured command (idle Arabic start phrases).
  Future<String?> transcribeCommand(
    Uint8List wav, {
    required String language,
  }) => _offlineInput.transcribeWav(wav, language: language, context: 'wake');

  /// Transcribes the user's answer to a prompt ("are you okay?", "may your
  /// caregiver see the camera?"). Sent like a question, so it uses the
  /// better recogniser (ElevenLabs) when the user turned it on; Whisper
  /// heard «أنا منيح» as «أرم لي». Idle room sound stays on [transcribeCommand].
  Future<String?> transcribePromptAnswer(
    Uint8List wav, {
    required String language,
  }) => _offlineInput.transcribeWav(wav, language: language);

  /// Number of [speak] calls currently producing audio. A new message stops
  /// the previous one first, so two voices never overlap.
  int _activeSpeech = 0;
  int? _interruptibleOutputGeneration;
  DateTime? _recognitionStartedAt;
  String _recognitionLanguage = 'en';

  void Function(String message)? _onRecognitionError;
  void Function(String status)? _onRecognitionStatus;
  void Function(String transcript, bool isFinal)? _onTranscript;
  void Function(String question)? _onQuestion;

  bool get isListening =>
      _speech.isListening || _offlineInput.isListening || _bargeIn.isActive;
  bool get muted => _output.muted;

  /// The person is talking or their words are being transcribed: alerts
  /// must wait (cutting in threw the question away).
  bool get userSpeaking =>
      _offlineInput.speechInProgress || _offlineInput.isBusy;

  /// True while a question/wake recogniser owns the microphone or is still
  /// transcribing a captured utterance (barge-in capture excluded).
  bool get recognitionInProgress =>
      _speech.isListening || _recognitionSessionActive || _offlineInput.isBusy;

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
    String context = 'question',
    bool phoneOnly = false,
    required void Function(String question) onQuestion,
    void Function(String transcript, bool isFinal)? onTranscript,
    void Function(String status)? onStatus,
    void Function(String message)? onError,
  }) async {
    if (_closed) throw StateError('Speech service is closed.');
    await stopSpeaking();
    if (isListening || _recognitionSessionActive) await stopListening();

    if (phoneOnly) {
      await _startPhoneFallbackSafely(
        language: language,
        onQuestion: onQuestion,
        onTranscript: onTranscript,
        onStatus: onStatus,
        onError: onError,
      );
      return;
    }

    try {
      await _offlineInput.listen(
        language: language,
        context: context,
        onStatus: (status) => onStatus?.call(status),
        onResult: (transcript) {
          onTranscript?.call(transcript, true);
          onStatus?.call('understanding');
          onQuestion(transcript);
        },
        onError: (message) => onError?.call(message),
        onUnavailable: (_) => _startPhoneFallbackSafely(
          language: language,
          onQuestion: onQuestion,
          onTranscript: onTranscript,
          onStatus: onStatus,
          onError: onError,
        ),
      );
    } catch (_) {
      await _startPhoneFallbackSafely(
        language: language,
        onQuestion: onQuestion,
        onTranscript: onTranscript,
        onStatus: onStatus,
        onError: onError,
      );
    }
  }

  /// Starts one installed-phone recognition turn without first recording a
  /// private Whisper utterance. Idle wake activation uses this after Whisper
  /// heard speech but did not return a supported activation command.
  Future<void> listenWithPhoneFallback({
    required String language,
    required void Function(String question) onQuestion,
    void Function(String transcript, bool isFinal)? onTranscript,
    void Function(String status)? onStatus,
    void Function(String message)? onError,
  }) async {
    if (_closed) throw StateError('Speech service is closed.');
    await stopSpeaking();
    if (isListening || _recognitionSessionActive) {
      try {
        await stopListening();
      } catch (_) {
        // Every microphone owner was attempted. A remaining platform-busy
        // result is surfaced through the bounded fallback error callback.
      }
    }
    await _startPhoneFallbackSafely(
      language: language,
      onQuestion: onQuestion,
      onTranscript: onTranscript,
      onStatus: onStatus,
      onError: onError,
    );
  }

  Future<void> _startPhoneFallbackSafely({
    required String language,
    required void Function(String question) onQuestion,
    void Function(String transcript, bool isFinal)? onTranscript,
    void Function(String status)? onStatus,
    void Function(String message)? onError,
  }) async {
    try {
      final fallback = phoneSpeechFallback;
      late final Future<void> startup;
      if (fallback != null) {
        startup = fallback(
          language: language,
          onQuestion: onQuestion,
          onTranscript: onTranscript,
          onStatus: onStatus,
          onError: onError,
        );
      } else {
        startup = _listenWithPhoneFallback(
          language: language,
          onQuestion: onQuestion,
          onTranscript: onTranscript,
          onStatus: onStatus,
          onError: onError,
        );
      }
      await startup.timeout(phoneFallbackStartupTimeout);
    } catch (error) {
      // Offline unavailability is often reported later by a recorder timer,
      // after listen() itself has returned. Never let a phone-fallback failure
      // escape that asynchronous callback and leave the UI permanently in its
      // listening state.
      try {
        await stopListening();
      } catch (_) {
        // stopListening already attempts every microphone owner. The bounded
        // input error below remains authoritative even if a plugin stop fails.
      }
      onError?.call(error.toString());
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

    _recognitionLanguage = VoiceLanguagePolicy.normalizePreference(language);
    if (!_recognitionReady) await initialize();

    await stopSpeaking();
    if (_speech.isListening || _recognitionSessionActive) {
      await stopListening();
    }

    final locales = await _speech.locales();
    final prefix = _recognitionLanguage;
    final preferred = prefix == 'ar' ? 'ar-LB' : 'en-US';
    stt.LocaleName? selected;

    if (prefix == 'auto') {
      final systemLocale = await _speech.systemLocale();
      if (systemLocale != null &&
          isAutomaticLocaleCandidate(systemLocale.localeId)) {
        final systemID = _normalizeLocale(systemLocale.localeId);
        selected = locales.cast<stt.LocaleName?>().firstWhere(
          (locale) =>
              locale != null && _normalizeLocale(locale.localeId) == systemID,
          orElse: () => null,
        );
      }
      selected ??= locales.cast<stt.LocaleName?>().firstWhere(
        (locale) =>
            locale != null &&
            (locale.localeId.toLowerCase().startsWith('ar') ||
                locale.localeId.toLowerCase().startsWith('en')),
        orElse: () => null,
      );
    } else {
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
    }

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
            'ابدأ المساعد',
            'شغل المساعد',
            'بلش المساعد',
            'وقف المساعد',
            'سكر المساعد',
            'وقف الحكي',
            'شو في قدامي',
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

  static bool isAutomaticLocaleCandidate(String value) {
    final locale = _normalizeLocale(value);
    return locale == 'ar' ||
        locale.startsWith('ar-') ||
        locale == 'en' ||
        locale.startsWith('en-');
  }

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
    // A failed recorder stop must not prevent the other microphone owner from
    // being released. Cancel an initialized Android recognizer even when its
    // Dart-side isListening flag has already fallen false; some engines keep
    // audio focus briefly after their final callback.
    await runBestEffortCleanup([
      () => _offlineInput.stop(),
      () => _bargeIn.stop(),
      if (_recognitionReady) () => _speech.cancel(),
    ]);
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

  /// Speaks [message]. When [onInterruption] is given, the microphone keeps
  /// listening during playback: as soon as the user's voice rises above the
  /// echo, playback stops ([onSpeechDetected] fires), the utterance is
  /// transcribed, and an accepted transcript is handed to [onInterruption]
  /// before this method returns.
  /// Something is being spoken right now (answer, warning, sign, cue text).
  bool get isSpeaking => _activeSpeech > 0;

  Future<void> speak(
    String message, {
    String language = 'en',
    bool? preferNatural,
    bool cacheable = false,
    FutureOr<void> Function(String transcript)? onInterruption,
    void Function()? onSpeechDetected,
  }) async {
    final suspended = _naturalSuspendedUntil;
    if (suspended != null && DateTime.now().toUtc().isAfter(suspended)) {
      _naturalSuspendedUntil = null;
    }
    final useNatural =
        (preferNatural ?? naturalVoicePreferred) &&
        _naturalSuspendedUntil == null;
    final generation = ++_outputGeneration;
    _cancelPendingInterruption();
    if (_activeSpeech > 0) {
      // Newest message wins: silence whatever is still playing (either
      // voice) before this one starts.
      await runBestEffortCleanup([
        () => _output.stop(),
        () => _naturalOutput.stop(),
      ]);
    }
    _activeSpeech++;
    try {
      await _speakInternal(
        message,
        generation: generation,
        language: language,
        useNatural: useNatural,
        cacheable: cacheable,
        onInterruption: onInterruption,
        onSpeechDetected: onSpeechDetected,
      );
    } finally {
      _activeSpeech--;
    }
  }

  Future<void> _speakInternal(
    String message, {
    required int generation,
    required String language,
    required bool useNatural,
    bool cacheable = false,
    FutureOr<void> Function(String transcript)? onInterruption,
    void Function()? onSpeechDetected,
  }) async {
    await stopListening();
    if (onInterruption != null && !_output.muted && !_closed) {
      _interruptibleOutputGeneration = generation;
      try {
        await _bargeIn.start(
          onSpeechStart: () async {
            if (_closed ||
                _interruptibleOutputGeneration != generation ||
                generation != _outputGeneration) {
              return;
            }
            _pendingInterruption = Completer<String?>();
            _interruptibleOutputGeneration = null;
            // Invalidate this answer so the natural-voice fallback and any
            // queued speech never resume after the user started talking.
            _outputGeneration++;
            onSpeechDetected?.call();
            await runBestEffortCleanup([
              () => _output.stop(),
              () => _naturalOutput.stop(),
            ]);
          },
          onUtterance: (wav) async {
            final pending = _pendingInterruption;
            if (pending == null || pending.isCompleted) return;
            String? transcript;
            final spotter = _localCommandSpotter;
            if (wav != null && spotter != null) {
              try {
                transcript = (await spotter(wav))?.toLowerCase();
              } catch (_) {
                transcript = null;
              }
            }
            if (wav != null && transcript == null) {
              try {
                transcript = await _offlineInput.transcribeWav(
                  wav,
                  language: language,
                );
              } catch (_) {
                transcript = null;
              }
            }
            if (!pending.isCompleted) pending.complete(transcript);
          },
        );
      } catch (_) {
        // Some Android audio stacks do not permit simultaneous playback and
        // capture. Never fail or delay the spoken answer when that occurs;
        // the visible Stop control remains available.
      }
    }
    try {
      if (generation == _outputGeneration && !_closed) {
        if (useNatural) {
          try {
            voiceTrace('voice natural chars=${message.length}');
            final natural = _naturalOutput;
            if (natural is ElevenLabsSpeechOutputProvider) {
              await natural.speak(
                message,
                language: language,
                cacheable: cacheable,
              );
            } else {
              await natural.speak(message, language: language);
            }
            return;
          } catch (error) {
            voiceTrace('voice natural failed: ${error.runtimeType}');
            if (error is NaturalVoiceBudgetExhausted) {
              final now = DateTime.now().toUtc();
              _naturalSuspendedUntil = DateTime.utc(
                now.year,
                now.month,
                now.day + 1,
              );
              voiceTrace(
                'voice natural budget used up: phone voice until '
                '$_naturalSuspendedUntil',
              );
            }
            if (generation != _outputGeneration || _closed) return;
            // Natural voice is optional and paid. A missing key, budget
            // limit, or network failure must degrade to the phone TTS.
          }
        }
        if (generation == _outputGeneration && !_closed) {
          voiceTrace(
            'voice phone fallback=$useNatural chars=${message.length}',
          );
          await _output.speak(message, language: language);
        }
      }
    } finally {
      if (_interruptibleOutputGeneration == generation) {
        _interruptibleOutputGeneration = null;
      }
      final pending = _pendingInterruption;
      if (pending == null || onInterruption == null) {
        await _bargeIn.stop();
      } else {
        final heard = await pending.future.timeout(
          const Duration(seconds: 20),
          onTimeout: () => null,
        );
        if (identical(_pendingInterruption, pending)) {
          _pendingInterruption = null;
        }
        await _bargeIn.stop();
        final accepted = heard == null
            ? null
            : VoiceBargeInPolicy.acceptedAfterSpeech(
                transcript: heard,
                spokenAnswer: message,
                language: language,
              );
        voiceTrace(
          'bargein transcript ${heard == null ? 'none' : 'received'} '
          'accepted=${accepted != null}'
          '${heard == null ? '' : ' heard="$heard"'}',
        );
        if (accepted != null && !_closed) {
          // Runs synchronously up to the handler's first await, so the new
          // turn is claimed before this answer's turn is finished.
          unawaited(Future.sync(() => onInterruption(accepted)));
        }
      }
    }
  }

  void _cancelPendingInterruption() {
    final pending = _pendingInterruption;
    _pendingInterruption = null;
    if (pending != null && !pending.isCompleted) pending.complete(null);
  }

  Future<void> setMuted(bool value) async {
    await Future.wait([
      _output.setMuted(value),
      _naturalOutput.setMuted(value),
    ]);
  }

  Future<void> stopSpeaking() async {
    _interruptibleOutputGeneration = null;
    _outputGeneration++;
    _cancelPendingInterruption();
    await Future.wait([_output.stop(), _naturalOutput.stop(), _bargeIn.stop()]);
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _recognitionGeneration++;
    _interruptibleOutputGeneration = null;
    _outputGeneration++;
    _cancelPendingInterruption();
    _recognitionFinalizationTimer?.cancel();
    _recognitionSessionActive = false;
    await _speech.cancel();
    await Future.wait([
      _offlineInput.dispose(),
      _bargeIn.dispose(),
      _output.dispose(),
      _naturalOutput.dispose(),
    ]);
  }
}
