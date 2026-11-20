import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/signaling_preflight_service.dart';

void main() {
  const signaling = 'http://127.0.0.1:8080/webrtc/offer?ignored=true';

  test(
    'derives and validates the authenticated compatibility endpoint',
    () async {
      final service = SignalingPreflightService(
        client: MockClient((request) async {
          expect(
            request.url.toString(),
            'http://127.0.0.1:8080/api/v1/mobile/preflight',
          );
          expect(request.headers['Authorization'], 'Bearer test-token');
          return http.Response(
            jsonEncode({
              'status': 'ready',
              'service': 'mmdb-backend',
              'signalingProtocol': 1,
              'dataChannelProtocol': 1,
            }),
            200,
          );
        }),
      );

      await service.verify(
        signaling: Uri.parse(signaling),
        authorization: 'Bearer test-token',
      );
    },
  );

  test('rejects an older backend before camera startup', () async {
    final service = SignalingPreflightService(
      client: MockClient((_) async => http.Response('not found', 404)),
    );

    await expectLater(
      service.verify(
        signaling: Uri.parse(signaling),
        authorization: 'Bearer test-token',
      ),
      throwsA(
        isA<SignalingPreflightException>().having(
          (error) => error.message,
          'message',
          contains('out of date'),
        ),
      ),
    );
  });

  test('maps rejected authentication without echoing the response', () async {
    final service = SignalingPreflightService(
      client: MockClient(
        (_) async => http.Response('{"error":"private upstream detail"}', 401),
      ),
    );

    await expectLater(
      service.verify(
        signaling: Uri.parse(signaling),
        authorization: 'Bearer test-token',
      ),
      throwsA(
        isA<AuthenticationException>().having(
          (error) => error.message,
          'message',
          isNot(contains('private upstream detail')),
        ),
      ),
    );
  });

  test('rejects malformed protocol metadata', () async {
    final service = SignalingPreflightService(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'status': 'ready',
            'service': 'mmdb-backend',
            'signalingProtocol': 2,
            'dataChannelProtocol': 1,
          }),
          200,
        ),
      ),
    );

    await expectLater(
      service.verify(
        signaling: Uri.parse(signaling),
        authorization: 'Bearer test-token',
      ),
      throwsA(isA<SignalingPreflightException>()),
    );
  });

  test('bounds the compatibility response', () async {
    final service = SignalingPreflightService(
      client: MockClient((_) async => http.Response('x' * 4097, 200)),
    );

    await expectLater(
      service.verify(
        signaling: Uri.parse(signaling),
        authorization: 'Bearer test-token',
      ),
      throwsA(isA<SignalingPreflightException>()),
    );
  });
}
