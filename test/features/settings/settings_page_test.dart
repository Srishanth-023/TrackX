import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/settings/settings_page.dart';

void main() {
  testWidgets('shows the installed build and confirms password reset', (
    tester,
  ) async {
    const channel = MethodChannel('trackx/package');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'version');
      return {'version': '2.5.0', 'build': '31'};
    });
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    var resets = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            active: true,
            environment: AppEnvironment.emulator,
            readProfile: () async => ProfileDraft('tester', 'Test'),
            email: 'settings@example.test',
            resetPassword: () async {
              resets++;
            },
            hasUnconfirmedOperation: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Version 2.5.0 · Build 31'), findsOneWidget);
    expect(find.text('Open-source licenses'), findsOneWidget);
    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();
    expect(resets, 0);
    await tester.tap(find.text('Send email'));
    await tester.pumpAndSettle();
    expect(resets, 1);
    expect(find.textContaining('Auth emulator output'), findsOneWidget);
  });

  testWidgets(
    'cache clearing preserves the session and device data requires confirmation',
    (tester) async {
      var cacheClears = 0;
      var signOuts = 0;
      tester.view.physicalSize = const Size(480, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsPage(
              active: true,
              readProfile: () async => ProfileDraft('owner', 'Sam'),
              clearCache: () => cacheClears++,
              signOut: () async {
                signOuts++;
              },
              hasUnconfirmedOperation: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('owner'), findsOneWidget);
      await tester.tap(find.text('Clear Cache'));
      await tester.pumpAndSettle();
      expect(cacheClears, 0);
      await tester.tap(find.text('Clear temporary data'));
      await tester.pumpAndSettle();
      expect(cacheClears, 1);
      expect(signOuts, 0);

      await tester.ensureVisible(find.text('Clear Local Data'));
      await tester.tap(find.text('Clear Local Data'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(cacheClears, 1);
      expect(signOuts, 0);

      await tester.tap(find.text('Clear Local Data'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear and sign out'));
      await tester.pumpAndSettle();
      expect(cacheClears, 2);
      expect(signOuts, 1);
    },
  );
}
