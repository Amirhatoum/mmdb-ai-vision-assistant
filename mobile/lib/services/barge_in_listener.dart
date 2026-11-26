import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import 'hands_free_watchdog.dart' show voiceTrace;

/// Decides, frame by frame, when the user has started talking over the
/// assistant's own speech.
///
/// The previous barge-in transcribed 2.5 s windows of whatever the
/// microphone heard. While an answer plays that is mostly the answer itself,
/// so most windows were rejected as echo and the microphone was off while
/// each one was transcribed. This detector instead compares each 20 ms frame
/// with the recent echo level: the user's own voice, close to the phone, is
/// clearly louder than the echo-cancelled playback.
class BargeInLevelDetector {
  BargeInLevelDetector({
    this.calibrationFrames = 20,
    this.historyFrames = 100,
    this.marginDb = 10,
    this.absoluteFloorDb = -42,
    this.windowFrames = 15,
    this.loudFramesToTrigger = 10,
  });

  /// Frames (20 ms) observed before any trigger is allowed.
  final int calibrationFrames;

  /// Echo history used for the reference level (about 2 s).
  final int historyFrames;

  /// How far above the echo reference a frame must be to count as voice.
  final double marginDb;

  /// Frames quieter than this never count as voice.
  final double absoluteFloorDb;

  /// Sliding decision window and how many loud frames it needs (~200 ms).
  final int windowFrames;
  final int loudFramesToTrigger;

  final List<double> _history = [];
  final List<bool> _window = [];
  int _frames = 0;

  double get referenceDb {
    if (_history.isEmpty) return absoluteFloorDb - marginDb;
    final sorted = [..._history]..sort();
    return sorted[(sorted.length * 0.9).floor().clamp(0, sorted.length - 1)];
  }

  /// Adds one frame level in dBFS. Returns true once speech over playback
  /// is detected.
  bool add(double dbfs) {
    _frames++;
    final threshold = math.max(referenceDb + marginDb, absoluteFloorDb);
    final loud = _frames > calibrationFrames && dbfs >= threshold;
    _window.add(loud);
    if (_window.length > windowFrames) _window.removeAt(0);
    // Loud frames are kept out of the echo reference so a user who keeps
    // talking does not raise the bar they must exceed.
    if (!loud) {
      _history.add(dbfs);
      if (_history.length > historyFrames) _history.removeAt(0);
    }
    return _window.where((value) => value).length >= loudFramesToTrigger;
  }
}

/// Ends the captured utterance after trailing silence once playback stopped.
class UtteranceEndpointer {
  UtteranceEndpointer({
    this.silenceFrames = 35,
    this.maximumFrames = 400,
    this.voiceDb = -45,
  });

  final int silenceFrames;
  final int maximumFrames;
  final double voiceDb;
  int _frames = 0;
  int _quiet = 0;

  bool add(double dbfs) {
    _frames++;
    _quiet = dbfs >= voiceDb ? 0 : _quiet + 1;
    return _quiet >= silenceFrames || _frames >= maximumFrames;
  }
}

double pcm16FrameDbfs(Uint8List bytes, int offset, int length) {
  if (length < 2) return -120;
  final data = ByteData.sublistView(bytes, offset, offset + length);
  var sum = 0.0;
  final samples = length ~/ 2;
  for (var i = 0; i < samples; i++) {
    final value = data.getInt16(i * 2, Endian.little) / 32768.0;
    sum += value * value;
  }
  final rms = math.sqrt(sum / samples);
  return rms <= 1e-6 ? -120 : 20 * math.log(rms) / math.ln10;
}

/// Echo-cancelled capture has no automatic gain, so a question spoken over
/// playback arrives very quiet and Whisper mishears it. Scale the utterance
/// so its peak reaches about -3 dBFS, with at most +26 dB of gain.
List<int> normalizePcm16(List<int> pcm) {
  final bytes = Uint8List.fromList(pcm);
  final data = ByteData.sublistView(bytes);
  final samples = bytes.length ~/ 2;
  var peak = 1;
  for (var i = 0; i < samples; i++) {
    peak = math.max(peak, data.getInt16(i * 2, Endian.little).abs());
  }
  final gain = math.min(23000 / peak, 20.0);
  if (gain <= 1.05) return pcm;
  for (var i = 0; i < samples; i++) {
    final value = (data.getInt16(i * 2, Endian.little) * gain).round();
    data.setInt16(i * 2, value.clamp(-32768, 32767), Endian.little);
  }
  return bytes;
}

Uint8List wavFromPcm16(List<int> pcm, {int sampleRate = 16000}) {
  final header = ByteData(44);
  void ascii(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      header.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...pcm]);
}

/// Microphone capture used while an answer plays.
abstract class BargeInCapture {
  bool get isActive;

