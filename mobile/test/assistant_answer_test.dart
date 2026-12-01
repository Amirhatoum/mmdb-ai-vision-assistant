import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/webrtc_service.dart';

void main() {
  test('parses a bounded assistant answer with evidence metadata', () {
    final answer = AssistantAnswer.fromJson({
      'requestId': 'assistant-1',
      'answer': 'A chair is visible on the left.',
      'source': 'local:yolo',
      'capturedAt': '2026-11-11T05:00:00Z',
      'usedCloud': false,
      'notice': '',
    });

    expect(answer.requestId, 'assistant-1');
    expect(answer.source, 'local:yolo');
    expect(answer.usedCloud, isFalse);
    expect(answer.capturedAt.isUtc, isTrue);
  });

  test('rejects an empty or unlabelled assistant answer', () {
    expect(
      () => AssistantAnswer.fromJson({
        'requestId': 'assistant-1',
        'answer': '',
        'source': '',
        'capturedAt': '2026-11-11T05:00:00Z',
        'usedCloud': false,
        'notice': '',
      }),
      throwsFormatException,
    );
  });

  test('parses text-labelled memory results without calling them semantic', () {
    final result = VisualMemorySearchResult.fromJson({
      'requestId': 'memory-1',
      'mode': 'text',
      'answer': 'At an earlier time, I recorded a backpack.',
      'items': [
        {
          'id': '11111111-1111-4111-8111-111111111111',
          'createdAt': '2026-11-11T05:00:00Z',
          'summary': 'Observed backpack on the left.',
          'objectLabels': ['backpack'],
          'source': 'local:yolo',
          'score': 0.5,
        },
      ],
    });

    expect(result.mode, 'text');
    expect(result.items.single.objectLabels, contains('backpack'));
  });

  test('accepts a recent-sighting answer (no stored items)', () {
    // The server answers "where was the mouse?" from this session's
    // sightings with mode "recent"; it used to be rejected and the phone
    // stayed silent (TECNO, 2026-12-02).
    final result = VisualMemorySearchResult.fromJson({
      'requestId': 'memory-2',
      'mode': 'recent',
      'answer': 'The computer mouse was on your left 2 minutes ago.',
      'items': <dynamic>[],
    });
    expect(result.mode, 'recent');
    expect(result.items, isEmpty);
  });

  test('parses acknowledged memory configuration and saved observation', () {
    final configuration = VisualMemoryConfiguration.fromJson({
      'requestId': 'memory-config-1',
      'enabled': true,
      'semanticConsent': false,
      'semanticServerEnabled': false,
      'semanticProvider': 'local',
      'mediaConsent': false,
      'mediaServerEnabled': true,
      'locationConsent': false,
      'storage': 'local-text',
    });
    final saved = VisualMemoryObservationSaved.fromJson({
      'createdAt': '2026-11-11T05:00:00Z',
      'summary': 'Observed backpack on the left.',
      'source': 'local:yolo',
      'storage': 'local-text',
      'mediaProtected': true,
    });

    expect(configuration.storage, 'local-text');
    expect(configuration.semanticServerEnabled, isFalse);
    expect(configuration.semanticProvider, 'local');
    expect(saved.createdAt.isUtc, isTrue);
    expect(saved.summary, contains('backpack'));
    expect(saved.mediaProtected, isTrue);
  });

  test('parses a correlated remember result', () {
    final result = VisualMemoryRememberResult.fromJson({
      'requestId': 'memory-remember-1',
      'saved': true,
      'mediaProtected': true,
      'createdAt': '2026-11-11T05:00:00Z',
      'summary': 'Observed a laptop in the center.',
      'source': 'manual:assistant',
      'storage': 'postgres-vector',
      'locationStatus': 'available',
      'latitude': 33.8938,
      'longitude': 35.5018,
      'accuracyMeters': 8.5,
      'locationAcquiredAt': '2026-11-11T04:59:58Z',
    });

    expect(result.saved, isTrue);
    expect(result.mediaProtected, isTrue);
    expect(result.observation.mediaProtected, isTrue);
    expect(result.observation.summary, contains('laptop'));
    expect(result.observation.location.isAvailable, isTrue);
    expect(result.observation.location.latitude, closeTo(33.8938, 0.00001));
  });

  test('rejects an available memory location without verified coordinates', () {
    expect(
      () => VisualMemoryItem.fromJson({
        'id': '11111111-1111-4111-8111-111111111111',
        'createdAt': '2026-11-11T05:00:00Z',
        'summary': 'Observed a laptop.',
        'objectLabels': ['laptop'],
        'source': 'manual:assistant',
        'score': 0.9,
        'locationStatus': 'available',
      }),
      throwsFormatException,
    );
  });

  test('rejects an uncorrelated memory configuration response', () {
    expect(
      () => VisualMemoryConfiguration.fromJson({
        'enabled': true,
        'semanticConsent': false,
        'semanticServerEnabled': false,
        'mediaConsent': false,
        'mediaServerEnabled': true,
        'locationConsent': false,
        'storage': 'local-text',
      }),
      throwsFormatException,
    );
  });

  test('parses bounded ground segmentation without a safety conclusion', () {
    final result = VisionResult.fromJson({
      'capturedAt': '2026-11-11T05:00:00Z',
      'processedAt': '2026-11-11T05:00:01Z',
      'objects': <Object>[],
      'groundSegmentation': {
        'status': 'observed',
        'source': 'licensed-sidewalk-model',
        'centerPathCoverage': 0.72,
        'regions': [
          {
            'name': 'sidewalk',
            'confidence': 0.0,
            'confidenceAvailable': false,
            'coverage': 0.48,
            'centerCoverage': 0.72,
          },
        ],
      },
    });

    expect(result.groundSegmentation?.regions.single.name, 'sidewalk');
    expect(
      result.groundSegmentation?.regions.single.confidenceAvailable,
      isFalse,
    );
    expect(result.groundSegmentation?.centerPathCoverage, 0.72);
  });
}
