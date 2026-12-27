import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/onboarding/auth_session.dart';
import 'package:trackx/features/security/app_security.dart';
import 'package:trackx/features/settings/account_deletion.dart';
import 'package:trackx/features/settings/delete_account_page.dart';
import 'package:trackx/features/settings/settings_page.dart';

class _MemoryStorage implements MockStorage {
  String? payload;

  @override
  Future<String?> read() async => payload;

  @override
  Future<void> write(String value) async => payload = value;

  @override
  Future<String> digest(String password, String salt) async =>
      Object.hash(password, salt).toString();
}

class _SpyDeletionRepo implements AccountDeletionRepository {
  _SpyDeletionRepo({Map<String, int>? counts, this.failCollectionOnAttempt})
    : counts = Map<String, int>.from(counts ?? const {});

  bool pending = false;
  bool cloudData = true;
  final Map<String, int> counts;
  String? failCollectionOnAttempt;
  bool lockActivated = false;
  bool lockCleared = false;
  bool rootDeleted = false;
  final List<String> log = [];

  @override
  Future<bool> hasPendingDeletion() async => pending;

  @override
  Future<bool> hasCloudAccountData() async =>
      cloudData || pending || counts.values.any((c) => c > 0);

  @override
  Future<void> activateDeletionLock() async {
    log.add('lock');
    pending = true;
    lockActivated = true;
  }

  @override
  Future<int> deleteNextBatch({
    required String collection,
    int limit = accountDeletionBatchLimit,
  }) async {
    log.add('batch:$collection');
    if (failCollectionOnAttempt == collection) {
      failCollectionOnAttempt = null;
      throw const AccountDeletionFailure(
        'Transient network interruption',
        retryable: true,
        lockActive: true,
      );
    }
    final remaining = counts[collection] ?? 0;
    if (remaining <= 0) return 0;
    final taken = remaining < limit ? remaining : limit;
    counts[collection] = remaining - taken;
    return taken;
  }

  @override
  Future<bool> verifySubcollectionsEmpty() async {
    log.add('verify');
    return counts.values.every((c) => c == 0);
  }

  @override
  Future<void> deleteRootDocuments() async {
    log.add('roots');
    rootDeleted = true;
    cloudData = false;
  }

  @override
  Future<void> clearDeletionLock() async {
    log.add('unlock');
    pending = false;
    lockCleared = true;
  }
}

class _FakeSessions implements AuthSessionRepository {
  _FakeSessions(this.password);

  final String password;
  final _ctrl = StreamController<AuthSession>.broadcast();
  bool deleted = false;
  int reauthCalls = 0;

  @override
  Stream<AuthSession> watch() => _ctrl.stream;

  @override
  Future<String> createAccount(String email, String password) async => 'u1';

  @override
  Future<void> signIn(String email, String password) async {}

  @override
  Future<void> reauthenticate(String pw) async {
    reauthCalls++;
    if (pw != password) {
      throw const OnboardingFailure(
        'Unable to sign in with these credentials.',
      );
    }
  }

  @override
  Future<void> sendPasswordReset(String email) async {}

  @override
  Future<void> signOut() async {}

  @override
  Future<void> deleteCurrentUser() async {
    deleted = true;
  }
}

