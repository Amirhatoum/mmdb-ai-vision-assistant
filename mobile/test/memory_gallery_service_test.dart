import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/memory_gallery_service.dart';

String _token() {
  String encode(Map<String, Object> value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${encode({'alg': 'HS256'})}.${encode({'exp': 2000003600})}.signature';
}

AuthService _auth() => AuthService(
  accessToken: _token(),
  now: () =>
      DateTime.fromMillisecondsSinceEpoch(2000000000 * 1000, isUtc: true),
);

Map<String, Object?> _item() => {
  'id': '11111111-1111-4111-8111-111111111111',
  'createdAt': '2026-11-21T19:00:00Z',
  'expiresAt': '2026-12-21T19:00:00Z',
  'summary': 'Laptop on the wooden desk.',
  'objectLabels': ['laptop', 'desk'],
  'extractedText': 'MMDB',
  'sceneDescription': 'A work desk.',
  'source': 'manual',
  'score': 0.92,
  'mediaAvailable': true,
  'redactionVersion': 'yunet-v1',
  'locationStatus': 'available',
  'latitude': 33.8938,
  'longitude': 35.5018,
  'accuracyMeters': 8.0,
  'locationAcquiredAt': '2026-11-21T18:59:59Z',
};

void main() {
  test('resolves the shared authenticated gallery from signaling', () {
    final result = MemoryGalleryService.endpointFromSignaling(
      Uri.parse('https://example.test/signal'),
    );
    expect(result.toString(), 'https://example.test/api/v1/');
  });

  test('lists real gallery metadata with search and location', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return http.Response(
        jsonEncode({
          'mode': 'semantic',
          'items': [_item()],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final service = MemoryGalleryService(
      authService: _auth(),
      apiRoot: Uri.parse('https://example.test/api/v1/'),
      client: client,
    );

    final page = await service.load(query: 'my laptop');

    expect(captured.headers['Authorization'], startsWith('Bearer '));
    expect(captured.url.path, '/api/v1/memories');
    expect(captured.url.queryParameters['q'], 'my laptop');
    expect(page.mode, 'semantic');
    expect(page.items, hasLength(1));
    expect(page.items.single.mediaAvailable, isTrue);
    expect(page.items.single.location.isAvailable, isTrue);
    expect(page.items.single.location.latitude, 33.8938);
  });

  test('retrieves only a bounded authenticated JPEG', () async {
    final client = MockClient((request) async {
      expect(
        request.url.path,
        endsWith('/memories/11111111-1111-4111-8111-111111111111/media'),
      );
      expect(request.url.queryParameters['variant'], 'thumbnail');
      expect(request.headers['Authorization'], startsWith('Bearer '));
      return http.Response.bytes(
        [0xff, 0xd8, 1, 2, 3, 0xff, 0xd9],
        200,
        headers: {'content-type': 'image/jpeg'},
      );
    });
    final service = MemoryGalleryService(
      authService: _auth(),
      apiRoot: Uri.parse('https://example.test/api/v1/'),
      client: client,
    );

    final bytes = await service.loadMedia(
      '11111111-1111-4111-8111-111111111111',
      thumbnail: true,
    );

    expect(bytes, [0xff, 0xd8, 1, 2, 3, 0xff, 0xd9]);
  });

  test('uses separate authenticated deletion routes', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      expect(request.method, 'DELETE');
      paths.add(request.url.path);
      return http.Response(
        jsonEncode({'deleted': true}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final service = MemoryGalleryService(
      authService: _auth(),
      apiRoot: Uri.parse('https://example.test/api/v1/'),
      client: client,
    );
    const id = '11111111-1111-4111-8111-111111111111';

    expect(await service.deleteMedia(id), isTrue);
    expect(await service.deleteLocation(id), isTrue);
    expect(await service.deleteMemory(id), isTrue);
    expect(paths, [
      '/api/v1/memories/$id/media',
      '/api/v1/memories/$id/location',
      '/api/v1/memories/$id',
    ]);
  });

  test('rejects location claims without verified coordinates', () async {
    final invalid = _item()..remove('latitude');
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'mode': 'recent',
          'items': [invalid],
        }),
        200,
        headers: {'content-type': 'application/json'},
      ),
    );
    final service = MemoryGalleryService(
      authService: _auth(),
      apiRoot: Uri.parse('https://example.test/api/v1/'),
      client: client,
    );

    await expectLater(service.load(), throwsA(isA<MemoryGalleryException>()));
  });
}
