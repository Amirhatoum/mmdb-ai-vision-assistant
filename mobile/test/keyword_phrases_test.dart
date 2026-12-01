import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/command_phrases.dart';
import 'package:mobile/services/keyword_activation_service.dart';

/// The keyword model is downloaded, not kept in Git (GitHub checks use an
/// empty placeholder): without it these vocabulary checks are skipped.
final bool _keywordModelMissing = () {
  final file = File(
    'assets/models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/tokens.txt',
  );
  return !file.existsSync() || file.lengthSync() == 0;
}();

void main() {
  test('phrase tokens read back as the words the spotter reports', () {
    expect(keywordText('▁HELP ▁ME'), 'HELP ME');
    expect(keywordText('▁I ▁A M ▁OKAY'), 'I AM OKAY');
    expect(keywordText('▁AN A ▁ M NE E H'), 'ANA MNEEH');
  });

  test('fall answers map to ok and help', () {
    expect(keywordResult('I AM OKAY', fallAnswerPhrases), 'ok');
    expect(keywordResult(' im fine ', fallAnswerPhrases), 'ok');
    expect(keywordResult('HELP ME', fallAnswerPhrases), 'help');
    expect(keywordResult('SAEDOONI', fallAnswerPhrases), 'help');
  });

  test('Arabic stop phrases mean stop assistant; built-ins still work', () {
    expect(
      keywordResult('TAFFI EL MUSAAED', arabicStopPhrases),
      'STOP ASSISTANT',
    );
    expect(keywordResult('STOP ASSISTANT', const {}), 'STOP ASSISTANT');
    expect(
      keywordResult('START ASSISTANT', interruptPhrases),
      'START ASSISTANT',
    );
    expect(keywordResult('WAIT', interruptPhrases), 'STOP');
    expect(keywordResult('HELLO WORLD', interruptPhrases), isNull);
    expect(keywordResult('HELP', const {}), isNull);
  });

  test(
    'every phrase token is in the model vocabulary',
    skip: _keywordModelMissing,
    () async {
      final tokens = (await _tokens()).toSet();
      for (final phrase in {
        ...interruptPhrases.keys,
        ...arabicStopPhrases.keys,
        ...fallAnswerPhrases.keys,
        ...consentAnswerPhrases.keys,
      }) {
        for (final token in phrase.split(' ')) {
          expect(tokens, contains(token), reason: phrase);
        }
      }
    },
  );
}

Future<List<String>> _tokens() async {
  final file = await File(
    'assets/models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/tokens.txt',
  ).readAsString();
  return file
      .split('\n')
      .where((line) => line.trim().isNotEmpty)
      .map((line) => line.split(' ').first)
      .toList();
}
