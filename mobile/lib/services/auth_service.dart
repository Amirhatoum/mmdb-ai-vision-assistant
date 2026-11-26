import 'dart:convert';

import 'account_service.dart';
import 'development_config_service.dart';

class AuthenticationException implements Exception {
  final String message;

  const AuthenticationException(this.message);

  @override
  String toString() => message;
}

class AuthService {
  final String _accessToken;
  final DateTime Function() _now;
  final DevelopmentConfigService _developmentConfigService;

  AuthService({
    String? accessToken,
    DateTime Function()? now,
    DevelopmentConfigService? developmentConfigService,
  }) : _accessToken = accessToken ?? '',
       _now = now ?? DateTime.now,
       _developmentConfigService =
           developmentConfigService ?? DevelopmentConfigService.instance;

  String get authorizationHeader => _authorizationHeaderFor(_accessToken);

  /// Uses, in order: an explicitly configured token, the signed-in MMDB
  /// account, or (only if the person chose it in a test build) the developer
  /// session. There is no silent fallback to a shared identity.
  Future<String> authorizationHeaderAsync() async {
    final configured = _accessToken.trim();
    if (configured.isNotEmpty) return _authorizationHeaderFor(configured);
    final accounts = AccountService.instance;
    await accounts.load();
    switch (accounts.mode) {
      case AuthMode.account:
        try {
          return 'Bearer ${await accounts.accessToken()}';
        } on AccountException catch (error) {
          throw AuthenticationException(error.message);
        }
      case AuthMode.development:
        final development = await _developmentConfigService.load();
        return _authorizationHeaderFor(development.accessToken);
      case AuthMode.none:
        throw const AuthenticationException(
          'Sign in to your MMDB account to continue.',
        );
    }
  }

  String _authorizationHeaderFor(String value) {
    final token = value.trim();
    if (token.isEmpty) {
      throw const AuthenticationException(
        'Development authentication is not configured. '
        'Launch MMDB Vision with tools/start_mmdb_dev.ps1.',
      );
    }
    if (token.length > 8192) {
      throw const AuthenticationException('The access token is invalid.');
    }

    final expiresAt = _readExpiration(token);
    if (!expiresAt.isAfter(_now().toUtc())) {
      throw const AuthenticationException(
        'The development session has expired. '
        'Stop Flutter and run tools/start_mmdb_dev.ps1 again.',
      );
    }

    return 'Bearer $token';
  }

  static DateTime _readExpiration(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3 || parts.any((part) => part.isEmpty)) {
        throw const FormatException();
      }

      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final expiration = payload is Map<String, dynamic>
          ? payload['exp']
          : null;
      if (expiration is! num || !expiration.isFinite) {
        throw const FormatException();
      }

      return DateTime.fromMillisecondsSinceEpoch(
        expiration.toInt() * 1000,
        isUtc: true,
      );
    } catch (_) {
      throw const AuthenticationException('The access token is invalid.');
    }
  }

  static AuthenticationException responseError(String responseBody) {
    try {
      final payload = jsonDecode(responseBody);
      if (payload is Map<String, dynamic> &&
          payload['code'] == 'token_expired') {
        return const AuthenticationException(
          'The development session has expired. '
          'Stop Flutter and run tools/start_mmdb_dev.ps1 again.',
        );
      }
    } catch (_) {
      // Authentication failures are intentionally reported without echoing an
      // untrusted server response into the UI.
    }

    return const AuthenticationException(
      'Authentication was rejected. Check that Flutter and Go use the same '
      'MMDB_JWT_SECRET, issuer, and audience, then relaunch Flutter.',
    );
  }
}
