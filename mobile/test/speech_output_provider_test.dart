import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/barge_in_listener.dart';
import 'package:mobile/services/offline_speech_recognizer.dart';
import 'package:mobile/services/speech_output_provider.dart';
import 'package:mobile/services/speech_service.dart';

class _FakeOutputProvider implements SpeechOutputProvider {
  @override
  bool muted = false;
  String? text;
  String? language;
  int stops = 0;

  @override
  Future<void> speak(String message, {String language = 'en'}) async {
    text = message;
    this.language = language;
  }

  @override
  Future<void> setMuted(bool value) async => muted = value;

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> dispose() async {}
}

class _BlockingOutputProvider extends _FakeOutputProvider {
  final Completer<void> _playback = Completer<void>();

  @override
  Future<void> speak(String message, {String language = 'en'}) async {
    await super.speak(message, language: language);
    await _playback.future;
  }

  @override
  Future<void> stop() async {
    await super.stop();
    if (!_playback.isCompleted) _playback.complete();
  }
}

class _FakeBargeInCapture implements BargeInCapture {
  FutureOr<void> Function()? _onSpeechStart;
  FutureOr<void> Function(Uint8List? wav)? _onUtterance;
  bool _active = false;
  int stops = 0;

  @override
  bool get isActive => _active;

  @override
  Future<void> start({
    required FutureOr<void> Function() onSpeechStart,
    required FutureOr<void> Function(Uint8List? wav) onUtterance,
  }) async {
    _active = true;
    _onSpeechStart = onSpeechStart;
    _onUtterance = onUtterance;
  }

  Future<void> speechStarts() async => _onSpeechStart?.call();

  Future<void> utteranceEnds() async =>
      _onUtterance?.call(Uint8List.fromList(List.filled(3244, 1)));

  @override
  Future<void> stop() async {
    stops++;
    _active = false;
  }

  @override
  Future<void> dispose() => stop();
}

class _TranscribingRecognizer extends OfflineSpeechRecognizer {
  _TranscribingRecognizer(this.transcript);

  final String? transcript;

