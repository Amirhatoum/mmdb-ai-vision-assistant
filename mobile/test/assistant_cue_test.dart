import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/assistant_cue.dart';

void main() {
  test('start and stop chimes are distinct, valid WAV data', () {
    final start = assistantCueWav(AssistantCueKind.started);
    final stop = assistantCueWav(AssistantCueKind.stopped);
    for (final wav in [start, stop]) {
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      final header = ByteData.sublistView(wav);
      expect(header.getUint32(40, Endian.little), wav.length - 44);
    }
    // Rising for start, falling for stop.
    final up = assistantCueNotes(AssistantCueKind.started);
    final down = assistantCueNotes(AssistantCueKind.stopped);
    expect(up.first.$1 < up.last.$1, isTrue);
    expect(down.first.$1 > down.last.$1, isTrue);
    // Short enough not to delay listening (< 0.6 s each).
    expect(start.length - 44, lessThan(22050 * 2 * 0.6));
  });

  test('phrases are spoken in both languages, interface language first', () {
    final started = AssistantCuePhrases.of(AssistantCueKind.started);
    expect(started.ordered('ar').map((item) => item.language), ['ar', 'en']);
    expect(started.ordered('en').map((item) => item.language), ['en', 'ar']);
    expect(started.ordered('ar').first.text, 'المساعد اشتغل.');
    expect(
      AssistantCuePhrases.of(AssistantCueKind.stopped).ordered('en').first.text,
      'Assistant stopped.',
    );
  });
}
