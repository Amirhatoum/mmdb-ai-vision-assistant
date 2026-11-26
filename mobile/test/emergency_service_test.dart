import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/emergency_service.dart';
import 'package:mobile/services/voice_command_processor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('phone numbers are normalised and invalid ones rejected', () {
    expect(EmergencyService.normalizePhone('+961 79 107 433'), '+96179107433');
    expect(EmergencyService.normalizePhone('140'), '140');
    expect(EmergencyService.normalizePhone('tel:140'), isNull);
    expect(EmergencyService.normalizePhone('12'), isNull);
  });

  test('SOS only opens the dialer or composer, never a direct call', () async {
    const channel = MethodChannel('test/emergency');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return true;
        });
    final service = EmergencyService(channel: channel);
    expect(await service.openDialer('140'), isTrue);
    expect(await service.composeSms('+961 70 000 000', 'help'), isTrue);
    expect(await service.openDialer('not a number'), isFalse);
    expect(calls.map((call) => call.method), ['dial', 'composeSms']);
  });

  test('SOS message carries an approximate map link when known', () {
    expect(
      EmergencyService.sosMessage(
        language: 'ar',
        latitude: 33.89,
        longitude: 35.5,
      ),
      contains('maps.google.com/?q=33.89000,35.50000'),
    );
    expect(
      EmergencyService.sosMessage(language: 'en'),
      contains('Location unavailable'),
    );
  });

  test('emergency phrases open SOS in Arabic and English', () {
    for (final phrase in ['SOS', 'emergency', 'طوارئ', 'النجدة', 'وقعت']) {
      expect(
        VoiceCommandProcessor.process(question: phrase, language: 'ar').action,
        VoiceCommandAction.emergency,
        reason: phrase,
      );
    }
    expect(
      VoiceCommandProcessor.process(
        question: 'what is in front of me',
        language: 'en',
      ).action,
      isNot(VoiceCommandAction.emergency),
    );
  });
}
