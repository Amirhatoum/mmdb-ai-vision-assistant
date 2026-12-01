import 'dart:async';

import 'webrtc_service.dart';

typedef AlertSpeaker = Future<void> Function(String text, String language);

class AlertConfig {
  final Duration maximumAge;
  final Duration futureTolerance;
  final Duration confirmationWindow;
  final int confirmationsRequired;
  final double dogConfidence;
  final Duration dogCooldown;
  final Duration doorCooldown;
  final Duration barrierCooldown;
  final Duration obstacleCooldown;
  final Duration hazardCooldown;
  final Duration trafficSignCooldown;
  final double obstacleConfidence;
  final double hazardConfidence;
  final double trafficSignConfidence;

  /// Research-only pothole and traffic-sign speech. Off in the release:
  /// those specialist models are not validated for users.
  final bool specializedHazardSpeech;

  const AlertConfig({
    this.maximumAge = const Duration(seconds: 8),
    this.futureTolerance = const Duration(seconds: 10),
    this.confirmationWindow = const Duration(seconds: 12),
    this.confirmationsRequired = 2,
    this.dogConfidence = 0.55,
    this.dogCooldown = const Duration(seconds: 30),
    this.doorCooldown = const Duration(seconds: 20),
    this.barrierCooldown = const Duration(seconds: 30),
    this.obstacleCooldown = const Duration(seconds: 18),
    this.hazardCooldown = const Duration(seconds: 12),
    this.trafficSignCooldown = const Duration(seconds: 45),
    this.obstacleConfidence = 0.55,
    this.hazardConfidence = 0.45,
    this.trafficSignConfidence = 0.85,
    this.specializedHazardSpeech = false,
  });
}

class SceneAlertCoordinator {
  SceneAlertCoordinator({
    required this.speaker,
    required this.cancelSpeech,
    this.config = const AlertConfig(),
    DateTime Function()? now,
  }) : _now = now ?? (() => DateTime.now().toUtc());

  final AlertSpeaker speaker;
  final Future<void> Function() cancelSpeech;
  final AlertConfig config;
  final DateTime Function() _now;

  final Map<String, _Candidate> _candidates = {};
  final Map<String, DateTime> _lastAnnouncedAt = {};
  final Map<String, String> _lastAnnouncedState = {};
  final List<_PendingAlert> _pending = [];

  Future<void> _speechChain = Future.value();
  SceneObservation? _latestScene;
  bool _active = false;
  bool _muted = false;
  bool _explicitResponse = false;
  bool _routineSpeaking = false;
  String _language = 'en';
  int _sessionGeneration = 0;
  int _speechGeneration = 0;
  int _explicitResponseGeneration = 0;

  Future<void> get idle => _speechChain;
  bool get muted => _muted;

  /// True while the server's distance warnings ("Careful, a couch ahead,
  /// about 1 meter") are on. They describe the same objects, so the
  /// generic "may obstruct your path" warning stays silent: on the TECNO
  /// both spoke about one couch, one over the other.
  bool distanceWarningsActive = false;

  void startSession({String language = 'en'}) {
    _sessionGeneration++;
    _speechGeneration++;
    _explicitResponseGeneration++;
    _active = true;
    _language = language.startsWith('ar') ? 'ar' : 'en';
    _explicitResponse = false;
    _routineSpeaking = false;
    _resetObservations();
  }

  void setLanguage(String language) {
    _language = language.startsWith('ar') ? 'ar' : 'en';
  }

  Future<void> setMuted(bool value) async {
    _muted = value;
    if (value) {
      _pending.clear();
      _speechGeneration++;
      if (_routineSpeaking && !_explicitResponse) {
        await cancelSpeech();
      }
    }
  }

  Future<int> beginExplicitResponse() async {
    final generation = ++_explicitResponseGeneration;
    _explicitResponse = true;
    _speechGeneration++;
    if (_routineSpeaking) {
      try {
        await cancelSpeech();
      } catch (_) {
        // The explicit user response remains authoritative even when a
        // platform speech engine reports a cancellation failure.
      }
    }
    return generation;
  }

  void endExplicitResponse([int? generation]) {
    if (generation != null && generation != _explicitResponseGeneration) {
      return;
    }
    _explicitResponse = false;
    if (!_active || _muted || _pending.isEmpty) return;

    _pending.removeWhere((alert) => !_isFresh(alert.observedAt));
    if (_pending.isEmpty) return;
    _pending.sort((a, b) => b.priority.compareTo(a.priority));
    final next = _pending.first;
    _pending.clear();
    _queueSpeech(next);
  }

