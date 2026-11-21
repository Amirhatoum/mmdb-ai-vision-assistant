import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/speech_turn_filter.dart';

void main() {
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
}