void main() {
  test(
    'AccountDeletionOrchestrator orders lock -> bounded batches -> verify -> roots -> unlock -> local -> auth',
    () async {
      final repo = _SpyDeletionRepo(
        counts: {'transactions': 250, 'categories': 3, 'debts': 2},
      );
      final sessions = _FakeSessions('secret');
      final checkpoints = InMemoryDeletionCheckpointStore();
      var localErased = false;
      final orchestrator = AccountDeletionOrchestrator(
        repository: repo,
        sessions: sessions,
        cleanup: LocalAccountCleanup(
          clearSecurity: () async {},
          clearNotificationsAndReminders: () async {},
          clearPendingLedger: () async {},
          clearRecoveryState: () async {},
          clearTutorialProgress: () async {},
          setLocalDeletionPending: (v) =>
              checkpoints.setDeletionPending('emulator', 'u1', v),
          isLocalDeletionPending: () =>
              checkpoints.isDeletionPending('emulator', 'u1'),
        ),
      );
      final cleanupWithFlag = LocalAccountCleanup(
        clearSecurity: () async => localErased = true,
        clearNotificationsAndReminders: () async {},
        clearPendingLedger: () async {},
        clearRecoveryState: () async {},
        clearTutorialProgress: () async {},
        setLocalDeletionPending: (v) =>
            checkpoints.setDeletionPending('emulator', 'u1', v),
        isLocalDeletionPending: () =>
            checkpoints.isDeletionPending('emulator', 'u1'),
      );

      final stages = <AccountDeletionStage>[];
      await AccountDeletionOrchestrator(
        repository: repo,
        sessions: sessions,
        cleanup: cleanupWithFlag,
      ).execute(onProgress: (p) => stages.add(p.stage));

      expect(orchestrator, isNotNull);
      expect(repo.lockActivated, isTrue);
      expect(repo.rootDeleted, isTrue);
      expect(repo.lockCleared, isTrue);
      expect(localErased, isTrue);
      expect(sessions.deleted, isTrue);
      expect(await checkpoints.isDeletionPending('emulator', 'u1'), isFalse);
      expect(stages.last, AccountDeletionStage.completed);
      expect(
        stages.indexOf(AccountDeletionStage.cleaningLocalState),
        lessThan(stages.indexOf(AccountDeletionStage.clearingDeletionLock)),
      );

      // Three batches for 250 transactions (100, 100, 50) + empty check batch.
      expect(repo.log.where((e) => e == 'batch:transactions').length, 4);
      expect(repo.log.indexOf('lock'), lessThan(repo.log.indexOf('verify')));
      expect(repo.log.indexOf('verify'), lessThan(repo.log.indexOf('roots')));
      expect(repo.log.indexOf('roots'), lessThan(repo.log.indexOf('unlock')));
    },
  );

  test(
    'interrupted deletion retains lock & sentinel, does not delete auth, and resumes cleanly',
    () async {
      final repo = _SpyDeletionRepo(
        counts: {'transactions': 5, 'categories': 2},
        failCollectionOnAttempt: 'categories',
      );
      final sessions = _FakeSessions('secret');
      final checkpoints = InMemoryDeletionCheckpointStore();
      final cleanup = LocalAccountCleanup(
        clearSecurity: () async {},
        clearNotificationsAndReminders: () async {},
        clearPendingLedger: () async {},
        clearRecoveryState: () async {},
        clearTutorialProgress: () async {},
        setLocalDeletionPending: (v) =>
            checkpoints.setDeletionPending('emulator', 'u1', v),
        isLocalDeletionPending: () =>
            checkpoints.isDeletionPending('emulator', 'u1'),
      );
      final orchestrator = AccountDeletionOrchestrator(
        repository: repo,
        sessions: sessions,
        cleanup: cleanup,
      );

      await expectLater(
        orchestrator.execute(onProgress: (_) {}),
        throwsA(isA<AccountDeletionFailure>()),
      );
      expect(sessions.deleted, isFalse);
      expect(repo.pending, isTrue);
      expect(await checkpoints.isDeletionPending('emulator', 'u1'), isTrue);

      await orchestrator.execute(onProgress: (_) {});
      expect(sessions.deleted, isTrue);
      expect(repo.pending, isFalse);
      expect(await checkpoints.isDeletionPending('emulator', 'u1'), isFalse);
    },
  );

  testWidgets(
    'DeleteAccountPage enforces multi-step verification, PIN if enabled, password reauth, exact DELETE, and deletes mock account cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(500, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'bye@example.test',
        'TrackX@1234',
      );
      await workspace.initialize(uid, ProfileDraft('bye', 'Bye'));
      await workspace
          .ledgerFor(uid)
          .commit(
            LedgerIntent(
              operationId: LedgerIntent.newOperationId(),
              kind: EntryKind.credit,
              wallet: WalletKind.cash,
              amountPaise: 50000,
              note: 'Initial',
              occurredAt: DateTime.now(),
            ),
          );

      final securityRepo = InMemoryAppSecurityRepository();
      final security = AppSecurityController(repository: securityRepo);
      await security.bindAccount('mock', uid);
      await security.setupPinAndUnlock('123456');

      var securityCleared = false;
      var completedCalled = false;
      final cleanup = LocalAccountCleanup(
        clearSecurity: () async {
          securityCleared = true;
          await security.clearAccountSecurity('mock', uid);
        },
        clearNotificationsAndReminders: () async {},
        clearPendingLedger: () async {},
        clearRecoveryState: () async {},
        clearTutorialProgress: () async {},
        setLocalDeletionPending: (_) async {},
        isLocalDeletionPending: () async => false,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: DeleteAccountPage(
            email: 'bye@example.test',
            sessions: workspace,
            deletionRepository: workspace.accountDeletionFor(uid),
            localCleanup: cleanup,
            security: security,
            onCompleted: () => completedCalled = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1: Consequences
      expect(find.text('Step 1 of 5'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      // Step 2: Optional backup
      expect(find.text('Step 2 of 5'), findsOneWidget);
      await tester.tap(find.text('Continue without creating a backup'));
      await tester.pumpAndSettle();

      // Step 3: App PIN check
      expect(find.text('Step 3 of 5'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, '6-digit application PIN'),
        '000000',
      );
      await tester.tap(find.text('Verify PIN & continue'));
      await tester.pumpAndSettle();
      expect(find.text('Incorrect application PIN.'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, '6-digit application PIN'),
        '123456',
      );
      await tester.tap(find.text('Verify PIN & continue'));
      await tester.pumpAndSettle();

      // Step 4: Account reauth
      expect(find.text('Step 4 of 5'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Account password'),
        'WrongPass',
      );
      await tester.tap(find.text('Verify & continue'));
      await tester.pumpAndSettle();
      expect(find.textContaining('incorrect'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Account password'),
        'TrackX@1234',
      );
      await tester.tap(find.text('Verify & continue'));
      await tester.pumpAndSettle();

      // Step 5: Exact DELETE required
      expect(find.text('Step 5 of 5'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'delete');
      await tester.pumpAndSettle();
      var button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Permanently delete account'),
      );
      expect(button.onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'DELETE');
      await tester.pumpAndSettle();
      button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Permanently delete account'),
      );
      expect(button.onPressed, isNotNull);

      await tester.tap(find.text('Permanently delete account'));
      await tester.pumpAndSettle();

      expect(securityCleared, isTrue);
      expect(completedCalled, isTrue);

      // Signed out & account cannot sign back in.
      await expectLater(
        workspace.signIn('bye@example.test', 'TrackX@1234'),
        throwsA(isA<OnboardingFailure>()),
      );
    },
  );

  testWidgets(
    'SettingsPage renders dedicated Account management section with semantic red Delete account',
    (tester) async {
      final workspace = await MockWorkspace.open(_MemoryStorage());
      final uid = await workspace.createAccount(
        'ui@example.test',
        'TrackX@1234',
      );
      await workspace.initialize(uid, ProfileDraft('ui', 'UI'));

      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: SettingsPage(
              active: true,
              environment: AppEnvironment.emulator,
              readProfile: () async => ProfileDraft('ui', 'UI'),
              saveProfile: (_, _) async {},
              email: 'ui@example.test',
              resetPassword: () async {},
              signOut: () async {},
              sessions: workspace,
              accountDeletion: workspace.accountDeletionFor(uid),
              localCleanup: LocalAccountCleanup(
                clearSecurity: () async {},
                clearNotificationsAndReminders: () async {},
                clearPendingLedger: () async {},
                clearRecoveryState: () async {},
                clearTutorialProgress: () async {},
                setLocalDeletionPending: (_) async {},
                isLocalDeletionPending: () async => false,
              ),
              hasUnconfirmedOperation: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('Account management'), 300);
      expect(find.text('Account management'), findsOneWidget);
      expect(find.text('Delete account'), findsOneWidget);
      expect(
        find.text(
          'Permanently delete your TrackX account and associated financial data.',
        ),
        findsOneWidget,
      );
    },
  );
}
