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
    // -42 missed a normal voice on the TECNO (2026-11-29): capture during an
    // answer has no automatic gain, the user's words peaked at -55..-65 dBFS
    // while the echo stayed near -75. Only shouting (-11..-37) interrupted.
    this.absoluteFloorDb = -56,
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

/// Loudness of a PCM16 clip: the level (dBFS) that 10% of its 20 ms frames
/// reach. Someone talking into the phone is far louder than a person across
/// the room.
double pcm16LoudLevel(Uint8List pcm) {
  const frameBytes = 640;
  final levels = <double>[];
  for (
    var offset = 0;
    offset + frameBytes <= pcm.length;
    offset += frameBytes
  ) {
    levels.add(pcm16FrameDbfs(pcm, offset, frameBytes));
  }
  if (levels.isEmpty) return -120;
  levels.sort();
  return levels[(levels.length * 0.9).floor().clamp(0, levels.length - 1)];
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

  /// When set (the owner enrolled a voiceprint), an answer is only
  /// interrupted after about a second of speech was confirmed as the
  /// owner's; anyone else talking nearby is ignored and the answer goes on.
  Future<bool> Function(Uint8List pcm16)? speakerGate;

  /// Lowers (true) or restores (false) the answer that is playing; returns
  /// whether it could. While the answer plays at full volume its echo makes
  /// the owner's voice match no better than anyone else's (0.02-0.25 on the
  /// TECNO), so the answer is lowered for the check.
  Future<bool> Function(bool ducked)? onDuck;

  /// Strict owner check used on the lowered (clean) audio: only the owner's
  /// voice interrupts. Without it, or when the answer cannot be lowered,
  /// [speakerGate] decides.
  Future<bool> Function(Uint8List pcm16)? ownerGate;
  int _generation = 0;
  void Function()? _restoreVolume;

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
    final gate = speakerGate;
    final strictGate = ownerGate;
    final duck = onDuck;
    var gatePassed = gate == null;
    var verifying = false;
    // null: not tried yet; true: the answer is lowered; false: it could not be.
    bool? ducked;
    // Where the person's speech starts in [utterance] (after the pre-roll,
    // which holds the assistant's own voice echoing from the speaker).
    var speechOffset = 0;
    var endedBeforeVerdict = false;
    final pending = BytesBuilder(copy: false);
    final preRoll = <int>[];
    final utterance = <int>[];
    UtteranceEndpointer? endpointer;
    var frames = 0;
    var peak = -120.0;
    var loudFrames = 0;
    final startedAt = DateTime.now();

    // After another person was recognised, their continued talking is not
    // checked again for a moment (the answer would get quiet and loud again).
    DateTime? otherVoiceAt;

    void restoreVolume() {
      if (ducked == true && duck != null) {
        unawaited(duck(false).catchError((_) => false));
      }
      ducked = null;
    }

    _restoreVolume = restoreVolume;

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

    void verify() {
      verifying = true;
      final sample = Uint8List.fromList(utterance.sublist(speechOffset));
      final check = ducked == true && strictGate != null ? strictGate : gate!;
      unawaited(
        check(sample).then((owner) {
          if (generation != _generation) return;
          verifying = false;
          if (owner) {
            gatePassed = true;
            unawaited(Future.sync(onSpeechStart));
            if (endedBeforeVerdict) {
              unawaited(finish(wavFromPcm16(normalizePcm16(utterance))));
            }
            return;
          }
          voiceTrace('bargein other voice ignored');
          otherVoiceAt = DateTime.now();
          restoreVolume();
          endpointer = null;
          utterance.clear();
          speechOffset = 0;
          endedBeforeVerdict = false;
        }),
      );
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
            final recentlyOther =
                otherVoiceAt != null &&
                DateTime.now().difference(otherVoiceAt!) <
                    const Duration(milliseconds: 2500);
            if (detector.add(level) && !recentlyOther) {
              voiceTrace(
                'bargein speech detected after '
                '${DateTime.now().difference(startedAt).inMilliseconds}ms '
                'ref=${detector.referenceDb.toStringAsFixed(1)}',
              );
              endpointer = UtteranceEndpointer();
              utterance.addAll(preRoll);
              speechOffset = utterance.length;
              if (gatePassed) {
                unawaited(Future.sync(onSpeechStart));
              } else if (duck != null && strictGate != null && ducked == null) {
                ducked = false;
                unawaited(
                  duck(true).catchError((_) => false).then((lowered) {
                    if (generation != _generation) {
                      if (lowered) {
                        unawaited(duck(false).catchError((_) => false));
                      }
                      return;
                    }
                    ducked = lowered;
                    voiceTrace(
                      'bargein answer lowered=$lowered for the voice check',
                    );
                  }),
                );
              }
            }
          } else {
            if (endedBeforeVerdict) continue;
            utterance.addAll(frame);
            // 1.2 s of the person's own speech, then check whose voice it is.
            if (!gatePassed &&
                !verifying &&
                utterance.length - speechOffset >= _sampleRate * 2 * 6 ~/ 5) {
              verify();
            }
            if (endpointer!.add(level)) {
              if (!gatePassed) {
                // Short utterance: decide on what was heard.
                endedBeforeVerdict = true;
                if (!verifying) verify();
                continue;
              }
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
        if (generation == _generation && endpointer != null && gatePassed) {
          unawaited(finish(wavFromPcm16(normalizePcm16(utterance))));
        }
      },
    );
  }

  /// Stops capture without delivering an utterance.
  @override
  Future<void> stop() async {
    _generation++;
    final restore = _restoreVolume;
    _restoreVolume = null;
    restore?.call();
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
