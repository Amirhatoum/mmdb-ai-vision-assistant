// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile/main.dart';

void main() {
  testWidgets('renders the MMDB Vision shell', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump();

    expect(find.text('MMDB Vision'), findsOneWidget);
    expect(find.text('Start Assistant'), findsOneWidget);
  });

  testWidgets('primary navigation exposes memories and grouped settings', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump();

    expect(find.byKey(const Key('primary-navigation')), findsOneWidget);

    await tester.tap(find.text('My Memories'));
    await tester.pump();
    expect(find.byKey(const Key('memories-destination')), findsOneWidget);
    expect(find.text('Saved observations'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pump();
    expect(find.byKey(const Key('settings-destination')), findsOneWidget);
    expect(find.text('Voice & Languages'), findsOneWidget);
    expect(find.text('Memory & Storage'), findsOneWidget);

    final settingsScroll = find
        .descendant(
          of: find.byKey(const Key('settings-destination')),
          matching: find.byType(Scrollable),
        )
        .first;
    for (final section in [
      'Privacy',
      'Dashboard Sharing',
      'Accessibility',
      'Advanced Diagnostics',
    ]) {
      await tester.scrollUntilVisible(
        find.text(section),
        400,
        scrollable: settingsScroll,
      );
      expect(find.text(section), findsOneWidget);
    }
    expect(find.text('Advanced Diagnostics'), findsOneWidget);

    await tester.tap(find.text('Assistant'));
    await tester.pump();
    expect(find.byKey(const Key('assistant-destination')), findsOneWidget);
    expect(find.text('Start Assistant'), findsOneWidget);
  });

  testWidgets('primary assistant controls support large system text', (
    WidgetTester tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(const MyApp());
    await tester.pump();

    expect(find.text('Start Assistant'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Settings'));
    await tester.pump();
    expect(find.text('Voice & Languages'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final settingsScroll = find
        .descendant(
          of: find.byKey(const Key('settings-destination')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Location'),
      400,
      scrollable: settingsScroll,
    );
    expect(tester.takeException(), isNull);
  });
}
