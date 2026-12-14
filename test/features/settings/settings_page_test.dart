import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/app_shell.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/settings/settings_page.dart';
import 'package:trackx/features/wallets/default_wallet_preference.dart';
import 'package:trackx/features/wallets/wallets.dart';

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

  testWidgets(
    'Default transaction wallet setting persists and pre-selects Credit/Debit in AppShell',
    (tester) async {
      final storage = InMemoryDefaultWalletStorage();
      final balance = WalletBalance(
        cashPaise: 5000,
        digitalPaise: 9000,
        schemaVersion: 2,
        digitalWallets: const [
          DigitalWalletAccount(
            id: 'dw_001122334455',
            name: 'HDFC',
            balancePaise: 4000,
            icon: WalletIcon.bank,
            color: WalletColor.indigo,
          ),
          DigitalWalletAccount(
            id: 'dw_66778899aabb',
            name: 'UPI',
            balancePaise: 5000,
            icon: WalletIcon.upi,
            color: WalletColor.emerald,
          ),
        ],
      );

      // Verify SettingsPage directly with balance containing custom wallets.
      String? chosenWallet;
      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SettingsPage(
                active: true,
                environment: AppEnvironment.mock,
                readProfile: () async => ProfileDraft('owner', 'Sam'),
                readBalance: () async => balance,
                hasUnconfirmedOperation: false,
                defaultWalletId: chosenWallet,
                onDefaultWalletChanged: (id) async {
                  await storage.write('mock', 'uid-pref', id);
                  setState(() => chosenWallet = id);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Default transaction wallet'),
        200,
      );
      expect(find.text('No default (ask each time)'), findsOneWidget);

      await tester.tap(find.text('Default transaction wallet'));
      await tester.pumpAndSettle();
      expect(find.text('No default'), findsOneWidget);
      expect(find.text('HDFC'), findsOneWidget);
      expect(find.text('UPI'), findsOneWidget);

      await tester.tap(find.text('HDFC'));
      await tester.pumpAndSettle();
      expect(chosenWallet, 'dw_001122334455');
      expect(find.text('HDFC'), findsOneWidget);
      expect(await storage.read('mock', 'uid-pref'), 'dw_001122334455');

      // Switch back to No default.
      await tester.tap(find.text('Default transaction wallet'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No default'));
      await tester.pumpAndSettle();
      expect(chosenWallet, isNull);
      expect(find.text('No default (ask each time)'), findsOneWidget);
      expect(await storage.read('mock', 'uid-pref'), isNull);

      // Verify AppShell loads saved preference into Home Credit & Debit.
      await storage.write('mock', 'uid-pref', defaultDigitalWalletId);
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: trackxTheme(Brightness.light),
          home: AppShell(
            dependencies: const AppDependencies(
              home: HomeViewModel(
                wallet: FakeWalletRepository(
                  WalletBalance(cashPaise: 5000, digitalPaise: 8000),
                ),
                profile: FakeProfileRepository('Sam'),
              ),
              hasSampleData: false,
              environment: AppEnvironment.mock,
            ),
            uid: 'uid-pref',
            defaultWalletStorage: storage,
            readProfile: () async => ProfileDraft('owner', 'Sam'),
            ledger: _NoopLedger(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final creditBtn = find.widgetWithText(FilledButton, 'Credit');
      await tester.ensureVisible(creditBtn);
      await tester.pumpAndSettle();
      await tester.tap(creditBtn);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SegmentedButton<String>>(
              find.byType(SegmentedButton<String>),
            )
            .selected,
        {defaultDigitalWalletId},
      );
    },
  );
}

class _NoopLedger implements LedgerRepository {
  @override
  Future<void> commit(LedgerIntent intent) async {}

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async => const LedgerPage([], null);
}
