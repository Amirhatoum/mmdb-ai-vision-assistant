import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/services/account_service.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/caregiver_live_service.dart';
import 'package:mobile/services/location_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedLocation extends LocationService {
  int calls = 0;

  @override
  Future<DeviceLocation> getCurrentLocation() async {
    calls++;
    return DeviceLocation(
      latitude: 33.8938,
      longitude: 35.5018,
      accuracyMeters: 9,
      recordedAt: DateTime.now().toUtc(),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final accounts = AccountService.instance;
  late List<http.Request> requests;
  late Map<String, http.Response Function(http.Request)> routes;

  Future<void> reset([Map<String, Object> stored = const {}]) async {
    SharedPreferences.setMockInitialValues(stored);
    await accounts.signOutLocallyForTest();
    requests = [];
    routes = {};
    accounts.serverBaseOverride = () async =>
        Uri.parse('http://server.test:8080');
    accounts.client = MockClient((request) async {
      requests.add(request);
      final handler = routes['${request.method} ${request.url.path}'];
      if (handler == null) return http.Response('{"error":"not found"}', 404);
      return handler(request);
    });
  }

  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  test(
    'no account and no explicit developer choice means no credentials',
    () async {
      await reset();
      expect(accounts.mode, AuthMode.none);
      await expectLater(
        AuthService().authorizationHeaderAsync(),
        throwsA(
          isA<AuthenticationException>().having(
            (e) => e.message,
            'message',
            contains('Sign in'),
          ),
        ),
      );
    },
  );

  test(
    'sign-in stores the account and its token is used for requests',
    () async {
      await reset();
      routes['POST /api/v1/auth/login'] = (request) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['client'], 'mobile');
        expect(request.headers['authorization'], isNull);
        return json({
          'accessToken': 'account-token',
          'userId': '33333333-3333-4333-8333-333333333333',
          'role': 'user',
          'expiresAt': DateTime.now()
              .toUtc()
              .add(const Duration(hours: 12))
              .toIso8601String(),
        });
      };
      routes['GET /api/v1/account'] = (_) => json({
        'account': {'email': 'rana@example.com', 'displayName': 'Rana'},
      });
      final outcome = await accounts.signIn(
        'Rana@example.com',
        'correct horse 1',
      );
      expect(outcome.account.role, 'user');
      expect(accounts.mode, AuthMode.account);
      expect(
        await AuthService().authorizationHeaderAsync(),
        'Bearer account-token',
      );
      final stored = (await SharedPreferences.getInstance()).getString(
        'mmdb.account.v1',
      );
      expect(stored, contains('account-token'));
    },
  );

  test('a 401 from the server ends the local session', () async {
    await reset();
    routes['POST /api/v1/auth/login'] = (_) => json({
      'accessToken': 'old-token',
      'userId': '33333333-3333-4333-8333-333333333333',
      'role': 'user',
      'expiresAt': DateTime.now()
          .toUtc()
          .add(const Duration(hours: 12))
          .toIso8601String(),
    });
    routes['GET /api/v1/account/links'] = (_) =>
        json({'error': 'session has ended', 'code': 'session_ended'}, 401);
    await accounts.signIn('rana@example.com', 'correct horse 1');
    await expectLater(accounts.links(), throwsA(isA<AccountException>()));
    expect(accounts.mode, AuthMode.none);
  });

  test('tokens close to expiry are refreshed before use', () async {
    await reset();
    routes['POST /api/v1/auth/login'] = (_) => json({
      'accessToken': 'expiring-token',
      'userId': '33333333-3333-4333-8333-333333333333',
      'role': 'user',
      'expiresAt': DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 30))
          .toIso8601String(),
    });
    routes['POST /api/v1/account/refresh'] = (request) {
      expect(request.headers['authorization'], 'Bearer expiring-token');
      return json({
        'accessToken': 'fresh-token',
        'expiresAt': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 12))
            .toIso8601String(),
      });
    };
    await accounts.signIn('rana@example.com', 'correct horse 1');
    expect(await accounts.accessToken(), 'fresh-token');
  });

  test('sign-out tells the server and forgets the token', () async {
    await reset();
    routes['POST /api/v1/auth/login'] = (_) => json({
      'accessToken': 'token-to-end',
      'userId': '33333333-3333-4333-8333-333333333333',
      'role': 'user',
      'expiresAt': DateTime.now()
          .toUtc()
          .add(const Duration(hours: 12))
          .toIso8601String(),
    });
    routes['POST /api/v1/auth/logout'] = (_) => json({'signedOut': true});
    await accounts.signIn('rana@example.com', 'correct horse 1');
    await accounts.signOut();
    expect(accounts.mode, AuthMode.none);
    expect(requests.last.url.path, '/api/v1/auth/logout');
    expect(requests.last.headers['authorization'], 'Bearer token-to-end');
    expect(
      (await SharedPreferences.getInstance()).getString('mmdb.account.v1'),
      isNull,
    );
  });

  test(
    'location is sent only when a caregiver was given that permission',
    () async {
      await reset();
      routes['POST /api/v1/auth/login'] = (_) => json({
        'accessToken': 'token',
        'userId': '33333333-3333-4333-8333-333333333333',
        'role': 'user',
        'expiresAt': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 12))
            .toIso8601String(),
      });
      var shareLocation = false;
      routes['POST /api/v1/account/presence'] = (request) {
        expect(jsonDecode(request.body), {'assistantActive': true});
        return json({
          'recordedAt': 'now',
          'call': {'id': 'c1', 'caregiverName': 'Ameer', 'state': 'ringing'},
        });
      };
      routes['GET /api/v1/account/links'] = (_) => json({
        'links': [
          {
            'id': 'l1',
            'caregiverName': 'Ameer',
            'status': 'active',
            'shareLocation': shareLocation,
            'allowCalls': true,
          },
        ],
      });
      routes['POST /api/v1/account/location'] = (_) => json({'sharing': true});
      await accounts.signIn('rana@example.com', 'correct horse 1');

      final location = _FixedLocation();
      final live = CaregiverLiveService(location: location)
        ..assistantActive = true;
      final calls = <IncomingCall>[];
      live.onIncomingCall = calls.add;
      await live.tick();
      expect(location.calls, 0);
      expect(
        requests.where((r) => r.url.path == '/api/v1/account/location'),
        isEmpty,
      );
      expect(calls.single.caregiverName, 'Ameer');

      shareLocation = true;
      live.linksChanged();
      await live.tick();
      expect(location.calls, 1);
      final sent = requests.lastWhere(
        (r) => r.url.path == '/api/v1/account/location',
      );
      expect(jsonDecode(sent.body), {
        'latitude': 33.8938,
        'longitude': 35.5018,
        'accuracyM': 9.0,
      });
      // The same ringing call is announced only once.
      expect(calls, hasLength(1));
    },
  );
}
