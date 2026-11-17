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
      final natural = _FakeOutputProvider();
      final service = SpeechService(
        outputProvider: output,
        naturalOutputProvider: natural,
      );

      await service.speak('مرحبا', language: 'ar');
      expect(output.text, 'مرحبا');
      expect(output.language, 'ar');

      await service.setMuted(true);
      expect(service.muted, isTrue);
      await service.stopSpeaking();
      expect(output.stops, 1);
      expect(natural.stops, 1);
    },
  );

  test(
    'requested answers can use natural speech while warnings stay local',
    () async {
      final local = _FakeOutputProvider();
      final natural = _FakeOutputProvider();
      final service = SpeechService(
        outputProvider: local,
        naturalOutputProvider: natural,
      );

      await service.speak('Hazard ahead', language: 'en');
      expect(local.text, 'Hazard ahead');
      expect(natural.text, isNull);

      await service.speak(
        'A chair is in front of you.',
        language: 'en',
        preferNatural: true,
      );
      expect(natural.text, 'A chair is in front of you.');
    },
  );
}