  Future<void> cancelSession() async {
    _active = false;
    _sessionGeneration++;
    _speechGeneration++;
    _explicitResponseGeneration++;
    _explicitResponse = false;
    _resetObservations();
    if (_routineSpeaking) {
      await cancelSpeech();
    }
    _routineSpeaking = false;
  }

  void _resetObservations() {
    _candidates.clear();
    _lastAnnouncedAt.clear();
    _lastAnnouncedState.clear();
    _pending.clear();
    _latestScene = null;
  }

  bool _isFresh(DateTime capturedAt) {
    final age = _now().difference(capturedAt.toUtc());
    return age <= config.maximumAge && age >= -config.futureTolerance;
  }

  void processDetections(VisionResult result) {
    if (!_active || _muted || !_isFresh(result.capturedAt)) return;

    if (!distanceWarningsActive) _processPriorityObstacle(result);
    _processTrafficSign(result);

    final dogs = result.objects.where(
      (item) =>
          item.name.toLowerCase() == 'dog' &&
          item.confidence >= config.dogConfidence &&
          item.box != null,
    );
    if (dogs.isEmpty) return;

    final dog = dogs.reduce(
      (current, next) => next.confidence > current.confidence ? next : current,
    );
    if (_looksLikeScreenContent(dog, result.objects)) return;

    final scene = _latestScene;
    final sceneIsFresh = scene != null && _isFresh(scene.capturedAt);
    if (sceneIsFresh &&
        (scene.dogContext == 'depiction' || scene.dogContext == 'no_dog')) {
      return;
    }

    final direction = _direction(dog.box!);
    final tentative = sceneIsFresh && scene.dogContext == 'unclear';
    _confirm(
      feature: 'dog',
      state: direction,
      observedAt: result.capturedAt,
      cooldown: config.dogCooldown,
      priority: 1,
      allowStateChangeDuringCooldown: false,
      text: _dogMessage(direction, tentative: tentative),
    );
  }

  void _processTrafficSign(VisionResult result) {
    if (!config.specializedHazardSpeech) return;
    const supported = {
      'roadwork sign',
      'pedestrian crossing sign',
      'children crossing sign',
      'poor road surface sign',
      'stop sign',
      'yield sign',
    };
    final candidates = result.objects
        .where(
          (item) =>
              item.kind == 'traffic-sign' &&
              item.box != null &&
              item.confidence >= config.trafficSignConfidence &&
              supported.contains(item.name.toLowerCase()),
        )
        .toList(growable: false);
    if (candidates.isEmpty) return;

    candidates.sort(
      (left, right) => right.confidence.compareTo(left.confidence),
    );
    final candidate = candidates.first;
    final name = candidate.name.toLowerCase();
    final direction = candidate.spatialPosition == 'unknown'
        ? _direction(candidate.box!)
        : candidate.spatialPosition;
    _confirm(
      feature: 'traffic-sign:$name',
      state: direction,
      observedAt: result.capturedAt,
      cooldown: config.trafficSignCooldown,
      priority: 3,
      allowStateChangeDuringCooldown: false,
      text: _trafficSignMessage(name, direction),
    );
  }

  void _processPriorityObstacle(VisionResult result) {
    const obstacleClasses = {
      'person',
      'bicycle',
      'car',
      'motorcycle',
      'bus',
      'truck',
      'chair',
      'bench',
    };
    // Keep proactive safety speech aligned with locally qualified specialist
    // weights. A model/configuration change must not silently turn an
    // unvalidated class label into a spoken hazard claim.
    const supportedHazardClasses = {'pothole'};
    final candidates = result.objects
        .where((item) {
          final name = item.name.toLowerCase();
          if (name == 'dog' || item.box == null) return false;
          if (item.relativeProximity == 'far') return false;
          final visuallyRelevant =
              item.visualPriority == 'high' || item.relativeProximity == 'near';
          if (!visuallyRelevant) return false;
          if (item.kind == 'hazard') {
            return config.specializedHazardSpeech &&
                supportedHazardClasses.contains(name) &&
                item.confidence >= config.hazardConfidence;
          }
          return item.kind == 'object' &&
              obstacleClasses.contains(name) &&
              item.confidence >= config.obstacleConfidence;
        })
        .toList(growable: false);
    if (candidates.isEmpty) return;

    int score(VisionDetection item) {
      var value = item.kind == 'hazard' ? 100 : 0;
      if (item.relativeProximity == 'near') value += 20;
      if (item.visualPriority == 'high') value += 10;
      value += (item.confidence * 10).round();
      return value;
    }

    candidates.sort((left, right) => score(right).compareTo(score(left)));
    final candidate = candidates.first;
    final direction = candidate.spatialPosition == 'unknown'
        ? _direction(candidate.box!)
        : candidate.spatialPosition;
    final name = candidate.name.toLowerCase().replaceAll('_', ' ');
    final hazard = candidate.kind == 'hazard';
    _confirm(
      feature: hazard ? 'hazard:$name' : 'obstacle:$name',
      state: direction,
      observedAt: result.capturedAt,
      cooldown: hazard ? config.hazardCooldown : config.obstacleCooldown,
      priority: hazard ? 5 : 4,
      allowStateChangeDuringCooldown: hazard,
      text: _obstacleMessage(name, direction, hazard: hazard),
    );
  }

