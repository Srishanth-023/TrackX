import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/finance_widgets.dart';
import 'package:trackx/app/trackx_app.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/settings/settings_page.dart';
import 'package:trackx/features/tutorial/tutorial_models.dart';
import 'package:trackx/features/tutorial/tutorial_overlay.dart';
import 'package:trackx/features/tutorial/tutorial_sandbox.dart';
import 'package:trackx/features/tutorial/tutorial_storage.dart';

class _MemMockStorage implements MockStorage {
  String? raw;

  @override
  Future<String> digest(String password, String salt) async =>
      '$salt:$password';

  @override
  Future<String?> read() async => raw;

  @override
  Future<void> write(String payload) async => raw = payload;
}

void main() {
  test(
    'TutorialSandbox isolates all ledger & debt mutations in memory',
    () async {
      final sandbox = TutorialSandbox(multiWallet: true);
      final initialBalance = await sandbox.readBalance();
      expect(initialBalance.cashPaise, 250000);
      expect(initialBalance.digitalPaise, 1250000);
      expect(initialBalance.isMultiWallet, isTrue);

      final creditOp = LedgerIntent.newOperationId();
      await sandbox.commit(
        LedgerIntent(
          operationId: creditOp,
          kind: EntryKind.credit,
          walletId: 'cash',
          amountPaise: 50000,
          note: 'Practice credit',
          occurredAt: DateTime.now(),
        ),
      );
      expect((await sandbox.readBalance()).cashPaise, 300000);

      // Reverse (Undo) restores exact balance.
      await sandbox.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.reversal,
          walletId: 'cash',
          amountPaise: 50000,
          note: '',
          occurredAt: DateTime.now(),
          entryId: creditOp,
          expectedRevision: 0,
        ),
      );
      expect((await sandbox.readBalance()).cashPaise, 250000);

      // Transfer keeps total balance unchanged.
      await sandbox.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.transfer,
          walletId: 'cash',
          destinationId: initialBalance.primaryDigital.id,
          amountPaise: 100000,
          note: 'Transfer test',
          occurredAt: DateTime.now(),
        ),
      );
      final afterTransfer = await sandbox.readBalance();
      expect(afterTransfer.cashPaise, 150000);
      expect(afterTransfer.totalPaise, initialBalance.totalPaise);
    },
  );

  testWidgets(
    'first-time user sees Welcome, walks through all tabs, isolates real data, and persists completion',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'newuser@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('newuser', 'Aarav'));
      await workspace.signIn('newuser@example.test', 'Pass@1234');
      await workspace
          .ledgerFor(uid)
          .commit(
            LedgerIntent(
              operationId: LedgerIntent.newOperationId(),
              kind: EntryKind.credit,
              walletId: 'cash',
              amountPaise: 77700,
              note: 'Real cash',
              occurredAt: DateTime.now(),
            ),
          );

      final tutorialStorage = InMemoryTutorialStorage();

      Widget buildApp() => TrackXApp(
        tutorialStorage: tutorialStorage,
        initialize: () async => AppDependencies.forEnvironment(
          AppEnvironment.mock,
          onboarding: (sessions: workspace, accounts: workspace),
          ledgerFor: workspace.ledgerFor,
          walletManagerFor: workspace.walletManagerFor,
          remindersFor: workspace.remindersFor,
          debtsFor: workspace.debtsFor,
          exportFor: workspace.exportFor,
        ),
      );

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      // Step 1: Welcome to TrackX.
      expect(find.text('Welcome to TrackX'), findsOneWidget);
      expect(find.textContaining('Your money. Your clarity.'), findsOneWidget);
      expect(find.text('Start tutorial'), findsOneWidget);
      expect(find.text('Skip for now'), findsOneWidget);

      await tester.ensureVisible(find.text('Start tutorial'));
      await tester.tap(find.text('Start tutorial'));
      await tester.pumpAndSettle();

      // Step 2: Balance.
      expect(find.text('Your total balance'), findsOneWidget);
      expect(find.text('Step 2 of 11 · Sample data'), findsOneWidget);

      // Step 3: Wallets.
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Organize your wallets'), findsOneWidget);

      // Test Back button.
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Your total balance'), findsOneWidget);

      // Advance through Credit -> Debit -> Transfer -> Debt -> Analytics -> Logs -> Settings -> Complete.
      for (final expectedTitle in [
        'Organize your wallets',
        'Recording income',
        'Recording expenses',
        'Transferring money',
        'Tracking money lent',
        'Understanding Analytics',
        'Exploring Transaction Logs',
        'Personalizing TrackX',
      ]) {
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text(expectedTitle), findsOneWidget);
      }

      // Step 10 of 11 still uses Next before the final completion modal.
      expect(find.text('Finish'), findsNothing);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('You’re all set!'), findsOneWidget);
      expect(find.text('Start using TrackX'), findsOneWidget);

      await tester.tap(find.text('Start using TrackX'));
      await tester.pumpAndSettle();

      // Real user balance is untouched (₹777.00).
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(find.text('₹777.00'), findsAtLeastNWidgets(1));
      final realBalance = await workspace.homeFor(uid).wallet.readBalance();
      expect(realBalance?.cashPaise, 77700);
      expect(realBalance?.digitalPaise, 0);

      // Re-mounting app must NOT re-prompt tutorial.
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();
      expect(find.text('Welcome to TrackX'), findsNothing);
      if (find.byTooltip('Show balances').evaluate().isNotEmpty) {
        await tester.tap(find.byTooltip('Show balances'));
        await tester.pumpAndSettle();
      }
      expect(find.text('₹777.00'), findsAtLeastNWidgets(1));
    },
  );

  testWidgets(
    'skipping tutorial remembers state and Settings Help & tutorials allows replay and feature guides',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'skip_tut@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('skiptut', 'Maya'));
      await workspace.signIn('skip_tut@example.test', 'Pass@1234');

      final tutorialStorage = InMemoryTutorialStorage();
      await tester.pumpWidget(
        TrackXApp(
          tutorialStorage: tutorialStorage,
          initialize: () async => AppDependencies.forEnvironment(
            AppEnvironment.mock,
            onboarding: (sessions: workspace, accounts: workspace),
            ledgerFor: workspace.ledgerFor,
            walletManagerFor: workspace.walletManagerFor,
            remindersFor: workspace.remindersFor,
            debtsFor: workspace.debtsFor,
            exportFor: workspace.exportFor,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Skip for now'), findsOneWidget);
      await tester.tap(find.text('Skip for now'));
      await tester.pumpAndSettle();

      // Navigate to Settings -> Help & tutorials.
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Feature tutorials & quick start'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(SettingsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(find.text('Feature tutorials & quick start'));
      await tester.pumpAndSettle();
      expect(find.text('Help & tutorials'), findsOneWidget);
      expect(find.text('Application walkthrough'), findsOneWidget);
      expect(find.text('Feature tutorials & quick start'), findsOneWidget);

      await tester.tap(find.text('Feature tutorials & quick start'));
      await tester.pumpAndSettle();
      expect(find.text('Feature tutorials'), findsOneWidget);
      expect(find.text('Wallets & balances'), findsOneWidget);

      await tester.tap(find.text('Wallets & balances'));
      await tester.pumpAndSettle();
      expect(find.text('Got it'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Quick start guide'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Quick start guide'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Replay walkthrough'),
        -200,
        scrollable: find.byType(Scrollable).last,
      );

      // Replay walkthrough from Help & tutorials.
      await tester.tap(find.text('Replay walkthrough'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome to TrackX'), findsOneWidget);
    },
  );

  testWidgets(
    'interrupted tutorial resumes from checkpoint and renders safely in dark mode at 320dp',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'resume@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('resume', 'Dev'));
      await workspace.signIn('resume@example.test', 'Pass@1234');

      final tutorialStorage = InMemoryTutorialStorage();
      await tutorialStorage.write(
        AppEnvironment.mock.name,
        uid,
        const TutorialProgress(activeStepId: 'transfer'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.dark),
          home: TrackXApp(
            tutorialStorage: tutorialStorage,
            initialize: () async => AppDependencies.forEnvironment(
              AppEnvironment.mock,
              onboarding: (sessions: workspace, accounts: workspace),
              ledgerFor: workspace.ledgerFor,
              walletManagerFor: workspace.walletManagerFor,
              remindersFor: workspace.remindersFor,
              debtsFor: workspace.debtsFor,
              exportFor: workspace.exportFor,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Transferring money'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'interactive Credit practice and Undo work inside spotlight without modifying real balances',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'practice@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('practice', 'Kiran'));
      await workspace.signIn('practice@example.test', 'Pass@1234');
      await workspace
          .ledgerFor(uid)
          .commit(
            LedgerIntent(
              operationId: LedgerIntent.newOperationId(),
              kind: EntryKind.credit,
              walletId: 'cash',
              amountPaise: 50000,
              note: 'Real initial',
              occurredAt: DateTime.now(),
            ),
          );

      final tutorialStorage = InMemoryTutorialStorage();
      await tutorialStorage.write(
        AppEnvironment.mock.name,
        uid,
        const TutorialProgress(activeStepId: 'credit'),
      );

      await tester.pumpWidget(
        TrackXApp(
          tutorialStorage: tutorialStorage,
          initialize: () async => AppDependencies.forEnvironment(
            AppEnvironment.mock,
            onboarding: (sessions: workspace, accounts: workspace),
            ledgerFor: workspace.ledgerFor,
            walletManagerFor: workspace.walletManagerFor,
            remindersFor: workspace.remindersFor,
            debtsFor: workspace.debtsFor,
            exportFor: workspace.exportFor,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Recording income'), findsOneWidget);

      // Tap the real Credit button through the spotlight cutout!
      await tester.tap(find.widgetWithText(FilledButton, 'Credit'));
      await tester.pumpAndSettle();

      // Tutorial overlay stepped aside and LedgerDialog is open.
      expect(find.text('Recording income'), findsNothing);
      await tester.enterText(find.byType(TextFormField).first, '250');
      await tester.tap(find.widgetWithText(ChoiceChip, 'Cash'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      // Undo snackbar appears; tutorial overlay re-appears.
      expect(find.text('Undo'), findsOneWidget);
      expect(find.text('Recording income'), findsOneWidget);

      // Tap Undo through the snackbar cutout and verify sandbox balance reverts.
      expect(find.text('₹2,750.00'), findsAtLeastNWidgets(1));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('₹2,500.00'), findsAtLeastNWidgets(1));

      // Advance to Analytics and tap Weekly reporting period through cutout.
      for (final _ in [
        'Recording expenses',
        'Transferring money',
        'Tracking money lent',
        'Understanding Analytics',
      ]) {
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Understanding Analytics'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Weekly'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Weekly'))
            .selected,
        isTrue,
      );

      // Advance to Logs and tap the highlighted transaction entry through the cutout.
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Exploring Transaction Logs'), findsOneWidget);
      await tester.tap(find.byType(TransactionRow).first);
      await tester.pumpAndSettle();
      expect(find.text('Close'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Skip tutorial mid-walkthrough and verify real balance is still ₹500.00.
      await tester.tap(find.text('Skip tutorial'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(find.text('₹500.00'), findsAtLeastNWidgets(1));
      final realBalance = await workspace.homeFor(uid).wallet.readBalance();
      expect(realBalance?.cashPaise, 50000);
      expect(realBalance?.digitalPaise, 0);
    },
  );

  testWidgets(
    'contextual feature tutorial shows once on first visit to Manage wallets',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'ctx_tut@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('ctxtut', 'Riya'));
      await workspace.signIn('ctx_tut@example.test', 'Pass@1234');

      final tutorialStorage = InMemoryTutorialStorage();
      await tutorialStorage.write(
        AppEnvironment.mock.name,
        uid,
        const TutorialProgress(completed: true),
      );

      await tester.pumpWidget(
        TrackXApp(
          tutorialStorage: tutorialStorage,
          initialize: () async => AppDependencies.forEnvironment(
            AppEnvironment.mock,
            onboarding: (sessions: workspace, accounts: workspace),
            ledgerFor: workspace.ledgerFor,
            walletManagerFor: workspace.walletManagerFor,
            remindersFor: workspace.remindersFor,
            debtsFor: workspace.debtsFor,
            exportFor: workspace.exportFor,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Manage wallets'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(SettingsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Manage wallets')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage wallets'));
      await tester.pumpAndSettle();

      // First-time contextual feature tutorial appears.
      expect(
        find.text('Cash, Digital wallets, and manual adjustments'),
        findsOneWidget,
      );
      expect(find.text('Got it'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      // Re-entering Manage wallets must NOT re-show the contextual tutorial.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(find.text('Manage wallets')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage wallets'));
      await tester.pumpAndSettle();
      expect(
        find.text('Cash, Digital wallets, and manual adjustments'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'tutorial card never overlaps spotlighted target across guided steps and expanding Digital updates spotlight',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'overlap@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('overlap', 'Aarav'));
      await workspace.signIn('overlap@example.test', 'Pass@1234');
      final storage = InMemoryTutorialStorage();

      await tester.pumpWidget(
        TrackXApp(
          tutorialStorage: storage,
          initialize: () async => AppDependencies.forEnvironment(
            AppEnvironment.mock,
            onboarding: (sessions: workspace, accounts: workspace),
            ledgerFor: workspace.ledgerFor,
            walletManagerFor: workspace.walletManagerFor,
            remindersFor: workspace.remindersFor,
            debtsFor: workspace.debtsFor,
            exportFor: workspace.exportFor,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Start tutorial'));
      await tester.tap(find.text('Start tutorial'));
      await tester.pumpAndSettle();

      // Check steps 2 through 10 for zero card-vs-spotlight overlap.
      for (var step = 2; step <= 10; step++) {
        expect(find.text('Step $step of 11 · Sample data'), findsOneWidget);

        final customPaint = tester.widget<CustomPaint>(
          find
              .descendant(
                of: find.byType(TutorialOverlay),
                matching: find.byType(CustomPaint),
              )
              .first,
        );
        final cardFinder = find.descendant(
          of: find.byType(TutorialOverlay),
          matching: find.byType(FinancePanel),
        );
        final cardRect = tester.getRect(cardFinder.first);
        final painter = customPaint.painter as dynamic;
        final cutout = painter.cutout as RRect?;
        expect(cutout, isNotNull, reason: 'Step $step should have a spotlight');
        expect(
          cardRect.overlaps(cutout!.outerRect),
          isFalse,
          reason:
              'Step $step card ($cardRect) must not overlap spotlight (${cutout.outerRect})',
        );

        // On Step 3 (Wallets), tap Digital inside the spotlight and verify
        // the spotlight expands cleanly without overlapping the card.
        if (step == 3) {
          await tester.tap(find.text('Digital').last);
          await tester.pumpAndSettle();
          final expandedPaint = tester.widget<CustomPaint>(
            find
                .descendant(
                  of: find.byType(TutorialOverlay),
                  matching: find.byType(CustomPaint),
                )
                .first,
          );
          final expandedCutout =
              (expandedPaint.painter as dynamic).cutout as RRect?;
          final expandedCardRect = tester.getRect(cardFinder.first);
          expect(expandedCutout, isNotNull);
          expect(
            expandedCutout!.outerRect.height,
            greaterThan(cutout.outerRect.height),
          );
          expect(expandedCardRect.overlaps(expandedCutout.outerRect), isFalse);
        }

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
      }

      expect(find.text('You’re all set!'), findsOneWidget);
      await tester.tap(find.text('Start using TrackX'));
      await tester.pumpAndSettle();
      expect(find.text('You’re all set!'), findsNothing);
    },
  );

  testWidgets(
    'tutorial handles reduced motion, small screen, and 2x text scaling without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'a11y@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('a11y', 'Aarav'));
      await workspace.signIn('a11y@example.test', 'Pass@1234');
      final storage = InMemoryTutorialStorage();

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 568),
            textScaler: TextScaler.linear(2.0),
            disableAnimations: true,
          ),
          child: TrackXApp(
            tutorialStorage: storage,
            initialize: () async => AppDependencies.forEnvironment(
              AppEnvironment.mock,
              onboarding: (sessions: workspace, accounts: workspace),
              ledgerFor: workspace.ledgerFor,
              walletManagerFor: workspace.walletManagerFor,
              remindersFor: workspace.remindersFor,
              debtsFor: workspace.debtsFor,
              exportFor: workspace.exportFor,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Start tutorial'));
      await tester.tap(find.text('Start tutorial'));
      await tester.pumpAndSettle();
      expect(find.text('Your total balance'), findsOneWidget);

      // Rapid double-tap on Next should advance cleanly without error.
      await tester.ensureVisible(find.text('Next'));
      await tester.tap(find.text('Next'));
      await tester.pump();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Organize your wallets'), findsOneWidget);

      await tester.ensureVisible(find.text('Skip tutorial'));
      await tester.tap(find.text('Skip tutorial'));
      await tester.pumpAndSettle();
      expect(find.text('Organize your wallets'), findsNothing);
    },
  );

  testWidgets(
    'replaying tutorial from scrolled Settings resets Settings scroll and spotlights Personalization on Step 10',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'replay@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('replay', 'Aarav'));
      await workspace.signIn('replay@example.test', 'Pass@1234');
      final storage = InMemoryTutorialStorage();

      await tester.pumpWidget(
        TrackXApp(
          tutorialStorage: storage,
          initialize: () async => AppDependencies.forEnvironment(
            AppEnvironment.mock,
            onboarding: (sessions: workspace, accounts: workspace),
            ledgerFor: workspace.ledgerFor,
            walletManagerFor: workspace.walletManagerFor,
            remindersFor: workspace.remindersFor,
            debtsFor: workspace.debtsFor,
            exportFor: workspace.exportFor,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Skip for now'));
      await tester.pumpAndSettle();

      // Scroll Settings down to Help & tutorials and start replay.
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Application walkthrough'),
        250,
        scrollable: find
            .descendant(
              of: find.byType(SettingsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Application walkthrough'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start tutorial'));
      await tester.pumpAndSettle();

      // Advance to Step 10 (Personalizing TrackX).
      for (var i = 0; i < 8; i++) {
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Step 10 of 11 · Sample data'), findsOneWidget);
      expect(find.text('Personalizing TrackX'), findsOneWidget);

      // Personalization / Appearance must be mounted and inside the spotlight cutout.
      final appearanceFinder = find.text('Appearance');
      expect(appearanceFinder, findsOneWidget);
      final appearanceRect = tester.getRect(appearanceFinder);

      final customPaint = tester.widget<CustomPaint>(
        find
            .descendant(
              of: find.byType(TutorialOverlay),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      final cutout = (customPaint.painter as dynamic).cutout as RRect?;
      expect(cutout, isNotNull);
      expect(cutout!.outerRect.contains(appearanceRect.center), isTrue);

      final cardRect = tester.getRect(
        find
            .descendant(
              of: find.byType(TutorialOverlay),
              matching: find.byType(FinancePanel),
            )
            .first,
      );
      expect(cardRect.overlaps(cutout.outerRect), isFalse);
    },
  );

  testWidgets(
    'Category tutorial auto-launches once on first Categories visit, isolates sandbox, completes cleanly, and shares Home-Analytics visibility',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'cattut@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('cattut', 'Aarav'));
      await workspace.signIn('cattut@example.test', 'Pass@1234');
      final storage = InMemoryTutorialStorage();

      await tester.pumpWidget(
        TrackXApp(
          tutorialStorage: storage,
          initialize: () async => AppDependencies.forEnvironment(
            AppEnvironment.mock,
            onboarding: (sessions: workspace, accounts: workspace),
            ledgerFor: workspace.ledgerFor,
            walletManagerFor: workspace.walletManagerFor,
            remindersFor: workspace.remindersFor,
            debtsFor: workspace.debtsFor,
            categoriesFor: workspace.categoriesFor,
            exportFor: workspace.exportFor,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Skip main walkthrough; main completed/skipped must stay separate.
      await tester.tap(find.text('Skip for now'));
      await tester.pumpAndSettle();

      // Shared balance visibility: hidden on Home and Analytics initially.
      expect(find.text('₹0.00'), findsNothing);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Analytics'));
      await tester.pumpAndSettle();
      expect(find.text('₹0.00'), findsNothing);
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(find.text('₹0.00'), findsWidgets);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
      await tester.pumpAndSettle();
      expect(find.text('₹0.00'), findsWidgets);

      // First visit to Categories auto-launches 6-step Category Tutorial.
      final homeCategories = find.widgetWithText(OutlinedButton, 'Categories');
      await tester.ensureVisible(homeCategories);
      await tester.pumpAndSettle();
      await tester.tap(homeCategories);
      await tester.pumpAndSettle();

      expect(find.text('Step 1 of 6 · Sample data'), findsOneWidget);
      expect(find.text('Categories on Home'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Step 2 of 6 · Sample data'), findsOneWidget);
      expect(find.text('Credit & Debit sections'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Step 3 of 6 · Sample data'), findsOneWidget);
      expect(find.text('Create a custom category'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Step 4 of 6 · Sample data'), findsOneWidget);
      expect(find.text('Pick a category while recording'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Step 5 of 6 · Sample data'), findsOneWidget);
      expect(find.text('Manage existing categories'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Step 6 of 6 · Sample data'), findsOneWidget);
      expect(find.text('Category analytics'), findsOneWidget);
      expect(find.text('Finish'), findsOneWidget);

      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();
      expect(find.text('Category tutorial completed.'), findsOneWidget);

      // Real account data stays completely clean.
      expect((await workspace.ledgerFor(uid).fetchPage()).entries, isEmpty);

      final saved = await storage.read('mock', uid);
      expect(saved.categoryCompleted, isTrue);
      expect(saved.skipped, isTrue);

      // Tapping Categories again opens real ManageCategoriesPage, no relaunch.
      await tester.ensureVisible(
        find.widgetWithText(OutlinedButton, 'Categories'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Categories'));
      await tester.pumpAndSettle();
      expect(find.text('Manage categories'), findsOneWidget);
      expect(find.text('New debit'), findsOneWidget);
      expect(find.text('Step 1 of 6 · Sample data'), findsNothing);
    },
  );
}
