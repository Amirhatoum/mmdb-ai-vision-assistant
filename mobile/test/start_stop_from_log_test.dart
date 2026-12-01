import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/command_phrases.dart';
import 'package:mobile/services/keyword_activation_service.dart';
import 'package:mobile/services/voice_command_processor.dart';

/// Transcripts from the TECNO log of 2026-11-29 02:32-02:35.
void main() {
  VoiceCommandAction route(String text, String language) =>
      VoiceCommandProcessor.process(question: text, language: language).action;

  test('stop phrases heard by Whisper all stop', () {
    for (final (text, language) in [
      ('Top Assistant', 'en'),
      ('Stop the assistant from working. Turn off.', 'en'),
      ('Turn off the assistant.', 'en'),
      ('أو قفت شغيل المساعد؟', 'ar'),
      ('اتفع المساعدة', 'ar'),
      ('تفل المساعة أوقف تشغيل المساعة', 'ar'),
      ('أوقف تشغيل المساعد', 'ar'),
    ]) {
      expect(
        route(text, language),
        VoiceCommandAction.stopAssistant,
        reason: text,
      );
    }
  });

  test('start phrases still start', () {
    expect(
      VoiceCommandProcessor.controlCommand('ابدأ المساعد'),
      VoiceCommandAction.startAssistant,
    );
    expect(
      VoiceCommandProcessor.controlCommand('شغل المساعد'),
      VoiceCommandAction.startAssistant,
    );
    expect(route('start assistant', 'en'), VoiceCommandAction.startAssistant);
  });

  test('start and stop assistant stay in every keyword stream', () {
    expect(streamKeywords(const {}), '');
    final keywords = streamKeywords(interruptPhrases).split('/');
    expect(keywords, contains('▁START ▁AS S IST ANT'));
    expect(keywords, contains('▁ST O P ▁AS S IST ANT'));
    expect(keywords.length, commandPhrases.length + interruptPhrases.length);
    expect(
      streamKeywords(fallAnswerPhrases).split('/'),
      contains('▁ST O P ▁AS S IST ANT'),
    );
  });
}
