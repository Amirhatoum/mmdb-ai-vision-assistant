import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/screens/link_caregiver_screen.dart';
import 'package:mobile/services/account_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('invitation code parsing', () {
    test('typed, lower case, with or without the dash', () {
      expect(parseInvitationCode('abcd-2345'), 'ABCD-2345');
      expect(parseInvitationCode('ABCD2345'), 'ABCD-2345');
      expect(parseInvitationCode(' ab cd 23 45 '), 'ABCD-2345');
    });

    test('spoken letters, number words and Arabic-Indic digits', () {
      expect(
        parseInvitationCode('A B C D dash two three four five'),
        'ABCD-2345',
      );
      expect(parseInvitationCode('k p q r ٢٣٤٥'), 'KPQR-2345');
      expect(parseInvitationCode('tee why ex zed 6 7 8 9'), 'TYXZ-6789');
    });

    test('wrong length is rejected', () {
      expect(parseInvitationCode('ABC-123'), isNull);
      expect(parseInvitationCode('ABCD-23456'), isNull);
      expect(parseInvitationCode(''), isNull);
    });

    test('spelled for speech in two groups', () {
      expect(spellInvitationCode('ABCD-2345'), 'A B C D، 2 3 4 5');
    });
  });

  group('link screen against a fake server', () {
    final accounts = AccountService.instance;
    late List<http.Request> requests;
    late List<Map<String, Object?>> links;

    http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await accounts.signOutLocallyForTest();
      requests = [];
      links = [];
      accounts.serverBaseOverride = () async =>
          Uri.parse('http://server.test:8080');
      accounts.client = MockClient((request) async {
        requests.add(request);
        final route = '${request.method} ${request.url.path}';
        switch (route) {
          case 'POST /api/v1/auth/login':
            return json({
              'accessToken': 'token',
              'userId': '33333333-3333-4333-8333-333333333333',
              'role': 'user',
              'expiresAt': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 12))
                  .toIso8601String(),
            });
          case 'GET /api/v1/account/links':
            return json({'links': links});
          case 'POST /api/v1/account/links/redeem':
            final code = jsonDecode(request.body)['code'];
            if (code != 'WXYZ-2345') {
              return json({
                'error': 'invitation code is invalid or expired',
              }, 404);
            }
            links = [
              {
                'id': 'l1',
                'caregiverName': 'Maya',
                'caregiverEmail': 'maya@example.com',
                'status': 'pending',
                'initiatedBy': 'caregiver',
              },
            ];
            return json({'linkId': 'l1', 'status': 'pending'});
          case 'PUT /api/v1/account/links/l1/permissions':
            links = [
              {
                ...links.single,
                'status': 'active',
                ...(jsonDecode(request.body) as Map<String, Object?>),
              },
            ];
            return json({'status': 'active'});
          case 'POST /api/v1/account/links/l1/reject':
            links = [];
            return json({'status': 'rejected'});
        }
        return json({'error': 'not found'}, 404);
      });
      await accounts.signIn('rana@example.com', 'correct horse 1');
    });

    Future<void> settle(WidgetTester tester) async {
      // The account service awaits platform storage, which only completes
      // outside the fake clock.
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<List<String>> pump(WidgetTester tester) async {
      final spoken = <String>[];
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: LinkCaregiverScreen(
            arabic: false,
            speak: (message) async => spoken.add(message),
            onLinksChanged: () {},
          ),
        ),
      );
      await settle(tester);
      return spoken;
    }

    testWidgets('wrong code explains itself; right code asks for approval '
        'and approving sends only the chosen permissions', (tester) async {
      final spoken = await pump(tester);
      expect(find.text('Link a caregiver'), findsOneWidget);
      expect(find.text('No caregiver is linked yet.'), findsOneWidget);
      // The primary path is one button; the caregiver-code box is a
      // secondary, collapsed option.
      expect(find.text('Create invitation code'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      final other = find.text("Other option: I have a caregiver's code");
      await tester.ensureVisible(other);
      await tester.tap(other);
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);

      await tester.enterText(find.byType(TextField), 'aaaa-bbbb');
      await tester.ensureVisible(find.text('Link'));
      await tester.tap(find.text('Link'));
      await settle(tester);
      expect(spoken.last, contains('wrong or has expired'));

      await tester.enterText(find.byType(TextField), 'wxyz 2345');
      await tester.ensureVisible(find.text('Link'));
      await tester.tap(find.text('Link'));
      await settle(tester);

      // The approval page names the account and suggests SOS only.
      expect(find.text('Link request'), findsOneWidget);
      expect(find.text('maya@example.com'), findsWidgets);
      expect(spoken.last, contains('asked to be your caregiver'));
      await tester.ensureVisible(find.text('Approve'));
      await tester.tap(find.text('Approve'));
      await settle(tester);

      final put = requests.lastWhere((r) => r.method == 'PUT');
      expect(jsonDecode(put.body), {
        'shareLocation': false,
        'liveLocation': false,
        'sosAlerts': true,
        'allowCalls': false,
        'shareMemories': false,
        'sharePhotos': false,
        'showActivity': false,
        'shareCamera': false,
      });
      expect(spoken.last, 'Linked. Maya is now your caregiver.');
      expect(find.text('Can see: emergency alerts'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a pending request can be rejected', (tester) async {
      links = [
        {
          'id': 'l1',
          'caregiverName': 'Omar',
          'caregiverEmail': 'omar@example.com',
          'status': 'pending',
        },
      ];
      final spoken = await pump(tester);
      expect(spoken.first, contains('Omar asked to be your caregiver'));
      await tester.tap(find.text('Review request'));
      await settle(tester);
      await tester.ensureVisible(find.text('Reject'));
      await tester.tap(find.text('Reject'));
      await settle(tester);
      expect(
        requests.where((r) => r.url.path.endsWith('/l1/reject')),
        hasLength(1),
      );
      expect(requests.where((r) => r.method == 'PUT'), isEmpty);
      expect(spoken.last, contains('rejected Omar'));
      await tester.pumpWidget(const SizedBox());
    });
  });
}
