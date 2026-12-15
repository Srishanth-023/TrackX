import 'dart:async';
import 'dart:math';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/trackx_app.dart';
import 'package:trackx/core/app_reliability.dart';
import 'package:trackx/core/retry.dart';
import 'package:trackx/data/app_recovery_store.dart';
import 'package:trackx/data/mock_faults.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/data/recoverable_ledger.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/onboarding/auth_session.dart';
import 'package:trackx/features/settings/settings_page.dart';

import '../support/visual_fixture.dart';

class _FakeRecoveryStore implements RecoveryStore {
  _FakeRecoveryStore(this.guardState);

  StartupGuardState guardState;
  int healthyCalls = 0;
  int clearUiCalls = 0;
  int resetPrefCalls = 0;
  RestorableShellState? savedUi;

  @override
  Future<StartupGuardState> beginStartup() async => guardState;

  @override
  Future<void> clearUiState() async {
    clearUiCalls++;
    savedUi = null;
  }

  @override
  Future<void> markHealthy() async {
    healthyCalls++;
  }

  @override
  Future<RestorableShellState?> readUiState(String uid) async =>
      savedUi?.uid == uid ? savedUi : null;

  @override
  Future<void> resetPreferences() async {
    resetPrefCalls++;
    savedUi = null;
  }

  @override
  Future<void> writeUiState(RestorableShellState state) async {
    savedUi = state;
  }
}

class _InMemoryPendingStore implements PendingLedgerStore {
  String? payload;

  @override
  Future<void> clear(String payload) async {
    if (this.payload == payload) this.payload = null;
  }

  @override
  Future<String?> read() async => payload;

  @override
  Future<void> write(String payload) async {
    this.payload = payload;
  }
}

class _InMemoryMockStorage implements MockStorage {
  String? payload;

  @override
  Future<String> digest(String password, String salt) async =>
      '$salt:$password';

  @override
  Future<String?> read() async => payload;

  @override
  Future<void> write(String payload) async {
    this.payload = payload;
  }
}

