import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Enables the debug-only development token bridge and loopback HTTP.
///
/// True in debug builds, and in profile builds compiled for local device
/// testing with `--dart-define=MMDB_LOCAL_DEVICE_TESTING=true` (AOT code with
/// release-class frame timing). Always false in release builds.
const bool localDevelopmentBuild =
    kDebugMode ||
    (kProfileMode && bool.fromEnvironment('MMDB_LOCAL_DEVICE_TESTING'));

class DevelopmentConfig {
  final String accessToken;
  final String signalingUrl;

  const DevelopmentConfig({
    required this.accessToken,
    required this.signalingUrl,
  });
}

class DevelopmentConfigService {
  DevelopmentConfigService._();

  static final DevelopmentConfigService instance = DevelopmentConfigService._();

  static const MethodChannel _channel = MethodChannel(
    'com.mmdbvision.mobile/development_config',
  );
  Future<DevelopmentConfig>? _cached;

  Future<DevelopmentConfig> load() => _cached ??= _load();

  Future<DevelopmentConfig> _load() async {
    if (!localDevelopmentBuild ||
        defaultTargetPlatform != TargetPlatform.android) {
      throw StateError(
        'Runtime development authentication is available only in Android debug builds.',
      );
    }

    final raw = await _channel.invokeMethod<String>('readDevelopmentConfig');
    if (raw == null || raw.length > 16384) {
      throw StateError(
        'Development authentication is not provisioned. Run tools/start_mmdb_dev.ps1.',
      );
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      final token = decoded['accessToken'];
      final signalingUrl = decoded['signalingUrl'];
      if (token is! String ||
          token.isEmpty ||
          token.length > 8192 ||
          signalingUrl is! String) {
        throw const FormatException();
      }
      final uri = Uri.parse(signalingUrl);
      if (!uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https')) {
        throw const FormatException();
      }

      return DevelopmentConfig(accessToken: token, signalingUrl: signalingUrl);
    } catch (_) {
      throw StateError(
        'Development authentication is invalid. Stop the app and rerun tools/start_mmdb_dev.ps1.',
      );
    }
  }
}
