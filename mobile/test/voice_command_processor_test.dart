import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/voice_command_processor.dart';

void main() {
  test('routes foreground start commands in English and Arabic', () {
    for (final command in [
      'Start Assistant',
      'ابدأ المساعد',
      'شغّل المساعد',
      'بلّش المساعد',
    ]) {
      final result = VoiceCommandProcessor.process(
        question: command,
        language: command.contains('ا') ? 'ar' : 'en',
      );
      expect(result.action, VoiceCommandAction.startAssistant);
    }
  });

  test('real Whisper noise transcripts never start the assistant', () {
    // Outputs recorded from the pinned Small Q8_0 model on 2026-11-25 for
    // white noise, hum, clicks and tones with no speech present.
    for (final language in ['ar', 'en', 'auto']) {
      for (final noise in [
        'و نقوم بعمل',
        'ونقوم بعمل مجموعة',
        'سنقوم بعمل',
        'ლლლლლლლ',
        '(sizzling)',
        '(hands clapping)',
        '(electronic beeping)',
        'أسيسطان',
      ]) {
        final result = VoiceCommandProcessor.process(
          question: noise,
          language: language,
        );
        expect(
          result.action,
          isNot(VoiceCommandAction.startAssistant),
          reason: '$language: $noise',
        );
      }
    }
  });

  test('routes open-ended visual questions to the unified assistant', () {
    for (final question in [
      'What can you see?',
      'What color is the bag?',
      'Is there a dog nearby?',
      'What is behind me?',
      'Is the road safe to cross?',
      'ماذا ترى أمامي؟',
    ]) {
      final result = VoiceCommandProcessor.process(
        question: question,
        language: question.contains('؟') ? 'ar' : 'en',
      );
      expect(result.action, VoiceCommandAction.askVision);
    }
  });

  test('routes read commands to the existing live-frame OCR flow', () {
    final result = VoiceCommandProcessor.process(
      question: 'Read the sign in front of me',
      language: 'en',
    );

    expect(result.action, VoiceCommandAction.readText);
  });

  test('routes location requests to device permission flow', () {
    final result = VoiceCommandProcessor.process(
      question: 'Where am I?',
      language: 'en',
    );

    expect(result.action, VoiceCommandAction.getLocation);
  });

  test('routes historical questions to visual memory search', () {
    for (final question in [
      'What did I see earlier?',
      'Where did I last see my backpack?',
      'Describe my last saved picture',
      'Find my laptop picture',
      '\u0635\u0641 \u0627\u062e\u0631 \u0635\u0648\u0631\u0629 \u0645\u062d\u0641\u0648\u0638\u0629',
      'أين رأيت حقيبتي آخر مرة؟',
    ]) {
      final result = VoiceCommandProcessor.process(
        question: question,
        language: question.contains('؟') ? 'ar' : 'en',
      );
      expect(result.action, VoiceCommandAction.searchMemory);
    }
  });

  test('routes explicit English and Arabic remember commands', () {
    for (final command in [
      'Remember this',
      'Save this observation',
      'تذكر هيدا',
      'احفظ هذه الملاحظة',
    ]) {
      final result = VoiceCommandProcessor.process(
        question: command,
        language: RegExp(r'[\u0600-\u06ff]').hasMatch(command) ? 'ar' : 'en',
      );
      expect(result.action, VoiceCommandAction.rememberObservation);
    }
  });

  test('opens the persistent gallery in English and Arabic', () {
    for (final command in [
      'Show my memories',
      'Open saved pictures',
      '\u0627\u0639\u0631\u0636 \u0630\u0643\u0631\u064a\u0627\u062a\u064a',
      '\u0641\u0631\u062c\u064a\u0646\u064a \u0627\u0644\u0635\u0648\u0631 \u0627\u0644\u0645\u062d\u0641\u0648\u0638\u0629',
    ]) {
      expect(
        VoiceCommandProcessor.process(
          question: command,
          language: RegExp(r'[\u0600-\u06ff]').hasMatch(command) ? 'ar' : 'en',
        ).action,
        VoiceCommandAction.showMemories,
        reason: command,
      );
    }
  });

  test('requires explicit voice confirmation before forgetting a memory', () {
    final expectations = <String, VoiceCommandAction>{
      'Forget this memory': VoiceCommandAction.forgetMemory,
      'احذف هذه الذكرى': VoiceCommandAction.forgetMemory,
      'Confirm delete': VoiceCommandAction.confirmMemoryDeletion,
      'نعم احذفها': VoiceCommandAction.confirmMemoryDeletion,
      'Cancel delete': VoiceCommandAction.cancelMemoryDeletion,
      'لا تحذفها': VoiceCommandAction.cancelMemoryDeletion,
    };

    for (final entry in expectations.entries) {
      expect(
        VoiceCommandProcessor.process(
          question: entry.key,
          language: RegExp(r'[\u0600-\u06ff]').hasMatch(entry.key)
              ? 'ar'
              : 'en',
        ).action,
        entry.value,
        reason: entry.key,
      );
    }
  });

  test('routes repeat requests to the existing answer', () {
    final result = VoiceCommandProcessor.process(
      question: 'Can you explain that again?',
      language: 'en',
    );

    expect(result.action, VoiceCommandAction.repeatLastAnswer);
  });

  test('routes stop-speaking requests without stopping the camera', () {
    final result = VoiceCommandProcessor.process(
      question: 'Stop speaking',
      language: 'en',
    );

    expect(result.action, VoiceCommandAction.stopSpeaking);
  });

  test('routes Arabic stop-camera request', () {
    for (final command in [
      'أوقف الكاميرا',
      'أوقف المساعد',
      'وقف المساعد',
      'سكّر المساعد',
    ]) {
      final result = VoiceCommandProcessor.process(
        question: command,
        language: 'ar',
      );
      expect(result.action, VoiceCommandAction.stopAssistant, reason: command);
    }
  });

  test('routes natural English shutdown phrases', () {
    for (final command in [
      'Stop the assistant',
      'Please shut down the assistant now',
      'Shut the assistant down',
      'Turn the assistant off',
      'Turn off the camera',
      'Close assistant',
    ]) {
      final result = VoiceCommandProcessor.process(
        question: command,
        language: 'en',
      );
      expect(result.action, VoiceCommandAction.stopAssistant, reason: command);
    }
  });

  test('routes Lebanese Arabic interruption and OCR phrases', () {
    expect(
      VoiceCommandProcessor.process(
        question: 'وقف الحكي',
        language: 'ar',
      ).action,
      VoiceCommandAction.stopSpeaking,
    );
    expect(
      VoiceCommandProcessor.process(
        question: 'اقرألي هالنص',
        language: 'ar',
      ).action,
      VoiceCommandAction.readText,
    );
  });

  test('routes all release-critical Lebanese phrases', () {
    final expectations = <String, VoiceCommandAction>{
      '\u0627\u0641\u062a\u062d \u0627\u0644\u0645\u0633\u0627\u0639\u062f':
          VoiceCommandAction.startAssistant,
      '\u0637\u0641\u064a \u0627\u0644\u0645\u0633\u0627\u0639\u062f':
          VoiceCommandAction.stopAssistant,
      '\u0634\u0648 \u0645\u0643\u062a\u0648\u0628 \u0647\u0648\u0646\u061f':
          VoiceCommandAction.readText,
      '\u0634\u0648 \u0643\u0646\u062a \u0634\u0627\u064a\u0641 \u0642\u0628\u0644 \u0634\u0648\u064a\u061f':
          VoiceCommandAction.searchMemory,
      '\u0641\u064a\u0643 \u062a\u0639\u064a\u062f \u0627\u0644\u062c\u0648\u0627\u0628\u061f':
          VoiceCommandAction.repeatLastAnswer,
    };

    for (final entry in expectations.entries) {
      expect(
        VoiceCommandProcessor.process(
          question: entry.key,
          language: 'ar',
        ).action,
        entry.value,
        reason: entry.key,
      );
    }
  });
}
