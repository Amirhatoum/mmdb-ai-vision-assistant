import 'important_signs.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'best_effort_cleanup.dart';
import 'development_config_service.dart';
import 'signaling_preflight_service.dart';

class VisionDetection {
  final String name;
  final double confidence;
  final String source;
  final String kind;
  final String spatialPosition;
  final String relativeProximity;
  final String visualPriority;
  final NormalizedBox? box;

  const VisionDetection({
    required this.name,
    required this.confidence,
    this.source = 'unknown',
    this.kind = 'object',
    this.spatialPosition = 'unknown',
    this.relativeProximity = 'unknown',
    this.visualPriority = 'low',
    this.box,
  });

  factory VisionDetection.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    final score = json['confidence'];

    if (name is! String || score is! num || name.length > 100) {
      throw const FormatException('Invalid detection');
    }

    final value = score.toDouble();

    if (!value.isFinite || value < 0 || value > 1) {
      throw const FormatException('Invalid confidence');
    }

    final rawBox = json['box'];
    final kind = json['kind'] is String ? json['kind'] as String : 'object';
    final position = json['spatialPosition'] is String
        ? json['spatialPosition'] as String
        : 'unknown';
    final proximity = json['relativeProximity'] is String
        ? json['relativeProximity'] as String
        : 'unknown';
    final priority = json['visualPriority'] is String
        ? json['visualPriority'] as String
        : 'low';
    if (!const {'object', 'hazard', 'traffic-sign'}.contains(kind) ||
        !const {'left', 'center', 'right', 'unknown'}.contains(position) ||
        !const {'near', 'mid', 'far', 'unknown'}.contains(proximity) ||
        !const {'low', 'medium', 'high'}.contains(priority)) {
      throw const FormatException('Invalid perception metadata');
    }

    return VisionDetection(
      name: name,
      confidence: value,
      source: json['source'] is String ? json['source'] as String : 'unknown',
      kind: kind,
      spatialPosition: position,
      relativeProximity: proximity,
      visualPriority: priority,
      box: rawBox is Map<String, dynamic>
          ? NormalizedBox.fromJson(rawBox)
          : null,
    );
  }
}

class NormalizedBox {
  final double left;
  final double top;
  final double right;
  final double bottom;

  const NormalizedBox({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  factory NormalizedBox.fromJson(Map<String, dynamic> json) {
    double coordinate(String name) {
      final value = json[name];
      if (value is! num || !value.toDouble().isFinite) {
        throw const FormatException('Invalid bounding box');
      }
      return value.toDouble();
    }

    final box = NormalizedBox(
      left: coordinate('left'),
      top: coordinate('top'),
      right: coordinate('right'),
      bottom: coordinate('bottom'),
    );
    if (box.left < 0 ||
        box.top < 0 ||
        box.right > 1 ||
        box.bottom > 1 ||
        box.left >= box.right ||
        box.top >= box.bottom) {
      throw const FormatException('Invalid bounding box geometry');
    }
    return box;
  }

  double get centerX => (left + right) / 2;
}

class GroundSurfaceRegion {
  final String name;
  final double confidence;
  final bool confidenceAvailable;
  final double coverage;
  final double centerCoverage;

  const GroundSurfaceRegion({
    required this.name,
    required this.confidence,
    required this.confidenceAvailable,
    required this.coverage,
    required this.centerCoverage,
  });

  factory GroundSurfaceRegion.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    final confidence = json['confidence'];
    final confidenceAvailable = json['confidenceAvailable'];
    final coverage = json['coverage'];
    final centerCoverage = json['centerCoverage'];
    if (name is! String ||
        name.isEmpty ||
        name.length > 100 ||
        confidence is! num ||
        confidenceAvailable is! bool ||
        coverage is! num ||
        centerCoverage is! num) {
      throw const FormatException('Invalid ground surface region');
    }
    final values = [
      confidence.toDouble(),
      coverage.toDouble(),
      centerCoverage.toDouble(),
    ];
    if (values.any((value) => !value.isFinite || value < 0 || value > 1)) {
      throw const FormatException('Invalid ground surface coverage');
    }
    if (!confidenceAvailable && values[0] != 0) {
      throw const FormatException('Unavailable confidence must be zero');
    }
    return GroundSurfaceRegion(
      name: name,
      confidence: values[0],
      confidenceAvailable: confidenceAvailable,
      coverage: values[1],
      centerCoverage: values[2],
    );
  }
}

class GroundSegmentationObservation {
  final String status;
  final String source;
  final double centerPathCoverage;
  final List<GroundSurfaceRegion> regions;

  const GroundSegmentationObservation({
    required this.status,
    required this.source,
    required this.centerPathCoverage,
    required this.regions,
  });

  factory GroundSegmentationObservation.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    final source = json['source'];
    final coverage = json['centerPathCoverage'];
    final rawRegions = json['regions'];
    if (!const {'observed', 'no-supported-surface'}.contains(status) ||
        source is! String ||
        source.isEmpty ||
        source.length > 100 ||
        coverage is! num ||
        !coverage.toDouble().isFinite ||
        coverage < 0 ||
        coverage > 1 ||
        rawRegions is! List ||
        rawRegions.length > 10) {
      throw const FormatException('Invalid ground segmentation');
    }
    return GroundSegmentationObservation(
      status: status as String,
      source: source,
      centerPathCoverage: coverage.toDouble(),
      regions: rawRegions
          .map((item) {
            if (item is! Map<String, dynamic>) {
              throw const FormatException('Invalid ground surface region');
            }
            return GroundSurfaceRegion.fromJson(item);
          })
          .toList(growable: false),
    );
  }
}

class VisionResult {
  final DateTime capturedAt;
  final DateTime processedAt;
  final List<VisionDetection> objects;
  final GroundSegmentationObservation? groundSegmentation;

  const VisionResult({
    required this.capturedAt,
    required this.processedAt,
    required this.objects,
    this.groundSegmentation,
  });

  factory VisionResult.fromJson(Map<String, dynamic> json) {
    final objects = json['objects'];

    if (objects is! List || objects.length > 100) {
      throw const FormatException('Invalid objects array');
    }

    final rawGround = json['groundSegmentation'];
    return VisionResult(
      capturedAt: DateTime.parse(json['capturedAt'] as String).toUtc(),
      processedAt: DateTime.parse(json['processedAt'] as String).toUtc(),
      objects: objects
          .map((item) {
            if (item is! Map<String, dynamic>) {
              throw const FormatException('Invalid object');
            }

            return VisionDetection.fromJson(item);
          })
          .toList(growable: false),
      groundSegmentation: rawGround is Map<String, dynamic>
          ? GroundSegmentationObservation.fromJson(rawGround)
          : null,
    );
  }
}

