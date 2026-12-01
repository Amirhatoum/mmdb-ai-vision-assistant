import 'dart:async';
import 'dart:math' as math;

import 'command_lexicon.dart';
import 'hands_free_watchdog.dart' show voiceTrace;

import 'package:flutter/services.dart';

/// EXPERIMENTAL suspected-fall check. Not medical-grade and not validated on
/// real falls; it only ever asks the user whether they are okay.
///
/// A suspected fall needs all three phases, in order, from the phone's
/// acceleration magnitude (in g):
///   1. free fall:  below 0.45 g for at least 60 ms,
///   2. impact:     above 2.2 g within 1 s of the free fall,
///   3. stillness:  for 2 s after the impact the magnitude stays within
///                  0.75–1.25 g for at least 85 % of the samples.
/// Walking, sitting down hard, or putting the phone on a table fail at
/// least one phase. After a detection the check pauses for 60 s.
class FallDetector {
  FallDetector({
    this.freeFallThreshold = 0.45,
    this.freeFallMinimum = const Duration(milliseconds: 60),
    this.impactThreshold = 2.2,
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

/// A fall to the floor: the phone went down a long way and stayed there.
///
/// The accelerometer cannot measure height, so the drop is estimated: the
/// gravity level is measured whenever the phone is still, the vertical
/// acceleration during a movement ((magnitude - gravity) * 9.81) is
/// integrated twice, and the movement ends when the phone is still again
/// (in any position), which also restarts the measurement. It counts as a
/// fall when the phone ended
///  * lying flat after a drop of at least [flatDrop] meters (on the floor),
///  * or still in any position after at least [anyDrop] meters (a person
///    falling with the phone in a hand or pocket).
/// Putting the phone on a table (about 0.3 m) or carrying it does not.
class FloorLoweringDetector {
  FloorLoweringDetector({
    this.flatDrop = 0.6,
    this.anyDrop = 0.9,
    this.stillFor = const Duration(milliseconds: 1200),
    this.maximumMovement = const Duration(seconds: 4),
    this.cooldown = const Duration(seconds: 30),
  });

  final double flatDrop;
  final double anyDrop;
  final Duration stillFor;
  final Duration maximumMovement;
  final Duration cooldown;

  static const _stillTolerance = 0.07; // g
  static const _moveThreshold = 0.15; // g
  static const _standardGravity = 9.81;

  final List<(DateTime, double)> _recent = [];
  double? _gravity;
  DateTime? _moveStart;
  DateTime? _lastSample;
  DateTime? _stillSince;
  DateTime? _lastDetection;
  double _velocity = 0;
  double _displacement = 0;

  /// Estimated vertical displacement of the last movement in meters
  /// (negative is down), for diagnostics.
  double lastDrop = 0;

  /// Feeds one sample in g; returns true once per detected fall.
  bool add(double x, double y, double z, DateTime at) {
    final magnitude = math.sqrt(x * x + y * y + z * z);
    final previous = _lastSample;
    _lastSample = at;
    if (_lastDetection != null && at.difference(_lastDetection!) < cooldown) {
      return false;
    }
    final gravity = _gravity;
    final moveStart = _moveStart;
    if (moveStart == null || gravity == null) {
      _trackStill(magnitude, at);
      final level = _gravity;
      if (level != null && (magnitude - level).abs() > _moveThreshold) {
        _moveStart = at;
        _velocity = 0;
        _displacement = 0;
        _stillSince = null;
        // A slow movement starts gently: count the last 400 ms too, or
        // the first part of the way down is lost.
        DateTime? last;
        for (final (time, value) in _recent) {
          final step = last == null
              ? 0.02
              : (time.difference(last).inMicroseconds / 1e6).clamp(0.0, 0.1);
          last = time;
          _velocity += (value - level) * _standardGravity * step;
          _displacement += _velocity * step;
        }
      }
      return false;
    }
    final dt = previous == null
        ? 0.02
        : (at.difference(previous).inMicroseconds / 1e6).clamp(0.0, 0.1);
    final still = (magnitude - gravity).abs() < _stillTolerance;
    if (!still) {
      _stillSince = null;
    } else {
      _stillSince ??= at;
    }
    final stillFor0 = _stillSince == null
        ? Duration.zero
        : at.difference(_stillSince!);
    // A moment near 1 g happens mid-movement too (the fastest point of a
    // drop); only 300 ms of stillness means the phone is at rest, where the
    // true velocity is zero and drift must not be integrated.
    if (stillFor0 < const Duration(milliseconds: 300)) {
      _velocity += (magnitude - gravity) * _standardGravity * dt;
      _displacement += _velocity * dt;
      if (at.difference(moveStart) > maximumMovement) _endMovement();
      return false;
    }
    _velocity = 0;
    if (stillFor0 < stillFor) return false;
    final dropped = -_displacement;
    lastDrop = dropped;
    final flat = magnitude > 0 && z.abs() / magnitude > 0.85;
    _endMovement();
    if (dropped >= anyDrop || (flat && dropped >= flatDrop)) {
      _lastDetection = at;
      return true;
    }
    return false;
  }

  void _trackStill(double magnitude, DateTime at) {
    _recent.add((at, magnitude));
    _recent.removeWhere(
      (sample) => at.difference(sample.$1) > const Duration(milliseconds: 400),
    );
    if (_recent.length < 8) return;
    final mean =
        _recent.fold<double>(0, (sum, sample) => sum + sample.$2) /
        _recent.length;
    if (_recent.every((sample) => (sample.$2 - mean).abs() < _stillTolerance)) {
      _gravity = mean;
    }
  }

  void _endMovement() {
    _moveStart = null;
    _stillSince = null;
    _velocity = 0;
    _displacement = 0;
    _recent.clear();
  }
}

/// Streams the accelerometer from Android and runs both fall checks: a
/// dropped phone (free fall, impact, stillness) and a fall to the floor
/// (a long way down, then still).
class FallMonitor {
  FallMonitor({
    EventChannel? channel,
    FallDetector? detector,
    FloorLoweringDetector? floorDetector,
  }) : _channel =
           channel ?? const EventChannel('com.mmdbvision.mobile/acceleration'),
       _detector = detector ?? FallDetector(),
       _floorDetector = floorDetector ?? FloorLoweringDetector();

  final EventChannel _channel;
  final FallDetector _detector;
  final FloorLoweringDetector _floorDetector;
  StreamSubscription<dynamic>? _subscription;
  DateTime? _lastJoltTrace;

  bool get running => _subscription != null;

  /// [onSuspectedFall] receives which check fired ('impact' or 'floor').
  void start(void Function(String kind) onSuspectedFall) {
    if (_subscription != null) return;
    _subscription = _channel.receiveBroadcastStream().listen((value) {
      final sample = accelerationSample(value);
      if (sample == null) return;
      final now = DateTime.now();
      // A jolt or a free fall in the log shows whether a drop was sensed,
      // even when it did not count as a fall (at most one line per 2 s).
      if ((sample.magnitude >= 2.0 || sample.magnitude < 0.3) &&
          (_lastJoltTrace == null ||
              now.difference(_lastJoltTrace!) > const Duration(seconds: 2))) {
        _lastJoltTrace = now;
        voiceTrace(
          'fall sensor ${sample.magnitude < 0.3 ? 'free fall' : 'jolt'} '
          'g=${sample.magnitude.toStringAsFixed(2)}',
        );
      }
      if (_detector.add(sample.magnitude, now)) {
        onSuspectedFall('impact');
        return;
      }
      final axes = sample.axes;
      if (axes != null && _floorDetector.add(axes.$1, axes.$2, axes.$3, now)) {
        onSuspectedFall('floor');
      }
    }, onError: (_) => stop());
  }

  void stop() {
    unawaited(_subscription?.cancel());
    _subscription = null;
  }
}

/// One sensor event: [x, y, z] in g (current Android code) or a bare
/// magnitude (older builds).
({double magnitude, (double, double, double)? axes})? accelerationSample(
  Object? value,
) {
  if (value is List && value.length == 3 && value.every((v) => v is num)) {
    final x = (value[0] as num).toDouble();
    final y = (value[1] as num).toDouble();
    final z = (value[2] as num).toDouble();
    return (magnitude: math.sqrt(x * x + y * y + z * z), axes: (x, y, z));
  }
  if (value is num) return (magnitude: value.toDouble(), axes: null);
  return null;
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

/// The spoken answer to "are you okay?": 'ok', 'help' or null (not
/// understood). Help wins when both appear ("I'm not okay").
String? fallVoiceChoice(String heard) {
  final text = ' ${heard.toLowerCase().replaceAll(RegExp(r'[.,!?؟،]'), ' ')} '
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll(RegExp(r'\s+'), ' ');
  const help = [
    ' help ',
    'ساعد',
    'ساعدني',
    'ساعدوني',
    'مساعده',
    'مساعدة',
    'النجده',
    'النجدة',
    ' not ok',
    ' not okay',
    "i'm not",
    ' i am not',
    'مش منيح',
    'مانيش منيح',
    'ما انا منيح',
    'وجعان',
    'تاذيت',
    'اسعاف',
    'ambulance',
    ' hurt ',
    ' no ',
    ' لا ',
    ' لأ ',
  ];
  const ok = [
    'منيح',
    'بخير',
    'تمام',
    'مليح',
    ' ok',
    'okay',
    ' fine',
    "i'm good",
    'i am good',
    'all right',
    'alright',
    ' yes ',
    ' نعم ',
    ' اي ',
    ' ايه ',
    ' اه ',
    'ما في شي',
    'ما صار شي',
  ];
  if (help.any(text.contains)) return 'help';
  if (ok.any(text.contains)) return 'ok';
  // Misheard single words ("منيخ", "بخيير", "okey").
  for (final word in text.trim().split(' ')) {
    if (lexiconMatch(word, const {'منيح', 'بخير', 'تمام', 'okay', 'fine'})) {
      return 'ok';
    }
    if (lexiconMatch(word, const {'ساعدوني', 'ساعدني', 'مساعده'})) {
      return 'help';
    }
  }
  return null;
}
