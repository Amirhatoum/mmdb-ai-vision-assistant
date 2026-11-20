import 'dart:async';

import 'auth_service.dart';
import 'signaling_preflight_service.dart';

enum StartupFailureKind {
  authentication,
  backendUnavailable,
  incompatibleBackend,
  cameraPermission,
  generic,
}

class StartupFailureGuidance {
  final StartupFailureKind kind;
  final String displayMessage;
  final String spokenMessage;

  const StartupFailureGuidance({
    required this.kind,
    required this.displayMessage,
    required this.spokenMessage,
  });

  factory StartupFailureGuidance.from(
    Object error, {
    required String language,
  }) {
    final arabic = language.toLowerCase().startsWith('ar');

    if (error is AuthenticationException) {
      return StartupFailureGuidance(
        kind: StartupFailureKind.authentication,
        displayMessage: arabic
            ? 'تعذّر التحقق من الجلسة. أعد تشغيل إم إم دي بي فيجن باستخدام مشغّل التطوير.'
            : error.message,
        spokenMessage: arabic
            ? 'تعذّر التحقق من الجلسة. أعد تشغيل إم إم دي بي فيجن باستخدام مشغّل التطوير.'
            : 'Authentication failed. Restart MMDB Vision using the development launcher.',
      );
    }

    if (error is SignalingPreflightException) {
      final detail = error.message.toLowerCase();
      final incompatible =
          detail.contains('out of date') || detail.contains('incompatible');
      if (incompatible) {
        final message = arabic
            ? 'إصدار خدمة إم إم دي بي غير متوافق. أعد تشغيل التطبيق والخدمات من نسخة المشروع نفسها.'
            : error.message;
        return StartupFailureGuidance(
          kind: StartupFailureKind.incompatibleBackend,
          displayMessage: message,
          spokenMessage: arabic ? message : 'The MMDB backend is incompatible. Restart the app and services from the same project version.',
        );
      }

      final message = arabic
          ? 'تعذّر الاتصال بخدمة إم إم دي بي. تحقّق من الاتصال وحاول مرة أخرى.'
          : error.message;
      return StartupFailureGuidance(
        kind: StartupFailureKind.backendUnavailable,
        displayMessage: message,
        spokenMessage: arabic ? message : 'I could not reach the MMDB backend. Check the connection and try again.',
      );
    }

    if (error is TimeoutException) {
      final message = arabic
          ? 'انتهت مهلة الاتصال بخدمة إم إم دي بي. تحقّق من الاتصال وحاول مرة أخرى.'
          : 'The MMDB connection timed out. Check the backend and try again.';
      return StartupFailureGuidance(
        kind: StartupFailureKind.backendUnavailable,
        displayMessage: message,
        spokenMessage: message,
      );
    }

    final normalized = error.toString().toLowerCase();
    if (normalized.contains('notallowederror') ||
        normalized.contains('camera permission') ||
        normalized.contains('permission denied')) {
      final message = arabic
          ? 'إذن الكاميرا مطلوب. فعّله من إعدادات الهاتف ثم حاول مرة أخرى.'
          : 'Camera permission is required. Enable it in phone settings and try again.';
      return StartupFailureGuidance(
        kind: StartupFailureKind.cameraPermission,
        displayMessage: message,
        spokenMessage: message,
      );
    }

    final message = arabic
        ? 'تعذّر تشغيل المساعد. تحقّق من الإعدادات وحاول مرة أخرى.'
        : 'The assistant could not start. Check the setup and try again.';
    return StartupFailureGuidance(
      kind: StartupFailureKind.generic,
      displayMessage: message,
      spokenMessage: message,
    );
  }
}