void main() {
  test(
    'classifyError maps categories and diagnostics stay bounded & sanitized',
    () {
      expect(
        classifyError(const BuildConfigurationFailure('bad')).category,
        AppErrorCategory.configuration,
      );
      expect(
        classifyError(const LedgerFailure('err', uncertain: true)).category,
        AppErrorCategory.network,
      );
      expect(
        classifyError(const LedgerFailure('err')).category,
        AppErrorCategory.financialOperation,
      );
      expect(
        classifyError(const OnboardingFailure('bad creds')).category,
        AppErrorCategory.authentication,
      );
      expect(
        classifyError(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          ),
        ).category,
        AppErrorCategory.database,
      );
      expect(
        classifyError(const FormatException('secret-note-123')).category,
        AppErrorCategory.recoverable,
      );
      expect(
        classifyError(StateError('secret')).category,
        AppErrorCategory.recoverable,
      );

      final diagnostics = TrackXDiagnostics.instance..clearTemporary();
      for (var i = 0; i < 100; i++) {
        diagnostics.breadcrumb('step.$i');
        diagnostics.recordError(
          const FormatException('private-email@example.test ₹99999'),
          StackTrace.current,
          operation: 'test.op.$i',
        );
      }
      expect(
        diagnostics.breadcrumbs,
        hasLength(TrackXDiagnostics.maxBreadcrumbs),
      );
      expect(diagnostics.events, hasLength(TrackXDiagnostics.maxEvents));
      final report = diagnostics.exportReport(environment: 'mock');
      expect(report, isNot(contains('private-email@example.test')));
      expect(report, isNot(contains('₹99999')));
    },
  );

  test(
    'retryTransient retries transient errors and never retries non-transient',
    () async {
      var transientAttempts = 0;
      final result = await retryTransient(
        () async {
          transientAttempts++;
          if (transientAttempts < 3) throw TimeoutException('slow');
          return 'ok';
        },
        baseDelay: const Duration(milliseconds: 1),
        random: Random(1),
      );
      expect(result, 'ok');
      expect(transientAttempts, 3);

      var ledgerAttempts = 0;
      await expectLater(
        retryTransient(() async {
          ledgerAttempts++;
          throw const LedgerFailure('Insufficient funds');
        }, baseDelay: const Duration(milliseconds: 1)),
        throwsA(isA<LedgerFailure>()),
      );
      expect(ledgerAttempts, 1);

      var deniedAttempts = 0;
      await expectLater(
        retryTransient(() async {
          deniedAttempts++;
          throw FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          );
        }, baseDelay: const Duration(milliseconds: 1)),
        throwsA(isA<FirebaseException>()),
      );
      expect(deniedAttempts, 1);
    },
  );

  test(
    'reconcileLedgerEntries and RestorableShellState enforce invariants',
    () {
      final now = DateTime.utc(2026, 11, 29, 10);
      final entries = [
        LedgerEntry(
          id: '1'.padLeft(32, '0'),
          kind: EntryKind.credit,
          wallet: WalletKind.cash,
          amountPaise: 10000,
          note: '',
          occurredAt: now,
          revision: 0,
          adjustmentDirection: 0,
        ),
        LedgerEntry(
          id: '2'.padLeft(32, '0'),
          kind: EntryKind.transfer,
          wallet: WalletKind.cash,
          destination: WalletKind.digital,
          amountPaise: 4000,
          note: '',
          occurredAt: now,
          revision: 0,
          adjustmentDirection: 0,
        ),
        LedgerEntry(
          id: '3'.padLeft(32, '0'),
          kind: EntryKind.debit,
          wallet: WalletKind.digital,
          amountPaise: 1500,
          note: '',
          occurredAt: now,
          revision: 0,
          adjustmentDirection: 0,
        ),
      ];
      final valid = reconcileLedgerEntries(
        entries,
        cashPaise: 6000,
        digitalPaise: 2500,
      );
      expect(valid.matches, isTrue);
      expect(valid.totalPaise, 8500);

      final mismatch = reconcileLedgerEntries(
        entries,
        cashPaise: 6000,
        digitalPaise: 3000,
      );
      expect(mismatch.matches, isFalse);

      expect(
        RestorableShellState.decode(
          '{"version":1,"uid":"u1","tabIndex":2}',
          uid: 'u1',
        )?.tabIndex,
        2,
      );
      expect(
        RestorableShellState.decode(
          '{"version":1,"uid":"u2","tabIndex":2}',
          uid: 'u1',
        ),
        isNull,
      );
      expect(
        RestorableShellState.decode(
          '{"version":1,"uid":"u1","tabIndex":9}',
          uid: 'u1',
        ),
        isNull,
      );
      expect(RestorableShellState.decode('not-json{', uid: 'u1'), isNull);
    },
  );

  test(
    'MockFaultController simulates uncertain post-commit failure without duplicate mutation',
    () async {
      final workspace = await MockWorkspace.open(_InMemoryMockStorage());
      final uid = await workspace.createAccount(
        'fault@example.test',
        'faultpass123',
      );
      await workspace.initialize(uid, ProfileDraft('fault', 'Fault'));

      final faults = MockFaultController();
      final pendingStore = _InMemoryPendingStore();
      final ledger = RecoverableLedger(
        FaultInjectingLedgerRepository(workspace.ledgerFor(uid), faults),
        pendingStore,
      );
      final home = workspace.homeFor(uid);

      faults.nextCommitFault = MockCommitFault.failAfterCommitUncertain;
      final intent = LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.credit,
        wallet: WalletKind.cash,
        amountPaise: 5000,
        note: 'Uncertain credit',
        occurredAt: DateTime.utc(2026, 11, 29, 11),
      );
      await expectLater(
        ledger.commit(intent),
        throwsA(
          isA<LedgerFailure>().having((e) => e.uncertain, 'uncertain', isTrue),
        ),
      );
      expect(await ledger.loadPending(), isNotNull);
      expect((await home.wallet.readBalance())?.cashPaise, 5000);

      // Replay the exact pending intent: must succeed idempotently without double-crediting.
      await ledger.commit(intent);
      expect(await ledger.loadPending(), isNull);
      expect((await home.wallet.readBalance())?.cashPaise, 5000);
    },
  );

  test('RecoverableLedger rejects corrupted pending payload safely', () async {
    final store = _InMemoryPendingStore()..payload = '{corrupted-json';
    final workspace = await MockWorkspace.open(_InMemoryMockStorage());
    final uid = await workspace.createAccount(
      'corrupt@example.test',
      'corruptpass123',
    );
    await workspace.initialize(uid, ProfileDraft('corrupt', 'Corrupt'));
    final ledger = RecoverableLedger(workspace.ledgerFor(uid), store);

    await expectLater(
      ledger.loadPending(),
      throwsA(
        isA<LedgerFailure>().having((e) => e.uncertain, 'uncertain', isTrue),
      ),
    );
    expect(store.payload, '{corrupted-json');
  });

  testWidgets(
    'TrackXApp enters startup recovery mode after repeated crashes and recovers',
    (tester) async {
      final store = _FakeRecoveryStore(
        const StartupGuardState(
          consecutiveFailures: 2,
          lastNativeCrash: 'RuntimeException @ 2026-11-29T00:00:00Z',
        ),
      );
      var initialized = 0;
      await tester.pumpWidget(
        TrackXApp(
          recoveryStore: store,
          initialize: () async {
            initialized++;
            return visualFixture;
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Startup recovery mode'), findsOneWidget);
      expect(initialized, 0);

      await tester.tap(find.text('Clear local cache'));
      await tester.pumpAndSettle();
      expect(store.clearUiCalls, 1);

      await tester.tap(find.text('Reset local preferences'));
      await tester.pumpAndSettle();
      expect(store.resetPrefCalls, 1);

      await tester.tap(find.text('View sanitized diagnostics'));
      await tester.pumpAndSettle();
      expect(find.text('Sanitized diagnostics'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(initialized, 1);
      expect(store.healthyCalls, 1);
      expect(find.text('Sample balances'), findsOneWidget);
    },
  );

  testWidgets(
    'TrackXErrorFallback renders standalone without MaterialApp and retries',
    (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        TrackXErrorFallback(
          message: 'Check your connection and try again.',
          onRetry: () => retried++,
        ),
      );
      expect(find.text('This view couldn’t load'), findsOneWidget);
      expect(find.text('Check your connection and try again.'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      expect(retried, 1);
    },
  );

  testWidgets(
    'TrackXApp handles corrupted pending ledger record gracefully without mutating balances',
    (tester) async {
      final workspace = await MockWorkspace.open(_InMemoryMockStorage());
      final uid = await workspace.createAccount(
        'pending@example.test',
        'pass1234',
      );
      await workspace.initialize(uid, ProfileDraft('pending', 'Pending'));
      await workspace.signIn('pending@example.test', 'pass1234');

      final pendingStore = _InMemoryPendingStore()..payload = '{broken-json';
      final store = _FakeRecoveryStore(
        const StartupGuardState(consecutiveFailures: 0),
      );

      await tester.pumpWidget(
        TrackXApp(
          recoveryStore: store,
          initialize: () async => AppDependencies.forEnvironment(
            AppEnvironment.mock,
            onboarding: (sessions: workspace, accounts: workspace),
            ledgerFor: (id) =>
                RecoverableLedger(workspace.ledgerFor(id), pendingStore),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Recovery record unavailable'), findsOneWidget);
      await tester.tap(find.text('View diagnostics'));
      await tester.pumpAndSettle();
      expect(find.text('Sanitized diagnostics'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      pendingStore.payload = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Wallets'), findsOneWidget);
    },
  );

  testWidgets(
    'SettingsPage exposes Diagnostics sheet and debug mock fault injection',
    (tester) async {
      final faults = MockFaultController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsPage(
              active: true,
              hasUnconfirmedOperation: false,
              environment: AppEnvironment.mock,
              mockFaults: faults,
              readProfile: () async => ProfileDraft('demo', 'Demo'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tapScrollableItem(String label) async {
        final target = find.text(label);
        await tester.scrollUntilVisible(
          target,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pump();
        await tester.pumpAndSettle();
      }

      await tapScrollableItem('Diagnostics');
      expect(find.text('Sanitized diagnostics'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tapScrollableItem('Simulate offline');
      expect(faults.networkOffline, isTrue);

      await tapScrollableItem(MockCommitFault.failAfterCommitUncertain.label);
      expect(faults.nextCommitFault, MockCommitFault.failAfterCommitUncertain);
    },
  );

  testWidgets(
    'SettingsPage exposes Testing tools for seeding sample data and resetting mock DB',
    (tester) async {
      var seeded = 0;
      var reset = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsPage(
              active: true,
              hasUnconfirmedOperation: false,
              environment: AppEnvironment.mock,
              readProfile: () async => ProfileDraft('demo', 'Demo'),
              onSeedSampleData: () async {
                seeded++;
                return 4;
              },
              onResetMockWorkspace: () async {
                reset++;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tapItem(String label) async {
        final target = find.text(label);
        await tester.scrollUntilVisible(
          target,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await tapItem('Generate sample data');
      expect(seeded, 1);

      await tapItem('Reset mock database');
      await tester.tap(find.text('Reset mock workspace'));
      await tester.pumpAndSettle();
      expect(reset, 1);
    },
  );
}
