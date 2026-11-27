import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/natural_speech_output_provider.dart';

class _FakeAudioPlayer implements SpeechAudioPlayer {
  Uint8List? audio;
  int stops = 0;
  bool disposed = false;

  @override
  Future<void> play(Uint8List audio) async => this.audio = audio;

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> dispose() async => disposed = true;
}

String _validToken() {
  final header = base64Url.encode(utf8.encode('{}')).replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode('{"exp":4102444800}'))
      .replaceAll('=', '');
  return '$header.$payload.signature';
}

void main() {
  test('long answers are split at sentence ends, never over the limit', () {
    final sentence = 'هيدا جملة طويلة شوي عن الشي اللي قدامك. ';
    final long = List.filled(40, sentence).join();
    final chunks = ElevenLabsSpeechOutputProvider.chunksForSpeech(long);
    expect(chunks.length, greaterThan(1));
    for (final chunk in chunks) {
      expect(chunk.runes.length, lessThanOrEqualTo(600));
      expect(chunk.endsWith('.'), isTrue);
    }
    expect(chunks.join(' ').replaceAll(' ', ''), long.replaceAll(' ', ''));
    expect(ElevenLabsSpeechOutputProvider.chunksForSpeech('Short.'), [
      'Short.',
    ]);
  });

  test('derives the protected speech API from the signaling URL', () {
    expect(
      ElevenLabsSpeechOutputProvider.endpointFromSignaling(
        Uri.parse('https://vision.example/webrtc/offer?old=true'),
      ).toString(),
      'https://vision.example/api/v1/speech',
    );
  });

  test('sends authenticated text and plays returned audio', () async {
    final player = _FakeAudioPlayer();
    final client = MockClient((request) async {
      expect(request.url.toString(), 'https://vision.example/api/v1/speech');
      expect(request.headers['Authorization'], 'Bearer ${_validToken()}');
      expect(jsonDecode(request.body), {'text': 'مرحبا', 'language': 'ar'});
      return http.Response.bytes(
        [1, 2, 3, 4],
        200,
        headers: {'content-type': 'audio/mpeg'},
      );
    });
    final provider = ElevenLabsSpeechOutputProvider(
      client: client,
      player: player,
      authService: AuthService(accessToken: _validToken()),
      endpoint: Uri.parse('https://vision.example/api/v1/speech'),
    );

    await provider.speak('مرحبا', language: 'ar-LB');
    expect(player.audio, Uint8List.fromList([1, 2, 3, 4]));
    await provider.stop();
    expect(player.stops, 1);
    await provider.dispose();
    expect(player.disposed, isTrue);
  });

  test(
    'a player error after playback began never asks for a fallback',
    () async {
      final client = MockClient(
        (request) async => http.Response.bytes(
          [1, 2, 3],
          200,
          headers: {'content-type': 'audio/mpeg'},
        ),
      );
      final provider = ElevenLabsSpeechOutputProvider(
        client: client,
        player: _FailingAudioPlayer(),
        authService: AuthService(accessToken: _validToken()),
        endpoint: Uri.parse('https://vision.example/api/v1/speech'),
      );
      // Completing normally means SpeechService does not repeat the answer
      // with the phone voice.
      await provider.speak('Hello', language: 'en');
    },
  );
}

class _FailingAudioPlayer extends _FakeAudioPlayer {
  @override
  Future<void> play(Uint8List audio) async {
    this.audio = audio;
    throw StateError('MEDIA_ERROR after playback');
  }
}
