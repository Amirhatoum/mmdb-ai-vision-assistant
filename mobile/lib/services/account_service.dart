import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'development_config_service.dart';

/// Signed-in MMDB account on this phone.
///
/// The app never opens a shared development identity on its own: either the
/// person signs in with their own account, or (debug/profile test builds
/// only) explicitly chooses the developer session. The account token is kept
/// in app-private storage and refreshed before it expires; logging out ends
/// the server session too.

enum AuthMode { none, account, development }

class AccountException implements Exception {
  final String message;
  final int? status;

  const AccountException(this.message, [this.status]);

  @override
  String toString() => message;
}

class AccountState {
  final String token;
  final String userId;
  final String role;
  final String email;
  final String displayName;
  final DateTime expiresAt;

  const AccountState({
    required this.token,
    required this.userId,
    required this.role,
    required this.email,
    required this.displayName,
    required this.expiresAt,
  });

  bool get isUser => role == 'user';

  Map<String, Object> toJson() => {
    'token': token,
    'userId': userId,
    'role': role,
    'email': email,
    'displayName': displayName,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
  };

  static AccountState? fromJson(Object? value) {
    if (value is! Map) return null;
    final token = value['token'];
    final userId = value['userId'];
    final role = value['role'];
    final expiresAt = DateTime.tryParse('${value['expiresAt']}');
    if (token is! String ||
        userId is! String ||
        role is! String ||
        expiresAt == null) {
      return null;
    }
    return AccountState(
      token: token,
      userId: userId,
      role: role,
      email: '${value['email'] ?? ''}',
      displayName: '${value['displayName'] ?? ''}',
      expiresAt: expiresAt,
    );
  }
}

class SignInOutcome {
  final AccountState account;
  final String? recoveryCode;

  const SignInOutcome(this.account, this.recoveryCode);
}

/// What one caregiver may see or do. Everything is off until the user turns
/// it on; photos need memories.
class LinkPermissions {
  final bool shareLocation; // approximate last-known location
  final bool liveLocation; // precise, every 30 seconds
  final bool sosAlerts;
  final bool allowCalls;
  final bool shareMemories;
  final bool sharePhotos;
  final bool showActivity;

  /// The caregiver may ask to watch the live camera; the user still says
  /// yes on the phone for every viewing.
  final bool shareCamera;

  const LinkPermissions({
    this.shareLocation = false,
    this.liveLocation = false,
    this.sosAlerts = false,
    this.allowCalls = false,
    this.shareMemories = false,
    this.sharePhotos = false,
    this.showActivity = false,
    this.shareCamera = false,
  });

  /// What the approval screen suggests: emergency alerts only.
  static const suggested = LinkPermissions(sosAlerts: true);

  static LinkPermissions fromJson(Map<String, dynamic> json) => LinkPermissions(
    shareLocation: json['shareLocation'] == true,
    liveLocation: json['liveLocation'] == true,
    sosAlerts: json['sosAlerts'] == true,
    allowCalls: json['allowCalls'] == true,
    shareMemories: json['shareMemories'] == true,
    sharePhotos: json['sharePhotos'] == true,
    showActivity: json['showActivity'] == true,
    shareCamera: json['shareCamera'] == true,
  );

  Map<String, bool> toJson() => {
    'shareLocation': shareLocation,
    'liveLocation': liveLocation,
    'sosAlerts': sosAlerts,
    'allowCalls': allowCalls,
    'shareMemories': shareMemories,
    'sharePhotos': shareMemories && sharePhotos,
    'showActivity': showActivity,
    'shareCamera': shareCamera,
  };

  LinkPermissions copyWith({
    bool? shareLocation,
    bool? liveLocation,
    bool? sosAlerts,
    bool? allowCalls,
    bool? shareMemories,
    bool? sharePhotos,
    bool? showActivity,
    bool? shareCamera,
  }) => LinkPermissions(
    shareLocation: shareLocation ?? this.shareLocation,
    liveLocation: liveLocation ?? this.liveLocation,
    sosAlerts: sosAlerts ?? this.sosAlerts,
    allowCalls: allowCalls ?? this.allowCalls,
    shareMemories: shareMemories ?? this.shareMemories,
    sharePhotos: sharePhotos ?? this.sharePhotos,
    showActivity: showActivity ?? this.showActivity,
    shareCamera: shareCamera ?? this.shareCamera,
  );
}

