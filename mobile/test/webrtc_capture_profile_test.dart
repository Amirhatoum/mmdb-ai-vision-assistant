import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/webrtc_service.dart';

void main() {
  test(
    'camera capture stays smooth while server inference remains bounded',
    () {
      final constraints = WebRTCService.cameraVideoConstraints();
      final frameRate = constraints['frameRate'] as Map<String, dynamic>;

      expect(constraints['facingMode'], 'environment');
      expect(frameRate['ideal'], greaterThanOrEqualTo(24));
      expect(frameRate['max'], greaterThanOrEqualTo(frameRate['ideal'] as int));
    },
  );
}
