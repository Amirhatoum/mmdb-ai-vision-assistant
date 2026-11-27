import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/voice_command_processor.dart';

VoiceCommandAction route(String text) =>
    VoiceCommandProcessor.process(question: text, language: 'ar').action;

void main() {
  test('Lebanese and standard Arabic start variants', () {
    for (final text in [
      'بلّش المساعد',
      'بلش المساعدة',
      'بلشي المساعد',
      'شغّل المساعد',
      'شغلي المساعده',
      'ابدأ المساعد',
      'إبدأ المساعد.',
      'يا مساعد بلّش',
      'شغل المساعد من فضلك',
      'فعّل المساعد',
      'ستارت اسيستنت',
      'Start Assistant',
      'شغل المساعد؟',
    ]) {
      expect(route(text), VoiceCommandAction.startAssistant, reason: text);
    }
  });

  test('Lebanese and standard Arabic stop variants', () {
    for (final text in [
      'وقّف المساعد',
      'وقف المساعدة',
      'وقفي المساعد',
      'أوقف المساعد',
      'طفي المساعد',
      'طفّي المساعد',
      'سكّر المساعد',
      'سكري المساعد',
      'المساعد وقف',
      'أطفئ المساعد',
      'أغلق المساعد',
      'توقف يا مساعد',
      'وقف الكاميرا',
      'سکر المساعد',
      'ستوب اسيستنت',
      'Stop Assistant',
      'Assistant stop',
    ]) {
      expect(route(text), VoiceCommandAction.stopAssistant, reason: text);
    }
  });

  test('questions that mention the assistant or camera are not commands', () {
    for (final text in [
      'شو بيعمل المساعد',
      'افتح الكاميرا',
      'كيف بقدر وقف المساعد لما بدي نام بالليل',
      'شو في قدامي',
      'و نقوم بعمل',
    ]) {
      expect(
        VoiceCommandProcessor.controlCommand(text),
        isNull,
        reason: text,
      );
    }
  });
}
