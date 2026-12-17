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
  test(
    'validates centralized UPI config and encodes standard URI with preset amount and no user data',
    () {
      final uri = validatedSupportUpiUri(trackxUpiSupportConfig);
      expect(
        uri.toString(),
        'upi://pay?pa=srishanth232007%40okicici&pn=Srishanth&cu=INR&am=20.00&tn=Support%20TrackX%20Development',
      );
      expect(uri.queryParameters['am'], '20.00');
      expect(uri.queryParameters['pa'], 'srishanth232007@okicici');
      expect(uri.queryParameters['pn'], 'Srishanth');
      expect(uri.queryParameters['cu'], 'INR');
      expect(uri.queryParameters['tn'], 'Support TrackX Development');

      for (final invalid in [
        null,
        const UpiSupportConfig(upiId: '', recipientName: 'Srishanth'),
        const UpiSupportConfig(
          upiId: 'invalid-upi',
          recipientName: 'Srishanth',
        ),
        const UpiSupportConfig(upiId: 'a@b', recipientName: ''),
        const UpiSupportConfig(
          upiId: 'srishanth232007@okicici',
          recipientName: 'Srishanth',
          currency: 'USD',
        ),
      ]) {
        expect(
          () => validatedSupportUpiUri(invalid),
          throwsA(isA<SupportLaunchFailure>()),
        );
      }
    },
  );

  testWidgets(
    'preserves branded support card cleanly across themes, 320dp width, and 2x scale',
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
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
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
    'launches direct UPI intent without user data and prevents rapid duplicate taps',
    (tester) async {
      const channel = MethodChannel('trackx/package');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <Object?>[];
      Completer<void>? pendingLaunch;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openUpiPayment') {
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
              openSupportUpi: null,
              supportConfig: trackxUpiSupportConfig,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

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
      expect(calls, [
        'upi://pay?pa=srishanth232007%40okicici&pn=Srishanth&cu=INR&am=20.00&tn=Support%20TrackX%20Development',
      ]);

      // Simulate returning to TrackX after payment/cancellation.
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

      now = now.add(const Duration(milliseconds: 500));
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pump();
      expect(calls.length, 1);

      now = now.add(const Duration(milliseconds: 800));
      pendingLaunch = Completer<void>()..complete();
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(calls.length, 2);
    },
    skip: kTrackXPlayDistribution,
  );

  testWidgets(
    'shows fallback dialog with Copy UPI ID when UPI app is unavailable or blocked, and recovers on retry',
    (tester) async {
      const channel = MethodChannel('trackx/package');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? failCode;
      String? copiedClipboard;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openUpiPayment') {
          if (failCode case final code?) {
            throw PlatformException(code: code);
          }
        }
        return null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedClipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      // 1. Missing/invalid UPI config.
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SupportDevelopmentSection(
              config: UpiSupportConfig(upiId: '', recipientName: 'Srishanth'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(
        find.text('UPI support details aren’t properly configured right now.'),
        findsOneWidget,
      );

      // 2. No UPI app installed -> opens compact fallback dialog with Copy UPI ID.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SupportDevelopmentSection())),
      );

      failCode = 'no_upi_app';
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(find.text('Support via UPI'), findsOneWidget);
      expect(find.text('Recipient: Srishanth'), findsOneWidget);
      expect(find.text('srishanth232007@okicici'), findsOneWidget);

      await tester.tap(find.text('Copy UPI ID'));
      await tester.pumpAndSettle();
      expect(copiedClipboard, 'srishanth232007@okicici');
      expect(find.text('UPI ID copied to clipboard.'), findsOneWidget);

      // 3. Blocked intent -> opens fallback dialog; retry after clearing error clears banner.
      failCode = 'upi_blocked';
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(find.text('Support via UPI'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      failCode = null;
      await tester.tap(find.text('Buy me a coffee'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Android prevented opening a UPI app.'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'appears only in Settings, never as intrusive Home prompts',
    (tester) async {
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
    },
    skip: kTrackXPlayDistribution,
  );

  testWidgets(
    'Play builds omit the support section from Settings',
    (tester) async {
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
      await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const PageStorageKey<String>('settings')),
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      expect(find.text('Support development'), findsNothing);
      expect(find.text('Buy me a coffee'), findsNothing);
    },
    skip: !kTrackXPlayDistribution,
  );
}
