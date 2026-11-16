import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/speech_output_provider.dart';
import 'package:mobile/services/speech_service.dart';

class _FakeOutputProvider implements SpeechOutputProvider {
  @override
  bool muted = false;
  String? text;
  String? language;
  int stops = 0;

  @override
  Future<void> speak(String message, {String language = 'en'}) async {
    text = message;
    this.language = language;
  }

  @override
  Future<void> setMuted(bool value) async => muted = value;

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> dispose() async {}
}

void main() {
  test(
    'SpeechService delegates output through the provider contract',
    () async {
      final output = _FakeOutputProvider();
      final service = SpeechService(outputProvider: output);

      await service.speak('مرحبا', language: 'ar');
      expect(output.text, 'مرحبا');
      expect(output.language, 'ar');

      await service.setMuted(true);
      expect(service.muted, isTrue);
      await service.stopSpeaking();
      expect(output.stops, 1);
    },
  );
}
