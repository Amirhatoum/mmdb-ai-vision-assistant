import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/alert_coordinator.dart';
import 'package:mobile/services/webrtc_service.dart';

void main() {
  test('default policy tolerates ordinary phone/server clock skew', () {
    const config = AlertConfig();
    expect(config.futureTolerance, const Duration(seconds: 10));
    expect(config.maximumAge, const Duration(seconds: 8));
  });

  final origin = DateTime.utc(2026, 11, 10, 12);

  test('detection JSON preserves normalized box and capture time', () {
    final result = VisionResult.fromJson({
      'capturedAt': origin.toIso8601String(),
      'processedAt': origin
          .add(const Duration(milliseconds: 100))
          .toIso8601String(),
      'objects': [
        {
          'name': 'dog',
          'confidence': 0.8,
          'source': 'yolo11n',
          'kind': 'object',
          'spatialPosition': 'left',
          'relativeProximity': 'unknown',
          'visualPriority': 'medium',
          'box': {'left': 0.1, 'top': 0.2, 'right': 0.4, 'bottom': 0.8},
        },
      ],
    });

    expect(result.capturedAt, origin);
    expect(result.objects.single.source, 'yolo11n');
    expect(result.objects.single.spatialPosition, 'left');
    expect(result.objects.single.relativeProximity, 'unknown');
    expect(result.objects.single.box!.centerX, closeTo(0.25, 0.0001));
  });

  VisionResult obstacleResult(
    DateTime capturedAt, {
    String name = 'person',
    String kind = 'object',
    String proximity = 'unknown',
    String priority = 'high',
  }) {
    return VisionResult(
      capturedAt: capturedAt,
      processedAt: capturedAt.add(const Duration(milliseconds: 80)),
      objects: [
        VisionDetection(
          name: name,
          confidence: 0.82,
          kind: kind,
          spatialPosition: 'center',
          relativeProximity: proximity,
          visualPriority: priority,
          box: const NormalizedBox(
            left: 0.3,
            top: 0.2,
            right: 0.7,
            bottom: 0.95,
          ),
        ),
      ],
    );
  }

  test('confirmed high-priority person is announced once', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    coordinator.processDetections(obstacleResult(now));
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(obstacleResult(now));
    await coordinator.idle;

    expect(spoken, ['A person is ahead and may obstruct your path.']);
  });

  test('far or low-priority objects do not create obstacle warnings', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    coordinator.processDetections(
      obstacleResult(now, proximity: 'far', priority: 'high'),
    );
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(obstacleResult(now, priority: 'low'));
    await coordinator.idle;

    expect(spoken, isEmpty);
  });

  test('specialized hazards use uncertainty language', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      config: const AlertConfig(specializedHazardSpeech: true),
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    coordinator.processDetections(
      obstacleResult(now, name: 'pothole', kind: 'hazard'),
    );
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(
      obstacleResult(now, name: 'pothole', kind: 'hazard'),
    );
    await coordinator.idle;

    expect(spoken.single, contains('Possible pothole ahead'));
    expect(spoken.single, isNot(contains('safe')));
  });

  test(
    'confirmed specialized hazard interrupts a conversational answer',
    () async {
      var now = origin;
      var cancellations = 0;
      final spoken = <String>[];
      final coordinator = SceneAlertCoordinator(
        config: const AlertConfig(specializedHazardSpeech: true),
        speaker: (text, _) async => spoken.add(text),
        cancelSpeech: () async => cancellations++,
        now: () => now,
      )..startSession();

      await coordinator.beginExplicitResponse();
      coordinator.processDetections(
        obstacleResult(now, name: 'pothole', kind: 'hazard'),
      );
      now = now.add(const Duration(seconds: 1));
      coordinator.processDetections(
        obstacleResult(now, name: 'pothole', kind: 'hazard'),
      );
      await coordinator.idle;

      expect(cancellations, 1);
      expect(spoken.single, contains('Possible pothole ahead'));
    },
  );

  test('unsupported specialist hazard labels remain silent', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      config: const AlertConfig(specializedHazardSpeech: true),
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    coordinator.processDetections(
      obstacleResult(now, name: 'stairs', kind: 'hazard'),
    );
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(
      obstacleResult(now, name: 'stairs', kind: 'hazard'),
    );
    await coordinator.idle;

    expect(spoken, isEmpty);
  });

  test(
    'Arabic pothole warning names the validated hazard uncertainly',
    () async {
      var now = origin;
      final spoken = <String>[];
      final coordinator = SceneAlertCoordinator(
        config: const AlertConfig(specializedHazardSpeech: true),
        speaker: (text, _) async => spoken.add(text),
        cancelSpeech: () async {},
        now: () => now,
      )..startSession(language: 'ar');

      coordinator.processDetections(
        obstacleResult(now, name: 'pothole', kind: 'hazard'),
      );
      now = now.add(const Duration(seconds: 1));
      coordinator.processDetections(
        obstacleResult(now, name: 'pothole', kind: 'hazard'),
      );
      await coordinator.idle;

      expect(spoken.single, contains('قد تكون هناك حفرة في الطريق'));
    },
  );

  VisionResult trafficSignResult(
    DateTime capturedAt, {
    String name = 'roadwork sign',
    double confidence = 0.92,
    String position = 'center',
  }) {
    return VisionResult(
      capturedAt: capturedAt,
      processedAt: capturedAt.add(const Duration(milliseconds: 80)),
      objects: [
        VisionDetection(
          name: name,
          confidence: confidence,
          kind: 'traffic-sign',
          spatialPosition: position,
          relativeProximity: 'unknown',
          visualPriority: 'medium',
          box: const NormalizedBox(
            left: 0.35,
            top: 0.2,
            right: 0.65,
            bottom: 0.7,
          ),
        ),
      ],
    );
  }

  test(
    'confirmed pedestrian-relevant sign uses uncertainty language',
    () async {
      var now = origin;
      final spoken = <String>[];
      final coordinator = SceneAlertCoordinator(
        config: const AlertConfig(specializedHazardSpeech: true),
        speaker: (text, _) async => spoken.add(text),
        cancelSpeech: () async {},
        now: () => now,
      )..startSession();

      coordinator.processDetections(trafficSignResult(now));
      now = now.add(const Duration(seconds: 1));
      coordinator.processDetections(trafficSignResult(now));
      await coordinator.idle;

      expect(spoken, ['Possible roadwork sign ahead.']);
      expect(spoken.single.toLowerCase(), isNot(contains('safe')));
    },
  );

  test('low-confidence and unsupported traffic signs remain silent', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      config: const AlertConfig(specializedHazardSpeech: true),
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    coordinator.processDetections(trafficSignResult(now, confidence: 0.7));
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(trafficSignResult(now, confidence: 0.7));
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(
      trafficSignResult(now, name: 'speed limit sign'),
    );
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(
      trafficSignResult(now, name: 'speed limit sign'),
    );
    await coordinator.idle;

    expect(spoken, isEmpty);
  });

  test('Arabic traffic-sign alert remains explicitly uncertain', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      config: const AlertConfig(specializedHazardSpeech: true),
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession(language: 'ar');

    coordinator.processDetections(
      trafficSignResult(now, name: 'pedestrian crossing sign'),
    );
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(
      trafficSignResult(now, name: 'pedestrian crossing sign'),
    );
    await coordinator.idle;

    expect(spoken.single, 'قد تكون هناك إشارة ممر مشاة في الأمام.');
  });

  VisionResult dogResult(DateTime capturedAt, {double center = 0.5}) {
    return VisionResult(
      capturedAt: capturedAt,
      processedAt: capturedAt.add(const Duration(milliseconds: 100)),
      objects: [
        VisionDetection(
          name: 'dog',
          confidence: 0.85,
          source: 'yolo11n',
          box: NormalizedBox(
            left: center - 0.1,
            top: 0.2,
            right: center + 0.1,
            bottom: 0.7,
          ),
        ),
      ],
    );
  }

  SceneObservation scene(
    DateTime capturedAt, {
    String door = 'no_door',
    String path = 'not_blocked',
    String dog = 'no_dog',
  }) {
    return SceneObservation(
      capturedAt: capturedAt,
      processedAt: capturedAt.add(const Duration(milliseconds: 200)),
      doorState: door,
      doorEvidence: '',
      pathState: path,
      pathEvidence: '',
      dogContext: dog,
      roadClosureSignText: '',
      source: 'gemini:test',
    );
  }

  test('repeated dog detections announce once during cooldown', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    coordinator.processDetections(dogResult(now));
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(dogResult(now));
    await coordinator.idle;

    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(dogResult(now));
    now = now.add(const Duration(seconds: 1));
    coordinator.processDetections(dogResult(now));
    await coordinator.idle;

    expect(spoken, hasLength(1));
    expect(spoken.single, contains('A dog is visible ahead'));
  });

  test('stale observations are ignored', () async {
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => origin,
    )..startSession();

    coordinator.processDetections(
      dogResult(origin.subtract(const Duration(seconds: 9))),
    );
    coordinator.processScene(
      scene(origin.subtract(const Duration(seconds: 10)), path: 'blocked'),
    );
    await coordinator.idle;

    expect(spoken, isEmpty);
  });

  test('duplicate scene callbacks do not satisfy confirmation twice', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    final observation = scene(now, path: 'blocked');
    coordinator.processScene(observation);
    coordinator.processScene(observation);
    await coordinator.idle;
    expect(spoken, isEmpty);

    now = now.add(const Duration(seconds: 1));
    coordinator.processScene(scene(now, path: 'blocked'));
    await coordinator.idle;
    expect(spoken, ['A barrier appears to block the path ahead.']);
  });

  test('door state change can announce during the prior cooldown', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    coordinator.processScene(scene(now, door: 'open'));
    now = now.add(const Duration(seconds: 1));
    coordinator.processScene(scene(now, door: 'open'));
    await coordinator.idle;

    now = now.add(const Duration(seconds: 1));
    coordinator.processScene(scene(now, door: 'closed'));
    now = now.add(const Duration(seconds: 1));
    coordinator.processScene(scene(now, door: 'closed'));
    await coordinator.idle;

    expect(spoken, [
      'A door ahead appears open.',
      'A door ahead appears closed.',
    ]);
  });

  test('unclear scene abstains instead of making a definite claim', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    coordinator.processScene(
      scene(now, door: 'unclear', path: 'unclear', dog: 'unclear'),
    );
    now = now.add(const Duration(seconds: 1));
    coordinator.processScene(
      scene(now, door: 'unclear', path: 'unclear', dog: 'unclear'),
    );
    await coordinator.idle;

    expect(spoken, isEmpty);
  });

  test(
    'Stop or disconnect rejects observations from the old session',
    () async {
      var now = origin;
      final spoken = <String>[];
      final coordinator = SceneAlertCoordinator(
        speaker: (text, _) async => spoken.add(text),
        cancelSpeech: () async {},
        now: () => now,
      )..startSession();

      coordinator.processDetections(dogResult(now));
      await coordinator.cancelSession();
      now = now.add(const Duration(seconds: 1));
      coordinator.processDetections(dogResult(now));
      coordinator.processScene(scene(now, path: 'blocked'));
      await coordinator.idle;

      expect(spoken, isEmpty);
    },
  );

  test(
    'session cancellation drops callbacks already queued for speech',
    () async {
      var now = origin;
      final spoken = <String>[];
      final firstSpeechStarted = Completer<void>();
      final releaseFirstSpeech = Completer<void>();
      final coordinator = SceneAlertCoordinator(
        speaker: (text, _) async {
          spoken.add(text);
          if (!firstSpeechStarted.isCompleted) {
            firstSpeechStarted.complete();
            await releaseFirstSpeech.future;
          }
        },
        cancelSpeech: () async {},
        config: const AlertConfig(confirmationsRequired: 1),
        now: () => now,
      )..startSession();

      coordinator.processScene(scene(now, path: 'blocked'));
      await firstSpeechStarted.future;

      now = now.add(const Duration(seconds: 1));
      coordinator.processScene(scene(now, door: 'open'));
      await coordinator.cancelSession();
      releaseFirstSpeech.complete();
      await coordinator.idle;

      expect(spoken, ['A barrier appears to block the path ahead.']);
    },
  );

  test('Arabic selection produces Arabic routine alert', () async {
    var now = origin;
    final spoken = <({String text, String language})>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, language) async =>
          spoken.add((text: text, language: language)),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession(language: 'ar');

    coordinator.processScene(scene(now, path: 'blocked'));
    now = now.add(const Duration(seconds: 1));
    coordinator.processScene(scene(now, path: 'blocked'));
    await coordinator.idle;

    expect(spoken.single.language, 'ar');
    expect(spoken.single.text, contains('حاجزاً'));
  });

  test(
    'Read or Ask speech defers routine alerts without interruption',
    () async {
      var now = origin;
      final spoken = <String>[];
      var cancellations = 0;
      final coordinator = SceneAlertCoordinator(
        speaker: (text, _) async => spoken.add(text),
        cancelSpeech: () async => cancellations++,
        now: () => now,
      )..startSession();

      await coordinator.beginExplicitResponse();
      coordinator.processScene(scene(now, path: 'blocked'));
      now = now.add(const Duration(seconds: 1));
      coordinator.processScene(scene(now, path: 'blocked'));
      await coordinator.idle;
      expect(spoken, isEmpty);

      coordinator.endExplicitResponse();
      await coordinator.idle;
      expect(spoken, ['A barrier appears to block the path ahead.']);
      expect(cancellations, 0);
    },
  );

  test('an older response lease cannot release a newer question', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    final first = await coordinator.beginExplicitResponse();
    final second = await coordinator.beginExplicitResponse();
    coordinator.processScene(scene(now, path: 'blocked'));
    now = now.add(const Duration(seconds: 1));
    coordinator.processScene(scene(now, path: 'blocked'));

    coordinator.endExplicitResponse(first);
    await coordinator.idle;
    expect(spoken, isEmpty);

    coordinator.endExplicitResponse(second);
    await coordinator.idle;
    expect(spoken, ['A barrier appears to block the path ahead.']);
  });

  test('speech cancellation failure cannot block an explicit answer', () async {
    var now = origin;
    final speechStarted = Completer<void>();
    final releaseSpeech = Completer<void>();
    final coordinator = SceneAlertCoordinator(
      speaker: (_, _) async {
        speechStarted.complete();
        await releaseSpeech.future;
      },
      cancelSpeech: () async =>
          throw StateError('platform cancellation failed'),
      now: () => now,
    )..startSession();

    coordinator.processScene(scene(now, path: 'blocked'));
    now = now.add(const Duration(seconds: 1));
    coordinator.processScene(scene(now, path: 'blocked'));
    await speechStarted.future;

    final lease = await coordinator.beginExplicitResponse();
    expect(lease, greaterThan(0));

    releaseSpeech.complete();
    await coordinator.idle;
    coordinator.endExplicitResponse(lease);
  });

  test('a response lease is invalid after session cancellation', () async {
    var now = origin;
    final spoken = <String>[];
    final coordinator = SceneAlertCoordinator(
      speaker: (text, _) async => spoken.add(text),
      cancelSpeech: () async {},
      now: () => now,
    )..startSession();

    final lease = await coordinator.beginExplicitResponse();
    await coordinator.cancelSession();
    coordinator.startSession();
    final current = await coordinator.beginExplicitResponse();
    coordinator.processScene(scene(now, path: 'blocked'));
    now = now.add(const Duration(seconds: 1));
    coordinator.processScene(scene(now, path: 'blocked'));

    coordinator.endExplicitResponse(lease);
    await coordinator.idle;
    expect(spoken, isEmpty);

    coordinator.endExplicitResponse(current);
    await coordinator.idle;
    expect(spoken, ['A barrier appears to block the path ahead.']);
  });

  test(
    'screen-contained dog detection is not announced as a nearby animal',
    () async {
      var now = origin;
      final spoken = <String>[];
      final coordinator = SceneAlertCoordinator(
        speaker: (text, _) async => spoken.add(text),
        cancelSpeech: () async {},
        now: () => now,
      )..startSession();

      VisionResult screenDog(DateTime capturedAt) => VisionResult(
        capturedAt: capturedAt,
        processedAt: capturedAt,
        objects: [
          ...dogResult(capturedAt).objects,
          const VisionDetection(
            name: 'tv',
            confidence: 0.9,
            box: NormalizedBox(left: 0.1, top: 0.1, right: 0.9, bottom: 0.9),
          ),
        ],
      );

      coordinator.processDetections(screenDog(now));
      now = now.add(const Duration(seconds: 1));
      coordinator.processDetections(screenDog(now));
      await coordinator.idle;

      expect(spoken, isEmpty);
    },
  );

  test(
    'release default never speaks specialist hazard or sign labels',
    () async {
      final spoken = <String>[];
      var now = origin;
      final coordinator = SceneAlertCoordinator(
        speaker: (text, _) async => spoken.add(text),
        cancelSpeech: () async {},
        now: () => now,
      )..startSession();
      for (var index = 0; index < 3; index++) {
        coordinator.processDetections(
          obstacleResult(now, name: 'pothole', kind: 'hazard'),
        );
        now = now.add(const Duration(seconds: 1));
      }
      await coordinator.idle;
      expect(spoken, isEmpty);
    },
  );
}