class VisionOCRResult {
  final String requestId;
  final String text;
  final bool enhanced;
  final int processingMs;
  final DateTime processedAt;

  const VisionOCRResult({
    required this.requestId,
    required this.text,
    required this.enhanced,
    required this.processingMs,
    required this.processedAt,
  });

  factory VisionOCRResult.fromJson(Map<String, dynamic> json) {
    final requestId = json['requestId'];
    final text = json['text'];

    if (requestId is! String || text is! String || text.length > 8000) {
      throw const FormatException('Invalid OCR result');
    }

    return VisionOCRResult(
      requestId: requestId,
      text: text,
      enhanced: json['enhanced'] == true,
      processingMs: (json['processingMs'] as num).toInt(),
      processedAt: DateTime.parse(json['processedAt'] as String).toUtc(),
    );
  }
}

class SceneObservation {
  static const doorStates = {
    'open',
    'closed',
    'partially_open',
    'unclear',
    'no_door',
  };
  static const pathStates = {'blocked', 'not_blocked', 'unclear'};
  static const dogContexts = {'real_dog', 'depiction', 'unclear', 'no_dog'};

  final DateTime capturedAt;
  final DateTime processedAt;
  final String doorState;
  final String doorEvidence;
  final String pathState;
  final String pathEvidence;
  final String dogContext;
  final String roadClosureSignText;
  final String source;

  const SceneObservation({
    required this.capturedAt,
    required this.processedAt,
    required this.doorState,
    required this.doorEvidence,
    required this.pathState,
    required this.pathEvidence,
    required this.dogContext,
    required this.roadClosureSignText,
    required this.source,
  });

  factory SceneObservation.fromJson(Map<String, dynamic> json) {
    String text(String name, int maximum) {
      final value = json[name];
      if (value is! String || value.length > maximum) {
        throw const FormatException('Invalid scene observation');
      }
      return value;
    }

    final doorState = text('doorState', 32);
    final pathState = text('pathState', 32);
    final dogContext = text('dogContext', 32);
    if (!doorStates.contains(doorState) ||
        !pathStates.contains(pathState) ||
        !dogContexts.contains(dogContext)) {
      throw const FormatException('Unsupported scene state');
    }

    return SceneObservation(
      capturedAt: DateTime.parse(json['capturedAt'] as String).toUtc(),
      processedAt: DateTime.parse(json['processedAt'] as String).toUtc(),
      doorState: doorState,
      doorEvidence: text('doorEvidence', 240),
      pathState: pathState,
      pathEvidence: text('pathEvidence', 240),
      dogContext: dogContext,
      roadClosureSignText: text('roadClosureSignText', 120),
      source: text('source', 120),
    );
  }
}

class AssistantContextTurn {
  final String question;
  final String answer;

  const AssistantContextTurn({required this.question, required this.answer});

  Map<String, String> toJson() => {'question': question, 'answer': answer};
}

class AssistantAnswer {
  final String requestId;
  final String answer;
  final String source;
  final DateTime capturedAt;
  final bool usedCloud;
  final String notice;

  const AssistantAnswer({
    required this.requestId,
    required this.answer,
    required this.source,
    required this.capturedAt,
    required this.usedCloud,
    required this.notice,
  });

  factory AssistantAnswer.fromJson(Map<String, dynamic> json) {
    final requestId = json['requestId'];
    final answer = json['answer'];
    final source = json['source'];
    final notice = json['notice'];
    if (requestId is! String ||
        answer is! String ||
        answer.isEmpty ||
        answer.length > 5000 ||
        source is! String ||
        source.isEmpty ||
        source.length > 120 ||
        notice is! String ||
        notice.length > 500) {
      throw const FormatException('Invalid assistant answer');
    }
    return AssistantAnswer(
      requestId: requestId,
      answer: answer,
      source: source,
      capturedAt: DateTime.parse(json['capturedAt'] as String).toUtc(),
      usedCloud: json['usedCloud'] == true,
      notice: notice,
    );
  }
}

class SavedMemoryLocation {
  static const supportedStatuses = {
    'not_requested',
    'unavailable',
    'available',
    'deleted',
    'legacy_unverified',
  };

  final String status;
  final double? latitude;
  final double? longitude;
  final double? accuracyMeters;
  final DateTime? acquiredAt;

  const SavedMemoryLocation({
    required this.status,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
    this.acquiredAt,
  });

  bool get isAvailable => status == 'available';
  bool get canDelete => isAvailable || status == 'legacy_unverified';

  factory SavedMemoryLocation.fromJson(Map<String, dynamic> json) {
    final status = json['locationStatus'] ?? 'not_requested';
    final latitude = json['latitude'];
    final longitude = json['longitude'];
    final accuracy = json['accuracyMeters'];
    final acquired = json['locationAcquiredAt'];
    if (status is! String || !supportedStatuses.contains(status)) {
      throw const FormatException('Invalid saved memory location status');
    }
    if (status != 'available') {
      if (latitude != null ||
          longitude != null ||
          accuracy != null ||
          acquired != null) {
        throw const FormatException('Unexpected saved memory location');
      }
      return SavedMemoryLocation(status: status);
    }
    if (latitude is! num ||
        longitude is! num ||
        acquired is! String ||
        !latitude.toDouble().isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        !longitude.toDouble().isFinite ||
        longitude < -180 ||
        longitude > 180 ||
        (accuracy != null &&
            (accuracy is! num ||
                !accuracy.toDouble().isFinite ||
                accuracy < 0 ||
                accuracy > 100000))) {
      throw const FormatException('Invalid saved memory location');
    }
    return SavedMemoryLocation(
      status: status,
      latitude: latitude.toDouble(),
      longitude: longitude.toDouble(),
      accuracyMeters: accuracy == null ? null : (accuracy as num).toDouble(),
      acquiredAt: DateTime.parse(acquired).toUtc(),
    );
  }
}

/// A spoken warning computed by the backend: an obstacle ahead (metric
/// depth) or a camera that is too close to see anything.
class VisionAlert {
  final String kind; // object | wall | door | too_close
  final String textAr;
  final String textEn;
  final double? distanceM;

  const VisionAlert({
    required this.kind,
    required this.textAr,
    required this.textEn,
    this.distanceM,
  });

  String textFor(String language) => language == 'ar' ? textAr : textEn;

