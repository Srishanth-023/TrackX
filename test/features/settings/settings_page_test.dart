import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/settings/settings_page.dart';

void main() {
  testWidgets('shows account actions without the About section', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    var resets = 0;
    var signOuts = 0;
    ThemeMode? selectedMode;
    await tester.pumpWidget(
      MaterialApp(
        theme: trackxTheme(Brightness.light),
        home: Scaffold(
          body: SettingsPage(
            active: true,
            environment: AppEnvironment.emulator,
            readProfile: () async => ProfileDraft('tester', 'Test'),
            saveProfile: (_, _) async {},
            appearance: ThemeMode.light,
            onAppearance: (mode) => selectedMode = mode,
            signOut: () async {
              signOuts++;
            },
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
    expect(find.text('About TrackX'), findsNothing);
    expect(find.text('Backend'), findsNothing);
    expect(find.text('Open-source licenses'), findsNothing);
    expect(find.text('settings@example.test'), findsOneWidget);
    expect(find.byIcon(Icons.palette_outlined), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Light'))
          .selected,
      isTrue,
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'Dark'));
    expect(selectedMode, ThemeMode.dark);

    final edit = find.widgetWithText(OutlinedButton, 'Edit profile');
    expect(tester.getSize(edit).height, greaterThanOrEqualTo(48));
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.text('Save profile'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final signOut = find.widgetWithText(ListTile, 'Sign out');
    final reset = find.widgetWithText(ListTile, 'Reset password');
    expect(
      tester.widget<ListTile>(signOut).leading,
      isA<Icon>().having((icon) => icon.icon, 'icon', Icons.logout_rounded),
    );
    expect(tester.getSize(signOut).height, tester.getSize(reset).height);
    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();
    expect(resets, 0);
    await tester.tap(find.text('Send email'));
    await tester.pumpAndSettle();
    expect(resets, 1);
    expect(find.textContaining('Auth emulator output'), findsOneWidget);
    await tester.tap(signOut);
    await tester.pumpAndSettle();
    expect(signOuts, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(signOuts, 0);
    await tester.tap(signOut);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(signOuts, 1);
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