class CaregiverLinkInfo {
  final String id;
  final String caregiverName;
  final String caregiverEmail;
  final String status;

  /// 'user' when the caregiver entered this user's code, 'caregiver' when
  /// the user entered the caregiver's code.
  final String initiatedBy;
  final LinkPermissions permissions;

  const CaregiverLinkInfo({
    required this.id,
    required this.caregiverName,
    this.caregiverEmail = '',
    required this.status,
    this.initiatedBy = 'user',
    this.permissions = const LinkPermissions(),
  });

  bool get shareLocation =>
      permissions.shareLocation || permissions.liveLocation;
  bool get liveLocation => permissions.liveLocation;
  bool get allowCalls => permissions.allowCalls;

  static CaregiverLinkInfo fromJson(Map<String, dynamic> json) =>
      CaregiverLinkInfo(
        id: '${json['id']}',
        caregiverName: '${json['caregiverName'] ?? ''}',
        caregiverEmail: '${json['caregiverEmail'] ?? ''}',
        status: '${json['status']}',
        initiatedBy: '${json['initiatedBy'] ?? 'user'}',
        permissions: LinkPermissions.fromJson(json),
      );
}

class IncomingCall {
  final String id;
  final String caregiverName;
  final String state;
  final String? offer;
  final String? endedBy;

  const IncomingCall({
    required this.id,
    required this.caregiverName,
    required this.state,
    this.offer,
    this.endedBy,
  });

  static IncomingCall? fromJson(Object? value) {
    if (value is! Map) return null;
    return IncomingCall(
      id: '${value['id']}',
      caregiverName: '${value['caregiverName'] ?? ''}',
      state: '${value['state']}',
      offer: value['offer'] is String ? value['offer'] as String : null,
      endedBy: value['endedBy'] is String ? value['endedBy'] as String : null,
    );
  }

  bool get finished => state == 'ended' || state == 'declined';
}

class AccountService {
  AccountService._();

  static final AccountService instance = AccountService._();

  static const _accountKey = 'mmdb.account.v1';
  static const _modeKey = 'mmdb.auth.mode.v1';
  static const String _configuredServerUrl = String.fromEnvironment(
    'MMDB_SIGNALING_URL',
  );

  http.Client? _client;
  http.Client get client => _client ??= http.Client();
  @visibleForTesting
  set client(http.Client value) => _client = value;
  @visibleForTesting
  Future<Uri> Function()? serverBaseOverride;

  AccountState? _account;
  AuthMode _mode = AuthMode.none;
  Future<void>? _loading;
  Future<AccountState?>? _refreshing;
  final ValueNotifier<AuthMode> modeNotifier = ValueNotifier(AuthMode.none);

  AccountState? get account => _account;
  AuthMode get mode => _mode;

  Future<void> load() => _loading ??= _load();

  /// Reloads from (mocked) storage; tests only.
  @visibleForTesting
  Future<void> signOutLocallyForTest() async {
    _account = null;
    _mode = AuthMode.none;
    _loading = null;
    _refreshing = null;
    await load();
  }

  Future<void> _load() async {
    final preferences = await SharedPreferences.getInstance();
    final storedMode = preferences.getString(_modeKey);
    final raw = preferences.getString(_accountKey);
    if (raw != null) {
      try {
        _account = AccountState.fromJson(jsonDecode(raw));
      } catch (_) {
        _account = null;
      }
    }
    if (storedMode == 'account' && _account != null) {
      _mode = AuthMode.account;
    } else if (storedMode == 'development' && localDevelopmentBuild) {
      _mode = AuthMode.development;
    } else {
      _mode = AuthMode.none;
    }
    modeNotifier.value = _mode;
  }

  Future<void> _persist() async {
    final preferences = await SharedPreferences.getInstance();
    if (_account == null) {
      await preferences.remove(_accountKey);
    } else {
      await preferences.setString(_accountKey, jsonEncode(_account!.toJson()));
    }
    await preferences.setString(_modeKey, switch (_mode) {
      AuthMode.account => 'account',
      AuthMode.development => 'development',
      AuthMode.none => 'none',
    });
    modeNotifier.value = _mode;
  }

