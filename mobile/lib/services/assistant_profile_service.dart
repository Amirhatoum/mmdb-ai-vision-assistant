import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'development_config_service.dart';

/// One vetted natural voice offered by the server. The provider key never
/// reaches the phone; only ids and display names do.
class NaturalVoiceOption {
  const NaturalVoiceOption({
    required this.id,
    required this.name,
    required this.gender,
  });

  final String id;
  final String name;
  final String gender;

  static NaturalVoiceOption? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final name = value['name'];
    final gender = value['gender'];
    if (id is! String || name is! String || gender is! String) return null;
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id)) return null;
    return NaturalVoiceOption(id: id, name: name, gender: gender);
  }
}

class NaturalVoiceCatalog {
  const NaturalVoiceCatalog({required this.enabled, required this.voices});

  final bool enabled;
  final List<NaturalVoiceOption> voices;
}

/// Account-level assistant voice preferences, stored by the backend.
class AssistantVoiceProfile {
  const AssistantVoiceProfile({
    this.preferredLanguage = 'auto',
    this.genderPreference = 'unspecified',
    this.voiceId = '',
    this.voiceStyle = 'natural',
    this.speechRate = 1.0,
  });

  final String preferredLanguage;

  /// Optional and self-declared: 'female', 'male' or 'unspecified'.
  final String genderPreference;

  /// Empty means automatic (the default paired with [genderPreference]).
  final String voiceId;
  final String voiceStyle;
  final double speechRate;

  AssistantVoiceProfile copyWith({
    String? preferredLanguage,
    String? genderPreference,
    String? voiceId,
    String? voiceStyle,
    double? speechRate,
  }) => AssistantVoiceProfile(
    preferredLanguage: preferredLanguage ?? this.preferredLanguage,
    genderPreference: genderPreference ?? this.genderPreference,
    voiceId: voiceId ?? this.voiceId,
    voiceStyle: voiceStyle ?? this.voiceStyle,
    speechRate: speechRate ?? this.speechRate,
  );

  Map<String, Object> toJson() => {
    'preferredLanguage': preferredLanguage,
    'genderPreference': genderPreference,
    'voiceId': voiceId,
    'voiceStyle': voiceStyle,
    'speechRate': speechRate,
  };

  static AssistantVoiceProfile fromJson(Object? value) {
    if (value is! Map) return const AssistantVoiceProfile();
    String text(String key, String fallback) =>
        value[key] is String ? value[key] as String : fallback;
    final rate = value['speechRate'];
    return AssistantVoiceProfile(
      preferredLanguage: text('preferredLanguage', 'auto'),
      genderPreference: text('genderPreference', 'unspecified'),
      voiceId: text('voiceId', ''),
      voiceStyle: text('voiceStyle', 'natural'),
      speechRate: rate is num ? rate.toDouble().clamp(0.7, 1.2) : 1.0,
    );
  }
}

/// The voice the server will use: the manual choice, else the owner's
/// requested pairing (male profile -> female voice, female -> male,
/// unspecified -> neutral). Mirrors the backend so Settings can name it.
NaturalVoiceOption? effectiveNaturalVoice(
  AssistantVoiceProfile profile,
  List<NaturalVoiceOption> voices,
) {
  if (voices.isEmpty) return null;
  for (final voice in voices) {
    if (voice.id == profile.voiceId) return voice;
  }
  final wanted = switch (profile.genderPreference) {
    'male' => 'female',
    'female' => 'male',
    _ => 'neutral',
  };
  for (final voice in voices) {
    if (voice.gender == wanted) return voice;
  }
  return null;
}

class AssistantProfileService {
  AssistantProfileService({
    http.Client? client,
    AuthService? authService,
    DevelopmentConfigService? developmentConfigService,
  }) : _client = client ?? http.Client(),
       _authService = authService ?? AuthService(),
       _developmentConfigService =
           developmentConfigService ?? DevelopmentConfigService.instance;

  static const String _configuredSignalingUrl = String.fromEnvironment(
    'MMDB_SIGNALING_URL',
  );

  final http.Client _client;
  final AuthService _authService;
  final DevelopmentConfigService _developmentConfigService;

  Future<Uri> _endpoint(String path) async {
    final configured = _configuredSignalingUrl.trim();
    final signaling = configured.isNotEmpty
        ? Uri.parse(configured)
        : Uri.parse((await _developmentConfigService.load()).signalingUrl);
    if (!signaling.hasAuthority ||
        (signaling.scheme != 'https' &&
            signaling.scheme != 'wss' &&
            !localDevelopmentBuild)) {
      throw StateError('Voice settings require a secure backend address.');
    }
    return signaling.resolve(path);
  }

  Future<Map<String, dynamic>> _getJson(String path) async {
    final response = await _client
        .get(
          await _endpoint(path),
          headers: {
            'Authorization': await _authService.authorizationHeaderAsync(),
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 10));
    return _decode(response);
  }

  Map<String, dynamic> _decode(http.Response response) {
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw AuthService.responseError(response.body);
    }
    if (response.statusCode != 200) {
      throw StateError('Voice settings are unavailable right now.');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid voice settings response');
    }
    return decoded;
  }

  Future<NaturalVoiceCatalog> loadVoices() async {
    final payload = await _getJson('/api/v1/voices');
    final raw = payload['voices'];
    return NaturalVoiceCatalog(
      enabled: payload['enabled'] == true,
      voices: [
        if (raw is List)
          for (final item in raw) ?NaturalVoiceOption.fromJson(item),
      ],
    );
  }

  Future<AssistantVoiceProfile> loadProfile() async =>
      AssistantVoiceProfile.fromJson(
        (await _getJson('/api/v1/profile'))['profile'],
      );

  Future<AssistantVoiceProfile> saveProfile(
    AssistantVoiceProfile profile,
  ) async {
    final response = await _client
        .put(
          await _endpoint('/api/v1/profile'),
          headers: {
            'Authorization': await _authService.authorizationHeaderAsync(),
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode(profile.toJson()),
        )
        .timeout(const Duration(seconds: 10));
    return AssistantVoiceProfile.fromJson(_decode(response)['profile']);
  }

  void dispose() => _client.close();
}