  @override
  Future<String?> transcribeWav(
    List<int> wav, {
    required String language,
    String context = 'question',
    void Function(String status)? onStatus,
  }) async => transcript;

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

class _UnavailableOfflineRecognizer extends OfflineSpeechRecognizer {
  @override
  Future<void> listen({
    required String language,
    String context = 'question',
    required void Function(String transcript) onResult,
    required void Function(String status) onStatus,
    required void Function(String message) onError,
    required Future<void> Function(Object error) onUnavailable,
  }) async {
    await onUnavailable(StateError('local transcription unavailable'));
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

class _StopTrackingRecognizer extends OfflineSpeechRecognizer {
  _StopTrackingRecognizer({this.fail = false});

  final bool fail;
  int stops = 0;

  @override
  Future<void> stop() async {
    stops++;
    if (fail) throw StateError('stop failed');
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  test('one voice setting covers every message, not only answers', () async {
    final local = _FakeOutputProvider();
    final natural = _FakeOutputProvider();
    final service = SpeechService(
      outputProvider: local,
      naturalOutputProvider: natural,
      offlineSpeechRecognizer: _StopTrackingRecognizer(),
      bargeInCapture: _FakeBargeInCapture(),
    )..naturalVoicePreferred = true;

    // Weather, status and sign messages call speak() without choosing a
    // voice; they must use the same natural voice as answers.
    for (final message in [
      'الطقس اليوم مشمس، ٢٤ درجة.',
      'Assistant started.',
      'مخرج طوارئ',
    ]) {
      await service.speak(message, language: 'ar');
      expect(natural.text, message);
    }
    expect(local.text, isNull);
  });

  test('a new message stops the one still playing (no two voices)', () async {
    final local = _BlockingOutputProvider();
    final natural = _BlockingOutputProvider();
    final service = SpeechService(
      outputProvider: local,
      naturalOutputProvider: natural,
      offlineSpeechRecognizer: _StopTrackingRecognizer(),
      bargeInCapture: _FakeBargeInCapture(),
    )..naturalVoicePreferred = true;

    final first = service.speak('first answer', language: 'en');
    await Future<void>.delayed(Duration.zero);
    expect(natural.text, 'first answer');
    final second = service.speak('second answer', language: 'en');
    await first;
    expect(natural.stops, greaterThanOrEqualTo(1));
    expect(local.text, isNull, reason: 'the phone voice never joined');
    await service.stopSpeaking();
    await second;
  });

  test('automatic phone fallback never selects an unrelated locale', () {
    expect(SpeechService.isAutomaticLocaleCandidate('ar_LB'), isTrue);
    expect(SpeechService.isAutomaticLocaleCandidate('en-US'), isTrue);
    expect(SpeechService.isAutomaticLocaleCandidate('fr-FR'), isFalse);
  });

  test('phone TTS prefers Lebanese Arabic and never English for Arabic', () {
    final candidates = FlutterTtsSpeechOutputProvider.languageCandidates(
      'ar-LB',
    );
    expect(candidates.first, 'ar-LB');
    expect(candidates, containsAll(['ar-SA', 'ar-EG', 'ar']));
    expect(candidates.where((locale) => locale.startsWith('en')), isEmpty);
  });

  test(
    'SpeechService delegates output through the provider contract',
    () async {
      final output = _FakeOutputProvider();
      final natural = _FakeOutputProvider();
      final service = SpeechService(
        outputProvider: output,
        naturalOutputProvider: natural,
      );

      await service.speak('مرحبا', language: 'ar');
      expect(output.text, 'مرحبا');
      expect(output.language, 'ar');

      await service.setMuted(true);
      expect(service.muted, isTrue);
      await service.stopSpeaking();
      expect(output.stops, 1);
      expect(natural.stops, 1);
    },
  );

  test(
    'requested answers can use natural speech while warnings stay local',
    () async {
      final local = _FakeOutputProvider();
      final natural = _FakeOutputProvider();
      final service = SpeechService(
        outputProvider: local,
        naturalOutputProvider: natural,
      );

      await service.speak('Hazard ahead', language: 'en');
      expect(local.text, 'Hazard ahead');
      expect(natural.text, isNull);

      await service.speak(
        'A chair is in front of you.',
        language: 'en',
        preferNatural: true,
      );
      expect(natural.text, 'A chair is in front of you.');
    },
  );

  test('voice over playback stops speech at once and forwards Arabic '
      'question', () async {
    final local = _BlockingOutputProvider();
    final bargeIn = _FakeBargeInCapture();
    final interrupted = Completer<String>();
    var detected = false;
    final service = SpeechService(
      outputProvider: local,
      naturalOutputProvider: _FakeOutputProvider(),
      offlineSpeechRecognizer: _TranscribingRecognizer(
        'قدامك كرسي شو مكتوب عالباب',
      ),
      bargeInCapture: bargeIn,
    );

    final speaking = service.speak(
      'قدامك كرسي وعلى اليمين طاولة.',
      language: 'ar',
      onInterruption: interrupted.complete,
      onSpeechDetected: () => detected = true,
    );
    await Future<void>.delayed(Duration.zero);
    expect(bargeIn.isActive, isTrue);

    await bargeIn.speechStarts();
    // Playback stops on detection, before any transcription.
    expect(local.stops, 1);
    expect(detected, isTrue);
    await bargeIn.utteranceEnds();
    await speaking;
    // The echoed start of the answer is dropped; the question remains.
    expect(await interrupted.future, 'شو مكتوب عالباب');
    expect(bargeIn.isActive, isFalse);
  });

  test('stop said over playback is forwarded as a stop command', () async {
    final local = _BlockingOutputProvider();
    final bargeIn = _FakeBargeInCapture();
    final interrupted = Completer<String>();
    final service = SpeechService(
      outputProvider: local,
      naturalOutputProvider: _FakeOutputProvider(),
      offlineSpeechRecognizer: _TranscribingRecognizer('assistant stop'),
      bargeInCapture: bargeIn,
    );
    final speaking = service.speak(
      'I can see a chair ahead.',
      onInterruption: interrupted.complete,
    );
    await Future<void>.delayed(Duration.zero);
    await bargeIn.speechStarts();
    await bargeIn.utteranceEnds();
    await speaking;
    expect(await interrupted.future, 'assistant stop');
  });

  test('a trigger that only heard the answer echo is ignored', () async {
    final bargeIn = _FakeBargeInCapture();
    var interrupted = false;
    final service = SpeechService(
      outputProvider: _BlockingOutputProvider(),
      naturalOutputProvider: _FakeOutputProvider(),
      offlineSpeechRecognizer: _TranscribingRecognizer('a chair ahead'),
      bargeInCapture: bargeIn,
    );
    final speaking = service.speak(
      'I can see a chair ahead.',
      onInterruption: (_) => interrupted = true,
    );
    await Future<void>.delayed(Duration.zero);
    await bargeIn.speechStarts();
    await bargeIn.utteranceEnds();
    await speaking;
    expect(interrupted, isFalse);
  });

  test('Stop button during interruption capture returns promptly', () async {
    final bargeIn = _FakeBargeInCapture();
    final service = SpeechService(
      outputProvider: _BlockingOutputProvider(),
      naturalOutputProvider: _FakeOutputProvider(),
      offlineSpeechRecognizer: _TranscribingRecognizer('what is that'),
      bargeInCapture: bargeIn,
    );
    var interrupted = false;
    final speaking = service.speak(
      'A long answer.',
      onInterruption: (_) => interrupted = true,
    );
    await Future<void>.delayed(Duration.zero);
    await bargeIn.speechStarts();
    await service.stopSpeaking();
    await speaking.timeout(const Duration(seconds: 1));
    expect(interrupted, isFalse);
  });

  test('asynchronous phone fallback failure reaches voice recovery', () async {
    final errors = <String>[];
    final service = SpeechService(
      outputProvider: _FakeOutputProvider(),
      naturalOutputProvider: _FakeOutputProvider(),
      offlineSpeechRecognizer: _UnavailableOfflineRecognizer(),
      phoneSpeechFallback:
          ({
            required language,
            required onQuestion,
            onTranscript,
            onStatus,
            onError,
          }) async {
            throw StateError('microphone busy');
          },
    );

    await service.listen(
      language: 'en',
      onQuestion: (_) {},
      onError: errors.add,
    );

    expect(errors, hasLength(1));
    expect(errors.single, contains('microphone busy'));
  });

  test('explicit phone fallback forwards a recognized wake command', () async {
    final questions = <String>[];
    final offline = _StopTrackingRecognizer();
    final service = SpeechService(
      outputProvider: _FakeOutputProvider(),
      naturalOutputProvider: _FakeOutputProvider(),
      offlineSpeechRecognizer: offline,
      phoneSpeechFallback:
          ({
            required language,
            required onQuestion,
            onTranscript,
            onStatus,
            onError,
          }) async {
            expect(language, 'ar');
            onTranscript?.call('ابدأ المساعد', true);
            onQuestion('ابدأ المساعد');
          },
    );

    await service.listenWithPhoneFallback(
      language: 'ar',
      onQuestion: questions.add,
    );

    expect(questions, ['ابدأ المساعد']);
  });

  test('phone fallback startup is bounded and reports timeout', () async {
    final errors = <String>[];
    final service = SpeechService(
      outputProvider: _FakeOutputProvider(),
      naturalOutputProvider: _FakeOutputProvider(),
      offlineSpeechRecognizer: _StopTrackingRecognizer(),
      phoneFallbackStartupTimeout: const Duration(milliseconds: 10),
      phoneSpeechFallback: ({
        required language,
        required onQuestion,
        onTranscript,
        onStatus,
        onError,
      }) => Completer<void>().future,
    );

    await service.listenWithPhoneFallback(
      language: 'ar',
      onQuestion: (_) {},
      onError: errors.add,
    );

    expect(errors, hasLength(1));
    expect(errors.single.toLowerCase(), contains('timeout'));
  });

  test(
    'stopListening attempts every microphone owner after an error',
    () async {
      final offline = _StopTrackingRecognizer(fail: true);
      final bargeIn = _FakeBargeInCapture();
      final service = SpeechService(
        outputProvider: _FakeOutputProvider(),
        naturalOutputProvider: _FakeOutputProvider(),
        offlineSpeechRecognizer: offline,
        bargeInCapture: bargeIn,
      );

      await expectLater(service.stopListening(), throwsStateError);

      expect(offline.stops, 1);
      expect(bargeIn.stops, 1);
    },
  );
}
