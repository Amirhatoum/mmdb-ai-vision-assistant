import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/fall_detector.dart';
import 'package:mobile/services/voice_command_processor.dart';
import 'package:mobile/services/webrtc_service.dart';

/// Simulates the phone moving straight down by [drop] meters in [seconds]
/// (smooth accelerate / decelerate), held upright before and lying flat
/// after, sampled at 50 Hz. Returns whether the detector fired.
bool lower(
  FloorLoweringDetector detector, {
  required double drop,
  double seconds = 1.0,
  bool endFlat = true,
  double bias = 0.0,
}) {
  var at = DateTime(2026, 11, 28, 12);
  const step = Duration(milliseconds: 20);
  var fired = false;
  void sample(double x, double y, double z) {
    fired = detector.add(x, y, z, at) || fired;
    at = at.add(step);
  }

  // Held still and upright (gravity along y) for 1 s.
  for (var i = 0; i < 50; i++) {
    sample(0, 1 + bias, 0);
  }
  // Moving down: a(t) = -A sin(2*pi*t/T), displacement = -A*T^2/(2*pi).
  final amplitude = drop * 2 * math.pi / (seconds * seconds);
  final samples = (seconds / 0.02).round();
  for (var i = 0; i < samples; i++) {
    final t = i * 0.02;
    final acceleration = -amplitude * math.sin(2 * math.pi * t / seconds);
    sample(0, 1 + bias + acceleration / 9.81, 0);
  }
  // Left on the floor (flat: gravity along z) or held upright, for 2 s.
  for (var i = 0; i < 100; i++) {
    endFlat ? sample(0, 0, 1 + bias) : sample(0, 1 + bias, 0);
  }
  return fired;
}

void main() {
  test('the phone going down to the floor is a fall', () {
    expect(lower(FloorLoweringDetector(), drop: 1.0), isTrue);
    expect(lower(FloorLoweringDetector(), drop: 0.8, seconds: 1.4), isTrue);
    // A small sensor offset is measured while still and does not matter.
    expect(lower(FloorLoweringDetector(), drop: 1.0, bias: 0.03), isTrue);
    // Falling with the phone in a hand or pocket: not flat, but a long way.
    expect(lower(FloorLoweringDetector(), drop: 1.1, endFlat: false), isTrue);
  });

  test('putting the phone on a table or lowering a hand is not', () {
    expect(lower(FloorLoweringDetector(), drop: 0.3), isFalse);
    expect(lower(FloorLoweringDetector(), drop: 0.7, endFlat: false), isFalse);
  });

  test('a shaky hand before the drop does not hide the fall', () {
    final detector = FloorLoweringDetector();
    var at = DateTime(2026, 11, 28, 12);
    const step = Duration(milliseconds: 20);
    // Still, then a short shake (starts a "movement"), then held still
    // upright: the measurement must restart there.
    for (var i = 0; i < 50; i++) {
      detector.add(0, 1, 0, at);
      at = at.add(step);
    }
    for (var i = 0; i < 10; i++) {
      detector.add(0, i.isEven ? 1.3 : 0.7, 0, at);
      at = at.add(step);
    }
    for (var i = 0; i < 80; i++) {
      detector.add(0, 1, 0, at);
      at = at.add(step);
    }
    expect(lower(detector, drop: 1.0), isTrue);
  });

  test('accelerometer events accept the [x, y, z] list and old magnitudes', () {
    final sample = accelerationSample([0.0, 0.6, 0.8])!;
    expect(sample.magnitude, closeTo(1.0, 1e-9));
    expect(sample.axes, (0.0, 0.6, 0.8));
    expect(accelerationSample(1.02)!.axes, isNull);
    expect(accelerationSample('x'), isNull);
  });

  test('obstacle and too-close warnings are parsed with both languages', () {
    final obstacle = VisionAlert.fromMessage({
      'type': 'vision.obstacle',
      'kind': 'wall',
      'distanceM': 1.2,
      'textAr': 'انتبه، في حيط قدامك، على بعد متر تقريباً.',
      'textEn': 'Careful, a wall ahead, about 1 meter away.',
    })!;
    expect(obstacle.distanceM, 1.2);
    expect(obstacle.textFor('ar'), startsWith('انتبه'));
    expect(obstacle.textFor('en'), startsWith('Careful'));
    final close = VisionAlert.fromMessage({
      'type': 'vision.too_close',
      'textAr': 'الكاميرا قريبة كتير',
      'textEn': 'The camera is too close',
    })!;
    expect(close.kind, 'too_close');
    expect(
      VisionAlert.fromMessage({
        'type': 'vision.obstacle',
        'kind': 'sofa',
        'textAr': 'x',
        'textEn': 'y',
      }),
      isNull,
    );
  });

  test('misheard Arabic stop commands still stop the assistant', () {
    for (final text in [
      'في المساعد',
      'تفي المساعد',
      'طافي المساعد',
      'بطّل المساعد',
      'وقفلي المساعد',
    ]) {
      expect(
        VoiceCommandProcessor.controlCommand(text),
        VoiceCommandAction.stopAssistant,
        reason: text,
      );
    }
    // Whisper's "المساعة" and a greeting in front still stop.
    expect(
      VoiceCommandProcessor.controlCommand('مرحبا أوقف المساعة'),
      VoiceCommandAction.stopAssistant,
    );
    // A real question that only starts with في is not a stop.
    expect(VoiceCommandProcessor.controlCommand('في المساعد شي جديد'), isNull);
  });

  test('the fall question can be answered by voice', () {
    for (final ok in [
      'أنا منيح',
      'انا بخير',
      'تمام',
      "I'm okay",
      'I am fine',
    ]) {
      expect(fallVoiceChoice(ok), 'ok', reason: ok);
    }
    for (final help in [
      'ساعدوني',
      'بدي مساعدة',
      'لا',
      'مش منيح',
      'help',
      "I'm not okay",
    ]) {
      expect(fallVoiceChoice(help), 'help', reason: help);
    }
    expect(fallVoiceChoice('شو الطقس'), isNull);
    expect(fallVoiceChoice(''), isNull);
  });
}
