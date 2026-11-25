import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'development_config_service.dart';

class MemoryGalleryException implements Exception {
  final String message;

  const MemoryGalleryException(this.message);

  @override
  String toString() => message;
}

class MemoryGalleryLocation {
  final String status;
  final double? latitude;
  final double? longitude;
  final double? accuracyMeters;
  final DateTime? acquiredAt;

  const MemoryGalleryLocation({
    required this.status,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
    this.acquiredAt,
  });

  bool get isAvailable =>
      status == 'available' &&
      latitude != null &&
      longitude != null &&
      acquiredAt != null;

  bool get canDelete => status == 'available' || status == 'legacy_unverified';
}

class MemoryGalleryItem {
  final String id;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String summary;
  final List<String> objectLabels;
  final String extractedText;
  final String sceneDescription;
  final String source;
  final double? score;
  final bool mediaAvailable;
  final String redactionVersion;
  final MemoryGalleryLocation location;

  const MemoryGalleryItem({
    required this.id,
    required this.createdAt,
    required this.expiresAt,
    required this.summary,
    required this.objectLabels,
    required this.extractedText,
    required this.sceneDescription,
    required this.source,
    required this.score,
    required this.mediaAvailable,
    required this.redactionVersion,
    required this.location,
  });

  MemoryGalleryItem withoutMedia() => MemoryGalleryItem(
    id: id,
    createdAt: createdAt,
    expiresAt: expiresAt,
    summary: summary,
    objectLabels: objectLabels,
    extractedText: extractedText,
    sceneDescription: sceneDescription,
    source: source,
    score: score,
    mediaAvailable: false,
    redactionVersion: '',
    location: location,
  );

  MemoryGalleryItem withoutLocation() => MemoryGalleryItem(
    id: id,
    createdAt: createdAt,
    expiresAt: expiresAt,
    summary: summary,
    objectLabels: objectLabels,
    extractedText: extractedText,
    sceneDescription: sceneDescription,
    source: source,
    score: score,
    mediaAvailable: mediaAvailable,
    redactionVersion: redactionVersion,
    location: const MemoryGalleryLocation(status: 'deleted'),
  );

  static MemoryGalleryItem fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final createdAt = DateTime.tryParse(json['createdAt']?.toString() ?? '');
    final expiresAt = DateTime.tryParse(json['expiresAt']?.toString() ?? '');
    final summary = json['summary'];
    final labels = json['objectLabels'];
    final source = json['source'];
    final locationStatus = json['locationStatus'];
    if (id is! String ||
        !_uuidPattern.hasMatch(id) ||
        createdAt == null ||
        expiresAt == null ||
        summary is! String ||
        summary.trim().isEmpty ||
        summary.length > 2000 ||
        labels is! List ||
        source is! String ||
        source.trim().isEmpty ||
        source.length > 100 ||
        locationStatus is! String ||
        !_locationStatuses.contains(locationStatus)) {
      throw const FormatException('Invalid memory gallery item');
    }
    final objectLabels = labels
        .whereType<String>()
        .where((label) => label.trim().isNotEmpty && label.length <= 100)
        .take(50)
        .toList(growable: false);
    if (objectLabels.length != labels.length) {
      throw const FormatException('Invalid memory object labels');
    }

    final latitude = _finiteDouble(json['latitude']);
    final longitude = _finiteDouble(json['longitude']);
    final accuracy = _finiteDouble(json['accuracyMeters']);
    final acquiredAt = DateTime.tryParse(
      json['locationAcquiredAt']?.toString() ?? '',
    );
    if (locationStatus == 'available' &&
        (latitude == null ||
            longitude == null ||
            acquiredAt == null ||
            latitude < -90 ||
            latitude > 90 ||
            longitude < -180 ||
            longitude > 180 ||
            (accuracy != null && (accuracy < 0 || accuracy > 100000)))) {
      throw const FormatException('Invalid saved memory location');
    }
    if (locationStatus != 'available' &&
        (latitude != null ||
            longitude != null ||
            accuracy != null ||
            acquiredAt != null)) {
      throw const FormatException('Unexpected saved memory location');
    }