  String _obstacleMessage(
    String name,
    String direction, {
    required bool hazard,
  }) {
    if (_language == 'ar') {
      final where = switch (direction) {
        'left' => 'على اليسار',
        'right' => 'على اليمين',
        _ => 'في الأمام',
      };
      return hazard
          ? name == 'pothole'
                ? 'قد تكون هناك حفرة في الطريق $where. تابع بحذر.'
                : 'يوجد خطر محتمل $where. تابع بحذر.'
          : 'يوجد عائق محتمل $where. تابع بحذر.';
    }
    final where = switch (direction) {
      'left' => 'to your left',
      'right' => 'to your right',
      _ => 'ahead',
    };
    if (hazard) {
      return 'Possible $name $where. Proceed carefully.';
    }
    return 'A $name is $where and may obstruct your path.';
  }

  String _trafficSignMessage(String name, String direction) {
    if (_language == 'ar') {
      final localizedName = switch (name) {
        'roadwork sign' => 'إشارة أعمال طرق',
        'pedestrian crossing sign' => 'إشارة ممر مشاة',
        'children crossing sign' => 'إشارة عبور أطفال',
        'poor road surface sign' => 'إشارة سطح طريق سيئ',
        'stop sign' => 'إشارة توقف',
        'yield sign' => 'إشارة إفساح الطريق',
        _ => 'إشارة مرور',
      };
      final where = switch (direction) {
        'left' => 'على اليسار',
        'right' => 'على اليمين',
        _ => 'في الأمام',
      };
      return 'قد تكون هناك $localizedName $where.';
    }
    final where = switch (direction) {
      'left' => 'to your left',
      'right' => 'to your right',
      _ => 'ahead',
    };
    return 'Possible $name $where.';
  }

  void processScene(SceneObservation observation) {
    if (!_active || _muted || !_isFresh(observation.capturedAt)) return;
    _latestScene = observation;

    if (const {
      'open',
      'closed',
      'partially_open',
    }.contains(observation.doorState)) {
      _confirm(
        feature: 'door',
        state: observation.doorState,
        observedAt: observation.capturedAt,
        cooldown: config.doorCooldown,
        priority: 2,
        allowStateChangeDuringCooldown: true,
        text: _doorMessage(observation.doorState),
      );
    } else {
      _candidates.remove('door');
    }

    if (observation.pathState == 'blocked') {
      _confirm(
        feature: 'barrier',
        state: 'blocked',
        observedAt: observation.capturedAt,
        cooldown: config.barrierCooldown,
        priority: 3,
        allowStateChangeDuringCooldown: false,
        text: _barrierMessage(),
      );
    } else {
      _candidates.remove('barrier');
    }
  }

  void _confirm({
    required String feature,
    required String state,
    required DateTime observedAt,
    required Duration cooldown,
    required int priority,
    required bool allowStateChangeDuringCooldown,
    required String text,
  }) {
    final timestamp = observedAt.toUtc();
    final previous = _candidates[feature];
    late final _Candidate candidate;
    if (previous == null ||
        previous.state != state ||
        timestamp.difference(previous.lastSeen).abs() >
            config.confirmationWindow) {
      candidate = _Candidate(state: state, count: 1, lastSeen: timestamp);
    } else if (previous.lastSeen == timestamp) {
      return;
    } else {
      candidate = _Candidate(
        state: state,
        count: previous.count + 1,
        lastSeen: timestamp,
      );
    }
    _candidates[feature] = candidate;

    if (candidate.count < config.confirmationsRequired) return;
    _candidates[feature] = _Candidate(
      state: state,
      count: 0,
      lastSeen: timestamp,
    );

    final lastAt = _lastAnnouncedAt[feature];
    final stateChanged = _lastAnnouncedState[feature] != state;
    if (lastAt != null &&
        _now().difference(lastAt) < cooldown &&
        !(allowStateChangeDuringCooldown && stateChanged)) {
      return;
    }

    _lastAnnouncedAt[feature] = _now();
    _lastAnnouncedState[feature] = state;
    final alert = _PendingAlert(
      feature: feature,
      text: text,
      language: _language,
      observedAt: timestamp,
      priority: priority,
    );
    if (_explicitResponse) {
      if (priority >= 5) {
        _queueUrgentSpeech(alert);
        return;
      }
      _pending.removeWhere((item) => item.feature == feature);
      _pending.add(alert);
      return;
    }
    _queueSpeech(alert);
  }

