import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/important_signs.dart';

void main() {
  test('room numbers and directions are spoken in both languages', () {
    expect(
      importantSignAnnouncement('room', 'ar', detail: '204'),
      'في لافتة غرفة رقم 204 قدامك.',
    );
    expect(
      importantSignAnnouncement('exit', 'en', direction: 'right'),
      'Exit sign ahead, pointing right.',
    );
    expect(
      importantSignAnnouncement('emergency_exit', 'ar', direction: 'left'),
      'في لافتة مخرج طوارئ قدامك، السهم لليسار.',
    );
    expect(
      importantSignAnnouncement('no_pedestrians', 'ar'),
      'في لافتة ممنوع مرور المشاة قدامك، انتبه.',
    );
    expect(importantSignAnnouncement('room', 'en'), isNull);
    expect(importantSignAnnouncement('unknown', 'en'), isNull);
  });

  test('malformed sign messages are ignored or sanitised', () {
    final sign = ImportantSign.fromMessage({
      'kind': 'room',
      'detail': '204; rm -rf',
      'direction': 'up-and-away',
    });
    expect(sign?.kind, 'room');
    expect(sign?.detail, isNull);
    expect(sign?.direction, isNull);
    expect(ImportantSign.fromMessage({'kind': 42}), isNull);
    expect(
      ImportantSign.fromMessage({'kind': 'exit', 'direction': 'left'})
          ?.direction,
      'left',
    );
  });
}
