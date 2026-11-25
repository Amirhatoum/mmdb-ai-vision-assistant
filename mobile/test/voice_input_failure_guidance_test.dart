import 'package:flutter_test/flutter_test.dart';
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
}
