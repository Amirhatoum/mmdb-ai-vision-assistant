import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/speech_service.dart';

void main() {
  test('keeps the best nonempty partial transcript', () {
    final transcript = SpeechTranscriptAccumulator();

    expect(transcript.record('  what   can '), 'what can');
    transcript.record('what can you see');
    transcript.record('what can');

    expect(transcript.takeBest(), 'what can you see');
    expect(transcript.takeBest(), isNull);
  });

  test('a real final result wins over a longer partial hypothesis', () {
    final transcript = SpeechTranscriptAccumulator();
    transcript.record('can you read the sign please');

    expect(transcript.takeFinal('read the sign'), 'read the sign');
    expect(transcript.takeBest(), isNull);
  });

  test('does not submit empty or one-character partial noise', () {
    final transcript = SpeechTranscriptAccumulator();
    transcript.record(' ');
    transcript.record('a');

    expect(transcript.takeBest(), isNull);
    expect(transcript.submitted, isFalse);
  });

  test('reset permits a new recognition turn', () {
    final transcript = SpeechTranscriptAccumulator();
    transcript.record('first question');
    expect(transcript.takeBest(), 'first question');

    transcript.reset();
    transcript.record('السؤال الثاني');
    expect(transcript.takeBest(), 'السؤال الثاني');
  });
}
