enum VoiceInputFailureKind {
  microphonePermission,
  languageUnavailable,
  transient,
  unavailable,
}

class VoiceInputFailureGuidance {
  final VoiceInputFailureKind kind;
  final String displayMessage;
  final String spokenMessage;
  final bool retryable;

  const VoiceInputFailureGuidance({
    required this.kind,
    required this.displayMessage,
    required this.spokenMessage,
    required this.retryable,
  });

  factory VoiceInputFailureGuidance.from(
    Object error, {
    required String language,
  }) {
    final arabic = language.toLowerCase().startsWith('ar');
    // Arabic recognizer messages carry optional diacritics (for example the
    // shadda in "مثبّتة"); strip them so one marker matches every spelling.
    final normalized = error.toString().toLowerCase().replaceAll(
      RegExp('[\u064B-\u065F\u0670]'),
      '',
    );

    // Do not treat every message containing "microphone" as a permission
    // failure. Android recorders commonly report transient conditions such as
    // "microphone busy" or "failed to start microphone recording"; marking
    // those terminal strands an otherwise enabled hands-free session.
    if (normalized.contains('permission') ||
        normalized.contains('permission_denied') ||
        normalized.contains('not allowed') ||
        normalized.contains('record_audio') ||
        normalized.contains('denied') ||
        normalized.contains('رفض إذن')) {
      final message = arabic
          ? 'إذن الميكروفون مطلوب. فعّله من إعدادات الهاتف، أو استخدم السؤال المكتوب.'
          : 'Microphone permission is required. Enable it in phone settings or use the typed question.';
      return VoiceInputFailureGuidance(
        kind: VoiceInputFailureKind.microphonePermission,
        displayMessage: message,
        spokenMessage: message,
        retryable: false,
      );
    }

    if (normalized.contains('locale') ||
        normalized.contains('language pack') ||
        normalized.contains('not installed') ||
        normalized.contains('error_language') ||
        normalized.contains('غير مثبتة')) {
      final message = arabic
          ? 'لغة التعرّف على الكلام غير مثبتة على الهاتف. ثبّت حزمة اللغة، أو استخدم السؤال المكتوب.'
          : 'The speech-recognition language is not installed. Install the language pack or use the typed question.';
      return VoiceInputFailureGuidance(
        kind: VoiceInputFailureKind.languageUnavailable,
        displayMessage: message,
        spokenMessage: message,
        retryable: false,
      );
    }

    const transientMarkers = {
      'no_match',
      'no match',
      'no speech',
      'not recognized',
      'speech_timeout',
      'timeout',
      'network',
      'busy',
      'temporarily',
      'interrupted',
      'failed to start recording',
      'recorder is already',
      // Arabic no-speech outcomes from the Whisper and phone recognizers.
      // Without these, one silent Arabic wake turn ended hands-free.
      'لم يتم التعرف على كلام',
      'مشغولة',
      'اتصال بالشبكة',
      // Android SpeechRecognizer codes that clear on their own, commonly seen
      // when the phone recognizer starts right after another microphone
      // owner is released. VoiceRetryBudget bounds repeated failures.
      'error_client',
      'error_audio',
      'error_server',
      'error_too_many_requests',
    };
    if (transientMarkers.any(normalized.contains)) {
      final message = arabic
          ? 'لم ألتقط الكلام بوضوح. حاول مرة أخرى، أو استخدم السؤال المكتوب.'
          : 'I did not catch that clearly. Try again or use the typed question.';
      return VoiceInputFailureGuidance(
        kind: VoiceInputFailureKind.transient,
        displayMessage: message,
        spokenMessage: message,
        retryable: true,
      );
    }

    final message = arabic
        ? 'الإدخال الصوتي غير متاح. يمكنك استخدام السؤال المكتوب.'
        : 'Voice input is unavailable. You can use the typed question.';
    return VoiceInputFailureGuidance(
      kind: VoiceInputFailureKind.unavailable,
      displayMessage: message,
      spokenMessage: message,
      retryable: false,
    );
  }
}