  /// Developer session: test builds only, chosen explicitly by a tap.
  Future<void> useDevelopmentSession() async {
    if (!localDevelopmentBuild) {
      throw const AccountException(
        'The developer session is not available in this build.',
      );
    }
    _mode = AuthMode.development;
    await _persist();
  }

  /// Leaves the developer session so the sign-in screen appears (to sign in
  /// or create the account that caregivers link to). Nothing is deleted; the
  /// developer session can be chosen again on that screen.
  /// Set when the user chose Link a caregiver before signing in, so the
  /// linking screen opens right after sign-in.
  bool openLinkAfterSignIn = false;

  Future<void> leaveDevelopmentSession() async {
    if (_mode != AuthMode.development) return;
    _mode = AuthMode.none;
    await _persist();
  }

  Future<Uri> serverBase() async {
    final override = serverBaseOverride;
    if (override != null) return override();
    var signaling = _configuredServerUrl.trim();
    if (signaling.isEmpty &&
        localDevelopmentBuild &&
        defaultTargetPlatform == TargetPlatform.android) {
      signaling = (await DevelopmentConfigService.instance.load()).signalingUrl;
    }
    final uri = Uri.tryParse(signaling);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const AccountException(
        'The MMDB server address is not configured.',
      );
    }
    return uri.replace(path: '', query: null, fragment: null);
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Object? body,
    String? token,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final base = await serverBase();
    final uri = base.replace(path: '/api/v1$path');
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) headers['Content-Type'] = 'application/json';
    if (token != null) headers['Authorization'] = 'Bearer $token';
    final request = http.Request(method, uri)..headers.addAll(headers);
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(
      await client.send(request).timeout(timeout),
    ).timeout(timeout);
    Map<String, dynamic> payload = {};
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) payload = decoded;
    } catch (_) {}
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AccountException(
        '${payload['error'] ?? 'Request failed (${response.statusCode})'}',
        response.statusCode,
      );
    }
    return payload;
  }

  Future<SignInOutcome> _completeSignIn(
    Map<String, dynamic> payload,
    String email,
  ) async {
    final token = payload['accessToken'];
    if (token is! String) {
      throw const AccountException('The server did not return a session.');
    }
    final account = AccountState(
      token: token,
      userId: '${payload['userId']}',
      role: '${payload['role']}',
      email: email.trim().toLowerCase(),
      displayName: '',
      expiresAt:
          DateTime.tryParse('${payload['expiresAt']}') ??
          DateTime.now().add(const Duration(hours: 11)),
    );
    _account = account;
    _mode = AuthMode.account;
    await _persist();
    unawaited(_loadProfileName());
    return SignInOutcome(account, payload['recoveryCode'] as String?);
  }

  Future<void> _loadProfileName() async {
    try {
      final payload = await authorized('GET', '/account');
      final profile = payload['account'];
      final current = _account;
      if (profile is Map && current != null) {
        _account = AccountState(
          token: current.token,
          userId: current.userId,
          role: current.role,
          email: '${profile['email'] ?? current.email}',
          displayName: '${profile['displayName'] ?? ''}',
          expiresAt: current.expiresAt,
        );
        await _persist();
      }
    } catch (_) {}
  }

  Future<SignInOutcome> signIn(String email, String password) async =>
      _completeSignIn(
        await _send(
          'POST',
          '/auth/login',
          body: {'email': email, 'password': password, 'client': 'mobile'},
        ),
        email,
      );

  Future<SignInOutcome> signUp({
    required String email,
    required String password,
    required String displayName,
    required String language,
    String role = 'user',
  }) async => _completeSignIn(
    await _send(
      'POST',
      '/auth/signup',
      body: {
        'email': email,
        'password': password,
        'displayName': displayName,
        'language': language,
        'role': role,
        'client': 'mobile',
      },
    ),
    email,
  );

  Future<SignInOutcome> recover(
    String email,
    String recoveryCode,
    String newPassword,
  ) async => _completeSignIn(
    await _send(
      'POST',
      '/auth/recover',
      body: {
        'email': email,
        'recoveryCode': recoveryCode,
        'newPassword': newPassword,
        'client': 'mobile',
      },
    ),
    email,
  );

  Future<void> signOut() async {
    final current = _account;
    _account = null;
    _mode = AuthMode.none;
    await _persist();
    if (current != null) {
      try {
        await _send('POST', '/auth/logout', token: current.token);
      } catch (_) {
        // The local session is gone either way.
      }
    }
  }

  /// A valid bearer token for the signed-in account, refreshed when less
  /// than two hours remain. Throws when the session has ended.
  Future<String> accessToken() async {
    await load();
    final current = _account;
    if (_mode != AuthMode.account || current == null) {
      throw const AccountException('Sign in to your MMDB account.', 401);
    }
    final now = DateTime.now().toUtc();
    if (current.expiresAt.isBefore(now)) {
      await _sessionEnded();
      throw const AccountException('Your session expired. Sign in again.', 401);
    }
    if (current.expiresAt.difference(now) < const Duration(hours: 2)) {
      final refreshed = await (_refreshing ??= _refresh(current)
          .whenComplete(() => _refreshing = null));
      if (refreshed != null) return refreshed.token;
    }
    return current.token;
  }

  Future<AccountState?> _refresh(AccountState current) async {
    try {
      final payload = await _send(
        'POST',
        '/account/refresh',
        token: current.token,
      );
      final token = payload['accessToken'];
      if (token is! String) return null;
      _account = AccountState(
        token: token,
        userId: current.userId,
        role: current.role,
        email: current.email,
        displayName: current.displayName,
        expiresAt:
            DateTime.tryParse('${payload['expiresAt']}') ?? current.expiresAt,
      );
      await _persist();
      return _account;
    } on AccountException catch (error) {
      if (error.status == 401) await _sessionEnded();
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _sessionEnded() async {
    _account = null;
    _mode = AuthMode.none;
    await _persist();
  }

  Future<Map<String, dynamic>> authorized(
    String method,
    String path, {
    Object? body,
  }) async {
    final token = await accessToken();
    try {
      return await _send(method, path, body: body, token: token);
    } on AccountException catch (error) {
      if (error.status == 401) await _sessionEnded();
      rethrow;
    }
  }

  // ---------------------------------------------------------------- links

  Future<List<CaregiverLinkInfo>> links() async {
    final payload = await authorized('GET', '/account/links');
    final items = payload['links'];
    if (items is! List) return const [];
    return items
        .whereType<Map<String, dynamic>>()
        .where((item) => item['status'] != 'invited')
        .map(CaregiverLinkInfo.fromJson)
        .toList();
  }

  Future<({String code, DateTime expiresAt})> createInvite() async {
    final payload = await authorized('POST', '/account/links/invite');
    return (
      code: '${payload['code']}',
      expiresAt: DateTime.tryParse('${payload['expiresAt']}') ?? DateTime.now(),
    );
  }

  /// Approves a pending request or changes an active link's permissions.
  Future<void> setPermissions(String id, LinkPermissions permissions) =>
      authorized(
        'PUT',
        '/account/links/$id/permissions',
        body: permissions.toJson(),
      );

  /// Declines a pending request; the caregiver never sees anything.
  Future<void> rejectLink(String id) =>
      authorized('POST', '/account/links/$id/reject');

  /// Enters a code that a caregiver created on the dashboard. Returns the
  /// pending link, which still needs the user's approval.
  Future<String> redeemCaregiverCode(String code) async {
    final payload = await authorized(
      'POST',
      '/account/links/redeem',
      body: {'code': code},
    );
    return '${payload['linkId']}';
  }

  Future<void> revokeLink(String id) =>
      authorized('DELETE', '/account/links/$id');

  Future<void> changePassword(String current, String next) async {
    final payload = await authorized(
      'POST',
      '/account/password',
      body: {'currentPassword': current, 'newPassword': next},
    );
    final token = payload['accessToken'];
    final account = _account;
    if (token is String && account != null) {
      _account = AccountState(
        token: token,
        userId: account.userId,
        role: account.role,
        email: account.email,
        displayName: account.displayName,
        expiresAt:
            DateTime.tryParse('${payload['expiresAt']}') ?? account.expiresAt,
      );
      await _persist();
    }
  }

  // ------------------------------------------------- presence and location

  /// From the latest heartbeat: a caregiver asking to see the camera.
  CameraRequest? pendingCameraRequest;

  /// From the latest heartbeat: caregivers currently watching the camera.
  List<String> cameraSharingWith = const [];

  Future<IncomingCall?> heartbeat({required bool assistantActive}) async {
    final payload = await authorized(
      'POST',
      '/account/presence',
      body: {'assistantActive': assistantActive},
    );
    pendingCameraRequest = CameraRequest.fromJson(payload['cameraRequest']);
    final sharing = payload['cameraSharingWith'];
    cameraSharingWith = sharing is List
        ? [
            for (final entry in sharing)
              if (entry is Map && entry['caregiverName'] is String)
                entry['caregiverName'] as String,
          ]
        : const [];
    return IncomingCall.fromJson(payload['call']);
  }

  Future<void> answerCameraRequest(String caregiverId, bool accept) =>
      authorized(
        'POST',
        '/account/camera/$caregiverId/${accept ? 'accept' : 'decline'}',
      );

  /// Stops every camera share at once (the user's Stop button, or the
  /// assistant stopping).
  Future<void> stopCameraSharing() => authorized('DELETE', '/account/camera');

  Future<bool> shareLocation(
    double latitude,
    double longitude,
    double? accuracy,
  ) async {
    final payload = await authorized(
      'POST',
      '/account/location',
      body: {
        'latitude': latitude,
        'longitude': longitude,
        'accuracyM': ?accuracy,
      },
    );
    return payload['sharing'] == true;
  }

  Future<void> stopSharingLocation() =>
      authorized('DELETE', '/account/location');

  // ------------------------------------------------------------------- SOS

  Future<({String id, int caregiversNotified})> raiseSos({
    String kind = 'manual',
    double? latitude,
    double? longitude,
  }) async {
    final payload = await authorized(
      'POST',
      '/account/sos',
      body: {
        'kind': kind,
        if (latitude != null && longitude != null) 'latitude': latitude,
        if (latitude != null && longitude != null) 'longitude': longitude,
      },
    );
    return (
      id: '${payload['id']}',
      caregiversNotified: (payload['caregiversNotified'] as num?)?.toInt() ?? 0,
    );
  }

  Future<Map<String, dynamic>?> sosAlert(String id) async {
    final payload = await authorized('GET', '/account/sos');
    final alerts = payload['alerts'];
    if (alerts is! List) return null;
    for (final alert in alerts.whereType<Map<String, dynamic>>()) {
      if (alert['id'] == id) return alert;
    }
    return null;
  }

  Future<void> cancelSos(String id) =>
      authorized('POST', '/account/sos/$id/cancel');

  // ----------------------------------------------------------------- calls

  Future<IncomingCall?> answerCall(String id, {required bool accept}) async =>
      IncomingCall.fromJson(
        (await authorized(
          'POST',
          '/account/calls/$id/answer',
          body: {'accept': accept},
        ))['call'],
      );

  Future<void> sendCallAnswer(String id, String sdp) =>
      authorized('POST', '/account/calls/$id/sdp', body: {'answer': sdp});

  Future<IncomingCall?> call(String id) async => IncomingCall.fromJson(
    (await authorized('GET', '/account/calls/$id'))['call'],
  );

  Future<void> endCall(String id) =>
      authorized('POST', '/account/calls/$id/end');
}

/// A linked caregiver asking to watch the live camera.
class CameraRequest {
  const CameraRequest({required this.caregiverId, required this.caregiverName});

  final String caregiverId;
  final String caregiverName;

  static CameraRequest? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['caregiverId'];
    final name = value['caregiverName'];
    if (id is! String || id.isEmpty) return null;
    return CameraRequest(
      caregiverId: id,
      caregiverName: name is String && name.isNotEmpty ? name : 'Caregiver',
    );
  }
}
