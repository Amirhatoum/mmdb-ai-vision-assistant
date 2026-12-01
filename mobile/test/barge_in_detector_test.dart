import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/barge_in_listener.dart';
import 'package:mobile/services/voice_barge_in_policy.dart';

void main() {
  test('steady echo never triggers, a louder voice does within 300 ms', () {
    final detector = BargeInLevelDetector();
    // 3 s of echo-cancelled playback that fluctuates between -55 and -45.
    for (var i = 0; i < 150; i++) {
      expect(detector.add(i.isEven ? -55 : -45), isFalse);
    }
    var frames = 0;
    var triggered = false;
    while (!triggered && frames < 30) {
      triggered = detector.add(-28);
      frames++;
    }
    expect(triggered, isTrue);
    expect(frames * 20, lessThanOrEqualTo(300));
  });

  test('short loud clicks in the answer do not trigger', () {
    final detector = BargeInLevelDetector();
    for (var i = 0; i < 300; i++) {
      // A 60 ms loud burst every second.
      final loud = i % 50 < 3;
      expect(detector.add(loud ? -25 : -50), isFalse);
    }
  });

  test('quiet room noise never triggers even below the reference', () {
    final detector = BargeInLevelDetector();
    for (var i = 0; i < 200; i++) {
      expect(detector.add(-70), isFalse);
    }
    // Close to silence: must still exceed the absolute floor (-56 dBFS).
    for (var i = 0; i < 30; i++) {
      expect(detector.add(-60), isFalse);
    }
  });

  test('a normal voice over the TECNO echo interrupts (not only shouting)', () {
    // Measured 2026-11-29: echo near -75 dBFS, the owner's words -55..-58.
    final detector = BargeInLevelDetector();
    for (var i = 0; i < 100; i++) {
      expect(detector.add(i.isEven ? -76 : -73), isFalse);
    }
    var triggered = false;
    for (var i = 0; i < 15 && !triggered; i++) {
      triggered = detector.add(-55);
    }
    expect(triggered, isTrue);
  });

  test('the phone holder is louder than someone across the room', () {
    Uint8List tone(int amplitude) {
      final data = ByteData(16000 * 2);
      for (var i = 0; i < 16000; i++) {
        data.setInt16(i * 2, i.isEven ? amplitude : -amplitude, Endian.little);
      }
      return data.buffer.asUint8List();
    }

    // About -36 dBFS (talking into the phone) and -58 dBFS (nearby person).
    expect(pcm16LoudLevel(tone(520)), greaterThan(-45));
    expect(pcm16LoudLevel(tone(41)), lessThan(-45));
    expect(pcm16LoudLevel(Uint8List(0)), -120);
  });

  test('nothing triggers during calibration', () {
    final detector = BargeInLevelDetector();
    for (var i = 0; i < 20; i++) {
      expect(detector.add(-20), isFalse);
    }
  });

  test('endpointer ends after 700 ms of silence', () {
    final endpointer = UtteranceEndpointer();
    for (var i = 0; i < 40; i++) {
      expect(endpointer.add(-30), isFalse);
    }
    var frames = 0;
    while (!endpointer.add(-60)) {
      frames++;
    }
    expect(frames + 1, 35);
  });

  test('frame level and WAV header are correct', () {
    final silent = Uint8List(640);
    expect(pcm16FrameDbfs(silent, 0, 640), -120);
    final full = ByteData(640);
    for (var i = 0; i < 320; i++) {
      full.setInt16(i * 2, i.isEven ? 32767 : -32768, Endian.little);
    }
    expect(pcm16FrameDbfs(full.buffer.asUint8List(), 0, 640), closeTo(0, 0.01));
    final wav = wavFromPcm16(List.filled(320, 0));
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(wav.length, 364);
    expect(BargeInListener.frameBytes, 640);
  });

  test('quiet interruption audio is boosted to a usable level', () {
    final quiet = ByteData(640);
    for (var i = 0; i < 320; i++) {
      quiet.setInt16(i * 2, i.isEven ? 1000 : -1000, Endian.little);
    }
    final boosted = ByteData.sublistView(
      Uint8List.fromList(normalizePcm16(quiet.buffer.asUint8List())),
    );
    expect(boosted.getInt16(0, Endian.little), 20000);
    // Silence is never amplified beyond the gain cap.
    final silent = normalizePcm16(List.filled(640, 0));
    expect(silent.every((b) => b == 0), isTrue);
  });

  test('echo prefix is stripped from the interrupting question', () {
    expect(
      VoiceBargeInPolicy.acceptedAfterSpeech(
        transcript: 'on the right what is written on the door',
        spokenAnswer: 'There is a chair ahead and a table on the right.',
        language: 'en',
      ),
      'what is written on the door',
    );
    expect(
      VoiceBargeInPolicy.acceptedAfterSpeech(
        transcript: 'وقف',
        spokenAnswer: 'قدامك كرسي',
        language: 'ar',
      ),
      'وقف',
    );
    expect(
      VoiceBargeInPolicy.acceptedAfterSpeech(
        transcript: 'a table on the right',
        spokenAnswer: 'There is a chair ahead and a table on the right.',
        language: 'en',
      ),
      isNull,
    );
  });
}
