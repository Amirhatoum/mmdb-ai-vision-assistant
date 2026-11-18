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
}
