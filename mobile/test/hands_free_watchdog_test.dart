import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:mobile/services/hands_free_watchdog.dart';
import 'package:mobile/services/webrtc_service.dart';

HandsFreeSnapshot snapshot({
  bool handsFreeEnabled = true,
  bool foreground = true,
  bool muted = false,
  bool starting = false,
  bool stopping = false,
  bool assistantActive = false,
  bool connectionReady = false,
  bool waitingForAnswer = false,
  bool speaking = false,
  bool rearmPending = false,
  bool arming = false,
  bool microphoneBusy = false,
}) => HandsFreeSnapshot(
  handsFreeEnabled: handsFreeEnabled,
  foreground: foreground,
  muted: muted,
  cleanupFailed: false,
  starting: starting,
  stopping: stopping,
  assistantActive: assistantActive,
  connectionReady: connectionReady,
  waitingForAnswer: waitingForAnswer,
  speaking: speaking,
  rearmPending: rearmPending,
  arming: arming,
  microphoneBusy: microphoneBusy,
);

void main() {
  test('idle wake listening that silently stopped is re-armed after '
      'three checks (stop -> start without navigation)', () {
    final watchdog = HandsFreeWatchdog();
    final stalled = snapshot();
    expect(watchdog.evaluate(stalled), HandsFreeRepair.none);
    expect(watchdog.evaluate(stalled), HandsFreeRepair.none);
    expect(watchdog.evaluate(stalled), HandsFreeRepair.restartWakeListening);
    // The counter restarts after a repair, so it never loops every tick.
    expect(watchdog.evaluate(stalled), HandsFreeRepair.none);
  });

  test('question listening stopped by an alert is re-armed in a session', () {
    final watchdog = HandsFreeWatchdog(staleTicks: 1);
    expect(
      watchdog.evaluate(snapshot(assistantActive: true, connectionReady: true)),
      HandsFreeRepair.restartQuestionListening,
    );
  });

  test('ten start/stop cycles each re-arm wake listening once', () {
    final watchdog = HandsFreeWatchdog(staleTicks: 2);
    var repairs = 0;
    for (var cycle = 0; cycle < 10; cycle++) {
      // Session running and listening, then stopping: never repaired.
      watchdog.evaluate(
        snapshot(
          assistantActive: true,
          connectionReady: true,
          microphoneBusy: true,
        ),
      );
      watchdog.evaluate(snapshot(stopping: true));
      // Microphone lost after stop: repaired exactly once.
      for (var tick = 0; tick < 2; tick++) {
        if (watchdog.evaluate(snapshot()) ==
            HandsFreeRepair.restartWakeListening) {
          repairs++;
        }
      }
    }
    expect(repairs, 10);
  });

  test('healthy or intentionally quiet states are never repaired', () {
    final watchdog = HandsFreeWatchdog(staleTicks: 1);
    for (final quiet in [
      snapshot(microphoneBusy: true),
      snapshot(handsFreeEnabled: false),
      snapshot(foreground: false),
      snapshot(muted: true),
      snapshot(starting: true),
      snapshot(stopping: true),
      snapshot(rearmPending: true),
      snapshot(arming: true),
      snapshot(assistantActive: true, connectionReady: true, speaking: true),
      snapshot(
        assistantActive: true,
        connectionReady: true,
        waitingForAnswer: true,
      ),
      // Reconnecting: question listening waits for the connection.
      snapshot(assistantActive: true),
    ]) {
      expect(watchdog.evaluate(quiet), HandsFreeRepair.none);
    }
  });

  test('a transient gap shorter than the threshold is ignored', () {
    final watchdog = HandsFreeWatchdog();
    watchdog.evaluate(snapshot());
    watchdog.evaluate(snapshot());
    watchdog.evaluate(snapshot(microphoneBusy: true));
    expect(watchdog.evaluate(snapshot()), HandsFreeRepair.none);
  });

  test(
    'camera stream requests analysis detail without capping preview fps',
    () {
      final parameters = RTCRtpParameters(encodings: [RTCRtpEncoding()]);
      WebRTCService.applyAnalysisEncoding(parameters);
      expect(
        parameters.degradationPreference,
        RTCDegradationPreference.MAINTAIN_RESOLUTION,
      );
      final encoding = parameters.encodings!.single;
      expect(encoding.scaleResolutionDownBy, closeTo(1.333, 0.001));
      expect(encoding.maxFramerate, isNull);
      expect(encoding.maxBitrate, 1500000);
    },
  );
}
