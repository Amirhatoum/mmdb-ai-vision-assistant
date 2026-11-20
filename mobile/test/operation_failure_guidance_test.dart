import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/operation_failure_guidance.dart';

void main() {
  test('camera preview failures hide renderer details', () {
    final guidance = OperationFailureGuidance.from(
      UserOperation.cameraPreview,
      'EGL renderer failed at /vendor/private/path',
      language: 'en',
    );

    expect(guidance.kind, OperationFailureKind.cameraPreview);
    expect(guidance.displayMessage, contains('Close and reopen'));
    expect(guidance.displayMessage, isNot(contains('EGL')));
    expect(guidance.displayMessage, isNot(contains('/vendor')));
  });

  test('location permission guidance hides plugin details', () {
    final guidance = OperationFailureGuidance.from(
      UserOperation.location,
      'permission denied by vendor plugin at /private/path',
      language: 'en',
    );

    expect(guidance.kind, OperationFailureKind.locationPermission);
    expect(guidance.displayMessage, contains('app settings'));
    expect(guidance.displayMessage, isNot(contains('vendor')));
  });

  test('disabled location service gets actionable guidance', () {
    final guidance = OperationFailureGuidance.from(
      UserOperation.location,
      StateError('Location services are disabled: platform detail'),
      language: 'en',
    );

    expect(guidance.kind, OperationFailureKind.locationService);
    expect(guidance.displayMessage, contains('phone settings'));
    expect(guidance.displayMessage, isNot(contains('platform detail')));
  });

  test('remote visual-analysis detail is never displayed', () {
    final guidance = OperationFailureGuidance.from(
      UserOperation.visualAnalysis,
      StateError('provider key rejected at internal host'),
      language: 'en',
    );

    expect(guidance.kind, OperationFailureKind.visualAnalysis);
    expect(guidance.displayMessage, isNot(contains('provider')));
    expect(guidance.displayMessage, isNot(contains('internal host')));
  });

  test('remote memory errors are bounded by operation', () {
    for (final operation in <UserOperation>[
      UserOperation.memorySearch,
      UserOperation.memorySettings,
      UserOperation.memoryClear,
    ]) {
      final guidance = OperationFailureGuidance.from(
        operation,
        'database failure containing private row data',
        language: 'en',
      );

      expect(guidance.kind, OperationFailureKind.memory);
      expect(guidance.displayMessage, isNot(contains('private row')));
    }
  });

  test('text recognition distinguishes a disconnected session', () {
    final guidance = OperationFailureGuidance.from(
      UserOperation.textRecognition,
      StateError('Vision data channel is not connected'),
      language: 'en',
    );

    expect(guidance.kind, OperationFailureKind.connection);
    expect(guidance.displayMessage, contains('Stop and start'));
  });

  test('speech playback never echoes engine output', () {
    final guidance = OperationFailureGuidance.from(
      UserOperation.speechPlayback,
      'TTS engine failed at /private/audio/file',
      language: 'en',
    );

    expect(guidance.kind, OperationFailureKind.speechPlayback);
    expect(guidance.displayMessage, contains('on screen'));
    expect(guidance.displayMessage, isNot(contains('/private')));
  });

  test('speech-control failure fails closed without engine detail', () {
    final guidance = OperationFailureGuidance.from(
      UserOperation.speechControl,
      'vendor mute call failed at /private/audio',
      language: 'en',
    );

    expect(guidance.kind, OperationFailureKind.speechControl);
    expect(guidance.displayMessage, contains('remains muted'));
    expect(guidance.displayMessage, isNot(contains('vendor')));
  });

  test('Arabic guidance remains localized', () {
    final guidance = OperationFailureGuidance.from(
      UserOperation.textRecognition,
      'private upstream failure',
      language: 'ar',
    );

    expect(guidance.displayMessage, contains('قراءة النص'));
    expect(guidance.displayMessage, isNot(contains('upstream')));
  });
}
