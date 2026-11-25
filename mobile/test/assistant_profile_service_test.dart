import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/services/assistant_profile_service.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/development_config_service.dart';

const voices = [
  NaturalVoiceOption(id: 'femaleVoice', name: 'Matilda', gender: 'female'),
  NaturalVoiceOption(id: 'maleVoice', name: 'Brian', gender: 'male'),
  NaturalVoiceOption(id: 'neutralVoice', name: 'River', gender: 'neutral'),
  NaturalVoiceOption(id: 'maleVoice2', name: 'Daniel', gender: 'male'),
];

class _FakeAuth implements AuthService {
  @override
  Future<String> authorizationHeaderAsync() async => 'Bearer test';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConfig implements DevelopmentConfigService {
  @override
  Future<DevelopmentConfig> load() async => const DevelopmentConfig(
    accessToken: 'test',
    signalingUrl: 'http://127.0.0.1:8080/webrtc/offer',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('male profile defaults to a female voice and female to male', () {
    expect(
      effectiveNaturalVoice(
        const AssistantVoiceProfile(genderPreference: 'male'),
        voices,
      )?.name,
      'Matilda',
    );
    expect(
      effectiveNaturalVoice(
        const AssistantVoiceProfile(genderPreference: 'female'),
        voices,
      )?.name,
      'Brian',
    );
    expect(
      effectiveNaturalVoice(const AssistantVoiceProfile(), voices)?.name,
      'River',
    );
  });

  test('manual voice overrides the gender default for any user', () {
    expect(
      effectiveNaturalVoice(
        const AssistantVoiceProfile(
          genderPreference: 'male',
          voiceId: 'maleVoice2',
        ),
        voices,
      )?.name,
      'Daniel',
    );
  });

  test('profile JSON is clamped and defaults are safe', () {
    final profile = AssistantVoiceProfile.fromJson({
      'genderPreference': 'female',
      'speechRate': 3,
    });
    expect(profile.genderPreference, 'female');
    expect(profile.speechRate, 1.2);
    expect(AssistantVoiceProfile.fromJson(null).voiceId, '');
  });

  test('voices and profile are loaded and saved with authorization', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path == '/api/v1/voices') {
        return http.Response(
          jsonEncode({
            'enabled': true,
            'voices': [
              {'id': 'femaleVoice', 'name': 'Matilda', 'gender': 'female'},
              {'id': 'bad id', 'name': 'X', 'gender': 'male'},
            ],
          }),
          200,
        );
      }
      final body = request.method == 'PUT'
          ? jsonDecode(request.body)
          : {'genderPreference': 'male'};
      return http.Response(jsonEncode({'profile': body}), 200);
    });
    final service = AssistantProfileService(
      client: client,
      authService: _FakeAuth(),
      developmentConfigService: _FakeConfig(),
    );
    final catalog = await service.loadVoices();
    expect(catalog.enabled, isTrue);
    expect(catalog.voices.map((voice) => voice.name), ['Matilda']);
    expect((await service.loadProfile()).genderPreference, 'male');
    final saved = await service.saveProfile(
      const AssistantVoiceProfile(voiceId: 'femaleVoice', speechRate: 0.9),
    );
    expect(saved.voiceId, 'femaleVoice');
    expect(
      requests.every((r) => r.headers['Authorization'] == 'Bearer test'),
      isTrue,
    );
  });
}
