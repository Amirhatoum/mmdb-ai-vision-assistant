enum OperationFailureKind {
  cameraPreview,
  locationPermission,
  locationService,
  locationUnavailable,
  visualAnalysis,
  memory,
  dashboardLive,
  textRecognition,
  connection,
  speechControl,
  speechPlayback,
}

enum UserOperation {
  cameraPreview,
  location,
  visualAnalysis,
  memorySearch,
  memorySave,
  memorySettings,
  memoryClear,
  dashboardLive,
  textRecognition,
  speechControl,
  speechPlayback,
}

class OperationFailureGuidance {
  final OperationFailureKind kind;
  final String displayMessage;

  const OperationFailureGuidance({
    required this.kind,
    required this.displayMessage,
  });

  factory OperationFailureGuidance.from(
    UserOperation operation,
    Object error, {
    required String language,
  }) {
    final arabic = language.toLowerCase().startsWith('ar');
    final normalized = error.toString().toLowerCase();

    switch (operation) {
      case UserOperation.cameraPreview:
        return OperationFailureGuidance(
          kind: OperationFailureKind.cameraPreview,
          displayMessage: arabic
              ? 'تعذر تجهيز معاينة الكاميرا. أغلق التطبيق وافتحه ثم حاول مرة أخرى.'
              : 'The camera preview could not be prepared. Close and reopen the app, then try again.',
        );

      case UserOperation.location:
        if (normalized.contains('permission') ||
            normalized.contains('denied')) {
          return OperationFailureGuidance(
            kind: OperationFailureKind.locationPermission,
            displayMessage: arabic
                ? 'إذن الموقع مطلوب. فعّله من إعدادات التطبيق وحاول مرة أخرى.'
                : 'Location permission is required. Enable it in app settings and try again.',
          );
        }
        if (normalized.contains('disabled') ||
            normalized.contains('location service')) {
          return OperationFailureGuidance(
            kind: OperationFailureKind.locationService,
            displayMessage: arabic
                ? 'خدمة الموقع متوقفة. فعّلها من إعدادات الهاتف وحاول مرة أخرى.'
                : 'Location services are off. Enable them in phone settings and try again.',
          );
        }
        return OperationFailureGuidance(
          kind: OperationFailureKind.locationUnavailable,
          displayMessage: arabic
              ? 'تعذر تحديد الموقع الآن. حاول مرة أخرى.'
              : 'Location is unavailable right now. Try again.',
        );

      case UserOperation.visualAnalysis:
        return OperationFailureGuidance(
          kind: OperationFailureKind.visualAnalysis,
          displayMessage: arabic
              ? 'تعذر تحليل إطار حديث للكاميرا. ثبّت الهاتف وحاول مرة أخرى.'
              : 'A fresh camera frame could not be analyzed. Hold the phone steady and try again.',
        );

      case UserOperation.memorySearch:
        return OperationFailureGuidance(
          kind: OperationFailureKind.memory,
          displayMessage: arabic
              ? 'البحث في الذاكرة البصرية غير متاح الآن. حاول مرة أخرى.'
              : 'Visual memory search is unavailable right now. Try again.',
        );

      case UserOperation.memorySave:
        return OperationFailureGuidance(
          kind: OperationFailureKind.memory,
          displayMessage: arabic
              ? 'تعذر حفظ الملاحظة الآن. تأكد من تشغيل الذاكرة وثبّت الهاتف ثم حاول مرة أخرى.'
              : 'The observation could not be saved. Make sure memory is on, hold the phone steady, and try again.',
        );

      case UserOperation.memorySettings:
        return OperationFailureGuidance(
          kind: OperationFailureKind.memory,
          displayMessage: arabic
              ? 'تعذر تطبيق إعداد الذاكرة. تحقق من الاتصال وحاول مرة أخرى.'
              : 'The memory setting could not be applied. Check the connection and try again.',
        );

      case UserOperation.memoryClear:
        return OperationFailureGuidance(
          kind: OperationFailureKind.memory,
          displayMessage: arabic
              ? 'تعذر مسح الذكريات. تحقق من الاتصال وحاول مرة أخرى.'
              : 'Memories could not be cleared. Check the connection and try again.',
        );

      case UserOperation.dashboardLive:
        return OperationFailureGuidance(
          kind: OperationFailureKind.dashboardLive,
          displayMessage: arabic
              ? 'تعذر تغيير العرض المباشر للوحة التحكم. تحقق من الاتصال وحاول مرة أخرى.'
              : 'Dashboard live view could not be changed. Check the connection and try again.',
        );

      case UserOperation.textRecognition:
        if (normalized.contains('timeout') ||
            normalized.contains('timed out')) {
          return OperationFailureGuidance(
            kind: OperationFailureKind.textRecognition,
            displayMessage: arabic
                ? 'انتهت مهلة قراءة النص. ثبّت الهاتف وحاول مرة أخرى.'
                : 'Text recognition timed out. Hold the phone steady and try again.',
          );
        }
        if (normalized.contains('not connected') ||
            normalized.contains('connection closed') ||
            normalized.contains('disconnected')) {
          return OperationFailureGuidance(
            kind: OperationFailureKind.connection,
            displayMessage: arabic
                ? 'اتصال الكاميرا غير متاح. أوقف المساعد وشغّله ثم حاول القراءة مرة أخرى.'
                : 'The camera connection is unavailable. Stop and start the assistant, then try Read Text again.',
          );
        }
        return OperationFailureGuidance(
          kind: OperationFailureKind.textRecognition,
          displayMessage: arabic
              ? 'قراءة النص غير متاحة الآن. ثبّت الهاتف وحاول مرة أخرى.'
              : 'Text recognition is unavailable right now. Hold the phone steady and try again.',
        );

      case UserOperation.speechPlayback:
        return OperationFailureGuidance(
          kind: OperationFailureKind.speechPlayback,
          displayMessage: arabic
              ? 'تشغيل الصوت غير متاح. اقرأ النتيجة على الشاشة أو حاول مرة أخرى.'
              : 'Speech playback is unavailable. Read the result on screen or try again.',
        );

      case UserOperation.speechControl:
        return OperationFailureGuidance(
          kind: OperationFailureKind.speechControl,
          displayMessage: arabic
              ? 'تعذر تغيير إعدادات الصوت. أُبقي الصوت مكتوماً؛ أغلق التطبيق وافتحه ثم حاول مرة أخرى.'
              : 'Speech controls could not be changed. Speech remains muted; close and reopen the app, then try again.',
        );
    }
  }
}