  static VisionAlert? fromMessage(Map<String, dynamic> message) {
    final type = message['type'];
    final textAr = message['textAr'];
    final textEn = message['textEn'];
    if (textAr is! String ||
        textEn is! String ||
        textAr.isEmpty ||
        textEn.isEmpty ||
        textAr.length > 300 ||
        textEn.length > 300) {
      return null;
    }
    if (type == 'vision.too_close') {
      return VisionAlert(kind: 'too_close', textAr: textAr, textEn: textEn);
    }
    final kind = message['kind'];
    final distance = message['distanceM'];
    if (type != 'vision.obstacle' ||
        kind is! String ||
        !const {'object', 'wall', 'door'}.contains(kind)) {
      return null;
    }
    return VisionAlert(
      kind: kind,
      textAr: textAr,
      textEn: textEn,
      distanceM: distance is num ? distance.toDouble() : null,
    );
  }
}

class MemoryLocationCapture {
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime acquiredAt;

  const MemoryLocationCapture({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.acquiredAt,
  });

  Map<String, dynamic> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'accuracyMeters': accuracyMeters,
    'acquiredAt': acquiredAt.toUtc().toIso8601String(),
  };
}

class VisualMemoryItem {
  final String id;
  final DateTime createdAt;
  final String summary;
  final List<String> objectLabels;
  final String source;
  final double score;
  final SavedMemoryLocation location;

  const VisualMemoryItem({
    required this.id,
    required this.createdAt,
    required this.summary,
    required this.objectLabels,
    required this.source,
    required this.score,
    required this.location,
  });

  factory VisualMemoryItem.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final summary = json['summary'];
    final labels = json['objectLabels'];
    final source = json['source'];
    final score = json['score'];
    if (id is! String ||
        summary is! String ||
        summary.isEmpty ||
        summary.length > 1200 ||
        labels is! List ||
        labels.length > 50 ||
        source is! String ||
        score is! num ||
        !score.toDouble().isFinite) {
      throw const FormatException('Invalid visual memory result');
    }
    return VisualMemoryItem(
      id: id,
      createdAt: DateTime.parse(json['createdAt'] as String).toUtc(),
      summary: summary,
      objectLabels: labels
          .map((item) {
            if (item is! String || item.length > 100) {
              throw const FormatException('Invalid visual memory label');
            }
            return item;
          })
          .toList(growable: false),
      source: source,
      score: score.toDouble(),
      location: SavedMemoryLocation.fromJson(json),
    );
  }
}

class VisualMemorySearchResult {
  final String requestId;
  final String mode;
  final String answer;
  final List<VisualMemoryItem> items;

  const VisualMemorySearchResult({
    required this.requestId,
    required this.mode,
    required this.answer,
    required this.items,
  });

  factory VisualMemorySearchResult.fromJson(Map<String, dynamic> json) {
    final requestId = json['requestId'];
    final mode = json['mode'];
    final answer = json['answer'];
    final items = json['items'];
    if (requestId is! String ||
        !const {'text', 'semantic', 'recent'}.contains(mode) ||
        answer is! String ||
        answer.isEmpty ||
        answer.length > 3000 ||
        items is! List ||
        items.length > 20) {
      throw const FormatException('Invalid visual memory search response');
    }
    return VisualMemorySearchResult(
      requestId: requestId,
      mode: mode as String,
      answer: answer,
      items: items
          .map((item) {
            if (item is! Map<String, dynamic>) {
              throw const FormatException('Invalid visual memory item');
            }
            return VisualMemoryItem.fromJson(item);
          })
          .toList(growable: false),
    );
  }
}

class VisualMemoryConfiguration {
  final String requestId;
  final bool enabled;
  final bool semanticConsent;
  final bool semanticServerEnabled;
  final String semanticProvider;
  final bool mediaConsent;
  final bool mediaServerEnabled;
  final bool locationConsent;
  final String storage;

  const VisualMemoryConfiguration({
    required this.requestId,
    required this.enabled,
    required this.semanticConsent,
    required this.semanticServerEnabled,
    required this.semanticProvider,
    required this.mediaConsent,
    required this.mediaServerEnabled,
    required this.locationConsent,
    required this.storage,
  });

  factory VisualMemoryConfiguration.fromJson(Map<String, dynamic> json) {
    final requestId = json['requestId'];
    final enabled = json['enabled'];
    final semanticConsent = json['semanticConsent'];
    final semanticServerEnabled = json['semanticServerEnabled'];
    final semanticProvider = json['semanticProvider'] ?? 'configured';
    final mediaConsent = json['mediaConsent'];
    final mediaServerEnabled = json['mediaServerEnabled'];
    final locationConsent = json['locationConsent'];
    final storage = json['storage'];
    if (requestId is! String ||
        requestId.isEmpty ||
        requestId.length > 64 ||
        enabled is! bool ||
        semanticConsent is! bool ||
        semanticServerEnabled is! bool ||
        semanticProvider is! String ||
        semanticProvider.isEmpty ||
        semanticProvider.length > 100 ||
        mediaConsent is! bool ||
        mediaServerEnabled is! bool ||
        locationConsent is! bool ||
        storage is! String ||
        storage.isEmpty ||
        storage.length > 100) {
      throw const FormatException('Invalid visual memory configuration');
    }
    return VisualMemoryConfiguration(
      requestId: requestId,
      enabled: enabled,
      semanticConsent: semanticConsent,
      semanticServerEnabled: semanticServerEnabled,
      semanticProvider: semanticProvider,
      mediaConsent: mediaConsent,
      mediaServerEnabled: mediaServerEnabled,
      locationConsent: locationConsent,
      storage: storage,
    );
  }
}

class VisualMemoryObservationSaved {
  final DateTime createdAt;
  final String summary;
  final String source;
  final String storage;
  final bool mediaProtected;
  final SavedMemoryLocation location;

  const VisualMemoryObservationSaved({
    required this.createdAt,
    required this.summary,
    required this.source,
    required this.storage,
    required this.mediaProtected,
    required this.location,
  });

  factory VisualMemoryObservationSaved.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'];
    final source = json['source'];
    final storage = json['storage'];
    final mediaProtected = json['mediaProtected'];
    if (summary is! String ||
        summary.isEmpty ||
        summary.length > 1200 ||
        source is! String ||
        source.isEmpty ||
        source.length > 120 ||
        storage is! String ||
        storage.isEmpty ||
        storage.length > 100 ||
        (mediaProtected != null && mediaProtected is! bool)) {
      throw const FormatException('Invalid saved visual memory');
    }
    return VisualMemoryObservationSaved(
      createdAt: DateTime.parse(json['createdAt'] as String).toUtc(),
      summary: summary,
      source: source,
      storage: storage,
      mediaProtected: mediaProtected == true,
      location: SavedMemoryLocation.fromJson(json),
    );
  }
}

class VisualMemoryRememberResult {
  final String requestId;
  final bool saved;
  final bool mediaProtected;
  final VisualMemoryObservationSaved observation;

  const VisualMemoryRememberResult({
    required this.requestId,
    required this.saved,
    required this.mediaProtected,
    required this.observation,
  });

