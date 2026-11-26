import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/voice_command_processor.dart';

void main() {
  VoiceCommandAction actionOf(String question, String language) =>
      VoiceCommandProcessor.process(
        question: question,
        language: language,
      ).action;

  test('natural recall requests search saved memories', () {
    const arabic = [
      'شو حفظت آخر مرة؟',
      'شو شفت مبارح؟',
      'بتتذكر اللابتوب؟',
      'ورجيني آخر صورة حفظتها',
      'وين كنت لما شفت الكرسي؟',
    ];
    for (final question in arabic) {
      expect(
        actionOf(question, 'ar'),
        VoiceCommandAction.searchMemory,
        reason: question,
      );
    }
    expect(
      actionOf('What did you see earlier?', 'en'),
      VoiceCommandAction.searchMemory,
    );
    expect(
      actionOf('Do you remember my keys?', 'en'),
      VoiceCommandAction.searchMemory,
    );
  });

  test('opening the saved photos list', () {
    expect(
      actionOf('Show my saved photos.', 'en'),
      VoiceCommandAction.showMemories,
    );
    expect(actionOf('افتح ذكرياتي', 'ar'), VoiceCommandAction.showMemories);
  });

  test('live questions are not memory requests', () {
    expect(
      actionOf('What is in front of me?', 'en'),
      isNot(VoiceCommandAction.searchMemory),
    );
    expect(actionOf('شو قدامي؟', 'ar'), isNot(VoiceCommandAction.searchMemory));
  });
}
