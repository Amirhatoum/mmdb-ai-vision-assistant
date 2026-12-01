import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/command_lexicon.dart';
import 'package:mobile/services/fall_detector.dart';
import 'package:mobile/services/voice_command_processor.dart';

VoiceCommandAction? command(String text) =>
    VoiceCommandProcessor.controlCommand(text);

void main() {
  test('mishearings from the TECNO logs still work', () {
    // 2026-11-28: "طفّي المساعد" heard as "طف المساعة".
    expect(command('طف المساعة'), VoiceCommandAction.stopAssistant);
    expect(command('ابدأ المساعة'), VoiceCommandAction.startAssistant);
    expect(command('stop assistance'), VoiceCommandAction.stopAssistant);
    expect(command('top assistant'), VoiceCommandAction.stopAssistant);
    expect(command('Stop the assistant.'), VoiceCommandAction.stopAssistant);
    expect(command('بس المساعد'), VoiceCommandAction.stopAssistant);
    // One letter off a verb or the assistant word.
    expect(command('وقفف المساعد'), VoiceCommandAction.stopAssistant);
    expect(command('شغلل المسعده'), VoiceCommandAction.startAssistant);
  });

  test('questions and lone words are never commands', () {
    for (final text in [
      'assistant.',
      'المساعد',
      'شو بيعمل المساعد',
      'وين المساعد',
      'في المساعد شي جديد',
      'شو في قدامي',
      'how is the weather',
    ]) {
      expect(command(text), isNull, reason: text);
    }
  });

  test('edit distance and lexicon rules', () {
    expect(editDistance('طفي', 'طف'), 1);
    expect(editDistance('مساعد', 'مساعه'), 1);
    expect(lexiconMatch('منيخ', const {'منيح'}), isTrue);
    // Short words must match exactly.
    expect(lexiconMatch('في', const {'طفي'}), isFalse);
    expect(isAssistantWord('المساعة'), isTrue);
    expect(isAssistantWord('المسعده'), isTrue);
    expect(isAssistantWord('المسا'), isFalse);
  });

  test('the fall answer tolerates mishearing', () {
    expect(fallVoiceChoice('منيخ'), 'ok');
    expect(fallVoiceChoice('انا بخيير'), 'ok');
    expect(fallVoiceChoice('okey'), 'ok');
    expect(fallVoiceChoice('ساعدوتي'), 'help');
  });
}