  factory VisualMemoryRememberResult.fromJson(Map<String, dynamic> json) {
    final requestId = json['requestId'];
    final saved = json['saved'];
    final mediaProtected = json['mediaProtected'];
    if (requestId is! String ||
        requestId.isEmpty ||
        requestId.length > 64 ||
        saved is! bool ||
        mediaProtected is! bool) {
      throw const FormatException('Invalid remember result');
    }
    return VisualMemoryRememberResult(
      requestId: requestId,
      saved: saved,
      mediaProtected: mediaProtected,
      observation: VisualMemoryObservationSaved.fromJson(json),
    );
  }
}

class WebRTCService {
  /// The server analyses about two frames per second and needs spatial
  /// detail: left to its defaults the TECNO KF8's VP8 encoder adapted down to
  /// 270x480, too coarse for objects such as laptops, cups or bottles. Ask
  /// for 540x960 and keep it (BALANCED fell back to 270x480). Frame rate is
  /// not capped: WebRTC applies encoder frame-rate limits to the camera
  /// source, which the local preview shares; a 10 fps cap measured 11 fps on
  /// screen, while this setting measured ~30 fps with 540x960 delivered.
  @visibleForTesting
  static void applyAnalysisEncoding(RTCRtpParameters parameters) {
    parameters.degradationPreference =
        RTCDegradationPreference.MAINTAIN_RESOLUTION;
    for (final encoding in parameters.encodings ?? const <RTCRtpEncoding>[]) {
      encoding.maxBitrate = 1500000;
      encoding.scaleResolutionDownBy = 4 / 3;
    }
  }

  Future<void> _preferAnalysisDetail(RTCPeerConnection pc) async {
    try {
      for (final sender in await pc.getSenders()) {
        if (sender.track?.kind != 'video') continue;
        final parameters = sender.parameters;
        applyAnalysisEncoding(parameters);
        await sender.setParameters(parameters);
      }
    } catch (_) {
      // Encoder hints are an optimisation; the stream works without them.
      debugPrint('WebRTC: Sender encoding parameters were not applied.');
    }
  }

  @visibleForTesting
  static Map<String, dynamic> cameraVideoConstraints() => {
    'facingMode': 'environment',
    'width': {'ideal': 1280},
    'height': {'ideal': 720},
    // Keep the local preview fluid. Go independently downsamples decoded
    // video to 2 fps and retains only one pending inference frame.
    'frameRate': {'ideal': 24, 'max': 30},
  };

  final AuthService _authService;
  final DevelopmentConfigService _developmentConfigService;
  final SignalingPreflightService _signalingPreflightService;

  WebRTCService({
    AuthService? authService,
    DevelopmentConfigService? developmentConfigService,
    SignalingPreflightService? signalingPreflightService,
  }) : _authService = authService ?? AuthService(),
       _developmentConfigService =
           developmentConfigService ?? DevelopmentConfigService.instance,
       _signalingPreflightService =
           signalingPreflightService ?? const SignalingPreflightService();

  static const String _configuredSignalingUrl = String.fromEnvironment(
    'MMDB_SIGNALING_URL',
  );

  static String get signalingUrl {
    if (_configuredSignalingUrl.trim().isNotEmpty) {
      return _configuredSignalingUrl;
    }
    return '';
  }

  Future<String> _resolveSignalingUrl() async {
    if (signalingUrl.isNotEmpty) return signalingUrl;
    if (localDevelopmentBuild &&
        defaultTargetPlatform == TargetPlatform.android) {
      final development = await _developmentConfigService.load();
      return development.signalingUrl;
    }
    return '';
  }

  static const String iceUrls = String.fromEnvironment('MMDB_ICE_URLS');

  static const String iceUsername = String.fromEnvironment('MMDB_ICE_USERNAME');

  static const String iceCredential = String.fromEnvironment(
    'MMDB_ICE_CREDENTIAL',
  );

  static const bool allowInsecureHttp = bool.fromEnvironment(
    'MMDB_ALLOW_INSECURE_HTTP',
    defaultValue: false,
  );

  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  RTCDataChannel? _detectionChannel;
  int _connectionGeneration = 0;

  int _ocrSequence = 0;
  int _assistantSequence = 0;
  final Map<String, Completer<AssistantAnswer>> _assistantRequests = {};
  final Map<String, Completer<VisualMemorySearchResult>> _memorySearchRequests =
      {};
  final Map<String, Completer<VisualMemoryRememberResult>>
  _memoryRememberRequests = {};
  final Map<String, Completer<bool>> _memoryDeleteRequests = {};
  final Map<String, Completer<int>> _memoryClearRequests = {};
  final Map<String, Completer<VisualMemoryConfiguration>>
  _memoryConfigurationRequests = {};
  final Map<String, Completer<bool>> _dashboardLiveRequests = {};
  int _memorySequence = 0;
  int _dashboardSequence = 0;
  bool _memoryEnabled = false;
  bool _memorySemanticConsent = false;
  bool _memoryMediaConsent = false;
  bool _memoryLocationConsent = false;
  bool _dashboardLiveConsent = false;
  Completer<void>? _dataChannelReady;
  VisualMemoryConfiguration? _lastMemoryConfiguration;

  MediaStream? get localStream => _localStream;
  VisualMemoryConfiguration? get lastMemoryConfiguration =>
      _lastMemoryConfiguration;

  bool get canReadText =>
      _detectionChannel?.state == RTCDataChannelState.RTCDataChannelOpen;

  void setDesiredSessionPreferences({
    required bool memoryEnabled,
    required bool semanticMemoryConsent,
    required bool protectedMediaConsent,
    required bool locationMemoryConsent,
    required bool dashboardLiveConsent,
  }) {
    _memoryEnabled = memoryEnabled;
    _memorySemanticConsent = memoryEnabled && semanticMemoryConsent;
    _memoryMediaConsent = memoryEnabled && protectedMediaConsent;
    _memoryLocationConsent = memoryEnabled && locationMemoryConsent;
    _dashboardLiveConsent = dashboardLiveConsent;
  }

