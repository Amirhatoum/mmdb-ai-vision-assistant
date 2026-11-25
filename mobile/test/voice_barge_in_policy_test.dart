import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/voice_barge_in_policy.dart';

void main() {
  test('accepts English and Arabic stop commands during an answer', () {
    for (final transcript in [
      'Stop speaking',
      'Quiet',
      'Stop the assistant',
      'Please shut down the assistant now',
      'وقف الحكي',
      'اسكت',
      'وقف المساعد',
      'سكّر المساعد',
    ]) {
      expect(
        VoiceBargeInPolicy.acceptedTranscript(
          transcript: transcript,
          spokenAnswer: 'There is a laptop on the table.',
          language: transcript.contains(RegExp(r'[\u0600-\u06ff]'))
              ? 'ar'
              : 'en',
        ),
        transcript,
        reason: transcript,
      );
    }
  });

  test('accepts a new question but rejects assistant echo and noise', () {
    expect(
      VoiceBargeInPolicy.acceptedTranscript(
        transcript: 'شو لون هالشي؟',
        spokenAnswer: 'في لابتوب قدامك على الطاولة.',
        language: 'ar',
      ),
      'شو لون هالشي؟',
    );
    expect(
      VoiceBargeInPolicy.acceptedTranscript(
        transcript: 'laptop on the table',
        spokenAnswer: 'There is a laptop on the table.',
        language: 'en',
      ),
      isNull,
    );
    expect(
      VoiceBargeInPolicy.acceptedTranscript(
        transcript: '[footsteps]',
        spokenAnswer: 'There is a laptop on the table.',
        language: 'en',
      ),
      isNull,
    );
  });

  test('Arabic echo with Arabic punctuation does not interrupt', () {
    const answer = 'أرى شخص على اليسار، وكرسي في الوسط، وطاولة على اليمين.';
    expect(
      VoiceBargeInPolicy.acceptedTranscript(
        transcript: 'شخص على اليسار وكرسي في الوسط',
        spokenAnswer: answer,
        language: 'ar',
      ),
      isNull,
    );
  });
}
