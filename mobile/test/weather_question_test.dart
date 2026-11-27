import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/voice_command_processor.dart';
import 'package:mobile/services/weather_question.dart';

void main() {
  test('weather questions are detected in Arabic and English only', () {
    expect(isWeatherQuestion('كيف الطقس اليوم؟'), isTrue);
    expect(isWeatherQuestion('بتشتي اليوم؟'), isTrue);
    // Whisper misspellings heard on the phone.
    expect(isWeatherQuestion('ما هو التقس اليوم؟'), isTrue);
    expect(isWeatherQuestion('كيف الطئس'), isTrue);
    expect(isWeatherQuestion('شو التقسيط'), isFalse);
    expect(isWeatherQuestion("What's the weather like?"), isTrue);
    expect(isWeatherQuestion('What is in front of me?'), isFalse);
    expect(isWeatherQuestion('Is there a train?'), isFalse);
    expect(approximateCoordinate(33.88863), 33.89);
  });

  test('weather, time and general questions reach the assistant', () {
    for (final question in [
      'كيف الطقس اليوم؟',
      'قديش الساعة؟',
      'فيني امشي هلق؟',
      'what is the capital of France',
    ]) {
      expect(
        VoiceCommandProcessor.process(
          question: question,
          language: 'ar',
        ).action,
        VoiceCommandAction.askVision,
        reason: question,
      );
    }
  });
}