  Future<void> connect({
    required void Function(RTCPeerConnectionState) onStateChanged,
    required void Function(VisionResult) onDetections,
    required void Function(SceneObservation) onSceneObservation,
    required void Function(VisionOCRResult) onOCRResult,
    required void Function(String requestId, String message) onOCRError,
    required void Function(VisualMemoryObservationSaved)
    onMemoryObservationSaved,
  }) async {
    final connectionGeneration = ++_connectionGeneration;
    await _disposeResources(resetDashboardConsent: false);
    _ensureCurrentConnection(connectionGeneration);
    _dataChannelReady = Completer<void>();

    try {
      final endpoint = await _resolveSignalingUrl();
      _ensureCurrentConnection(connectionGeneration);
      if (endpoint.isEmpty) {
        throw StateError(
          'MMDB_SIGNALING_URL is required on iOS and other non-Android platforms',
        );
      }

      debugPrint('WebRTC: Connecting to $endpoint');

      final uri = Uri.parse(endpoint);

      if (uri.scheme != 'http' && uri.scheme != 'https') {
        throw StateError('Invalid signaling URL');
      }

      if (uri.scheme == 'http' &&
          !localDevelopmentBuild &&
          !allowInsecureHttp) {
        throw StateError('Release builds require HTTPS signaling');
      }

      // Validate before requesting camera access or creating a peer connection.
      final authorization = await _authService.authorizationHeaderAsync();
      _ensureCurrentConnection(connectionGeneration);
      await _signalingPreflightService.verify(
        signaling: uri,
        authorization: authorization,
      );
      _ensureCurrentConnection(connectionGeneration);

      final configuredIceUrls = iceUrls
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList(growable: false);

      final iceServers = <Map<String, dynamic>>[];
      if (configuredIceUrls.isNotEmpty) {
        iceServers.add({
          'urls': configuredIceUrls,
          if (iceUsername.isNotEmpty) 'username': iceUsername,
          if (iceCredential.isNotEmpty) 'credential': iceCredential,
        });
      }

      final pc = await createPeerConnection({'iceServers': iceServers});
      if (connectionGeneration != _connectionGeneration) {
        await pc.close();
        await pc.dispose();
        _ensureCurrentConnection(connectionGeneration);
      }

      _peerConnection = pc;

      pc.onConnectionState = (state) {
        debugPrint('WebRTC: Connection state = $state');
        onStateChanged(state);
      };

      pc.onIceConnectionState = (state) {
        debugPrint('WebRTC: ICE state = $state');
      };

      final channel = await pc.createDataChannel(
        'detections',
        RTCDataChannelInit(),
      );
      if (connectionGeneration != _connectionGeneration) {
        await channel.close();
        _ensureCurrentConnection(connectionGeneration);
      }

      _detectionChannel = channel;

      channel.onDataChannelState = (state) {
        debugPrint('WebRTC: Data channel = $state');
        if (state == RTCDataChannelState.RTCDataChannelOpen) {
          final ready = _dataChannelReady;
          if (ready != null && !ready.isCompleted) ready.complete();
        }
      };

      channel.onMessage = (message) {
        if (message.isBinary || message.text.length > 65536) {
          return;
        }

        try {
          final decoded = jsonDecode(message.text);

          if (decoded is! Map<String, dynamic> || decoded['version'] != 1) {
            return;
          }

          switch (decoded['type']) {
            case 'vision.ready':
              debugPrint('WebRTC: Vision channel ready');
              break;

            case 'vision.detections':
              onDetections(VisionResult.fromJson(decoded));
              break;

            case 'vision.scene_observation':
              onSceneObservation(SceneObservation.fromJson(decoded));
              break;

            case 'vision.ocr_result':
              onOCRResult(VisionOCRResult.fromJson(decoded));
              break;

            case 'vision.ocr_error':
              final id = decoded['requestId'];
              final text = decoded['message'];

              if (id is String &&
                  id.isNotEmpty &&
                  id.length <= 128 &&
                  text is String) {
                onOCRError(
                  id,
                  text.length <= 500
                      ? text
                      : 'Text recognition returned an invalid error response.',
                );
              }
              break;

            case 'assistant.answer':
              final answer = AssistantAnswer.fromJson(decoded);
              _assistantRequests.remove(answer.requestId)?.complete(answer);
              break;

            case 'assistant.error':
              final id = decoded['requestId'];
              final text = decoded['message'];
              if (id is String && text is String && text.length <= 500) {
                _assistantRequests.remove(id)?.completeError(StateError(text));
              }
              break;

            case 'memory.configured':
              final configuration = VisualMemoryConfiguration.fromJson(decoded);
              _lastMemoryConfiguration = configuration;
              _memoryEnabled = configuration.enabled;
              _memorySemanticConsent = configuration.semanticConsent;
              _memoryMediaConsent = configuration.mediaConsent;
              _memoryLocationConsent = configuration.locationConsent;
              _memoryConfigurationRequests
                  .remove(configuration.requestId)
                  ?.complete(configuration);
              debugPrint('WebRTC: Memory storage = ${configuration.storage}');
              break;

            case 'memory.observation_saved':
              onMemoryObservationSaved(
                VisualMemoryObservationSaved.fromJson(decoded),
              );
              break;

            case 'memory.remember_result':
              final result = VisualMemoryRememberResult.fromJson(decoded);
              _memoryRememberRequests
                  .remove(result.requestId)
                  ?.complete(result);
              if (result.saved) {
                onMemoryObservationSaved(result.observation);
              }
              break;

            case 'memory.search_result':
              final result = VisualMemorySearchResult.fromJson(decoded);
              _memorySearchRequests.remove(result.requestId)?.complete(result);
              break;

            case 'memory.delete_result':
              final id = decoded['requestId'];
              final memoryId = decoded['memoryId'];
              final deleted = decoded['deleted'];
              if (id is String &&
                  id.isNotEmpty &&
                  memoryId is String &&
                  memoryId.isNotEmpty &&
                  deleted is bool) {
                _memoryDeleteRequests.remove(id)?.complete(deleted);
              }
              break;

            case 'memory.location.delete_result':
              final id = decoded['requestId'];
              final memoryId = decoded['memoryId'];
              final deleted = decoded['deleted'];
              if (id is String &&
                  id.isNotEmpty &&
                  memoryId is String &&
                  memoryId.isNotEmpty &&
                  deleted is bool) {
                _memoryDeleteRequests.remove(id)?.complete(deleted);
              }
              break;

            case 'memory.clear_result':
              final id = decoded['requestId'];
              final deleted = decoded['deleted'];
              if (id is String && deleted is num && deleted >= 0) {
                _memoryClearRequests.remove(id)?.complete(deleted.toInt());
              }
              break;

            case 'memory.error':
              final id = decoded['requestId'];
              final text = decoded['message'];
              if (id is String && text is String && text.length <= 500) {
                final error = StateError(text);
                _memorySearchRequests.remove(id)?.completeError(error);
                _memoryRememberRequests.remove(id)?.completeError(error);
                _memoryDeleteRequests.remove(id)?.completeError(error);
                _memoryClearRequests.remove(id)?.completeError(error);
                _memoryConfigurationRequests.remove(id)?.completeError(error);
              }
              break;

            case 'vision.sign':
              final sign = ImportantSign.fromMessage(decoded);
              if (sign != null) onImportantSign?.call(sign);
              break;

            case 'vision.obstacle':
            case 'vision.too_close':
              final alert = VisionAlert.fromMessage(decoded);
              if (alert != null) onVisionAlert?.call(alert);
              break;

            case 'dashboard.live.configured':
              final id = decoded['requestId'];
              final enabled = decoded['enabled'];
              if (id is String && enabled is bool) {
                _dashboardLiveRequests.remove(id)?.complete(enabled);
              }
              break;
          }
        } catch (_) {
          debugPrint('WebRTC: Ignored an invalid data-channel message.');
        }
      };

      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': cameraVideoConstraints(),
      });
      if (connectionGeneration != _connectionGeneration) {
        for (final track in stream.getTracks()) {
          await track.stop();
        }
        await stream.dispose();
        _ensureCurrentConnection(connectionGeneration);
      }

