import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/fall_detector.dart';

/// Replays a synthetic 50 Hz trace of (magnitude, duration ms) segments.
int detections(List<(double, int)> segments, {FallDetector? detector}) {
  final fall = detector ?? FallDetector();
  var at = DateTime(2026, 11, 26, 12);
  var count = 0;
  for (final (magnitude, milliseconds) in segments) {
    for (var t = 0; t < milliseconds; t += 20) {
      if (fall.add(magnitude, at)) count++;
      at = at.add(const Duration(milliseconds: 20));
    }
  }
  return count;
}

void main() {
  test('free fall, impact, then lying still is a suspected fall', () {
    expect(
      detections([(1.0, 1000), (0.2, 300), (3.4, 60), (1.6, 200), (1.0, 2500)]),
      1,
    );
  });

  test(
    'walking, sitting down hard and a dropped phone that is picked up are not',
    () {
      // Walking: 0.7–1.4 g oscillation, no free fall.
      final walking = <(double, int)>[
        for (var i = 0; i < 100; i++) (i.isEven ? 0.7 : 1.4, 120),
      ];
      expect(detections(walking), 0);
      // Sitting down hard: impact without free fall.
      expect(detections([(1.0, 500), (2.8, 80), (1.0, 3000)]), 0);
      // Short dip (40 ms) then impact: not long enough to be free fall.
      expect(detections([(1.0, 500), (0.3, 40), (3.0, 60), (1.0, 3000)]), 0);
      // Phone dropped, then picked up and carried (movement after impact).
      final pickedUp = <(double, int)>[
        (1.0, 500),
        (0.1, 300),
        (3.5, 60),
        for (var i = 0; i < 20; i++) (i.isEven ? 0.5 : 1.7, 100),
      ];
      expect(detections(pickedUp), 0);
      // Free fall without an impact (thrown and caught softly).
      expect(detections([(1.0, 500), (0.2, 300), (1.1, 3000)]), 0);
    },
  );

  fallFollowUpTests();

  test('a second fall within a minute is not announced twice', () {
    final detector = FallDetector();
    final fall = [(1.0, 500), (0.2, 300), (3.4, 60), (1.0, 2500)];
    expect(detections([...fall, ...fall], detector: detector), 1);
  });
}

void fallFollowUpTests() {
  test('a simulated fall never alerts anyone or opens the dialer', () {
    for (final choice in ['help', 'timeout', 'dial']) {
      for (final account in [true, false]) {
        expect(
          fallFollowUp(choice, simulated: true, hasAccount: account),
          FallFollowUp.simulateOnly,
        );
      }
    }
    expect(
      fallFollowUp('ok', simulated: true, hasAccount: true),
      FallFollowUp.none,
    );
  });

  test(
    'real prompt: help or no answer alerts caregivers; never dials by itself',
    () {
      expect(
        fallFollowUp('help', simulated: false, hasAccount: true),
        FallFollowUp.alertCaregivers,
      );
      expect(
        fallFollowUp('timeout', simulated: false, hasAccount: true),
        FallFollowUp.alertCaregivers,
      );
      expect(
        fallFollowUp('timeout', simulated: false, hasAccount: false),
        FallFollowUp.none,
      );
      expect(
        fallFollowUp('help', simulated: false, hasAccount: false),
        FallFollowUp.openSos,
      );
      // The dialer only opens when the person pressed the Red Cross button.
      expect(
        fallFollowUp('dial', simulated: false, hasAccount: true),
        FallFollowUp.openDialer,
      );
      expect(
        fallFollowUp('ok', simulated: false, hasAccount: true),
        FallFollowUp.none,
      );
    },
  );
}