  Future<void> start({
    required FutureOr<void> Function() onSpeechStart,
    required FutureOr<void> Function(Uint8List? wav) onUtterance,
  });

  Future<void> stop();

  Future<void> dispose();
}

/// Streams echo-cancelled microphone audio while an answer plays.
///
/// [onSpeechStart] fires as soon as the user's voice is detected so playback
/// can stop immediately; the utterance keeps recording (including 0.6 s
/// before the trigger) until the user pauses, and [onUtterance] receives
/// the WAV for transcription.
class BargeInListener implements BargeInCapture {
  BargeInListener({AudioRecorder Function()? recorderFactory})
    : _recorderFactory = recorderFactory ?? AudioRecorder.new;

  static const _sampleRate = 16000;
  static const _frameBytes = _sampleRate * 2 ~/ 50; // 20 ms
  static const _preRollBytes = _sampleRate * 2 * 6 ~/ 10; // 0.6 s

  final AudioRecorder Function() _recorderFactory;
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _subscription;
  int _generation = 0;

  @override
  bool get isActive => _subscription != null;

  @override
  Future<void> start({
    required FutureOr<void> Function() onSpeechStart,
    required FutureOr<void> Function(Uint8List? wav) onUtterance,
  }) async {
    await stop();
    final generation = ++_generation;
    final recorder = _recorder ??= _recorderFactory();
    if (!await recorder.hasPermission()) return;
    final stream = await recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
        // Automatic gain would lift the echo to speech level.
        autoGain: false,
        echoCancel: true,
        noiseSuppress: true,
        audioInterruption: AudioInterruptionMode.none,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceCommunication,
        ),
      ),
    );
    if (generation != _generation) {
      await recorder.stop();
      return;
    }
    final detector = BargeInLevelDetector();
    final pending = BytesBuilder(copy: false);
    final preRoll = <int>[];
    final utterance = <int>[];
    UtteranceEndpointer? endpointer;
    var frames = 0;
    var peak = -120.0;
    var loudFrames = 0;
    final startedAt = DateTime.now();

    Future<void> finish(Uint8List? wav) async {
      if (generation != _generation) return;
      _generation++;
      await _subscription?.cancel();
      _subscription = null;
      try {
        await recorder.stop();
      } catch (_) {}
      await onUtterance(wav);
    }

    _subscription = stream.listen(
      (chunk) {
        if (generation != _generation) return;
        pending.add(chunk);
        var bytes = pending.takeBytes();
        var offset = 0;
        while (bytes.length - offset >= _frameBytes) {
          final level = pcm16FrameDbfs(bytes, offset, _frameBytes);
          final frame = bytes.sublist(offset, offset + _frameBytes);
          offset += _frameBytes;
          frames++;
          peak = math.max(peak, level);
          if (level >= detector.absoluteFloorDb) loudFrames++;
          if (endpointer == null) {
            preRoll.addAll(frame);
            if (preRoll.length > _preRollBytes) {
              preRoll.removeRange(0, preRoll.length - _preRollBytes);
            }
            if (frames % 50 == 0) {
              voiceTrace(
                'bargein level ref=${detector.referenceDb.toStringAsFixed(1)} '
                'peak=${peak.toStringAsFixed(1)} loud=$loudFrames/50',
              );
              peak = -120;
              loudFrames = 0;
            }
            if (detector.add(level)) {
              voiceTrace(
                'bargein speech detected after '
                '${DateTime.now().difference(startedAt).inMilliseconds}ms '
                'ref=${detector.referenceDb.toStringAsFixed(1)}',
              );
              endpointer = UtteranceEndpointer();
              utterance.addAll(preRoll);
              unawaited(Future.sync(onSpeechStart));
            }
          } else {
            utterance.addAll(frame);
            if (endpointer!.add(level)) {
              unawaited(finish(wavFromPcm16(normalizePcm16(utterance))));
              return;
            }
          }
        }
        if (offset < bytes.length) pending.add(bytes.sublist(offset));
      },
      onError: (Object error) {
        voiceTrace('bargein stream error');
        unawaited(finish(null));
      },
      onDone: () {
        if (generation == _generation && endpointer != null) {
          unawaited(finish(wavFromPcm16(normalizePcm16(utterance))));
        }
      },
    );
  }

  /// Stops capture without delivering an utterance.
  @override
  Future<void> stop() async {
    _generation++;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    try {
      if (await (_recorder?.isRecording() ?? Future.value(false))) {
        await _recorder?.stop();
      }
    } catch (_) {
      // Capture may already have been released by the platform.
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _recorder?.dispose();
    _recorder = null;
  }

  @visibleForTesting
  static int get frameBytes => _frameBytes;
}
