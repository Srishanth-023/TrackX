import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/trackx_app.dart';
import 'package:trackx/main.dart' as app;

void main() {
  testWidgets('default launch reaches Home with clearly identified samples', (
    tester,
  ) async {
    app.main();
    await tester.pumpAndSettle();

    expect(find.text('Sample balances'), findsOneWidget);
    expect(find.text('₹3,625.50'), findsOneWidget);
    final credit = find.widgetWithText(FilledButton, 'Credit');
    final debit = find.widgetWithText(FilledButton, 'Debit');
    expect(tester.getCenter(credit).dx, lessThan(tester.getCenter(debit).dx));
    expect(tester.widget<FilledButton>(credit).onPressed, isNull);
    expect(tester.widget<FilledButton>(debit).onPressed, isNull);

    for (final (tab, message) in [
      ('Analytics', 'No spending data to chart yet.'),
      ('Logs', 'No ledger entries to show yet.'),
      ('Settings', 'Preferences are unavailable in this build.'),
    ]) {
      await tester.tap(find.widgetWithText(NavigationDestination, tab));
      await tester.pumpAndSettle();
      expect(find.text(message).hitTestable(), findsOneWidget);
    }

    await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
    await tester.pumpAndSettle();
    expect(find.text('₹3,625.50').hitTestable(), findsOneWidget);
  });

  testWidgets('startup retry shows the empty state after recovery', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      TrackXApp(
        initialize: () async {
          if (++attempts == 1) {
            throw StateError('Internal configuration error');
          }
          return AppDependencies.forEnvironment(AppEnvironment.emulator);
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('TrackX couldn’t start'), findsOneWidget);
    expect(find.textContaining('Internal configuration error'), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('No wallet balances are available yet.'), findsOneWidget);
    expect(find.text('₹0.00'), findsNothing);
  });

  testWidgets('navigation is usable at large text sizes', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      TrackXApp(
        initialize: () async =>
            AppDependencies.forEnvironment(AppEnvironment.preview),
      ),
    );
    await tester.pumpAndSettle();
    final semantics = tester.ensureSemantics();
    try {
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });
}