    final score = _finiteDouble(json['score']);
    final mediaAvailable = json['mediaAvailable'] == true;
    final redactionVersion = json['redactionVersion'];
    if (score != null && (score < 0 || score > 1)) {
      throw const FormatException('Invalid memory score');
    }
    if (mediaAvailable &&
        (redactionVersion is! String || redactionVersion.trim().isEmpty)) {
      throw const FormatException('Invalid protected image metadata');
    }
    return MemoryGalleryItem(
      id: id,
      createdAt: createdAt.toUtc(),
      expiresAt: expiresAt.toUtc(),
      summary: summary.trim(),
      objectLabels: objectLabels,
      extractedText: _boundedOptionalString(json['extractedText'], 4000),
      sceneDescription: _boundedOptionalString(json['sceneDescription'], 4000),
      source: source,
      score: score,
      mediaAvailable: mediaAvailable,
      redactionVersion: mediaAvailable ? redactionVersion as String : '',
      location: MemoryGalleryLocation(
        status: locationStatus,
        latitude: locationStatus == 'available' ? latitude : null,
        longitude: locationStatus == 'available' ? longitude : null,
        accuracyMeters: locationStatus == 'available' ? accuracy : null,
        acquiredAt: locationStatus == 'available' ? acquiredAt?.toUtc() : null,
      ),
    );
  }

  static const _locationStatuses = {
    'not_requested',
    'unavailable',
    'available',
    'deleted',
    'legacy_unverified',
  };
  static final _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );

  static double? _finiteDouble(Object? value) {
    if (value is! num || !value.isFinite) return null;
    return value.toDouble();
  }

  static String _boundedOptionalString(Object? value, int maximumLength) {
    if (value == null) return '';
    if (value is! String || value.length > maximumLength) {
      throw const FormatException('Invalid memory text');
    }
    return value.trim();
  }
}

class MemoryGalleryPage {
  final String mode;
  final List<MemoryGalleryItem> items;

  const MemoryGalleryPage({required this.mode, required this.items});
}

class MemoryGalleryService {
  static const _configuredSignalingUrl = String.fromEnvironment(
    'MMDB_SIGNALING_URL',
  );
  static const _allowInsecureHttp = bool.fromEnvironment(
    'MMDB_ALLOW_INSECURE_HTTP',
    defaultValue: false,
  );
  static const _maximumMetadataBytes = 1024 * 1024;
  static const _maximumThumbnailBytes = 512 * 1024;
  static const _maximumMediaBytes = 5 * 1024 * 1024;

  final AuthService _authService;
  final DevelopmentConfigService _developmentConfigService;
  final http.Client _client;
  final bool _ownsClient;
  final Uri? apiRoot;
  final Duration timeout;

  MemoryGalleryService({
    AuthService? authService,
    DevelopmentConfigService? developmentConfigService,
    http.Client? client,
    this.apiRoot,
    this.timeout = const Duration(seconds: 20),
  }) : _authService = authService ?? AuthService(),
       _developmentConfigService =
           developmentConfigService ?? DevelopmentConfigService.instance,
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  void dispose() {
    if (_ownsClient) _client.close();
  }

  Future<Uri> _resolveApiRoot() async {
    if (apiRoot case final root?) return _validatedApiRoot(root);
    if (_configuredSignalingUrl.trim().isNotEmpty) {
      return endpointFromSignaling(Uri.parse(_configuredSignalingUrl));
    }
    if (localDevelopmentBuild &&
        defaultTargetPlatform == TargetPlatform.android) {
      final development = await _developmentConfigService.load();
      return endpointFromSignaling(Uri.parse(development.signalingUrl));
    }
    throw const MemoryGalleryException(
      'The memory gallery backend is not configured.',
    );
  }

  static Uri endpointFromSignaling(Uri signaling) {
    if (!signaling.hasAuthority ||
        (signaling.scheme != 'http' && signaling.scheme != 'https') ||
        (signaling.scheme == 'http' &&
            !localDevelopmentBuild &&
            !_allowInsecureHttp)) {
      throw const MemoryGalleryException(
        'The memory gallery backend address is invalid.',
      );
    }
    return signaling.resolve('/api/v1/');
  }

  static Uri _validatedApiRoot(Uri root) {
    if (!root.hasAuthority ||
        (root.scheme != 'http' && root.scheme != 'https') ||
        (root.scheme == 'http' &&
            !localDevelopmentBuild &&
            !_allowInsecureHttp)) {
      throw const MemoryGalleryException(
        'The memory gallery backend address is invalid.',
      );
    }
    return root.path.endsWith('/') ? root : root.replace(path: '${root.path}/');
  }

