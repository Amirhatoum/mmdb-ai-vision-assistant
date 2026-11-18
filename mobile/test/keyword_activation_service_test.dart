import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/keyword_activation_service.dart';

void main() {
  test('PCM16 little-endian samples are normalized for sherpa-onnx', () {
    final values = pcm16LittleEndianToFloat(
      Uint8List.fromList([0x00, 0x80, 0x00, 0x00, 0xff, 0x7f, 0x34]),
    );

    expect(values, hasLength(3));
    expect(values[0], -1.0);
    expect(values[1], 0.0);
    expect(values[2], closeTo(0.999969, 0.000001));
  });
}
