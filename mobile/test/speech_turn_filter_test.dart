import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/speech_turn_filter.dart';

void main() {
  test('any bracketed Whisper sound label is not a question', () {
    for (final noise in [
      '(knocking)',
      '[typing]',
      '(paper rustling)',
      '(static crackling)',
      '(speaking in foreign language)',
      '(engine revving)',
    ]) {
      expect(SpeechTurnFilter.sanitize(noise), isNull, reason: noise);
    }
    expect(
      SpeechTurnFilter.sanitize('(knocking) what is this?'),
      'what is this?',
    );
  });

  test('rejects ordinary environmental annotations and empty turns', () {
    for (final value in [
      '[footsteps]',
      '(music)',
      '<blank_audio>',
      'ضوضاء',
      '... ؟',
    ]) {
      expect(SpeechTurnFilter.sanitize(value), isNull, reason: value);
    }
  });

  test('removes sound annotations without discarding a real question', () {
    expect(
      SpeechTurnFilter.sanitize('[footsteps] شو في قدامي؟'),
      'شو في قدامي؟',
    );
    expect(
      SpeechTurnFilter.sanitize('What is this? [background noise]'),
      'What is this?',
    );
  });

  test('a repetition loop is not a question', () {
    expect(SpeechTurnFilter.sanitize(List.filled(70, 'عشرة').join(' ')), isNull);
    expect(SpeechTurnFilter.sanitize(List.filled(10, 'thank you').join(' ')), isNull);
    expect(SpeechTurnFilter.sanitize('stop stop'), 'stop stop');
    expect(
      SpeechTurnFilter.sanitize('what is in front of me right now please'),
      'what is in front of me right now please',
    );
  });
}
