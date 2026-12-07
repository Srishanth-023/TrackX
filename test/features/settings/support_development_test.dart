import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/app_shell.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/settings/settings_page.dart';
import 'package:trackx/features/settings/support_development.dart';

void main() {
  test('validates centralized Buy Me a Coffee URL strictly', () {
    expect(
      validatedSupportUri(trackxCreatorSupportUrl).toString(),
      'https://buymeacoffee.com/srishanth23',
    );
    expect(
      validatedSupportUri('https://www.buymeacoffee.com/srishanth23/').host,
      'www.buymeacoffee.com',
    );

    for (final invalid in [
      null,
      '',
      '   ',
      'http://buymeacoffee.com/srishanth23',
      'https://buymeacoffee.com:8443/srishanth23',
      'https://user@buymeacoffee.com/srishanth23',
      'https://example.test/srishanth23',
      'https://buymeacoffee.com/',
      'https://buymeacoffee.com/srishanth23?email=user@example.test',
      'https://buymeacoffee.com/srishanth23#uid=123',
    ]) {
      expect(
        () => validatedSupportUri(invalid),
        throwsA(isA<SupportLaunchFailure>()),
        reason: 'Expected invalid URL rejection for "$invalid"',
      );
    }
  });

  testWidgets(
    'renders branded support card cleanly across themes, 320dp width, and 2x scale',
    (tester) async {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: trackxTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(TrackXSpace.gutter),
                child: SupportDevelopmentSection(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Support development'), findsOneWidget);
        expect(find.byIcon(Icons.local_cafe_outlined), findsNWidgets(2));
        expect(find.text('Enjoying TrackX?'), findsOneWidget);
        expect(
          find.text(
            'Help keep TrackX free and support its continued development.',
          ),
          findsOneWidget,
        );
        expect(
          find.text('Entirely optional. Every contribution is appreciated.'),
          findsOneWidget,
        );

        final buttonFinder = find.widgetWithText(
          FilledButton,
          'Buy me a coffee',
        );
        expect(buttonFinder, findsOneWidget);
        expect(
          tester.getSize(buttonFinder).height,
          greaterThanOrEqualTo(TrackXSpace.tap),
        );

        final button = tester.widget<FilledButton>(buttonFinder);
        expect(
          button.style?.backgroundColor?.resolve(<WidgetState>{}),
          const Color(0xFFFFDD00),
        );
        expect(
          button.style?.foregroundColor?.resolve(<WidgetState>{}),
          const Color(0xFF171923),
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'launches external browser without user data and prevents rapid duplicate taps',
    (tester) async {
      const channel = MethodChannel('trackx/package');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <Object?>[];
      Completer<void>? pendingLaunch;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openSupportPage') {
          calls.add(call.arguments);
          if (pendingLaunch case final pending?) {
            await pending.future;
          }
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      var now = DateTime.utc(2026, 12, 7, 10);
      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: SettingsPage(
              active: true,
              environment: AppEnvironment.production,
              readProfile: () async => ProfileDraft('owner', 'Sam'),
              email: 'private@example.test',
              hasUnconfirmedOperation: false,
              appearance: ThemeMode.dark,
              onAppearance: (_) {},
              openSupportUrl: null,
              supportUrl: trackxCreatorSupportUrl,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll support card into view inside Settings and verify About stays absent.
      expect(find.text('About TrackX'), findsNothing);
      final supportButton = find.text('Buy me a coffee');
      await tester.scrollUntilVisible(
        supportButton,
        250,
        scrollable: find.descendant(
          of: find.byType(SettingsPage),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(supportButton);
      await tester.pumpAndSettle();
      expect(calls, ['https://buymeacoffee.com/srishanth23']);

      // Simulate returning to TrackX from the external browser.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(supportButton, findsOneWidget);

      final settingsScroll = find.descendant(
        of: find.byType(SettingsPage),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('private@example.test'),
        -250,
        scrollable: settingsScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('private@example.test'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Dark'))
            .selected,
        isTrue,
      );

      // Verify rapid in-flight and cooldown duplicate-tap suppression.
      calls.clear();
      final inFlight = Completer<void>();
      pendingLaunch = inFlight;
      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: SupportDevelopmentSection(
              now: () => now,
              launch: (uri) async {
                calls.add(uri.toString());
                await (pendingLaunch?.future ?? Future<void>.value());
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Buy me a coffee'));
      await tester.pump();
      expect(find.text('Opening…'), findsOneWidget);
      await tester.tap(find.text('Opening…'), warnIfMissed: false);
      await tester.pump();
      expect(calls.length, 1);

      pendingLaunch.complete();
      await tester.pumpAndSettle();

      // Still within 1200ms cooldown after launch start.
      now = now.add(const Duration(milliseconds: 500));
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pump();
      expect(calls.length, 1);

      // Succeeds again once cooldown passes.
      now = now.add(const Duration(milliseconds: 800));
      pendingLaunch = Completer<void>()..complete();
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(calls.length, 2);
    },
  );

  testWidgets(
    'shows clear error feedback on missing URL, unavailable browser, offline failure, and allows retry',
    (tester) async {
      const channel = MethodChannel('trackx/package');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? failCode;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openSupportPage') {
          if (failCode case final code?) {
            throw PlatformException(code: code);
          }
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      // 1. Missing URL.
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SupportDevelopmentSection(url: '')),
        ),
      );
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(
        find.text('The support link isn’t configured right now.'),
        findsOneWidget,
      );

      // 2. Invalid URL.
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SupportDevelopmentSection(
              url: 'http://buymeacoffee.com/srishanth23',
            ),
          ),
        ),
      );
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(
        find.text('The support link isn’t available right now.'),
        findsOneWidget,
      );

      // 3. Unavailable browser, blocked browser, offline/generic error, then recovery.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SupportDevelopmentSection())),
      );

      failCode = 'no_browser';
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(
        find.text('No browser app is available to open the support page.'),
        findsOneWidget,
      );

      failCode = 'browser_blocked';
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Android prevented opening the external browser.'),
        findsOneWidget,
      );

      failCode = 'offline';
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Couldn’t open the support page. Check your browser settings and try again.',
        ),
        findsOneWidget,
      );

      // Successful retry clears inline error banner.
      failCode = null;
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Couldn’t open the support page. Check your browser settings and try again.',
        ),
        findsNothing,
      );
    },
  );

  testWidgets('appears only in Settings, never as intrusive Home prompts', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: trackxTheme(Brightness.light),
        home: AppShell(
          dependencies: const AppDependencies(
            home: HomeViewModel(
              wallet: FakeWalletRepository(
                WalletBalance(cashPaise: 1000, digitalPaise: 2000),
              ),
              profile: FakeProfileRepository('Sam'),
            ),
            hasSampleData: false,
            environment: AppEnvironment.production,
          ),
          readProfile: () async => ProfileDraft('owner', 'Sam'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Home, Analytics, and Logs show zero donation prompts.
    expect(find.text('Buy me a coffee'), findsNothing);
    expect(find.text('Enjoying TrackX?'), findsNothing);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Buy me a coffee'),
      250,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey<String>('settings')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Support development'), findsOneWidget);
    expect(find.text('Buy me a coffee'), findsOneWidget);
  });
}
