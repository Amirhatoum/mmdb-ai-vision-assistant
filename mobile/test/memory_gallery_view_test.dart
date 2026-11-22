import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/screens/memory_gallery_view.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/memory_gallery_service.dart';

String _token() {
  String encode(Map<String, Object> value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${encode({'alg': 'HS256'})}.${encode({'exp': 2000003600})}.signature';
}

MemoryGalleryService _service(MockClient client) => MemoryGalleryService(
  authService: AuthService(
    accessToken: _token(),
    now: () =>
        DateTime.fromMillisecondsSinceEpoch(2000000000 * 1000, isUtc: true),
  ),
  apiRoot: Uri.parse('https://example.test/api/v1/'),
  client: client,
);

Widget _app(MemoryGalleryService service) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(
    body: SingleChildScrollView(child: MemoryGalleryView(service: service)),
  ),
);

void main() {
  testWidgets('loads persistent memories and submits a semantic search', (
    tester,
  ) async {
    final queries = <String?>[];
    final client = MockClient((request) async {
      queries.add(request.url.queryParameters['q']);
      return http.Response(
        jsonEncode({
          'mode': request.url.queryParameters.containsKey('q')
              ? 'semantic'
              : 'recent',
          'items': [
            {
              'id': '11111111-1111-4111-8111-111111111111',
              'createdAt': '2026-11-21T19:00:00Z',
              'expiresAt': '2026-12-21T19:00:00Z',
              'summary': 'Laptop on the wooden desk.',
              'objectLabels': ['laptop', 'desk'],
              'source': 'manual',
              'mediaAvailable': false,
              'locationStatus': 'not_requested',
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final service = _service(client);
    addTearDown(service.dispose);

    await tester.pumpWidget(_app(service));
    await tester.pumpAndSettle();

    expect(find.text('Laptop on the wooden desk.'), findsOneWidget);
    expect(find.textContaining('1 saved memory'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('memory-gallery-search')),
      'my laptop',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Search'));
    await tester.pumpAndSettle();

    expect(queries, [null, 'my laptop']);
    expect(
      find.textContaining('Authenticated semantic results'),
      findsOneWidget,
    );
  });

  testWidgets('shows an actionable authenticated gallery error state', (
    tester,
  ) async {
    final service = _service(
      MockClient((_) async => http.Response('unavailable', 503)),
    );
    addTearDown(service.dispose);

    await tester.pumpWidget(_app(service));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('memory-gallery-error')), findsOneWidget);
    expect(find.textContaining('Check the backend connection'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Refresh'), findsOneWidget);
  });
}
