import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/offline_speech_recognizer.dart';
import 'package:mobile/services/voice_input_failure_guidance.dart';

void main() {
  test('permission failures do not rearm listening', () {
    final guidance = VoiceInputFailureGuidance.from(
      'plugin error: microphone permission denied at private path',
      language: 'en',
    );

    expect(guidance.kind, VoiceInputFailureKind.microphonePermission);
    expect(guidance.retryable, isFalse);
    expect(guidance.spokenMessage, isNot(contains('private path')));
  });

  test('missing language packs do not create a retry loop', () {
    final guidance = VoiceInputFailureGuidance.from(
      'No English speech-recognition locale is installed',
      language: 'en',
    );

    expect(guidance.kind, VoiceInputFailureKind.languageUnavailable);
    expect(guidance.retryable, isFalse);
    expect(guidance.displayMessage, contains('language pack'));
  });

  test('temporary no-match errors permit a bounded retry', () {
    final guidance = VoiceInputFailureGuidance.from(
      'error_no_match',
      language: 'en',
    );

    expect(guidance.kind, VoiceInputFailureKind.transient);
    expect(guidance.retryable, isTrue);
  });

  test('offline no-speech results keep hands-free listening retryable', () {
    for (final message in <String>[
      'No speech was recognized. Try again or type your question.',
      'Speech was not recognized by the local service.',
    ]) {
      final guidance = VoiceInputFailureGuidance.from(message, language: 'en');

      expect(guidance.kind, VoiceInputFailureKind.transient);
      expect(guidance.retryable, isTrue);
    }
  });

  test('microphone busy is transient rather than a permission failure', () {
    final guidance = VoiceInputFailureGuidance.from(
      'PlatformException(record, Failed to start recording: microphone busy)',
      language: 'en',
    );

    expect(guidance.kind, VoiceInputFailureKind.transient);
    expect(guidance.retryable, isTrue);
  });

  test('unknown engine details are replaced with safe guidance', () {
    final guidance = VoiceInputFailureGuidance.from(
      'vendor engine crashed in /private/data/path',
      language: 'en',
    );

    expect(guidance.kind, VoiceInputFailureKind.unavailable);
    expect(guidance.retryable, isFalse);
    expect(guidance.displayMessage, isNot(contains('vendor')));
    expect(guidance.spokenMessage, isNot(contains('/private')));
  });

  test('Arabic guidance stays localized', () {
    final guidance = VoiceInputFailureGuidance.from(
      'error_speech_timeout',
      language: 'ar',
    );

    expect(guidance.kind, VoiceInputFailureKind.transient);
    expect(guidance.spokenMessage, contains('حاول'));
    expect(guidance.spokenMessage, isNot(contains('timeout')));
  });

  test('Arabic no-speech outcomes keep hands-free listening armed', () {
    // Exact messages produced by the Whisper and phone recognizers. Before
    // this fix they were classified unavailable/terminal, so one silent
    // Arabic wake turn permanently stopped hands-free activation on device.
    for (final message in [
      OfflineSpeechRecognizer.noSpeechMessage('ar'),
      'لم يتم التعرّف على كلام. تحقق من الميكروفون، ثم حاول مجدداً أو اكتب سؤالك.',
      'لم يتم التعرّف على كلام. حاول في مكان أهدأ أو اكتب سؤالك.',
    ]) {
      for (final language in ['ar', 'en']) {
        final guidance = VoiceInputFailureGuidance.from(
          message,
          language: language,
        );
        expect(guidance.kind, VoiceInputFailureKind.transient, reason: message);
        expect(guidance.retryable, isTrue, reason: message);
      }
    }
  });

  test(
    'missing Arabic recognizer language is reported as a language failure',
    () {
      final guidance = VoiceInputFailureGuidance.from(
        'لغة عربية للتعرّف على الكلام غير مثبّتة على هذا الهاتف. ثبّت حزمة العربية أو استخدم السؤال المكتوب.',
        language: 'ar',
      );
      expect(guidance.kind, VoiceInputFailureKind.languageUnavailable);
      expect(guidance.retryable, isFalse);
    },
  );

  test('transient Android recognizer codes re-arm within the retry budget', () {
    for (final code in [
      'Speech recognition failed. You can type your question. Code: error_client',
      'Speech recognition failed. You can type your question. Code: error_audio',
      'Speech recognition failed. You can type your question. Code: error_server_disconnected',
      'فشل التعرّف على الكلام. يمكنك كتابة سؤالك. الرمز: error_client',
      'خدمة التعرّف على الكلام مشغولة. انتظر لحظة ثم حاول مجدداً.',
      'تحتاج خدمة التعرّف على الكلام إلى اتصال بالشبكة أو حزمة لغة تعمل دون إنترنت.',
    ]) {
      final guidance = VoiceInputFailureGuidance.from(code, language: 'ar');
      expect(guidance.retryable, isTrue, reason: code);
    }
  });

  test('Arabic permission denial and unsupported language stay terminal', () {
    final permission = VoiceInputFailureGuidance.from(
      'تم رفض إذن الميكروفون. فعّله من إعدادات التطبيق، أو اكتب سؤالك.',
      language: 'ar',
    );
    expect(permission.kind, VoiceInputFailureKind.microphonePermission);
    expect(permission.retryable, isFalse);
    final language = VoiceInputFailureGuidance.from(
      'Speech recognition failed. Code: error_language_unavailable',
      language: 'en',
    );
    expect(language.kind, VoiceInputFailureKind.languageUnavailable);
    expect(language.retryable, isFalse);
  });
}
