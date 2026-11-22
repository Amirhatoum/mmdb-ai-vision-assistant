import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/screens/camera_screen.dart';
import 'package:mobile/services/assistant_preferences_service.dart';

class _MemoryPreferenceStore implements AssistantPreferenceStore {
  final Map<String, Object> values = {};

  @override
  Future<bool?> getBool(String key) async => values[key] as bool?;

  @override
  Future<String?> getString(String key) async => values[key] as String?;

  @override
  Future<void> setBool(String key, bool value) async => values[key] = value;

  @override
  Future<void> setString(String key, String value) async => values[key] = value;
}

class _FailingPreferenceStore extends _MemoryPreferenceStore {
  @override
  Future<void> setBool(String key, bool value) async {
    throw StateError('simulated preference storage failure');
  }
}

void main() {
  test('uses privacy-safe defaults', () async {
    final service = AssistantPreferencesService(_MemoryPreferenceStore());

    final preferences = await service.load();

    expect(preferences.memoryEnabled, isFalse);
    expect(preferences.handsFreeEnabled, isTrue);
    expect(preferences.semanticMemoryConsent, isFalse);
    expect(preferences.protectedMediaConsent, isFalse);
    expect(preferences.locationMemoryConsent, isFalse);
    expect(preferences.dashboardLiveConsent, isFalse);
    expect(preferences.cloudImageConsent, isFalse);
    expect(preferences.naturalVoiceEnabled, isFalse);
    expect(preferences.speechLanguage, 'en');
  });

  test('round trips explicit settings', () async {
    final store = _MemoryPreferenceStore();
    final service = AssistantPreferencesService(store);
    const expected = AssistantPreferences(
      speechLanguage: 'ar',
      memoryEnabled: true,
      semanticMemoryConsent: true,
      protectedMediaConsent: true,
      locationMemoryConsent: true,
      dashboardLiveConsent: true,
      cloudImageConsent: true,
      naturalVoiceEnabled: true,
      handsFreeEnabled: false,
    );

    await service.save(expected);

    final actual = await service.load();
    expect(actual.speechLanguage, 'ar');
    expect(actual.memoryEnabled, isTrue);
    expect(actual.semanticMemoryConsent, isTrue);
    expect(actual.protectedMediaConsent, isTrue);
    expect(actual.locationMemoryConsent, isTrue);
    expect(actual.dashboardLiveConsent, isTrue);
    expect(actual.cloudImageConsent, isTrue);
    expect(actual.naturalVoiceEnabled, isTrue);
    expect(actual.handsFreeEnabled, isFalse);
  });

  test('disabling memory fails dependent consent closed', () async {
    final store = _MemoryPreferenceStore();
    final service = AssistantPreferencesService(store);

    await service.save(
      const AssistantPreferences(
        memoryEnabled: false,
        semanticMemoryConsent: true,
        protectedMediaConsent: true,
        locationMemoryConsent: true,
        dashboardLiveConsent: true,
      ),
    );

    final actual = await service.load();
    expect(actual.memoryEnabled, isFalse);
    expect(actual.semanticMemoryConsent, isFalse);
    expect(actual.protectedMediaConsent, isFalse);
    expect(actual.locationMemoryConsent, isFalse);
    expect(actual.dashboardLiveConsent, isTrue);
  });

  test('rejects an unknown stored language', () async {
    final store = _MemoryPreferenceStore();
    store.values['mmdb.assistant.preferences.v1.speechLanguage'] = 'unknown';

    final actual = await AssistantPreferencesService(store).load();

    expect(actual.speechLanguage, 'en');
  });

  testWidgets(
    'memory and privacy settings remain operable while disconnected',
    (tester) async {
      final store = _MemoryPreferenceStore();
      final service = AssistantPreferencesService(store);
      await tester.pumpWidget(
        MaterialApp(
          home: CameraScreen(
            initialDestination: MMDBDestination.settings,
            preferencesService: service,
          ),
        ),
      );
      await tester.pump();

      final memorySwitch = find.widgetWithText(
        SwitchListTile,
        'Save observation metadata',
      );
      tester.widget<SwitchListTile>(memorySwitch).onChanged!(true);
      await tester.pump();
      await tester.pump();

      final semanticSwitch = find.widgetWithText(
        SwitchListTile,
        'Enable semantic memory',
      );
      final protectedSwitch = find.widgetWithText(
        SwitchListTile,
        'Save privacy-protected snapshots',
      );
      final dashboardSwitch = find.widgetWithText(
        SwitchListTile,
        'Share live view with my dashboard',
      );

      expect(tester.widget<SwitchListTile>(memorySwitch).onChanged, isNotNull);
      expect(
        tester.widget<SwitchListTile>(semanticSwitch).onChanged,
        isNotNull,
      );
      final settingsScroll = find
          .descendant(
            of: find.byKey(const Key('settings-destination')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        protectedSwitch,
        350,
        scrollable: settingsScroll,
      );
      expect(
        tester.widget<SwitchListTile>(protectedSwitch).onChanged,
        isNotNull,
      );

      tester.widget<SwitchListTile>(protectedSwitch).onChanged!(true);
      await tester.pump();
      await tester.pump();
      expect(
        store.values['mmdb.assistant.preferences.v1.protectedMediaConsent'],
        isTrue,
      );

      await tester.scrollUntilVisible(
        dashboardSwitch,
        350,
        scrollable: settingsScroll,
      );
      expect(
        tester.widget<SwitchListTile>(dashboardSwitch).onChanged,
        isNotNull,
      );
    },
  );

  testWidgets('settings surface a local persistence failure', (tester) async {
    final service = AssistantPreferencesService(_FailingPreferenceStore());
    await tester.pumpWidget(
      MaterialApp(
        home: CameraScreen(
          initialDestination: MMDBDestination.settings,
          preferencesService: service,
        ),
      ),
    );
    await tester.pump();

    final memorySwitch = find.widgetWithText(
      SwitchListTile,
      'Save observation metadata',
    );
    tester.widget<SwitchListTile>(memorySwitch).onChanged!(true);
    await tester.pump();
    await tester.pump();

    expect(
      find.text(
        'This setting applies now but could not be saved for the next app launch.',
      ),
      findsOneWidget,
    );
  });
}
