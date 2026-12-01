import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'hands_free_watchdog.dart';
import 'keyword_activation_service.dart' show pcm16LittleEndianToFloat;

const _modelAsset =
    'assets/models/speaker-campplus/3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx';
const _preferenceKey = 'mmdb.voiceprint.v1';
const _sampleRate = 16000;

/// The owner's voice fingerprint, so only the owner can interrupt an answer.
///
/// A 3D-Speaker CAM++ model (VoxCeleb, language-independent) turns speech
/// into a 512-number "voiceprint". Enrolment averages a few recordings;
/// later speech matches when its cosine similarity to the enrolled print
/// is at least [threshold]. Everything stays on the phone: the print is
/// kept in the app's private storage, never uploaded, and can be deleted.
class VoiceprintService {
  VoiceprintService._();

  static final VoiceprintService instance = VoiceprintService._();

  /// Same-speaker similarity is usually 0.6-0.8 for this model. On the
  /// TECNO (2026-11-28) other people talking over an answer scored 0.04-0.26;
  /// 0.35 keeps them out and leaves room for the owner's voice mixed with
  /// the answer still playing.
  static const double threshold = 0.35;

  /// Shortest speech worth comparing; shorter clips give unreliable prints.
  static const Duration minimumSpeech = Duration(milliseconds: 800);

  sherpa.SpeakerEmbeddingExtractor? _extractor;
  Future<bool>? _initialization;
  Float32List? _enrolled;
  bool _loaded = false;

  bool get enrolled => _enrolled != null;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final preferences = await SharedPreferences.getInstance();
      final stored = preferences.getString(_preferenceKey);
      if (stored != null) {
        final bytes = base64Decode(stored);
        _enrolled = Float32List.sublistView(Uint8List.fromList(bytes));
      }
    } catch (_) {
      _enrolled = null;
    }
  }

  Future<bool> initialize() => _initialization ??= _initialize();

  Future<bool> _initialize() async {
    try {
      await sherpa.initBindingsAsync();
      final support = await getApplicationSupportDirectory();
      final target = File('${support.path}/speaker-campplus.onnx');
      if (!await target.exists() || await target.length() == 0) {
        final data = await rootBundle.load(_modelAsset);
        await target.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      _extractor = sherpa.SpeakerEmbeddingExtractor(
        config: sherpa.SpeakerEmbeddingExtractorConfig(
          model: target.path,
          numThreads: 2,
          debug: false,
        ),
      );
      return true;
    } catch (error) {
      voiceTrace('voiceprint unavailable: ${error.runtimeType}');
      _initialization = null;
      return false;
    }
  }

  /// Voiceprint of 16 kHz mono PCM16 audio, or null when too short.
  Future<Float32List?> embed(Uint8List pcm16) async {
    if (pcm16.length < _sampleRate * 2 * minimumSpeech.inMilliseconds ~/ 1000) {
      return null;
    }
    if (!await initialize()) return null;
    final extractor = _extractor!;
    final stream = extractor.createStream();
    try {
      stream.acceptWaveform(
        samples: pcm16LittleEndianToFloat(pcm16),
        sampleRate: _sampleRate,
      );
      stream.inputFinished();
      if (!extractor.isReady(stream)) return null;
      return normalized(extractor.compute(stream));
    } finally {
      stream.free();
    }
  }

  /// Saves the average of several recordings as the owner's voiceprint.
  /// Returns how many recordings were usable.
  Future<int> enroll(List<Uint8List> recordings) async {
    final prints = <Float32List>[];
    for (final recording in recordings) {
      final print = await embed(recording);
      if (print != null) prints.add(print);
    }
    if (prints.isEmpty) return 0;
    final average = Float32List(prints.first.length);
    for (final print in prints) {
      for (var index = 0; index < average.length; index++) {
        average[index] += print[index];
      }
    }
    final result = normalized(average);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _preferenceKey,
      base64Encode(result.buffer.asUint8List()),
    );
    _enrolled = result;
    return prints.length;
  }

  /// Records [length] of 16 kHz mono speech for enrolment.
  Future<Uint8List?> record(Duration length) async {
    final recorder = AudioRecorder();
    try {
      if (!await recorder.hasPermission()) return null;
      final audio = BytesBuilder(copy: false);
      final stream = await recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: _sampleRate,
          numChannels: 1,
          echoCancel: true,
          noiseSuppress: true,
        ),
      );
      final subscription = stream.listen(audio.add);
      await Future<void>.delayed(length);
      await recorder.stop();
      await subscription.cancel();
      return audio.takeBytes();
    } catch (_) {
      return null;
    } finally {
      unawaited(recorder.dispose());
    }
  }

  Future<void> delete() async {
    _enrolled = null;
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_preferenceKey);
  }

  /// Similarity of [pcm16] to the owner (null: not enrolled or too short).
  Future<double?> similarity(Uint8List pcm16) async {
    final owner = _enrolled;
    if (owner == null) return null;
    final print = await embed(pcm16);
    if (print == null || print.length != owner.length) return null;
    return cosine(owner, print);
  }

  /// Gate for interruptions: true when the speech is the owner's, when no
  /// voice is enrolled, or when it cannot be judged (fail open, so the
  /// owner is never locked out of stopping an answer).
  Future<bool> isOwner(Uint8List pcm16) async {
    final score = await similarity(pcm16);
    if (score == null) return true;
    final owner = score >= threshold;
    voiceTrace(
      'voiceprint similarity=${score.toStringAsFixed(2)} owner=$owner',
    );
    return owner;
  }
}

Float32List normalized(Float32List vector) {
  var sum = 0.0;
  for (final value in vector) {
    sum += value * value;
  }
  final length = math.sqrt(sum);
  final result = Float32List(vector.length);
  if (length == 0) return result;
  for (var index = 0; index < vector.length; index++) {
    result[index] = vector[index] / length;
  }
  return result;
}

double cosine(Float32List a, Float32List b) {
  var dot = 0.0;
  for (var index = 0; index < a.length && index < b.length; index++) {
    dot += a[index] * b[index];
  }
  return dot;
}
