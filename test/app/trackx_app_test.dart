import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/trackx_app.dart';
import 'package:trackx/app/trackx_brand.dart';
import 'package:trackx/app/trackx_header.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_view_model.dart';

void main() {
  testWidgets(
    'launch reveal starts after the handoff with fast initialization',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        var initializations = 0;
        final handoff = Completer<void>();
        await tester.pumpWidget(
          TrackXApp(
            waitForLaunchHandoff: () => handoff.future,
            initialize: () async {
              initializations++;
              return AppDependencies.forEnvironment(AppEnvironment.preview);
            },
          ),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(find.bySemanticsLabel('Launching TrackX'), findsOneWidget);
        expect(find.text('Sample balances').hitTestable(), findsNothing);

        handoff.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        expect(find.bySemanticsLabel('Launching TrackX'), findsOneWidget);
        expect(find.text('Sample balances').hitTestable(), findsNothing);
        expect(initializations, 1);

        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Launching TrackX'), findsNothing);
        expect(find.text('Sample balances').hitTestable(), findsOneWidget);
        expect(initializations, 1);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('reduced motion skips the launch reveal', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(
        TrackXApp(
          initialize: () async =>
              AppDependencies.forEnvironment(AppEnvironment.preview),
        ),
      );
      await tester.pump();
      expect(find.bySemanticsLabel('Launching TrackX'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Sample balances').hitTestable(), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'slow startup keeps progress, then retries without replaying motion',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final firstAttempt = Completer<AppDependencies>();
        var attempts = 0;
        await tester.pumpWidget(
          TrackXApp(
            initialize: () {
              attempts++;
              return attempts == 1
                  ? firstAttempt.future
                  : Future.value(
                      AppDependencies.forEnvironment(AppEnvironment.preview),
                    );
            },
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1200));
        expect(find.bySemanticsLabel('Launching TrackX'), findsNothing);
        expect(find.text('Starting TrackX'), findsOneWidget);
        expect(find.text('Welcome back.'), findsNothing);

        firstAttempt.completeError(Exception('offline fixture'));
        await tester.pumpAndSettle();
        expect(find.text('Try again'), findsOneWidget);
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(find.text('Sample balances'), findsOneWidget);
        expect(attempts, 2);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Launching TrackX'), findsNothing);
        expect(find.text('Sample balances'), findsOneWidget);
        expect(attempts, 2);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('tab headers expose the reporting and filter controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      TrackXApp(
        initialize: () async =>
            AppDependencies.forEnvironment(AppEnvironment.preview),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('TrackX'), findsOneWidget);
    expect(find.byType(TrackXLogo), findsOneWidget);
    expect(find.textContaining(', Sam'), findsOneWidget);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Analytics'));
    await tester.pumpAndSettle();
    expect(find.text('Understand your money better.'), findsOneWidget);
    await tester.tap(find.byTooltip('Choose report date'));
    await tester.pumpAndSettle();
    expect(find.text('Jump to report date'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(NavigationDestination, 'Logs'));
    await tester.pumpAndSettle();
    expect(find.text('Every transaction, in one place.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilterChip, 'Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Debit'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Type · Debit'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove transaction type filter'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Type · Debit'), findsNothing);
  });

  testWidgets('explicit preview reaches Home with clearly identified samples', (
    tester,
  ) async {
    await tester.pumpWidget(
      TrackXApp(
        initialize: () async =>
            AppDependencies.forEnvironment(AppEnvironment.preview),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sample balances'), findsOneWidget);
    expect(find.text('₹3,625.50'), findsOneWidget);
    final credit = find.widgetWithText(FilledButton, 'Credit');
    final debit = find.widgetWithText(FilledButton, 'Debit');
    expect(tester.getCenter(credit).dx, lessThan(tester.getCenter(debit).dx));
    expect(tester.widget<FilledButton>(credit).onPressed, isNull);
    expect(tester.widget<FilledButton>(debit).onPressed, isNull);

    for (final (tab, message) in [
      ('Analytics', 'No credits or debits in this period.'),
      ('Logs', 'No ledger entries to show yet.'),
      ('Settings', 'Guest preview'),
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
          return AppDependencies(
            home: HomeViewModel(
              wallet: const FakeWalletRepository(null),
              profile: const FakeProfileRepository(null),
            ),
            hasSampleData: false,
          );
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

  testWidgets('invalid builds keep device appearance available', (
    tester,
  ) async {
    await tester.pumpWidget(
      TrackXApp(
        initialize: () async => throw const BuildConfigurationFailure(
          'This build is missing a valid TrackX environment.',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Build configuration unavailable'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Sample balances'), findsNothing);

    await tester.tap(find.text('Device settings'));
    await tester.pumpAndSettle();
    final dark = find.widgetWithText(ChoiceChip, 'Dark');
    await tester.ensureVisible(dark);
    await tester.tap(dark);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(dark).selected, isTrue);
    expect(Theme.of(tester.element(dark)).brightness, Brightness.dark);
  });

  testWidgets('Light ignores system dark until selected and saves appearance', (
    tester,
  ) async {
    const channel = MethodChannel('trackx/appearance');
    String? saved;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'write') saved = call.arguments as String;
      return call.method == 'read' ? saved : null;
    });
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      tester.platformDispatcher.clearPlatformBrightnessTestValue();
    });

    var initializations = 0;
    Widget screen() => TrackXApp(
      initialize: () async {
        initializations++;
        return AppDependencies.forEnvironment(AppEnvironment.preview);
      },
    );
    Brightness modeFor(String text) =>
        Theme.of(tester.element(find.text(text))).brightness;
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(modeFor('Sample balances'), Brightness.light);

    await tester.tap(find.byTooltip('Profile and settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'System'));
    await tester.pumpAndSettle();
    expect(saved, 'system');
    expect(modeFor('Appearance'), Brightness.dark);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Logs'));
    await tester.pumpAndSettle();
    final search = find.byType(TextField).hitTestable();
    await tester.enterText(search, 'Rent');
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(search)).brightness, Brightness.light);
    expect(tester.widget<TextField>(search).controller!.text, 'Rent');
    expect(initializations, 1);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(modeFor('Sample balances'), Brightness.dark);
  });

  testWidgets(
    'balance visibility masks all wallet values without changing them',
    (tester) async {
      await tester.pumpWidget(
        TrackXApp(
          initialize: () async =>
              AppDependencies.forEnvironment(AppEnvironment.preview),
        ),
      );
      await tester.pumpAndSettle();
      final amount = find.text('₹3,625.50');
      expect(amount, findsOneWidget);
      final hide = find.byTooltip('Hide balances');
      expect(
        find.descendant(of: find.byType(TrackXHeader), matching: hide),
        findsNothing,
      );
      expect(
        tester.getCenter(hide).dy,
        closeTo(tester.getCenter(find.text('Total available')).dy, 1),
      );
      await tester.tap(hide);
      await tester.pumpAndSettle();
      expect(amount, findsNothing);
      expect(find.text('₹1,250.00'), findsNothing);
      expect(find.text('₹2,375.50'), findsNothing);
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(amount, findsOneWidget);
    },
  );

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
