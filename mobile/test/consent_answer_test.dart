import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/consent_answer.dart';
import 'package:mobile/services/keyword_activation_service.dart';
import 'package:mobile/services/voice_command_processor.dart';

void main() {
  test('yes shares, no or anything unclear does not', () {
    expect(consentVoiceChoice('Yes, I accept.'), 'yes');
    expect(consentVoiceChoice('إيه'), 'yes');
    expect(consentVoiceChoice('أكيد، موافق'), 'yes');
    expect(consentVoiceChoice('No, not now'), 'no');
    expect(consentVoiceChoice('لأ'), 'no');
    expect(consentVoiceChoice('مش هلق، أنا بالحمام'), 'no');
    expect(consentVoiceChoice("I don't accept"), 'no');
    expect(consentVoiceChoice('ما بدي'), 'no');
    // Heard on the TECNO: «بقبل» as «أبقبل», «نعم» as «نام».
    expect(consentVoiceChoice('أبقبل'), 'yes');
    expect(consentVoiceChoice('نام'), 'yes');
    expect(consentVoiceChoice('بوافق'), 'yes');
    expect(consentVoiceChoice('ما بقبل'), 'no');
    expect(consentVoiceChoice('لا ما بوافق'), 'no');
    expect(consentVoiceChoice('(knocking)'), isNull);
    expect(consentVoiceChoice('what is in front of me'), isNull);
  });

  test('spoken yes and no from the keyword model', () {
    expect(keywordResult('YES I ACCEPT', consentAnswerPhrases), 'yes');
    expect(keywordResult('NOT NOW', consentAnswerPhrases), 'no');
    expect(keywordResult('I DO NOT ACCEPT', consentAnswerPhrases), 'no');
  });

  test('"where did I see my keys" goes to memory', () {
    for (final question in [
      'Where did I see my keys?',
      'Where did I leave my wallet?',
      'Where are my glasses?',
      'وين حطيت مفاتيحي؟',
      'وين شفت المفاتيح؟',
      'أين تركت نظاراتي؟',
    ]) {
      final language = RegExp('[؀-ۿ]').hasMatch(question) ? 'ar' : 'en';
      expect(
        VoiceCommandProcessor.process(
          question: question,
          language: language,
        ).action,
        VoiceCommandAction.searchMemory,
        reason: question,
      );
    }
  });
}
