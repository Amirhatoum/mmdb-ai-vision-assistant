import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'account_service.dart';
import 'location_service.dart';

/// Keeps linked caregivers informed while the app is open: a presence
/// heartbeat (phone online, assistant active), the latest location only when
/// at least one caregiver was given that permission, and incoming voice-call
/// requests. Runs only for a signed-in blind-user account.
class CaregiverLiveService {
  CaregiverLiveService({
    AccountService? accounts,
    LocationService? location,
    // Short enough that a call or camera request reaches the phone within a
    // few seconds; each tick is one small request to the local backend.
    this.interval = const Duration(seconds: 5),
  }) : _accounts = accounts ?? AccountService.instance,
       _location = location ?? LocationService();

  final AccountService _accounts;
  final LocationService _location;
  final Duration interval;

  Timer? _timer;
  bool _running = false;
  bool _ticking = false;
  bool assistantActive = false;
  DateTime? _linksCheckedAt;
  bool _anyLocationSharing = false;
  String? _announcedCallId;

  /// Called once per new ringing call.
  void Function(IncomingCall call)? onIncomingCall;

  /// Called once per new camera request from a caregiver.
  void Function(CameraRequest request)? onCameraRequest;

  /// Called when the list of caregivers watching the camera changes.
  void Function(List<String> names)? onCameraSharingChanged;
  String? _announcedCameraRequest;
  List<String> _cameraSharing = const [];

  bool get enabled =>
      _accounts.mode == AuthMode.account &&
      (_accounts.account?.isUser ?? false);

  void start() {
    if (_running) return;
    _running = true;
    unawaited(tick());
    _timer = Timer.periodic(interval, (_) => unawaited(tick()));
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  /// Forces a fresh look at link permissions (after the user changes them).
  void linksChanged() {
    _linksCheckedAt = null;
    _locationSentAt = null;
  }

  /// Checks for calls, camera requests and sharing changes right away.
  Future<void> refreshNow() => tick();

  bool _anyLiveLocation = false;
  DateTime? _locationSentAt;

  @visibleForTesting
  Future<void> tick() async {
    if (!enabled || _ticking) return;
    _ticking = true;
    try {
      final call = await _accounts.heartbeat(assistantActive: assistantActive);
      if (call != null &&
          call.state == 'ringing' &&
          call.id != _announcedCallId) {
        _announcedCallId = call.id;
        onIncomingCall?.call(call);
      }
      final cameraRequest = _accounts.pendingCameraRequest;
      if (cameraRequest == null) {
        _announcedCameraRequest = null;
      } else if (cameraRequest.caregiverId != _announcedCameraRequest) {
        _announcedCameraRequest = cameraRequest.caregiverId;
        onCameraRequest?.call(cameraRequest);
      }
      final sharing = _accounts.cameraSharingWith;
      if (sharing.join('|') != _cameraSharing.join('|')) {
        _cameraSharing = sharing;
        onCameraSharingChanged?.call(sharing);
      }
      final now = DateTime.now();
      if (_linksCheckedAt == null ||
          now.difference(_linksCheckedAt!) > const Duration(minutes: 5)) {
        final links = await _accounts.links();
        _anyLocationSharing = links.any(
          (link) => link.status == 'active' && link.shareLocation,
        );
        _anyLiveLocation = links.any(
          (link) => link.status == 'active' && link.liveLocation,
        );
        _linksCheckedAt = now;
      }
      // Live sharing updates every tick; last-known sharing every 10 min.
      final due =
          _anyLiveLocation ||
          _locationSentAt == null ||
          now.difference(_locationSentAt!) >= const Duration(minutes: 10);
      if (_anyLocationSharing && due) {
        try {
          final position = await _location.getCurrentLocation();
          final stored = await _accounts.shareLocation(
            position.latitude,
            position.longitude,
            position.accuracyMeters,
          );
          _locationSentAt = now;
          if (!stored) _anyLocationSharing = false;
        } catch (_) {
          // Location unavailable this round (permission, indoors); presence
          // still went through.
        }
      }
    } catch (_) {
      // Offline or session ended; the next tick retries.
    } finally {
      _ticking = false;
    }
  }
}

/// One audio-only call with a caregiver. The phone never answers by itself:
/// [accept] is called only after the user said yes.
class CaregiverCallSession {
  CaregiverCallSession(this.call, {AccountService? accounts})
    : _accounts = accounts ?? AccountService.instance;

  final IncomingCall call;
  final AccountService _accounts;
  RTCPeerConnection? _peer;
  MediaStream? _microphone;
  Timer? _poll;
  bool _closed = false;

  /// Called when the caregiver hangs up, the link is revoked, or it fails.
  void Function(String reason)? onEnded;
  void Function()? onConnected;

  Future<void> decline() async {
    _closed = true;
    try {
      await _accounts.answerCall(call.id, accept: false);
    } catch (_) {}
  }

  Future<void> accept() async {
    final accepted = await _accounts.answerCall(call.id, accept: true);
    final offer = accepted?.offer;
    if (offer == null || accepted!.finished) {
      throw const AccountException('The call is no longer available.');
    }
    _microphone = await navigator.mediaDevices.getUserMedia({
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': false,
    });
    final peer = await createPeerConnection({
      'iceServers': <Map<String, dynamic>>[],
    });
    _peer = peer;
    for (final track in _microphone!.getAudioTracks()) {
      await peer.addTrack(track, _microphone!);
    }
    peer.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        onConnected?.call();
      }
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(end(reason: 'failed'));
      }
    };
    await peer.setRemoteDescription(RTCSessionDescription(offer, 'offer'));
    final answer = await peer.createAnswer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': false,
    });
    await peer.setLocalDescription(answer);
    await _waitForIce(peer);
    final local = await peer.getLocalDescription();
    await _accounts.sendCallAnswer(call.id, local?.sdp ?? answer.sdp ?? '');
    await Helper.setSpeakerphoneOn(true);
    _poll = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_checkState()),
    );
  }

  Future<void> _waitForIce(RTCPeerConnection peer) async {
    if (peer.iceGatheringState ==
        RTCIceGatheringState.RTCIceGatheringStateComplete) {
      return;
    }
    final done = Completer<void>();
    peer.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !done.isCompleted) {
        done.complete();
      }
    };
    await done.future.timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  Future<void> _checkState() async {
    if (_closed) return;
    try {
      final current = await _accounts.call(call.id);
      if (current == null || current.finished) {
        await end(reason: current?.endedBy ?? 'ended', notifyServer: false);
      }
    } on AccountException catch (error) {
      if (error.status == 404) await end(reason: 'ended', notifyServer: false);
    } catch (_) {}
  }

  Future<void> end({String reason = 'user', bool notifyServer = true}) async {
    if (_closed) return;
    _closed = true;
    _poll?.cancel();
    if (notifyServer) {
      try {
        await _accounts.endCall(call.id);
      } catch (_) {}
    }
    try {
      for (final track
          in _microphone?.getTracks() ?? const <MediaStreamTrack>[]) {
        await track.stop();
      }
      await _microphone?.dispose();
      await _peer?.close();
    } catch (_) {}
    _microphone = null;
    _peer = null;
    onEnded?.call(reason);
  }
}
