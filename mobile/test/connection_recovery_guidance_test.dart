import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/connection_recovery_guidance.dart';

void main() {
  test('English guidance reports restored and camera-off states', () {
    final guidance = ConnectionRecoveryGuidance.forLanguage('en');

    expect(guidance.restored, contains('restored'));
    expect(guidance.exhausted, contains('camera is off'));
    expect(guidance.exhausted, contains('backend'));
  });

  test('Arabic guidance is localized and reports the camera state', () {
    final guidance = ConnectionRecoveryGuidance.forLanguage('ar-LB');

    expect(guidance.restored, contains('استعادة'));
    expect(guidance.exhausted, contains('الكاميرا متوقفة'));
    expect(guidance.exhausted, isNot(contains('backend')));
  });
}