  void _queueUrgentSpeech(_PendingAlert alert) {
    final session = _sessionGeneration;
    final speech = ++_speechGeneration;
    _speechChain = _speechChain
        .then((_) async {
          if (!_active ||
              _muted ||
              session != _sessionGeneration ||
              speech != _speechGeneration ||
              !_isFresh(alert.observedAt)) {
            return;
          }
          await cancelSpeech();
          if (!_active || _muted || session != _sessionGeneration) return;
          _routineSpeaking = true;
          try {
            await speaker(alert.text, alert.language);
          } finally {
            _routineSpeaking = false;
          }
        })
        .catchError((_) {
          _routineSpeaking = false;
        });
  }

  void _queueSpeech(_PendingAlert alert) {
    final session = _sessionGeneration;
    final speech = _speechGeneration;
    _speechChain = _speechChain
        .then((_) async {
          if (!_active ||
              _muted ||
              _explicitResponse ||
              session != _sessionGeneration ||
              speech != _speechGeneration ||
              !_isFresh(alert.observedAt)) {
            return;
          }
          _routineSpeaking = true;
          try {
            await speaker(alert.text, alert.language);
          } finally {
            _routineSpeaking = false;
          }
        })
        .catchError((_) {
          _routineSpeaking = false;
        });
  }

  bool _looksLikeScreenContent(
    VisionDetection dog,
    List<VisionDetection> objects,
  ) {
    const containers = {'tv', 'laptop', 'cell phone', 'book'};
    final dogBox = dog.box!;
    for (final object in objects) {
      if (!containers.contains(object.name.toLowerCase()) ||
          object.box == null) {
        continue;
      }
      final box = object.box!;
      if (dogBox.centerX >= box.left &&
          dogBox.centerX <= box.right &&
          (dogBox.top + dogBox.bottom) / 2 >= box.top &&
          (dogBox.top + dogBox.bottom) / 2 <= box.bottom) {
        return true;
      }
    }
    return false;
  }

  String _direction(NormalizedBox box) {
    if (box.centerX < 1 / 3) return 'left';
    if (box.centerX > 2 / 3) return 'right';
    return 'center';
  }

  String _dogMessage(String direction, {required bool tentative}) {
    if (_language == 'ar') {
      final where = switch (direction) {
        'left' => 'إلى اليسار',
        'right' => 'إلى اليمين',
        _ => 'في الوسط',
      };
      return tentative
          ? 'قد يكون هناك كلب ظاهر في مجال الكاميرا أمامك $where.'
          : 'يظهر كلب في مجال الكاميرا أمامك $where.';
    }
    final where = switch (direction) {
      'left' => 'on the left',
      'right' => 'on the right',
      _ => 'in the center',
    };
    return tentative
        ? 'Something that may be a dog is visible ahead, $where.'
        : 'A dog is visible ahead, $where.';
  }

  String _doorMessage(String state) {
    if (_language == 'ar') {
      return switch (state) {
        'open' => 'يبدو أن باباً أمامك مفتوح.',
        'closed' => 'يبدو أن باباً أمامك مغلق.',
        _ => 'يبدو أن باباً أمامك مفتوح جزئياً.',
      };
    }
    return switch (state) {
      'open' => 'A door ahead appears open.',
      'closed' => 'A door ahead appears closed.',
      _ => 'A door ahead appears partially open.',
    };
  }

  String _barrierMessage() => _language == 'ar'
      ? 'يبدو أن حاجزاً يسد الطريق أمامك.'
      : 'A barrier appears to block the path ahead.';
}

class _Candidate {
  final String state;
  final int count;
  final DateTime lastSeen;

  const _Candidate({
    required this.state,
    required this.count,
    required this.lastSeen,
  });
}

class _PendingAlert {
  final String feature;
  final String text;
  final String language;
  final DateTime observedAt;
  final int priority;

  const _PendingAlert({
    required this.feature,
    required this.text,
    required this.language,
    required this.observedAt,
    required this.priority,
  });
}