  Future<MemoryGalleryPage> load({
    String query = '',
    int limit = 50,
    int offset = 0,
  }) async {
    final boundedQuery = query.trim();
    if (boundedQuery.length > 500 || limit < 1 || limit > 100 || offset < 0) {
      throw const MemoryGalleryException('The memory search is invalid.');
    }
    final payload = await _jsonRequest(
      'GET',
      'memories',
      query: {
        'limit': '$limit',
        if (offset > 0) 'offset': '$offset',
        if (boundedQuery.isNotEmpty) 'q': boundedQuery,
      },
    );
    final mode = payload['mode'];
    final rawItems = payload['items'];
    if (mode is! String ||
        !const {'recent', 'semantic', 'text'}.contains(mode) ||
        rawItems is! List ||
        rawItems.length > 100) {
      throw const MemoryGalleryException(
        'The memory gallery returned invalid data.',
      );
    }
    try {
      return MemoryGalleryPage(
        mode: mode,
        items: rawItems
            .map(
              (item) => MemoryGalleryItem.fromJson(
                Map<String, dynamic>.from(item as Map),
              ),
            )
            .toList(growable: false),
      );
    } catch (_) {
      throw const MemoryGalleryException(
        'The memory gallery returned invalid data.',
      );
    }
  }

  Future<Uint8List> loadMedia(String id, {bool thumbnail = false}) async {
    _validateID(id);
    final response = await _request(
      'GET',
      'memories/$id/media',
      query: thumbnail ? const {'variant': 'thumbnail'} : null,
    );
    final bytes = await _readBounded(
      response,
      thumbnail ? _maximumThumbnailBytes : _maximumMediaBytes,
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw AuthService.responseError(utf8.decode(bytes, allowMalformed: true));
    }
    if (response.statusCode != 200 ||
        !(response.headers['content-type'] ?? '').toLowerCase().startsWith(
          'image/jpeg',
        ) ||
        bytes.length < 4 ||
        bytes[0] != 0xff ||
        bytes[1] != 0xd8 ||
        bytes[bytes.length - 2] != 0xff ||
        bytes[bytes.length - 1] != 0xd9) {
      throw const MemoryGalleryException('The protected image is unavailable.');
    }
    return bytes;
  }

  Future<bool> deleteMemory(String id) =>
      _delete('memories/${_validateID(id)}');

  Future<bool> deleteMedia(String id) =>
      _delete('memories/${_validateID(id)}/media');

  Future<bool> deleteLocation(String id) =>
      _delete('memories/${_validateID(id)}/location');

  Future<bool> _delete(String path) async {
    final payload = await _jsonRequest('DELETE', path);
    if (payload['deleted'] is! bool) {
      throw const MemoryGalleryException(
        'The memory gallery returned invalid data.',
      );
    }
    return payload['deleted'] as bool;
  }

  String _validateID(String id) {
    if (!MemoryGalleryItem._uuidPattern.hasMatch(id)) {
      throw const MemoryGalleryException('The selected memory is invalid.');
    }
    return id;
  }

  Future<Map<String, dynamic>> _jsonRequest(
    String method,
    String path, {
    Map<String, String>? query,
  }) async {
    final response = await _request(method, path, query: query);
    final bytes = await _readBounded(response, _maximumMetadataBytes);
    final body = utf8.decode(bytes, allowMalformed: true);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw AuthService.responseError(body);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const MemoryGalleryException(
        'The memory gallery request could not be completed.',
      );
    }
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return decoded;
    } catch (_) {
      throw const MemoryGalleryException(
        'The memory gallery returned invalid data.',
      );
    }
  }

  Future<http.StreamedResponse> _request(
    String method,
    String path, {
    Map<String, String>? query,
  }) async {
    final root = await _resolveApiRoot();
    final endpoint = root.resolve(path).replace(queryParameters: query);
    final request = http.Request(method, endpoint)
      ..headers.addAll({
        'Accept': method == 'GET' && path.endsWith('/media')
            ? 'image/jpeg'
            : 'application/json',
        'Authorization': await _authService.authorizationHeaderAsync(),
      });
    try {
      return await _client.send(request).timeout(timeout);
    } on TimeoutException {
      throw const MemoryGalleryException(
        'The memory gallery did not respond. Try again.',
      );
    } on http.ClientException {
      throw const MemoryGalleryException(
        'The memory gallery is unreachable. Check the backend connection.',
      );
    }
  }

  static Future<Uint8List> _readBounded(
    http.StreamedResponse response,
    int maximumBytes,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (builder.length + chunk.length > maximumBytes) {
        throw const MemoryGalleryException(
          'The memory gallery response is too large.',
        );
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }
}
