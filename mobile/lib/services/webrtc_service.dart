import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;

class VisionDetection {
  final String name;
  final double confidence;

  const VisionDetection({required this.name, required this.confidence});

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

    return VisionDetection(name: name, confidence: value);
  }
}

class VisionResult {
  final DateTime capturedAt;
  final DateTime processedAt;
  final List<VisionDetection> objects;

  const VisionResult({
    required this.capturedAt,
    required this.processedAt,
    required this.objects,
  });

  factory VisionResult.fromJson(Map<String, dynamic> json) {
    final objects = json['objects'];

    if (objects is! List || objects.length > 100) {
      throw const FormatException('Invalid objects array');
    }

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

class WebRTCService {
  static const String signalingUrl = String.fromEnvironment(
    'MMDB_SIGNALING_URL',
    defaultValue: 'http://10.0.2.2:8080/webrtc/offer',
  );

  static const String accessToken = String.fromEnvironment('MMDB_ACCESS_TOKEN');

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

  int _ocrSequence = 0;

  MediaStream? get localStream => _localStream;

  bool get canReadText =>
      _detectionChannel?.state == RTCDataChannelState.RTCDataChannelOpen;

  Future<void> connect({
    required void Function(RTCPeerConnectionState) onStateChanged,
    required void Function(VisionResult) onDetections,
    required void Function(VisionOCRResult) onOCRResult,
    required void Function(String requestId, String message) onOCRError,
  }) async {
    await dispose();

    debugPrint('WebRTC: Connecting to $signalingUrl');

    try {
      final uri = Uri.parse(signalingUrl);

      if (uri.scheme != 'http' && uri.scheme != 'https') {
        throw StateError('Invalid signaling URL');
      }

      if (uri.scheme == 'http' && !kDebugMode && !allowInsecureHttp) {
        throw StateError('Release builds require HTTPS signaling');
      }

      if (accessToken.trim().isEmpty) {
        throw StateError('MMDB_ACCESS_TOKEN is required');
      }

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

      _detectionChannel = channel;

      channel.onDataChannelState = (state) {
        debugPrint('WebRTC: Data channel = $state');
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

            case 'vision.ocr_result':
              onOCRResult(VisionOCRResult.fromJson(decoded));
              break;

            case 'vision.ocr_error':
              final id = decoded['requestId'];
              final text = decoded['message'];

              if (id is String && text is String) {
                onOCRError(id, text);
              }
              break;
          }
        } catch (error) {
          debugPrint('WebRTC: Invalid message: $error');
        }
      };

      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': 'environment',
          'width': {'ideal': 640},
          'height': {'ideal': 480},
        },
      });

      _localStream = stream;

      for (final track in stream.getVideoTracks()) {
        await pc.addTrack(track, stream);
      }

      // IMPORTANT:
      // Our Go/FFmpeg decoder currently supports VP8.
      // Force the phone to offer VP8, not H264.
      await _configureVP8(pc);

      final iceComplete = Completer<void>();

      pc.onIceGatheringState = (state) {
        debugPrint('WebRTC: ICE gathering = $state');

        if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
            !iceComplete.isCompleted) {
          iceComplete.complete();
        }
      };

      debugPrint('WebRTC: Creating VP8 SDP offer');

      final offer = await pc.createOffer();
      await pc.setLocalDescription(offer);

      if (pc.iceGatheringState !=
          RTCIceGatheringState.RTCIceGatheringStateComplete) {
        await iceComplete.future.timeout(const Duration(seconds: 15));
      }

      final local = await pc.getLocalDescription();

      if (local == null || local.sdp == null) {
        throw StateError('WebRTC local offer unavailable');
      }

      if (!local.sdp!.toUpperCase().contains('VP8/90000')) {
        throw StateError('VP8 is missing from the local SDP offer');
      }

      debugPrint('WebRTC: Sending VP8 offer to Go');

      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $accessToken',
            },
            body: jsonEncode(local.toMap()),
          )
          .timeout(const Duration(seconds: 20));

      debugPrint('WebRTC: Signaling HTTP ${response.statusCode}');

      if (response.statusCode != 200) {
        throw StateError(
          'WebRTC signaling HTTP ${response.statusCode}: '
          '${response.body}',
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

      debugPrint('WebRTC: Remote SDP answer applied');
    } catch (error) {
      debugPrint('WebRTC: Connection failed: $error');
      await dispose();
      rethrow;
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

  Future<void> dispose() async {
    final pc = _peerConnection;
    final stream = _localStream;
    final channel = _detectionChannel;

    _peerConnection = null;
    _localStream = null;
    _detectionChannel = null;

    if (channel != null) {
      channel.onMessage = null;
      channel.onDataChannelState = null;
      await channel.close();
    }

    if (pc != null) {
      pc.onConnectionState = null;
      pc.onIceConnectionState = null;
      pc.onIceGatheringState = null;
      await pc.close();
    }

    if (stream != null) {
      for (final track in stream.getTracks()) {
        await track.stop();
      }

      await stream.dispose();
    }

    await pc?.dispose();
  }
}
