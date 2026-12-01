import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/barge_in_listener.dart';
import 'package:mobile/services/voiceprint_service.dart';
import 'package:record/record.dart';

/// A microphone that plays back a prepared PCM16 stream.
class _FakeRecorder implements AudioRecorder {
  _FakeRecorder(this.audio);

  final Uint8List audio;
  final _controller = StreamController<Uint8List>();

  @override
  Future<bool> hasPermission({bool request = true}) async => true;

  @override
  Future<Stream<Uint8List>> startStream(RecordConfig config) async {
    // 20 ms chunks, a little apart so the listener can react.
    unawaited(() async {
      for (var offset = 0; offset < audio.length; offset += 640) {
        if (_controller.isClosed) return;
        _controller.add(
          Uint8List.sublistView(
            audio,
            offset,
            math.min(offset + 640, audio.length),
          ),
        );
        await Future<void>.delayed(Duration.zero);
      }
    }());
    return _controller.stream;
  }

  @override
  Future<String?> stop() async {
    if (!_controller.isClosed) await _controller.close();
    return null;
  }

  @override
  Future<bool> isRecording() async => !_controller.isClosed;

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// [quiet] s of near-silence, [speech] s of loud voice-like tone, quiet again.
Uint8List audio({double quiet = 1.5, double speech = 2.0}) {
  const rate = 16000;
  final samples = <int>[];
  void add(double seconds, double amplitude) {
    for (var i = 0; i < seconds * rate; i++) {
      samples.add((amplitude * math.sin(2 * math.pi * 180 * i / rate)).round());
    }
  }

  add(quiet, 8);
  add(speech, 9000);
  add(1.5, 8);
  final bytes = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    bytes.setInt16(i * 2, samples[i], Endian.little);
  }
  return bytes.buffer.asUint8List();
}

Future<(int started, int utterances, int gateCalls)> run(
  Future<bool> Function(Uint8List pcm)? gate,
) async {
  final listener = BargeInListener(
    recorderFactory: () => _FakeRecorder(audio()),
  )..speakerGate = gate;
  var started = 0;
  var utterances = 0;
  var gateCalls = 0;
  final done = Completer<void>();
  if (gate != null) {
    final inner = gate;
    listener.speakerGate = (pcm) {
      gateCalls++;
      return inner(pcm);
    };
  }
  await listener.start(
    onSpeechStart: () => started++,
    onUtterance: (wav) {
      utterances++;
      if (!done.isCompleted) done.complete();
    },
  );
  await done.future.timeout(const Duration(seconds: 3), onTimeout: () {});
  await listener.stop();
  return (started, utterances, gateCalls);
}

void main() {
  test('without a voiceprint any speech interrupts at once', () async {
    final (started, utterances, _) = await run(null);
    expect(started, 1);
    expect(utterances, 1);
  });

  test('the owner interrupts after the voice check', () async {
    final (started, utterances, gateCalls) = await run((_) async => true);
    expect(gateCalls, 1);
    expect(started, 1);
    expect(utterances, 1);
  });

  test('another voice is ignored and the answer goes on', () async {
    final (started, utterances, gateCalls) = await run((_) async => false);
    expect(gateCalls, greaterThanOrEqualTo(1));
    expect(started, 0);
    expect(utterances, 0);
  });

  test('voiceprints are compared by cosine similarity', () {
    final a = normalized(Float32List.fromList([1, 2, 3]));
    final b = normalized(Float32List.fromList([2, 4, 6]));
    final c = normalized(Float32List.fromList([-3, 0, 1]));
    expect(cosine(a, b), closeTo(1.0, 1e-6));
    expect(cosine(a, c), closeTo(0.0, 1e-6));
  });

  group('answer lowered for the owner check', () {
    Future<(int started, List<bool> duckCalls, int loose, int strict)> runDucked({
      required bool canLower,
      required bool owner,
    }) async {
      final listener = BargeInListener(
        recorderFactory: () => _FakeRecorder(audio()),
      );
      final duckCalls = <bool>[];
      var loose = 0;
      var strict = 0;
      listener
        ..onDuck = (ducked) async {
          duckCalls.add(ducked);
          return canLower;
        }
        // The old gate lets anyone loud through; it must not decide once
        // the answer was lowered.
        ..speakerGate = (_) async {
          loose++;
          return true;
        }
        ..ownerGate = (_) async {
          strict++;
          return owner;
        };
      var started = 0;
      final done = Completer<void>();
      await listener.start(
        onSpeechStart: () => started++,
        onUtterance: (wav) {
          if (!done.isCompleted) done.complete();
        },
      );
      await done.future.timeout(const Duration(seconds: 3), onTimeout: () {});
      await listener.stop();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return (started, duckCalls, loose, strict);
    }

    test('the owner interrupts after the lowered check', () async {
      final (started, duckCalls, loose, strict) = await runDucked(
        canLower: true,
        owner: true,
      );
      expect(duckCalls.first, isTrue);
      expect(strict, 1);
      expect(loose, 0);
      expect(started, 1);
    });

    test('someone else: answer restored and not interrupted', () async {
      final (started, duckCalls, loose, strict) = await runDucked(
        canLower: true,
        owner: false,
      );
      expect(duckCalls, [true, false]);
      expect(strict, greaterThanOrEqualTo(1));
      expect(loose, 0);
      expect(started, 0);
    });

    test('phone voice (cannot lower): the previous check decides', () async {
      final (started, _, loose, strict) = await runDucked(
        canLower: false,
        owner: false,
      );
      expect(strict, 0);
      expect(loose, 1);
      expect(started, 1);
    });
  });
}
