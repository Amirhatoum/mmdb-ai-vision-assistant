import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_service.dart';

class SignalingPreflightException implements Exception {
  final String message;

  const SignalingPreflightException(this.message);

  @override
  String toString() => message;
}

class SignalingPreflightService {
  static const int protocolVersion = 1;
  static const int _maximumResponseBytes = 4096;

  final http.Client? client;
  final Duration timeout;

  const SignalingPreflightService({
    this.client,
    this.timeout = const Duration(seconds: 5),
  });

  static Uri endpointFromSignaling(Uri signaling) {
    if (!signaling.hasScheme ||
        !signaling.hasAuthority ||
        (signaling.scheme != 'http' && signaling.scheme != 'https')) {
      throw const SignalingPreflightException(
        'The backend signaling address is invalid.',
      );
    }
    return signaling.resolve('/api/v1/mobile/preflight');
  }

  Future<void> verify({
    required Uri signaling,
    required String authorization,
  }) async {
    final endpoint = endpointFromSignaling(signaling);
    final requestClient = client ?? http.Client();
    late http.Response response;
    try {
      response = await requestClient
          .get(
            endpoint,
            headers: {
              'Accept': 'application/json',
              'Authorization': authorization,
            },
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const SignalingPreflightException(
        'The MMDB backend did not respond. For local Android development, '
        'run tools/start_mmdb_dev.ps1 and try again.',
      );
    } on http.ClientException {
      throw const SignalingPreflightException(
        'The MMDB backend is unreachable. Check the backend address and try again.',
      );
    } finally {
      if (client == null) requestClient.close();
    }

    if (response.bodyBytes.length > _maximumResponseBytes) {
      throw const SignalingPreflightException(
        'The MMDB backend returned an invalid compatibility response.',
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw AuthService.responseError(response.body);
    }
    if (response.statusCode == 404) {
      throw const SignalingPreflightException(
        'The MMDB backend is out of date. Restart it from this project before using the camera.',
      );
    }
    if (response.statusCode != 200) {
      throw SignalingPreflightException(
        'The MMDB backend is not ready (HTTP ${response.statusCode}). Try again shortly.',
      );
    }

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic> ||
          decoded['status'] != 'ready' ||
          decoded['service'] != 'mmdb-backend' ||
          decoded['signalingProtocol'] != protocolVersion ||
          decoded['dataChannelProtocol'] != protocolVersion) {
        throw const FormatException();
      }
    } catch (_) {
      throw const SignalingPreflightException(
        'The MMDB backend is incompatible with this app. Restart both from the same project version.',
      );
    }
  }
}
