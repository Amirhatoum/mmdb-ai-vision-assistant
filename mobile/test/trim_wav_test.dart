import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/barge_in_listener.dart' show wavFromPcm16;
import 'package:mobile/services/offline_speech_recognizer.dart';

void main() {
  test('only the spoken part (with a margin) is sent', () {
    // 8 s recording; the person spoke from 4.0 s to 6.0 s.
    final wav = wavFromPcm16(Uint8List(8 * 32000));
    final trimmed = trimWavToSpeech(
      wav,
      speechStart: const Duration(seconds: 4),
      speechEnd: const Duration(seconds: 6),
    );
    // 3.5 s .. 6.5 s = 3 s of audio plus the 44-byte header.
    expect(trimmed.length, 3 * 32000 + 44);
    expect(String.fromCharCodes(trimmed.sublist(0, 4)), 'RIFF');
  });

  test('short or unreadable recordings are left as they are', () {
    final short = wavFromPcm16(Uint8List(32000));
    expect(
      trimWavToSpeech(
        short,
        speechStart: Duration.zero,
        speechEnd: const Duration(milliseconds: 900),
      ),
      same(short),
    );
    final garbage = Uint8List.fromList(List.filled(100, 7));
    expect(
      trimWavToSpeech(
        garbage,
        speechStart: Duration.zero,
        speechEnd: const Duration(seconds: 1),
      ),
      same(garbage),
    );
  });
}
