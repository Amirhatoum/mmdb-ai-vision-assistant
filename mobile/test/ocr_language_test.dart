import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/ocr_language.dart';

void main() {
  test('selects English for Latin OCR text', () {
    expect(selectOCRSpeechLanguage('EMERGENCY EXIT', fallback: 'ar'), 'en');
  });

  test('selects Arabic for Arabic OCR text', () {
    expect(selectOCRSpeechLanguage('خروج', fallback: 'en'), 'ar');
  });

  test('selects Arabic for Arabic-dominant mixed OCR text', () {
    expect(
      selectOCRSpeechLanguage('ROOM 204 الغرفة 204', fallback: 'en'),
      'ar',
    );
  });

  test('uses the configured fallback when text has no letters', () {
    expect(selectOCRSpeechLanguage('204', fallback: 'ar'), 'ar');
  });
}