      _localStream = stream;

      for (final track in stream.getVideoTracks()) {
        debugPrint('WebRTC: Camera settings = ${track.getSettings()}');
        await pc.addTrack(track, stream);
        _ensureCurrentConnection(connectionGeneration);
      }

      // IMPORTANT:
      // Our Go/FFmpeg decoder currently supports VP8.
      // Force the phone to offer VP8, not H264.
      await _configureVP8(pc);
      _ensureCurrentConnection(connectionGeneration);

      final iceComplete = Completer<void>();

      pc.onIceGatheringState = (state) {
        debugPrint('WebRTC: ICE gathering = $state');

        if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
            !iceComplete.isCompleted) {
          iceComplete.complete();
        }
      };

      debugPrint('WebRTC: Creating VP8 SDP offer');

      // Speech recognition is a separate, push-to-talk platform service. Do
      // not create an unused receive-only WebRTC audio m-line or take audio
      // focus away from STT/TTS.
      final offer = await pc.createOffer({
        'offerToReceiveAudio': false,
        'offerToReceiveVideo': false,
      });
      _ensureCurrentConnection(connectionGeneration);
      await pc.setLocalDescription(offer);
      _ensureCurrentConnection(connectionGeneration);

      if (pc.iceGatheringState !=
          RTCIceGatheringState.RTCIceGatheringStateComplete) {
        await iceComplete.future.timeout(const Duration(seconds: 15));
        _ensureCurrentConnection(connectionGeneration);
      }

      final local = await pc.getLocalDescription();
      _ensureCurrentConnection(connectionGeneration);

      if (local == null || local.sdp == null) {
        throw StateError('WebRTC local offer unavailable');
      }

      if (!local.sdp!.toUpperCase().contains('VP8/90000')) {
        throw StateError('VP8 is missing from the local SDP offer');
      }
      if (!local.sdp!.contains('m=video ')) {
        throw StateError('Video is missing from the local SDP offer');
      }
      debugPrint(
        'WebRTC: Offer media video=true '
        'audio=${local.sdp!.contains('m=audio ')}',
      );

      debugPrint('WebRTC: Sending VP8 offer to Go');

      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': authorization,
            },
            body: jsonEncode(local.toMap()),
          )
          .timeout(const Duration(seconds: 20));
      _ensureCurrentConnection(connectionGeneration);

      debugPrint('WebRTC: Signaling HTTP ${response.statusCode}');

      if (response.statusCode == 401 || response.statusCode == 403) {
        throw AuthService.responseError(response.body);
      }

      if (response.statusCode != 200) {
        throw StateError(
          'WebRTC signaling failed with HTTP ${response.statusCode}',
        );
      }

      final decoded = jsonDecode(response.body);

      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid WebRTC signaling response');
      }

      final sdp = decoded['sdp'];
      final type = decoded['type'];

      if (sdp is! String || sdp.isEmpty || type != 'answer') {
        throw const FormatException('Invalid WebRTC SDP answer');
      }

      await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
      _ensureCurrentConnection(connectionGeneration);

      debugPrint('WebRTC: Remote SDP answer applied');
      await _preferAnalysisDetail(pc);
      final ready = _dataChannelReady;
      if (ready == null) {
        throw StateError('Vision data channel initialization failed');
      }
      await ready.future.timeout(const Duration(seconds: 15));
      _ensureCurrentConnection(connectionGeneration);
      await configureMemory(
        enabled: _memoryEnabled,
        semanticConsent: _memorySemanticConsent,
        mediaConsent: _memoryMediaConsent,
        locationConsent: _memoryLocationConsent,
      );
      _ensureCurrentConnection(connectionGeneration);
      await configureDashboardLiveView(enabled: _dashboardLiveConsent);
      _ensureCurrentConnection(connectionGeneration);
    } catch (error) {
      debugPrint('WebRTC: Connection failed (${error.runtimeType}).');
      if (connectionGeneration == _connectionGeneration) {
        await _disposeResources(resetDashboardConsent: false);
      }
      rethrow;
    }
  }

  void _ensureCurrentConnection(int generation) {
    if (generation != _connectionGeneration) {
      throw StateError('WebRTC connection attempt was cancelled');
    }
  }

  Future<void> _configureVP8(RTCPeerConnection pc) async {
    final capabilities = await getRtpSenderCapabilities('video');

    final codecs = capabilities.codecs ?? [];

    final vp8Codecs = codecs
        .where((codec) => codec.mimeType.toLowerCase() == 'video/vp8')
        .toList();

    if (vp8Codecs.isEmpty) {
      throw StateError(
        'This device does not advertise VP8 video encoding support',
      );
    }

    final transceivers = await pc.getTransceivers();

    if (transceivers.isEmpty) {
      throw StateError('No video transceiver available for VP8 configuration');
    }

    // This application currently adds exactly one video track.
    await transceivers.first.setCodecPreferences(vp8Codecs);

    debugPrint('WebRTC: VP8 codec selected');
  }

  Future<String> requestOCR() async {
    final channel = _detectionChannel;

    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Vision data channel is not connected');
    }

    final id = 'ocr-${++_ocrSequence}';

    await channel.send(
      RTCDataChannelMessage(
        jsonEncode({'type': 'vision.read_text', 'version': 1, 'requestId': id}),
      ),
    );

    return id;
  }

  /// The user started asking: the server starts describing the current
  /// picture now (only with cloud consent; the picture's faces are blurred).
  Future<void> sendAssistantPrefetch({
    required String language,
    required bool allowCloud,
  }) async {
    final channel = _detectionChannel;
    if (!allowCloud ||
        channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      return;
    }
    try {
      await channel.send(
        RTCDataChannelMessage(
          jsonEncode({
            'type': 'assistant.prefetch',
            'version': 1,
            'language': language.startsWith('ar') ? 'ar' : 'en',
            'allowCloud': allowCloud,
          }),
        ),
      );
    } catch (_) {
      // Only a speed-up: the question still works without it.
    }
  }

  Future<AssistantAnswer> askAssistant({
    required String question,
    required String language,
    required bool allowCloud,
    List<AssistantContextTurn> context = const [],
    ({double latitude, double longitude})? approximateLocation,
  }) async {
    final channel = _detectionChannel;
    final cleanQuestion = question.trim();
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Vision data channel is not connected');
    }
    if (cleanQuestion.length < 2 || cleanQuestion.length > 500) {
      throw StateError('Question must contain between 2 and 500 characters');
    }
    if (_assistantRequests.isNotEmpty) {
      throw StateError('Another assistant question is already pending');
    }

    final id = 'assistant-${++_assistantSequence}';
    final completer = Completer<AssistantAnswer>();
    _assistantRequests[id] = completer;
    try {
      await channel.send(
        RTCDataChannelMessage(
          jsonEncode({
            'type': 'assistant.ask',
            'version': 1,
            'requestId': id,
            'question': cleanQuestion,
            'language': language.startsWith('ar') ? 'ar' : 'en',
            'allowCloud': allowCloud,
            'context': context
                .take(4)
                .map((turn) => turn.toJson())
                .toList(growable: false),
            if (approximateLocation != null)
              'location': {
                'latitude': approximateLocation.latitude,
                'longitude': approximateLocation.longitude,
              },
          }),
        ),
      );
      return await completer.future.timeout(const Duration(seconds: 30));
    } finally {
      _assistantRequests.remove(id);
    }
  }

  Future<VisualMemoryConfiguration> configureMemory({
    required bool enabled,
    required bool semanticConsent,
    required bool mediaConsent,
    required bool locationConsent,
  }) async {
    _memoryEnabled = enabled;
    _memorySemanticConsent = enabled && semanticConsent;
    _memoryMediaConsent = enabled && mediaConsent;
    _memoryLocationConsent = enabled && locationConsent;
    final channel = _detectionChannel;
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Vision data channel is not connected');
    }
    if (_memoryConfigurationRequests.isNotEmpty) {
      throw StateError('Another memory configuration is already pending');
    }
    final id = 'memory-config-${++_memorySequence}';
    final completer = Completer<VisualMemoryConfiguration>();
    _memoryConfigurationRequests[id] = completer;
    try {
      await channel.send(
        RTCDataChannelMessage(
          jsonEncode({
            'type': 'memory.configure',
            'version': 1,
            'requestId': id,
            'memoryEnabled': _memoryEnabled,
            'semanticConsent': _memorySemanticConsent,
            'mediaConsent': _memoryMediaConsent,
            'locationConsent': _memoryLocationConsent,
          }),
        ),
      );
      return await completer.future.timeout(const Duration(seconds: 10));
    } finally {
      _memoryConfigurationRequests.remove(id);
    }
  }

  Future<VisualMemorySearchResult> searchMemory({
    required String query,
    required String language,
  }) async {
    final channel = _detectionChannel;
    final cleanQuery = query.trim();
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Vision data channel is not connected');
    }
    if (cleanQuery.length < 2 || cleanQuery.length > 500) {
      throw StateError(
        'Memory query must contain between 2 and 500 characters',
      );
    }
    if (_memorySearchRequests.isNotEmpty || _memoryClearRequests.isNotEmpty) {
      throw StateError('Another memory request is already pending');
    }
    final id = 'memory-${++_memorySequence}';
    final completer = Completer<VisualMemorySearchResult>();
    _memorySearchRequests[id] = completer;
    try {
      await channel.send(
        RTCDataChannelMessage(
          jsonEncode({
            'type': 'memory.search',
            'version': 1,
            'requestId': id,
            'query': cleanQuery,
            'language': language.startsWith('ar') ? 'ar' : 'en',
            'semanticConsent': _memorySemanticConsent,
          }),
        ),
      );
      return await completer.future.timeout(const Duration(seconds: 25));
    } finally {
      _memorySearchRequests.remove(id);
    }
  }

  Future<VisualMemoryRememberResult> rememberCurrentObservation({
    required bool locationRequested,
    MemoryLocationCapture? location,
  }) async {
    if (!locationRequested && location != null) {
      throw StateError('Location cannot be attached without consent');
    }
    final channel = _detectionChannel;
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Vision data channel is not connected');
    }
    if (_memorySearchRequests.isNotEmpty ||
        _memoryRememberRequests.isNotEmpty ||
        _memoryDeleteRequests.isNotEmpty ||
        _memoryClearRequests.isNotEmpty) {
      throw StateError('Another memory request is already pending');
    }
    final id = 'memory-remember-${++_memorySequence}';
    final completer = Completer<VisualMemoryRememberResult>();
    _memoryRememberRequests[id] = completer;
    try {
      await channel.send(
        RTCDataChannelMessage(
          jsonEncode({
            'type': 'memory.remember',
            'version': 1,
            'requestId': id,
            'locationRequested': locationRequested,
            if (location != null) 'location': location.toJson(),
          }),
        ),
      );
      return await completer.future.timeout(const Duration(seconds: 25));
    } finally {
      _memoryRememberRequests.remove(id);
    }
  }

  Future<bool> deleteMemory(String memoryId) async {
    final channel = _detectionChannel;
    final cleanMemoryId = memoryId.trim();
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Vision data channel is not connected');
    }
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(cleanMemoryId)) {
      throw StateError('The selected memory identifier is invalid');
    }
    if (_memorySearchRequests.isNotEmpty ||
        _memoryRememberRequests.isNotEmpty ||
        _memoryDeleteRequests.isNotEmpty ||
        _memoryClearRequests.isNotEmpty) {
      throw StateError('Another memory request is already pending');
    }
    final id = 'memory-delete-${++_memorySequence}';
    final completer = Completer<bool>();
    _memoryDeleteRequests[id] = completer;
    try {
      await channel.send(
        RTCDataChannelMessage(
          jsonEncode({
            'type': 'memory.delete',
            'version': 1,
            'requestId': id,
            'memoryId': cleanMemoryId,
          }),
        ),
      );
      return await completer.future.timeout(const Duration(seconds: 15));
    } finally {
      _memoryDeleteRequests.remove(id);
    }
  }

  Future<bool> deleteMemoryLocation(String memoryId) async {
    final channel = _detectionChannel;
    final cleanMemoryId = memoryId.trim();
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Vision data channel is not connected');
    }
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(cleanMemoryId)) {
      throw StateError('The selected memory identifier is invalid');
    }
    if (_memorySearchRequests.isNotEmpty ||
        _memoryRememberRequests.isNotEmpty ||
        _memoryDeleteRequests.isNotEmpty ||
        _memoryClearRequests.isNotEmpty) {
      throw StateError('Another memory request is already pending');
    }
    final id = 'memory-location-delete-${++_memorySequence}';
    final completer = Completer<bool>();
    _memoryDeleteRequests[id] = completer;
    try {
      await channel.send(
        RTCDataChannelMessage(
          jsonEncode({
            'type': 'memory.location.delete',
            'version': 1,
            'requestId': id,
            'memoryId': cleanMemoryId,
          }),
        ),
      );
      return await completer.future.timeout(const Duration(seconds: 15));
    } finally {
      _memoryDeleteRequests.remove(id);
    }
  }

  /// Called when the backend confirms an important text sign.
  void Function(ImportantSign sign)? onImportantSign;

  /// Called for obstacle-ahead and camera-too-close warnings.
  void Function(VisionAlert alert)? onVisionAlert;

  /// The phone's approximate position for automatic memories; sent only
  /// while memory location is allowed. Best effort, no reply.
  Future<void> sendLocationHint(MemoryLocationCapture location) async {
    final channel = _detectionChannel;
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      return;
    }
    await channel.send(
      RTCDataChannelMessage(
        jsonEncode({
          'type': 'memory.location_hint',
          'version': 1,
          'location': location.toJson(),
        }),
      ),
    );
  }

  /// Turns background sign scanning on or off for this session.
  Future<void> configureImportantSigns({
    required bool enabled,
    required int repeatSeconds,
  }) async {
    final channel = _detectionChannel;
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      return;
    }
    await channel.send(
      RTCDataChannelMessage(
        jsonEncode({
          'type': 'signs.configure',
          'version': 1,
          'signsEnabled': enabled,
          'cooldownSeconds': repeatSeconds,
        }),
      ),
    );
  }

  Future<bool> configureDashboardLiveView({required bool enabled}) async {
    final channel = _detectionChannel;
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Vision data channel is not connected');
    }
    if (_dashboardLiveRequests.isNotEmpty) {
      throw StateError('Another live-view configuration is already pending');
    }
    final id = 'dashboard-live-${++_dashboardSequence}';
    final completer = Completer<bool>();
    _dashboardLiveRequests[id] = completer;
    try {
      await channel.send(
        RTCDataChannelMessage(
          jsonEncode({
            'type': 'dashboard.live.configure',
            'version': 1,
            'requestId': id,
            'liveViewConsent': enabled,
          }),
        ),
      );
      final confirmed = await completer.future.timeout(
        const Duration(seconds: 10),
      );
      _dashboardLiveConsent = confirmed;
      return confirmed;
    } finally {
      _dashboardLiveRequests.remove(id);
    }
  }

  Future<int> clearMemories() async {
    final channel = _detectionChannel;
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Vision data channel is not connected');
    }
    if (_memorySearchRequests.isNotEmpty ||
        _memoryDeleteRequests.isNotEmpty ||
        _memoryClearRequests.isNotEmpty) {
      throw StateError('Another memory request is already pending');
    }
    final id = 'memory-${++_memorySequence}';
    final completer = Completer<int>();
    _memoryClearRequests[id] = completer;
    try {
      await channel.send(
        RTCDataChannelMessage(
          jsonEncode({'type': 'memory.clear', 'version': 1, 'requestId': id}),
        ),
      );
      return await completer.future.timeout(const Duration(seconds: 15));
    } finally {
      _memoryClearRequests.remove(id);
    }
  }

  Future<void> dispose() async {
    _connectionGeneration++;
    await _disposeResources(resetDashboardConsent: true);
  }

  Future<void> _disposeResources({required bool resetDashboardConsent}) async {
    final pc = _peerConnection;
    final stream = _localStream;
    final channel = _detectionChannel;

    _peerConnection = null;
    _localStream = null;
    _detectionChannel = null;

    final dataChannelReady = _dataChannelReady;
    _dataChannelReady = null;
    if (dataChannelReady != null && !dataChannelReady.isCompleted) {
      // Let an in-flight connect continue to its normal channel-state check;
      // completing with an unobserved error here can surface as an unrelated
      // asynchronous exception when setup failed before the wait was attached.
      dataChannelReady.complete();
    }

    final pending = _assistantRequests.values.toList(growable: false);
    _assistantRequests.clear();
    for (final request in pending) {
      if (!request.isCompleted) {
        request.completeError(StateError('Assistant connection closed'));
      }
    }
    final pendingMemorySearch = _memorySearchRequests.values.toList(
      growable: false,
    );
    final pendingMemoryRemember = _memoryRememberRequests.values.toList(
      growable: false,
    );
    final pendingMemoryDelete = _memoryDeleteRequests.values.toList(
      growable: false,
    );
    final pendingMemoryClear = _memoryClearRequests.values.toList(
      growable: false,
    );
    final pendingMemoryConfiguration = _memoryConfigurationRequests.values
        .toList(growable: false);
    final pendingDashboardLive = _dashboardLiveRequests.values.toList(
      growable: false,
    );
    _memorySearchRequests.clear();
    _memoryRememberRequests.clear();
    _memoryDeleteRequests.clear();
    _memoryClearRequests.clear();
    _memoryConfigurationRequests.clear();
    _dashboardLiveRequests.clear();
    if (resetDashboardConsent) {
      _dashboardLiveConsent = false;
    }
    for (final request in pendingMemorySearch) {
      if (!request.isCompleted) {
        request.completeError(StateError('Memory connection closed'));
      }
    }
    for (final request in pendingMemoryRemember) {
      if (!request.isCompleted) {
        request.completeError(StateError('Memory connection closed'));
      }
    }
    for (final request in pendingMemoryDelete) {
      if (!request.isCompleted) {
        request.completeError(StateError('Memory connection closed'));
      }
    }
    for (final request in pendingMemoryClear) {
      if (!request.isCompleted) {
        request.completeError(StateError('Memory connection closed'));
      }
    }
    for (final request in pendingMemoryConfiguration) {
      if (!request.isCompleted) {
        request.completeError(StateError('Memory connection closed'));
      }
    }
    for (final request in pendingDashboardLive) {
      if (!request.isCompleted) {
        request.completeError(StateError('Live-view connection closed'));
      }
    }

    if (channel != null) {
      channel.onMessage = null;
      channel.onDataChannelState = null;
    }
    if (pc != null) {
      pc.onConnectionState = null;
      pc.onIceConnectionState = null;
      pc.onIceGatheringState = null;
    }

    await runBestEffortCleanup([
      if (channel != null) () => channel.close(),
      if (pc != null) () => pc.close(),
      if (stream != null)
        () async {
          final tracks = stream.getTracks();
          await runBestEffortCleanup(
            tracks.map(
              (track) =>
                  () => track.stop(),
            ),
          );
        },
      if (stream != null) () => stream.dispose(),
      if (pc != null) () => pc.dispose(),
    ]);
  }
}
