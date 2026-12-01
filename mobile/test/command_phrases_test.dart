import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/command_phrases.dart';
import 'package:mobile/services/keyword_activation_service.dart';
import 'package:mobile/services/voice_command_processor.dart';

/// The keyword model is downloaded, not kept in Git (GitHub checks use an
/// empty placeholder): without it these vocabulary checks are skipped.
final bool _keywordModelMissing = () {
  final file = File(
    'assets/models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/tokens.txt',
  );
  return !file.existsSync() || file.lengthSync() == 0;
}();

void main() {
  test('about 100 start and stop phrases, English and Arabic', () {
    expect(commandPhrases.length, greaterThanOrEqualTo(100));
    expect(englishStartPhrases.length, greaterThanOrEqualTo(30));
    expect(englishStopPhrases.length, greaterThanOrEqualTo(30));
    expect(arabicStartPhrases.length, greaterThanOrEqualTo(15));
    expect(arabicStopPhrases.length, greaterThanOrEqualTo(15));
    for (final entry in commandPhrases.entries) {
      expect(
        entry.value,
        anyOf('START ASSISTANT', 'STOP ASSISTANT'),
        reason: entry.key,
      );
    }
  });

  test(
    'every token exists in the keyword model',
    skip: _keywordModelMissing,
    () async {
      final vocabulary =
          (await File(
                'assets/models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/tokens.txt',
              ).readAsString())
              .split('\n')
              .where((line) => line.trim().isNotEmpty)
              .map((line) => line.split(' ').first)
              .toSet();
      for (final phrase in commandPhrases.keys) {
        for (final token in phrase.split(' ')) {
          expect(vocabulary, contains(token), reason: phrase);
        }
      }
    },
  );

  test('what the spotter reports maps to start or stop', () {
    expect(keywordResult('TURN OFF THE ASSISTANT', const {}), 'STOP ASSISTANT');
    expect(keywordResult('HEY ASSISTANT', const {}), 'START ASSISTANT');
    expect(keywordResult('TAFFI EL MUSAAED', const {}), 'STOP ASSISTANT');
    expect(keywordResult('SHAGHEL EL MUSAAED', const {}), 'START ASSISTANT');
    expect(keywordResult('DAWWER EL MUSAAED', const {}), 'START ASSISTANT');
    expect(keywordResult('KHALAS YA MUSAAED', const {}), 'STOP ASSISTANT');
    expect(keywordResult('WHAT IS IN FRONT OF ME', const {}), isNull);
  });

  test('every stream listens for every start and stop phrase', () async {
    // Without extra phrases a stream uses the model's phrase file, which
    // must hold exactly the start/stop library.
    expect(streamKeywords(const {}), '');
    final phraseFile = File(
      'assets/models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/keywords-mmdb.txt',
    );
    if (phraseFile.existsSync() && phraseFile.lengthSync() > 0) {
      final file = (await phraseFile.readAsString())
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .toSet();
      expect(file, commandPhrases.keys.toSet());
    }
    // With extra phrases the start/stop library is listed again.
    for (final extra in [
      interruptPhrases,
      fallAnswerPhrases,
      consentAnswerPhrases,
    ]) {
      final keywords = streamKeywords(extra).split('/').toSet();
      expect(keywords.containsAll(commandPhrases.keys), isTrue);
      expect(keywords.containsAll(extra.keys), isTrue);
    }
  });

  test('Arabic start heard by Whisper on the TECNO', () {
    expect(
      VoiceCommandProcessor.controlCommand('دور المساعد'),
      VoiceCommandAction.startAssistant,
    );
    expect(
      VoiceCommandProcessor.controlCommand('أبدأ المساعد'),
      VoiceCommandAction.startAssistant,
    );
    // "Search for" (دوّر على) without the assistant word does nothing.
    expect(VoiceCommandProcessor.controlCommand('دور على المفاتيح'), isNull);
  });

  test('a stop heard while idle is rechecked as English text', () {
    // Whisper's text for the misheard audio decides (keyword service
    // idleStopMayBeStart): only a start phrase starts the assistant.
    expect(
      VoiceCommandProcessor.controlCommand('Start the assistant.'),
      VoiceCommandAction.startAssistant,
    );
    expect(
      VoiceCommandProcessor.controlCommand('Start assistant'),
      VoiceCommandAction.startAssistant,
    );
    expect(
      VoiceCommandProcessor.controlCommand('Stop the assistant.'),
      isNot(VoiceCommandAction.startAssistant),
    );
  });
}
