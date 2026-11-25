import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

const _modelDirectory =
    'assets/models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01';
const _encoder = 'encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
const _decoder = 'decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
const _joiner = 'joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
const _tokens = 'tokens.txt';
const _keywords = 'keywords-mmdb.txt';
const _sampleRate = 16000;

/// Converts the microphone's signed 16-bit little-endian PCM into the
/// normalized float samples expected by sherpa-onnx.
Float32List pcm16LittleEndianToFloat(Uint8List bytes) {
  final sampleCount = bytes.length ~/ 2;
  final samples = Float32List(sampleCount);
  final data = ByteData.sublistView(bytes, 0, sampleCount * 2);
  for (var index = 0; index < sampleCount; index++) {
    samples[index] = data.getInt16(index * 2, Endian.little) / 32768.0;
  }
  return samples;
}

/// Foreground-only, local keyword spotting for Start/Stop Assistant.
///
/// The service owns the microphone only while the assistant is idle. It is
/// explicitly stopped before WebRTC question recognition or any speech output,
/// preventing audio-focus contention and self-triggering.
class KeywordActivationService {
  final AudioRecorder _recorder = AudioRecorder();

  sherpa.KeywordSpotter? _spotter;
  sherpa.OnlineStream? _stream;
  StreamSubscription<Uint8List>? _audioSubscription;
  Future<void>? _initialization;
  bool _recording = false;
  bool _disposed = false;
  bool _handlingTrigger = false;

  bool get ready => _spotter != null && !_disposed;
  bool get isListening => _recording;

  Future<bool> initialize() async {
    if (_disposed) return false;
    if (_spotter != null) return true;
    final pending = _initialization;
    if (pending != null) {
      await pending;
      return ready;
    }

    final completer = Completer<void>();
    _initialization = completer.future;
    try {
      await sherpa.initBindingsAsync();
      final paths = await _materializeModelAssets();
      if (_disposed) return false;
      _spotter = sherpa.KeywordSpotter(
        sherpa.KeywordSpotterConfig(
          model: sherpa.OnlineModelConfig(
            transducer: sherpa.OnlineTransducerModelConfig(
              encoder: paths[_encoder]!,
              decoder: paths[_decoder]!,
              joiner: paths[_joiner]!,
            ),
            tokens: paths[_tokens]!,
            numThreads: 2,
            debug: false,
          ),
          keywordsFile: paths[_keywords]!,
          keywordsScore: 1.5,
          keywordsThreshold: 0.25,
          numTrailingBlanks: 2,
        ),
      );
      return true;
    } finally {
      completer.complete();
      _initialization = null;
    }
  }

  Future<Map<String, String>> _materializeModelAssets() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory('${support.path}/sherpa-kws-en-v1');
    await directory.create(recursive: true);
    final paths = <String, String>{};
    for (final name in [_encoder, _decoder, _joiner, _tokens, _keywords]) {
      final target = File('${directory.path}/$name');
      if (!await target.exists() || await target.length() == 0) {
        final data = await rootBundle.load('$_modelDirectory/$name');
        await target.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      paths[name] = target.path;
    }
    return paths;
  }

  Future<void> start({
    required FutureOr<void> Function(String keyword) onKeyword,
    void Function(Object error)? onError,
  }) async {
    if (_disposed || _recording) return;
    try {
      if (!await initialize()) {
        throw StateError('Offline keyword activation is unavailable.');
      }
      if (!await _recorder.hasPermission()) {
        throw StateError('Microphone permission was denied.');
      }
      if (!await _recorder.isEncoderSupported(AudioEncoder.pcm16bits)) {
        throw StateError('This device cannot stream 16 kHz PCM audio.');
      }

      _stream = _spotter!.createStream();
      _handlingTrigger = false;
      _recording = true;
      final audio = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: _sampleRate,
          numChannels: 1,
          autoGain: true,
          echoCancel: true,
          noiseSuppress: true,
          streamBufferSize: 3200,
          // The default (pause) stops the stream for good when any player
          // takes audio focus, while isListening stays true: wake words were
          // then ignored until the app was reset.
          audioInterruption: AudioInterruptionMode.none,
        ),
      );
      _audioSubscription = audio.listen(
        (bytes) => _acceptAudio(bytes, onKeyword),
        onError: (Object error) {
          unawaited(stop());
          onError?.call(error);
        },
        onDone: () => _recording = false,
      );
    } catch (error) {
      await stop();
      onError?.call(error);
      rethrow;
    }
  }

  void _acceptAudio(
    Uint8List bytes,
    FutureOr<void> Function(String keyword) onKeyword,
  ) {
    final spotter = _spotter;
    final stream = _stream;
    if (!_recording || _handlingTrigger || spotter == null || stream == null) {
      return;
    }

    final samples = pcm16LittleEndianToFloat(bytes);
    if (samples.isEmpty) return;
    stream.acceptWaveform(samples: samples, sampleRate: _sampleRate);
    while (spotter.isReady(stream)) {
      spotter.decode(stream);
    }
    final keyword = spotter.getResult(stream).keyword.trim().toUpperCase();
    if (keyword != 'START ASSISTANT' && keyword != 'STOP ASSISTANT') return;

    _handlingTrigger = true;
    unawaited(stop().then((_) => Future.sync(() => onKeyword(keyword))));
  }

  Future<void> stop() async {
    _recording = false;
    final subscription = _audioSubscription;
    _audioSubscription = null;
    await subscription?.cancel();
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {
      // A platform interruption can stop the recorder before Dart observes it.
    }
    final stream = _stream;
    _stream = null;
    stream?.free();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    _spotter?.free();
    _spotter = null;
    await _recorder.dispose();
  }
}
