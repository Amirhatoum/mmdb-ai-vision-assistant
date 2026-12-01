import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/speech_output_provider.dart';

void main() {
  test('Google TTS voice names map to a gender', () {
    expect(googleVoiceGender('en-us-x-iom-local'), 'male');
    expect(googleVoiceGender('en-us-x-sfg-network'), 'female');
    expect(googleVoiceGender('ar-xa-x-ard-local'), 'male');
    expect(googleVoiceGender('ar-xa-x-arc-local'), 'female');
    expect(googleVoiceGender('en-US-language'), isNull);
  });
}
