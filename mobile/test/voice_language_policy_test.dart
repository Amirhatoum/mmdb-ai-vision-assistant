import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/voice_language_policy.dart';

void main() {
  test('automatic mode follows Arabic, English, and mixed questions', () {
    expect(
      VoiceLanguagePolicy.responseLanguage(
        preference: 'auto',
        utterance: 'شو في قدامي؟',
      ),
      'ar',
    );
    expect(
      VoiceLanguagePolicy.responseLanguage(
        preference: 'auto',
        utterance: 'وين شفت laptop آخر مرة؟',
      ),
      'ar',
    );
    expect(
      VoiceLanguagePolicy.responseLanguage(
        preference: 'auto',
        utterance: 'What is in front of me?',
      ),
      'en',
    );
  });

  test('forced preference and automatic fallback remain authoritative', () {
    expect(
      VoiceLanguagePolicy.responseLanguage(
        preference: 'ar-LB',
        utterance: 'What is this?',
      ),
      'ar',
    );
    expect(
      VoiceLanguagePolicy.responseLanguage(
        preference: 'auto',
        utterance: '123',
        fallback: 'ar',
      ),
      'ar',
    );
  });
}
