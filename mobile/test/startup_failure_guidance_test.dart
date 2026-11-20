import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/signaling_preflight_service.dart';
import 'package:mobile/services/startup_failure_guidance.dart';

void main() {
  test('preserves controlled authentication guidance', () {
    final guidance = StartupFailureGuidance.from(
      const AuthenticationException('Restart with the launcher.'),
      language: 'en',
    );

    expect(guidance.kind, StartupFailureKind.authentication);
    expect(guidance.displayMessage, 'Restart with the launcher.');
    expect(guidance.spokenMessage, isNot(contains('token')));
  });

  test('identifies an incompatible backend', () {
    final guidance = StartupFailureGuidance.from(
      const SignalingPreflightException('The backend is out of date.'),
      language: 'en',
    );

    expect(guidance.kind, StartupFailureKind.incompatibleBackend);
    expect(guidance.spokenMessage, contains('same project version'));
  });

  test('maps timeouts to bounded connection guidance', () {
    final guidance = StartupFailureGuidance.from(
      TimeoutException('private endpoint detail'),
      language: 'en',
    );

    expect(guidance.kind, StartupFailureKind.backendUnavailable);
    expect(guidance.displayMessage, isNot(contains('private endpoint detail')));
  });

  test('maps camera permission failures without raw platform output', () {
    final guidance = StartupFailureGuidance.from(
      StateError('NotAllowedError: camera permission denied at private path'),
      language: 'en',
    );

    expect(guidance.kind, StartupFailureKind.cameraPermission);
    expect(guidance.displayMessage, isNot(contains('private path')));
  });

  test('generic failures never expose untrusted server detail', () {
    final guidance = StartupFailureGuidance.from(
      StateError('WebRTC signaling HTTP 500: private upstream response'),
      language: 'en',
    );

    expect(guidance.kind, StartupFailureKind.generic);
    expect(guidance.displayMessage, isNot(contains('private upstream')));
    expect(guidance.spokenMessage, isNot(contains('HTTP 500')));
  });

  test('Arabic guidance remains localized and bounded', () {
    final guidance = StartupFailureGuidance.from(
      const SignalingPreflightException('The backend is unreachable.'),
      language: 'ar',
    );

    expect(guidance.kind, StartupFailureKind.backendUnavailable);
    expect(guidance.spokenMessage, contains('تعذّر'));
    expect(guidance.spokenMessage, isNot(contains('unreachable')));
  });
}
