import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'command_phrases.dart';
import 'hands_free_watchdog.dart';
import 'offline_speech_recognizer.dart' show LiveCommandListener;

const _modelDirectory =
    'assets/models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01';
const _encoder = 'encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
const _decoder = 'decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
const _joiner = 'joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
const _tokens = 'tokens.txt';
const _keywords = 'keywords-mmdb.txt';
const _sampleRate = 16000;

// Extra phrases for one listening stream, as model tokens -> what the caller
// gets back. Tokens come from the model's own bpe.model (unigram Viterbi,
// checked against the bundled keywords.txt examples). The keyword model only
// knows English sounds, so Arabic phrases are spelled as they sound.

/// Says "stop" to an answer while it plays, in any voice.
const interruptPhrases = {
  '▁ST O P': 'STOP',
  '▁WA IT': 'STOP',
  '▁K HA LA S': 'STOP',
  '▁ST O P ▁TALK ING': 'STOP',
};

/// Answers to "are you okay?" after a fall: 'ok' or 'help'.
const fallAnswerPhrases = {
  '▁I ▁A M ▁OKAY': 'ok',
  '▁I M ▁OKAY': 'ok',
  '▁I ▁A M ▁FI NE': 'ok',
  '▁I M ▁FI NE': 'ok',
  '▁AN A ▁ M NE E H': 'ok',
  '▁HELP': 'help',
  '▁HELP ▁ME': 'help',
  '▁I ▁NEED ▁HELP': 'help',
  '▁SA ED O ON I': 'help',
};

/// Answers to "may (caregiver) see your camera?": 'yes' or 'no'.
const consentAnswerPhrases = {
  '▁YES': 'yes',
  '▁YES ▁I ▁A C CE P T': 'yes',
  '▁I ▁A C CE P T': 'yes',
  '▁YES ▁P LE AS E': 'yes',
  '▁NO': 'no',
  '▁NO ▁THANK S': 'no',
  '▁NOT ▁NOW': 'no',
  '▁I ▁DO ▁NOT ▁A C CE P T': 'no',
};

/// The text the spotter reports for [tokens] ("▁HELP ▁ME" -> "HELP ME").
String keywordText(String tokens) =>
    tokens.replaceAll(' ', '').replaceAll('▁', ' ').trim().toUpperCase();

/// Every phrase one stream listens for: all start/stop phrases
/// ([commandPhrases], always) plus the [extra] phrases of this moment.
Map<String, String> listenedPhrases(Map<String, String> extra) => {
  ...commandPhrases,
  ...extra,
};

/// Keywords for one stream. Without [extra] the stream uses the model's
/// phrase file, keywords-mmdb.txt, which holds every start/stop phrase
/// ([commandPhrases]; written by the same generator). Keywords given to a
/// stream REPLACE that file, so with [extra] every start/stop phrase is
/// listed again.
String streamKeywords(Map<String, String> extra) =>
    extra.isEmpty ? '' : listenedPhrases(extra).keys.join('/');

final Map<String, String> _resultByText = {};

/// What a spotted [keyword] means: 'START ASSISTANT' / 'STOP ASSISTANT' for
/// any start/stop phrase, an [extra] phrase's result, or null.
String? keywordResult(String keyword, Map<String, String> extra) {
  final heard = keyword.trim().toUpperCase();
  for (final entry in extra.entries) {
    if (keywordText(entry.key) == heard) return entry.value;
  }
  if (_resultByText.isEmpty) {
    for (final entry in commandPhrases.entries) {
      _resultByText[keywordText(entry.key)] = entry.value;
    }
  }
  return _resultByText[heard];
}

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

