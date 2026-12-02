import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/voice_command_processor.dart';

// Phrases from the release acceptance brief, verbatim, plus the spellings
// Whisper commonly produces for them (with/without hamza and shadda).
void main() {
  void expectAction(List<String> phrases, VoiceCommandAction action) {
    for (final phrase in phrases) {
      expect(
        VoiceCommandProcessor.process(question: phrase, language: 'ar').action,
        action,
        reason: phrase,
      );
    }
  }

  test('Arabic activation phrases start the assistant', () {
    expectAction([
      'ابدأ المساعد',
      'ابدا المساعد',
      'إبدأ المساعد',
      'شغّل المساعد',
      'شغل المساعد',
      'بلّش المساعد',
      'بلش المساعد',
    ], VoiceCommandAction.startAssistant);
  });

  test('Arabic shutdown phrases stop the assistant', () {
    expectAction([
      'وقف المساعد',
      'أوقف المساعد',
      'اوقف المساعد',
      'سكّر المساعد',
      'سكر المساعد',
      'طفي المساعد',
      'طفّي المساعد',
    ], VoiceCommandAction.stopAssistant);
  });

  test('Arabic conversation phrases route correctly', () {
    expectAction([
      'شو في قدامي؟',
      'شو موجود على الطاولة؟',
    ], VoiceCommandAction.askVision);
    expectAction([
      'اقرألي المكتوب',
      'اقرألي هالنص',
      'شو مكتوب؟',
    ], VoiceCommandAction.readText);
    // Naming what to read asks Gemini about that thing instead of reading
    // every word in view (the door number was never read on the TECNO).
    expectAction([
      'شو مكتوب على الباب؟',
      'إيه، شو مكتوب عالباب؟',
      'اقرالي شو مكتوب عهالعلبة',
      'Read the number on the door',
      'What does the text on this bottle say?',
    ], VoiceCommandAction.askVision);
    expectAction([
      'Read the sign in front of me',
      'شو مكتوب هون؟',
      'اقرالي هالنص',
    ], VoiceCommandAction.readText);
    expectAction([
      'عيد الجواب',
      'فيك تعيد؟',
    ], VoiceCommandAction.repeatLastAnswer);
    expectAction(['وقف الحكي', 'اسكت'], VoiceCommandAction.stopSpeaking);
  });
}
