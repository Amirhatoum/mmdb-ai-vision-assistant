import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/auth_service.dart';

String tokenWithExpiration(int expiration) {
  String encode(Map<String, Object> value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

  return '${encode({'alg': 'HS256', 'typ': 'JWT'})}.'
      '${encode({'exp': expiration})}.signature';
}

void main() {
  final now = DateTime.fromMillisecondsSinceEpoch(
    2000000000 * 1000,
    isUtc: true,
  );

  test('creates a bearer header for a non-expired token', () {
    final token = tokenWithExpiration(2000003600);
    final auth = AuthService(accessToken: token, now: () => now);

    expect(auth.authorizationHeader, 'Bearer $token');
  });

  test('rejects an expired token before making a request', () {
    final auth = AuthService(
      accessToken: tokenWithExpiration(1999999999),
      now: () => now,
    );

    expect(
      () => auth.authorizationHeader,
      throwsA(
        isA<AuthenticationException>().having(
          (error) => error.message,
          'message',
          contains('expired'),
        ),
      ),
    );
  });

  test('rejects a missing token with provisioning guidance', () {
    final auth = AuthService(accessToken: '', now: () => now);

    expect(
      () => auth.authorizationHeader,
      throwsA(
        isA<AuthenticationException>().having(
          (error) => error.message,
          'message',
          contains('start_mmdb_dev.ps1'),
        ),
      ),
    );
  });

  test('maps backend token expiration to a relaunch message', () {
    final error = AuthService.responseError(
      '{"error":"access token expired","code":"token_expired"}',
    );

    expect(error.message, contains('expired'));
    expect(error.message, contains('start_mmdb_dev.ps1'));
  });
}
