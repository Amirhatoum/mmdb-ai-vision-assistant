import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/offline_speech_recognizer.dart';

void main() {
  test('derives the authenticated transcription API from signaling', () {
    expect(
      OfflineSpeechRecognizer.endpointFromSignaling(
        Uri.parse('https://vision.example/webrtc/offer'),
      ).toString(),
      'https://vision.example/api/v1/transcriptions',
    );
  });

  test('rejects malformed transcription endpoints', () {
    expect(
      () => OfflineSpeechRecognizer.validateEndpoint(
        Uri.parse('file:///tmp/transcription'),
      ),
      throwsStateError,
    );
  });

  test('preserves automatic and Arabic transcription language requests', () {
    expect(OfflineSpeechRecognizer.requestLanguage('auto'), 'auto');
    expect(OfflineSpeechRecognizer.requestLanguage('ar-LB'), 'ar');
    expect(OfflineSpeechRecognizer.requestLanguage('en-US'), 'en');
    expect(OfflineSpeechRecognizer.requestContext('wake'), 'wake');
    expect(OfflineSpeechRecognizer.requestContext('anything else'), 'question');
    expect(OfflineSpeechRecognizer.noSpeechMessage('ar'), contains('كلام'));
  });

  test('spoken turns have a bounded endpoint under steady noise', () {
    expect(
      OfflineSpeechRecognizer.maximumSpeechDuration,
      const Duration(seconds: 12),
    );
  });
}
