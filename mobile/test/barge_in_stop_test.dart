import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/offline_speech_recognizer.dart';
import 'package:mobile/services/voice_barge_in_policy.dart';
import 'package:mobile/services/voice_command_processor.dart';

VoiceCommandAction action(String question, [String language = 'en']) =>
    VoiceCommandProcessor.process(
      question: question,
      language: language,
    ).action;

void main() {
  test('"assistant stop" in either word order ends the session', () {
    expect(action('Assistant stop'), VoiceCommandAction.stopAssistant);
    expect(action('Assistant, stop.'), VoiceCommandAction.stopAssistant);
    expect(action('stop assistant'), VoiceCommandAction.stopAssistant);
    expect(action('المساعد وقف', 'ar'), VoiceCommandAction.stopAssistant);
    expect(action('وقف المساعد', 'ar'), VoiceCommandAction.stopAssistant);
  });

  test('a bare stop word stops the current answer only', () {
    expect(action('Stop.'), VoiceCommandAction.stopSpeaking);
    expect(action('وقف', 'ar'), VoiceCommandAction.stopSpeaking);
    expect(action('خلص', 'ar'), VoiceCommandAction.stopSpeaking);
    // Inside a real question these words do not stop anything.
    expect(
      action('is there a stop sign'),
      isNot(VoiceCommandAction.stopSpeaking),
    );
  });

  test(
    'stop is accepted even when the window also contains the echoed answer',
    () {
      const answer = 'I can see 2 bottles in the center and possibly a vase.';
      expect(
        VoiceBargeInPolicy.acceptedTranscript(
          transcript: 'I can see 2 bottles in the center stop',
          spokenAnswer: answer,
          language: 'en',
        ),
        'stop',
      );
      final shutdown = VoiceBargeInPolicy.acceptedTranscript(
        transcript: 'bottles in the center assistant stop',
        spokenAnswer: answer,
        language: 'en',
      );
      expect(shutdown, isNotNull);
      expect(action(shutdown!), VoiceCommandAction.stopAssistant);
      const arabic = 'أرى زجاجتين في الوسط وربما مزهرية.';
      expect(
        VoiceBargeInPolicy.acceptedTranscript(
          transcript: 'أرى زجاجتين في الوسط وقف',
          spokenAnswer: arabic,
          language: 'ar',
        ),
        'وقف',
      );
    },
  );

  test('pure echo is still ignored', () {
    const answer = 'I can see 2 bottles in the center.';
    expect(
      VoiceBargeInPolicy.acceptedTranscript(
        transcript: 'I can see 2 bottles in the center',
        spokenAnswer: answer,
        language: 'en',
      ),
      isNull,
    );
  });

  test('barge-in capture uses short windows, questions keep long ones', () {
    final question = OfflineSpeechRecognizer();
    expect(question.maximumUtterance, const Duration(seconds: 12));
    final bargeIn = OfflineSpeechRecognizer(
      maximumUtterance: const Duration(milliseconds: 2500),
    );
    expect(bargeIn.maximumUtterance.inMilliseconds, lessThanOrEqualTo(3000));
  });
}
