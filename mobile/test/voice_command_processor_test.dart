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
      'أين رأيت حقيبتي آخر مرة؟',
    ]) {
      final result = VoiceCommandProcessor.process(
        question: question,
        language: question.contains('؟') ? 'ar' : 'en',
      );
      expect(result.action, VoiceCommandAction.searchMemory);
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
}
