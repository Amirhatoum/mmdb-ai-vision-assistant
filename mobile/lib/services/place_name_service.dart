import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'development_config_service.dart';

/// Asks the backend for a spoken place name ("You are near Hamra Street, in
/// Hamra, Beirut.") instead of reading out coordinates. Returns null when no
/// name is available; the caller then says the position is unknown by name.
class PlaceNameService {
  PlaceNameService({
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

  Future<String?> spokenPlace({
    required double latitude,
    required double longitude,
    required double accuracyMeters,
    required String language,
  }) async {
    final configured = _configuredSignalingUrl.trim();
    final signaling = configured.isNotEmpty
        ? Uri.parse(configured)
        : Uri.parse((await _developmentConfigService.load()).signalingUrl);
    if (!signaling.hasAuthority) return null;
    final uri = signaling
        .resolve('/api/v1/location/name')
        .replace(
          queryParameters: {
            'lat': latitude.toStringAsFixed(5),
            'lon': longitude.toStringAsFixed(5),
            'acc': accuracyMeters.toStringAsFixed(0),
            'lang': language == 'ar' ? 'ar' : 'en',
          },
        );
    final response = await _client
        .get(
          uri,
          headers: {
            'Authorization': await _authService.authorizationHeaderAsync(),
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map || decoded['spoken'] is! String) return null;
    final spoken = (decoded['spoken'] as String).trim();
    return spoken.isEmpty ? null : spoken;
  }
}
