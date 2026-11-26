import 'dart:async';

import 'package:flutter/services.dart';

/// EXPERIMENTAL suspected-fall check. Not medical-grade and not validated on
/// real falls; it only ever asks the user whether they are okay.
///
/// A suspected fall needs all three phases, in order, from the phone's
/// acceleration magnitude (in g):
///   1. free fall:  below 0.45 g for at least 80 ms,
///   2. impact:     above 2.5 g within 1 s of the free fall,
///   3. stillness:  for 2 s after the impact the magnitude stays within
///                  0.75–1.25 g for at least 85 % of the samples.
/// Walking, sitting down hard, or putting the phone on a table fail at
/// least one phase. After a detection the check pauses for 60 s.
class FallDetector {
  FallDetector({
    this.freeFallThreshold = 0.45,
    this.freeFallMinimum = const Duration(milliseconds: 80),
    this.impactThreshold = 2.5,
    this.impactWindow = const Duration(seconds: 1),
    this.stillnessWindow = const Duration(seconds: 2),
    this.stillFraction = 0.85,
    this.cooldown = const Duration(seconds: 60),
  });

  final double freeFallThreshold;
  final Duration freeFallMinimum;
  final double impactThreshold;
  final Duration impactWindow;
  final Duration stillnessWindow;
  final double stillFraction;
  final Duration cooldown;

  DateTime? _freeFallStart;
  DateTime? _freeFallConfirmedAt;
  DateTime? _impactAt;
  int _stillSamples = 0;
  int _totalSamples = 0;
  DateTime? _lastDetection;

  /// Feeds one sample; returns true exactly once per suspected fall.
  bool add(double magnitude, DateTime at) {
    if (_lastDetection != null && at.difference(_lastDetection!) < cooldown) {
      return false;
    }
    final impactAt = _impactAt;
    if (impactAt != null) {
      final elapsed = at.difference(impactAt);
      if (elapsed <= stillnessWindow) {
        // Ignore the bounce right after the impact.
        if (elapsed > const Duration(milliseconds: 300)) {
          _totalSamples++;
          if (magnitude >= 0.75 && magnitude <= 1.25) _stillSamples++;
        }
        return false;
      }
      final still =
          _totalSamples >= 10 && _stillSamples / _totalSamples >= stillFraction;
      _reset();
      if (still) {
        _lastDetection = at;
        return true;
      }
      return false;
    }

    final confirmedAt = _freeFallConfirmedAt;
    if (confirmedAt != null) {
      if (at.difference(confirmedAt) > impactWindow) {
        _reset();
      } else if (magnitude >= impactThreshold) {
        _impactAt = at;
        return false;
      }
    }

    if (magnitude < freeFallThreshold) {
      _freeFallStart ??= at;
      if (_freeFallConfirmedAt == null &&
          at.difference(_freeFallStart!) >= freeFallMinimum) {
        _freeFallConfirmedAt = at;
      }
    } else {
      _freeFallStart = null;
    }
    return false;
  }

  void _reset() {
    _freeFallStart = null;
    _freeFallConfirmedAt = null;
    _impactAt = null;
    _stillSamples = 0;
    _totalSamples = 0;
  }
}

/// Streams accelerometer magnitude from Android and runs [FallDetector].
class FallMonitor {
  FallMonitor({EventChannel? channel, FallDetector? detector})
    : _channel =
          channel ?? const EventChannel('com.mmdbvision.mobile/acceleration'),
      _detector = detector ?? FallDetector();

  final EventChannel _channel;
  final FallDetector _detector;
  StreamSubscription<dynamic>? _subscription;

  bool get running => _subscription != null;

  void start(void Function() onSuspectedFall) {
    if (_subscription != null) return;
    _subscription = _channel.receiveBroadcastStream().listen((value) {
      if (value is num && _detector.add(value.toDouble(), DateTime.now())) {
        onSuspectedFall();
      }
    }, onError: (_) => stop());
  }

  void stop() {
    unawaited(_subscription?.cancel());
    _subscription = null;
  }
}

/// What happens after the "are you okay?" prompt.
enum FallFollowUp { none, alertCaregivers, openSos, openDialer, simulateOnly }

/// [choice] is 'ok', 'help', 'timeout', 'dial' or null. A simulation never
/// alerts anyone or opens the dialer; it only says what would happen.
FallFollowUp fallFollowUp(
  String? choice, {
  required bool simulated,
  required bool hasAccount,
}) {
  if (choice != 'help' && choice != 'timeout' && choice != 'dial') {
    return FallFollowUp.none;
  }
  if (simulated) return FallFollowUp.simulateOnly;
  if (choice == 'dial') return FallFollowUp.openDialer;
  if (hasAccount) return FallFollowUp.alertCaregivers;
  return choice == 'help' ? FallFollowUp.openSos : FallFollowUp.none;
}