/// A 16 kHz mono 16-bit WAV file around raw PCM.
Uint8List wavFromPcm16(Uint8List pcm) {
  final header = ByteData(44);
  void ascii(int offset, String text) {
    for (var index = 0; index < text.length; index++) {
      header.setUint8(offset + index, text.codeUnitAt(index));
    }
  }

  ascii(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, _sampleRate, Endian.little);
  header.setUint32(28, _sampleRate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);
  return (BytesBuilder(copy: false)
        ..add(header.buffer.asUint8List())
        ..add(pcm))
      .takeBytes();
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
          // Tuned on the TECNO: the defaults (1.5 / 0.25) needed a raised
          // voice; with the input gain below a normal voice is enough.
          keywordsScore: 2.0,
          keywordsThreshold: 0.2,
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
    // v2: the phrase file now holds all start/stop phrases; a new folder so
    // the phone copies it again instead of keeping the old two-phrase file.
    final directory = Directory('${support.path}/sherpa-kws-en-v2');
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

  /// Finds "START ASSISTANT" / "STOP ASSISTANT" in one recorded utterance
  /// (16 kHz mono 16-bit WAV). Runs on the phone in a few milliseconds, so
  /// the English commands work in every language setting without waiting
  /// for server transcription. Returns null when neither phrase is there.
  ///
  /// [extra] adds phrases for this check only (see [interruptPhrases]); the
  /// result is then that phrase's value.
  Future<String?> spotInWav(
    Uint8List wav, {
    Map<String, String> extra = const {},
  }) async {
    if (_disposed || wav.length <= 44) return null;
    if (!await initialize()) return null;
    final spotter = _spotter!;
    final stream = spotter.createStream(keywords: streamKeywords(extra));
    try {
      final samples = pcm16LittleEndianToFloat(Uint8List.sublistView(wav, 44));
      // A quietly spoken "stop assistant" was missed: bring the loudest
      // part to about half scale (at most 6x), as the wake listener does.
      var peak = 0.0;
      for (final value in samples) {
        if (value.abs() > peak) peak = value.abs();
      }
      if (peak > 0.005 && peak < 0.25) {
        final gain = (0.5 / peak).clamp(1.0, 6.0).toDouble();
        for (var index = 0; index < samples.length; index++) {
          samples[index] = (samples[index] * gain).clamp(-1.0, 1.0).toDouble();
        }
      }
      stream.acceptWaveform(samples: samples, sampleRate: _sampleRate);
      stream.acceptWaveform(
        samples: Float32List(_sampleRate ~/ 2),
        sampleRate: _sampleRate,
      );
      stream.inputFinished();
      final started = DateTime.now();
      while (spotter.isReady(stream)) {
        spotter.decode(stream);
        final heard = spotter.getResult(stream).keyword;
        final result = keywordResult(heard, extra);
        if (result != null) {
          voiceTrace(
            'kws utterance heard="$heard" result=$result '
            'ms=${DateTime.now().difference(started).inMilliseconds}',
          );
          return result;
        }
      }
      voiceTrace(
        'kws utterance nothing audio=${samples.length ~/ 16}ms '
        'ms=${DateTime.now().difference(started).inMilliseconds}',
      );
      return null;
    } finally {
      stream.free();
    }
  }

  // Short-utterance capture on the same microphone stream, for Arabic
  // start commands (the keyword model only knows English sounds). Only
  // utterances between 0.4 and 3.5 seconds are passed on: commands are
  // short, and long room conversation is ignored instead of transcribed.
  // Speech is anything clearly above the room's own noise floor, within
  // fixed limits; a fixed -42 dB needed a raised voice on the TECNO.
  static const _minSpeechDb = -58.0;
  static const _maxSpeechDb = -38.0;
  static const _chunkMs = 100;
  double _noiseFloorDb = -60;
  double _speechLevelDb = -30;
  double _peakSinceTraceDb = -120;
  int _chunksSinceTrace = 0;

  double get _speechThresholdDb =>
      (_noiseFloorDb + 12).clamp(_minSpeechDb, _maxSpeechDb).toDouble();

  /// Gain that brings a normal speaking voice to about -20 dBFS for the
  /// keyword model, at most 6x (+15.6 dB) so room noise is not blown up.
  double get _inputGain {
    final gain = math.pow(10, (-20 - _speechLevelDb) / 20).toDouble();
    return gain.clamp(1.0, 6.0).toDouble();
  }

  void _trackLevel(double level) {
    if (level < _speechThresholdDb) {
      _noiseFloorDb = _noiseFloorDb * 0.95 + level * 0.05;
    } else {
      // Steady loud noise slowly becomes the new floor.
      _noiseFloorDb += 0.002 * (level - _noiseFloorDb);
      _speechLevelDb = _speechLevelDb * 0.9 + level * 0.1;
    }
    if (level > _peakSinceTraceDb) _peakSinceTraceDb = level;
    if (++_chunksSinceTrace >= 100) {
      voiceTrace(
        'wake level floor=${_noiseFloorDb.toStringAsFixed(1)} '
        'threshold=${_speechThresholdDb.toStringAsFixed(1)} '
        'peak=${_peakSinceTraceDb.toStringAsFixed(1)} '
        'gain=${_inputGain.toStringAsFixed(1)}',
      );
      _chunksSinceTrace = 0;
      _peakSinceTraceDb = -120;
    }
  }

  final BytesBuilder _utterance = BytesBuilder(copy: false);
  final List<Uint8List> _preRoll = [];
  int _speechChunks = 0;
  int _silentChunks = 0;
  bool _inUtterance = false;
  FutureOr<void> Function(Uint8List wav)? _onUtterance;

  static double _levelDb(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final count = bytes.length ~/ 2;
    if (count == 0) return -120;
    var sum = 0.0;
    for (var index = 0; index < count; index++) {
      final value = data.getInt16(index * 2, Endian.little) / 32768.0;
      sum += value * value;
    }
    final rms = math.sqrt(sum / count);
    return rms <= 0 ? -120 : 20 * math.log(rms) / math.ln10;
  }

  void _segment(Uint8List bytes, double level) {
    final handler = _onUtterance;
    if (handler == null) return;
    final speech = level >= _speechThresholdDb;
    if (!_inUtterance) {
      _preRoll.add(bytes);
      if (_preRoll.length > 3) _preRoll.removeAt(0);
      if (!speech) return;
      _inUtterance = true;
      _speechChunks = 0;
      _silentChunks = 0;
      _utterance.clear();
      for (final chunk in _preRoll) {
        _utterance.add(chunk);
      }
      _preRoll.clear();
      return;
    }
    _utterance.add(bytes);
    if (speech) {
      _speechChunks++;
      _silentChunks = 0;
    } else {
      _silentChunks++;
    }
    final lengthMs = _utterance.length ~/ 32;
    if (lengthMs > 3500 + 800) {
      // Too long for a command: drop it and wait for quiet.
      _inUtterance = false;
      _utterance.clear();
      return;
    }
    if (_silentChunks * _chunkMs >= 700) {
      _inUtterance = false;
      final pcm = _utterance.takeBytes();
      if (_speechChunks * _chunkMs >= 300) {
        unawaited(Future.sync(() => handler(wavFromPcm16(pcm))));
      }
    }
  }

  Map<String, String> _extra = const {};

  /// With a saved voiceprint: "start assistant" is accepted only when the
  /// last seconds of audio are the owner's voice (null: anyone may start).
  Future<bool> Function(Uint8List pcm16)? startSpeakerGate;

  /// Idle wake listening only: the small keyword model sometimes hears
  /// "start assistant" as "stop (the) assistant" (2026-12-01 on the TECNO,
  /// four times in one evening). A stop means nothing while the assistant
  /// is off, so instead of stopping the microphone the last seconds of audio
  /// go to this check (a transcription); true starts the assistant.
  Future<bool> Function(Uint8List wav)? idleStopMayBeStart;

  /// The last 2.5 s of raw microphone audio, for the start check.
  final List<int> _recentAudio = [];
  static const _recentAudioBytes = _sampleRate * 2 * 5 ~/ 2;

  /// [extra] adds phrases while this listening lasts (see
  /// [fallAnswerPhrases]); [onKeyword] then gets that phrase's value.
  Future<void> start({
    required FutureOr<void> Function(String keyword) onKeyword,
    void Function(Object error)? onError,
    FutureOr<void> Function(Uint8List wav)? onUtterance,
    Map<String, String> extra = const {},
  }) async {
    _onUtterance = onUtterance;
    _extra = extra;
    _inUtterance = false;
    _preRoll.clear();
    _utterance.clear();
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

      _stream = _spotter!.createStream(keywords: streamKeywords(extra));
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

    _recentAudio.addAll(bytes);
    if (_recentAudio.length > _recentAudioBytes) {
      _recentAudio.removeRange(0, _recentAudio.length - _recentAudioBytes);
    }
    final level = _levelDb(bytes);
    _segment(bytes, level);
    _trackLevel(level);
    final samples = pcm16LittleEndianToFloat(bytes);
    if (samples.isEmpty) return;
    final gain = _inputGain;
    if (gain > 1.01) {
      for (var index = 0; index < samples.length; index++) {
        samples[index] = (samples[index] * gain).clamp(-1.0, 1.0).toDouble();
      }
    }
    stream.acceptWaveform(samples: samples, sampleRate: _sampleRate);
    while (spotter.isReady(stream)) {
      spotter.decode(stream);
    }
    final heard = spotter.getResult(stream).keyword;
    final keyword = keywordResult(heard, _extra);
    if (keyword == null) {
      if (heard.trim().isNotEmpty) voiceTrace('kws live ignored "$heard"');
      return;
    }
    voiceTrace('kws live heard="$heard" result=$keyword');

    final idleCheck = idleStopMayBeStart;
    if (keyword == 'STOP ASSISTANT' && _extra.isEmpty && idleCheck != null) {
      // Keep listening: a repeated "start assistant" must still be heard.
      final wav = wavFromPcm16(Uint8List.fromList(_recentAudio));
      spotter.reset(stream);
      _recentAudio.clear();
      unawaited(
        idleCheck(wav)
            .then((start) async {
              if (!start || !_recording || !identical(_stream, stream)) return;
              _handlingTrigger = true;
              await stop();
              await Future.sync(() => onKeyword('START ASSISTANT'));
            })
            .catchError((Object _) {}),
      );
      return;
    }

    _handlingTrigger = true;
    final gate = startSpeakerGate;
    if (gate != null && keyword == 'START ASSISTANT' && _extra.isEmpty) {
      final sample = Uint8List.fromList(_recentAudio);
      unawaited(
        gate(sample).then((owner) {
          if (!_recording || !identical(_stream, stream)) return;
          if (owner) {
            unawaited(
              stop().then((_) => Future.sync(() => onKeyword(keyword))),
            );
            return;
          }
          voiceTrace('kws start ignored: not the owner voice');
          spotter.reset(stream);
          _recentAudio.clear();
          _handlingTrigger = false;
        }),
      );
      return;
    }
    unawaited(stop().then((_) => Future.sync(() => onKeyword(keyword))));
  }

  Future<void> stop() async {
    _recording = false;
    _onUtterance = null;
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

  /// A start/stop listener for audio recorded by someone else (the question
  /// recorder), or null before the model is loaded.
  LiveCommandListener? openLiveListener() {
    final spotter = _spotter;
    if (spotter == null || _disposed) return null;
    return _LiveKeywordListener(spotter, spotter.createStream());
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

class _LiveKeywordListener implements LiveCommandListener {
  _LiveKeywordListener(this._spotter, this._stream);

  final sherpa.KeywordSpotter _spotter;
  sherpa.OnlineStream? _stream;

  int _fedBytes = 0;

  @override
  String? feed(Uint8List pcm16) {
    final stream = _stream;
    if (stream == null || pcm16.length < 2) return null;
    _fedBytes += pcm16.length;
    final samples = pcm16LittleEndianToFloat(pcm16);
    stream.acceptWaveform(samples: samples, sampleRate: _sampleRate);
    while (_spotter.isReady(stream)) {
      _spotter.decode(stream);
    }
    final heard = _spotter.getResult(stream).keyword;
    final result = keywordResult(heard, const {});
    if (result == 'START ASSISTANT' || result == 'STOP ASSISTANT') {
      voiceTrace('kws question heard="$heard" result=$result');
      return result;
    }
    return null;
  }

  @override
  void close() {
    if (_stream != null) {
      voiceTrace('kws question listened ${_fedBytes ~/ 32}ms live');
    }
    _stream?.free();
    _stream = null;
  }
}
