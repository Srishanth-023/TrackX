import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/analytics/cash_flow.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/onboarding/auth_session.dart';
import 'package:trackx/features/settings/financial_export.dart';

class _MemoryStorage implements MockStorage {
  String? payload;
  bool fails = false;

  @override
  Future<String?> read() async => payload;

  @override
  Future<void> write(String value) async {
    if (fails) throw PlatformException(code: 'write-failed');
    payload = value;
  }

  @override
  Future<String> digest(String password, String salt) async =>
      Object.hash(password, salt).toString();
}

void main() {
  const email = 'alex@example.test';
  const password = 'mock-password-27';
  final onboardingFailure = throwsA(isA<OnboardingFailure>());
  final ledgerFailure = throwsA(isA<LedgerFailure>());

  test(
    'mock reversals survive reopen and preserve auditable backups and reports',
    () async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(email, password);
      await workspace.initialize(uid, ProfileDraft('alex', 'Alex'));
      final ledger = workspace.ledgerFor(uid);
      final credit = LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.credit,
        wallet: WalletKind.cash,
        amountPaise: 501,
        note: '',
        occurredAt: DateTime.now(),
      );
      await ledger.commit(credit);
      final original = (await ledger.fetchPage()).entries.single;
      final undo = LedgerIntent.reverse(original);
      await Future.wait([ledger.commit(undo), ledger.commit(undo)]);
      await expectLater(
        ledger.commit(LedgerIntent.reverse(original)),
        ledgerFailure,
      );
      final reopened = await MockWorkspace.open(storage);
      final source = reopened.exportFor(uid);
      final bytes = await source.backup('unit');
      final preview = inspectBackup(bytes, source.identity);
      final damaged = jsonDecode(utf8.decode(bytes)) as Map;
      final damagedRows = damaged['transactions'] as List;
      final reversalRow =
          damagedRows.singleWhere((row) => row['id'] == undo.operationId)
              as Map;
      reversalRow['reversesEntryId'] = LedgerIntent.newOperationId();
      expect(
        () => inspectBackup(
          Uint8List.fromList(utf8.encode(jsonEncode(damaged))),
          source.identity,
        ),
        throwsA(isA<ExportFailure>()),
      );
      expect(preview.cashPaise, 0);
      expect(preview.transactions, 2);
      expect(preview.receipts, 2);
      final report =
          jsonDecode(
                utf8.decode(
                  await source.report(csv: false, appVersion: 'unit'),
                ),
              )
              as Map;
      final rows = report['transactions'] as List;
      expect(
        rows.singleWhere(
          (row) => row['id'] == original.id,
        )['reversedByEntryId'],
        undo.operationId,
      );
      expect(
        rows.singleWhere(
          (row) => row['id'] == undo.operationId,
        )['reversesEntryId'],
        original.id,
      );
      final csv = utf8.decode(
        await source.report(csv: true, appVersion: 'unit'),
      );
      expect(
        csv,
        contains('reverses_entry_id,reversed_by_entry_id,reversal_direction'),
      );
      expect(csv, contains('"reversal"'));
    },
  );

  test(
    'backup reconciles an edited transfer and rejects foreign or changed data',
    () async {
      final workspace = await MockWorkspace.open(_MemoryStorage());
      final uid = await workspace.createAccount(email, password);
      await workspace.initialize(uid, ProfileDraft('alex', 'Alex'));
      final source = workspace.exportFor(uid);
      final when = DateTime.utc(2025, 3, 15, 12);
      final credit = LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.credit,
        wallet: WalletKind.cash,
        amountPaise: 12345,
        note: '  =SUM(1,2) "quote"\nnext',
        occurredAt: when,
      );
      final transfer = LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.transfer,
        wallet: WalletKind.cash,
        destination: WalletKind.digital,
        amountPaise: 2345,
        note: '',
        occurredAt: when,
      );
      await source.ledger.commit(credit);
      await source.ledger.commit(transfer);
      await source.ledger.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.transfer,
          wallet: WalletKind.cash,
          destination: WalletKind.digital,
          amountPaise: 3456,
          note: 'edited',
          occurredAt: when,
          entryId: transfer.operationId,
          expectedRevision: 0,
        ),
      );
      final csv = utf8.decode(
        await source.report(
          csv: true,
          appVersion: 'qa',
          kind: EntryKind.credit,
        ),
      );
      expect(csv, contains('123.45'));
      expect(csv, contains('"\'  =SUM(1,2) ""quote""\nnext"'));
      expect(csv, isNot(contains(transfer.operationId)));
      final report =
          jsonDecode(
                utf8.decode(
                  await source.report(
                    csv: false,
                    appVersion: 'qa',
                    start: when,
                    end: when.add(const Duration(days: 1)),
                  ),
                ),
              )
              as Map<String, dynamic>;
      expect(report['transactions'], hasLength(2));
      expect(report.containsKey('owner'), isFalse);

      final bytes = await source.backup('qa');
      final preview = inspectBackup(bytes, source.identity);
      expect(
        (
          preview.transactions,
          preview.receipts,
          preview.cashPaise,
          preview.digitalPaise,
        ),
        (2, 3, 8889, 3456),
      );
      expect(
        () => inspectBackup(bytes, (realm: 'mock', uid: 'other')),
        throwsA(isA<ExportFailure>()),
      );
      expect(utf8.decode(bytes), isNot(contains(password)));
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (data) => data['version'] = 2,
        (data) => (data['wallet'] as Map)['cashPaise'] = 8888,
        (data) => (data['wallet'] as Map)['digitalPaise'] = 3456.0,
        (data) => (data['transactions'] as List).add(
          (data['transactions'] as List).first,
        ),
        (data) =>
            (data['receipts'] as List)[1] = (data['receipts'] as List).first,
      ]) {
        final parsed = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        mutate(parsed);
        expect(
          () => inspectBackup(
            Uint8List.fromList(utf8.encode(jsonEncode(parsed))),
            source.identity,
          ),
          throwsA(isA<ExportFailure>()),
        );
      }
      final racingSource = FinancialExport(
        identity: source.identity,
        isCurrentAccount: source.isCurrentAccount,
        ledger: source.ledger,
        readState: source.readState,
        readReceipts: () async {
          final receipts = await source.readReceipts();
          await source.ledger.commit(
            LedgerIntent(
              operationId: LedgerIntent.newOperationId(),
              kind: EntryKind.credit,
              wallet: WalletKind.cash,
              amountPaise: 1,
              note: '',
              occurredAt: when,
            ),
          );
          return receipts;
        },
      );
      await expectLater(
        racingSource.backup('qa'),
        throwsA(isA<ExportFailure>()),
      );
      await workspace.signOut();
      await expectLater(source.backup('qa'), throwsA(isA<ExportFailure>()));
    },
  );

  test(
    'mock login persists sessions, isolates accounts and resets the password locally',
    () async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      expect((await workspace.watch().first).uid, isNull);
      expect(
        () => workspace.createAccount('real@example.com', password),
        onboardingFailure,
      );
      expect(() => workspace.createAccount(email, '123'), onboardingFailure);
      final uid = await workspace.createAccount(email, password);
      await workspace.initialize(uid, ProfileDraft('alex', 'Alex'));
      expect((await workspace.homeFor(uid).load()).balance?.totalPaise, 0);
      expect(storage.payload, isNot(contains(password)));
      await expectLater(
        workspace.createAccount(email.toUpperCase(), password),
        onboardingFailure,
      );

      final reopened = await MockWorkspace.open(storage);
      expect((await reopened.watch().first).uid, uid);
      final profile = await reopened.readProfile(uid);
      await reopened.updateProfile(
        uid,
        profile,
        ProfileDraft('alex-new', 'Lex'),
      );
      expect((await reopened.homeFor(uid).load()).nickname, 'Lex');
      await reopened.signOut();
      expect((await reopened.watch().first).uid, isNull);
      await expectLater(
        reopened.signIn(email, 'wrong-password'),
        onboardingFailure,
      );
      await reopened.resetMockPassword(email, 'new-mock-password');
      await expectLater(reopened.signIn(email, password), onboardingFailure);
      await reopened.signIn(email.toUpperCase(), 'new-mock-password');
      expect((await reopened.watch().first).uid, uid);
      await reopened.signOut();

      final other = await reopened.createAccount(
        'sample@example.test',
        password,
      );
      await reopened.initialize(other, ProfileDraft('sample', 'Sample'));
      expect(
        (await reopened.ledgerFor(other).fetchPage()).entries,
        hasLength(4),
      );
      expect(
        (await reopened.homeFor(other).load()).balance?.totalPaise,
        1781500,
      );
      await expectLater(reopened.ledgerFor(uid).fetchPage(), onboardingFailure);
      await reopened.signOut();
      await reopened.signIn(email, 'new-mock-password');
      expect((await reopened.homeFor(uid).load()).nickname, 'Lex');
      expect((await reopened.ledgerFor(uid).fetchPage()).entries, isEmpty);
    },
  );

  test(
    'mock ledger persists integer balances, uses revisions and replays exactly once',
    () async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(email, password);
      await workspace.initialize(uid, ProfileDraft('alex', 'Alex'));
      final ledger = workspace.ledgerFor(uid);
      final now = DateTime.now();

      LedgerIntent intent(
        EntryKind kind,
        WalletKind wallet,
        int amount, {
        String? id,
        LedgerEntry? editing,
        String note = '',
      }) => LedgerIntent(
        operationId: id ?? LedgerIntent.newOperationId(),
        kind: kind,
        wallet: wallet,
        destination: kind == EntryKind.transfer ? wallet.other : null,
        amountPaise: amount,
        note: note,
        occurredAt: now,
        entryId: editing?.id,
        expectedRevision: editing?.revision,
      );

      Future<void> checkBalances(int cash, int digital, int total) async {
        final balances = (await workspace.homeFor(uid).load()).balance!;
        expect(balances.cashPaise, cash);
        expect(balances.digitalPaise, digital);
        expect(balances.totalPaise, total);
      }

      await Future.wait([
        ledger.commit(intent(EntryKind.credit, WalletKind.cash, 200000)),
        ledger.commit(intent(EntryKind.credit, WalletKind.digital, 300000)),
        ledger.commit(intent(EntryKind.debit, WalletKind.cash, 100)),
        ledger.commit(intent(EntryKind.debit, WalletKind.digital, 200)),
      ]);
      await ledger.commit(
        intent(EntryKind.adjustment, WalletKind.cash, 200000),
      );
      await ledger.commit(
        intent(EntryKind.adjustment, WalletKind.digital, 300000),
      );
      await checkBalances(200000, 300000, 500000);

      final transfer = intent(EntryKind.transfer, WalletKind.cash, 50000);
      await Future.wait([ledger.commit(transfer), ledger.commit(transfer)]);
      await checkBalances(150000, 350000, 500000);
      await expectLater(
        ledger.commit(
          intent(
            EntryKind.transfer,
            WalletKind.digital,
            50000,
            id: transfer.operationId,
          ),
        ),
        ledgerFailure,
      );
      await expectLater(
        ledger.commit(intent(EntryKind.transfer, WalletKind.cash, 150001)),
        ledgerFailure,
      );
      await checkBalances(150000, 350000, 500000);

      final previous = (await ledger.fetchPage()).entries.singleWhere(
        (entry) => entry.id == transfer.operationId,
      );
      final edit = intent(
        EntryKind.transfer,
        WalletKind.digital,
        1200,
        editing: previous,
        note: 'Updated direction',
      );
      await ledger.commit(edit);
      await ledger.commit(edit);
      await checkBalances(201200, 298800, 500000);
      await expectLater(
        ledger.commit(
          intent(EntryKind.transfer, WalletKind.cash, 50, editing: previous),
        ),
        ledgerFailure,
      );
      storage.fails = true;
      final pending = intent(EntryKind.transfer, WalletKind.cash, 1000);
      await expectLater(ledger.commit(pending), ledgerFailure);
      await checkBalances(201200, 298800, 500000);
      storage.fails = false;
      await ledger.commit(pending);
      await checkBalances(200200, 299800, 500000);

      final reopened = await MockWorkspace.open(storage);
      final reopenedLedger = reopened.ledgerFor(uid);
      await reopenedLedger.commit(pending);
      final balance = (await reopened.homeFor(uid).load()).balance!;
      expect(balance.totalPaise, 500000);
      final first = await reopenedLedger.fetchPage(limit: 2);
      final second = await reopenedLedger.fetchPage(after: first.next);
      expect([...first.entries, ...second.entries], hasLength(8));
      final report = await loadCashFlow(
        reopenedLedger,
        ReportPeriod.general,
        now,
      );
      expect(report.transfers, 2);
      expect(report.creditPaise, 500000);
      expect(report.debitPaise, 300);
      expect(report.netPaise, 499700);
      expect(report.adjustments, 2);
    },
  );

  test(
    'built-in demo mock credential signs in immediately and persists password changes',
    () async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      await workspace.signIn(
        MockWorkspace.demoEmail,
        MockWorkspace.demoPassword,
      );
      final session = await workspace.watch().first;
      final uid = session.uid!;
      expect(session.email, 'demo@example.test');
      expect(await workspace.isInitialized(uid), isTrue);
      final home = await workspace.homeFor(uid).load();
      expect(home.nickname, 'Demo');
      expect(home.balance?.totalPaise, 1781500);
      expect(
        (await workspace.ledgerFor(uid).fetchPage()).entries,
        hasLength(4),
      );

      await workspace.signOut();
      await workspace.resetMockPassword(
        MockWorkspace.demoEmail,
        'CustomDemo#2026',
      );
      await workspace.signIn(MockWorkspace.demoEmail, 'CustomDemo#2026');
      await workspace.signOut();

      final reopened = await MockWorkspace.open(storage);
      await expectLater(
        reopened.signIn(MockWorkspace.demoEmail, MockWorkspace.demoPassword),
        onboardingFailure,
      );
      await reopened.signIn(MockWorkspace.demoEmail, 'CustomDemo#2026');

      final customUid = await reopened.createAccount(
        'fresh@example.test',
        password,
      );
      await reopened.initialize(customUid, ProfileDraft('fresh', 'Fresh'));
      expect(await reopened.seedSampleEntriesForCurrent(), 4);
      expect(
        (await reopened.ledgerFor(customUid).fetchPage()).entries,
        hasLength(4),
      );

      await reopened.resetWorkspace();
      expect((await reopened.watch().first).uid, isNull);
      await expectLater(
        reopened.signIn('fresh@example.test', password),
        onboardingFailure,
      );
      await reopened.signIn(
        MockWorkspace.demoEmail,
        MockWorkspace.demoPassword,
      );
    },
  );

  test(
    'opens legacy v1 mock snapshots omitting demoSeeded and reversal fields',
    () async {
      final storage = _MemoryStorage();
      const uid = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4';
      const entryId = 'b1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4';
      storage.payload = jsonEncode({
        'version': 1,
        'uid': uid,
        'accounts': {
          uid: {
            'email': 'legacy@example.test',
            'salt': 'legacy-salt',
            'digest': Object.hash('legacy-pass', 'legacy-salt').toString(),
            'username': 'legacy',
            'nickname': 'Legacy',
            'cashPaise': 1500,
            'digitalPaise': 250,
            'entries': {
              entryId: {
                'kind': 'credit',
                'wallet': 'cash',
                'destination': null,
                'amountPaise': 1500,
                'note': 'Legacy cash',
                'occurredAt': DateTime.utc(2025, 6, 1).millisecondsSinceEpoch,
                'revision': 0,
                'adjustmentDirection': 0,
              },
            },
            'receipts': {
              entryId: jsonEncode({
                'operationId': entryId,
                'kind': 'credit',
                'wallet': 'cash',
                'amountPaise': 1500,
                'note': 'Legacy cash',
                'occurredAt': DateTime.utc(2025, 6, 1).millisecondsSinceEpoch,
              }),
            },
          },
        },
      });

      final reopened = await MockWorkspace.open(storage);
      expect((await reopened.watch().first).uid, uid);
      final home = await reopened.homeFor(uid).load();
      expect(home.balance?.cashPaise, 1500);
      expect(home.balance?.digitalPaise, 250);
      final entries = (await reopened.ledgerFor(uid).fetchPage()).entries;
      expect(entries, hasLength(1));
      expect(entries.single.note, 'Legacy cash');
      expect(entries.single.reversedByEntryId, isNull);
      expect(entries.single.reversesEntryId, isNull);
    },
  );

  test(
    'opens legacy v1 mock snapshots omitting demoSeeded and reversal fields',
    () async {
      final storage = _MemoryStorage();
      const uid = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4';
      const entryId = 'b1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4';
      storage.payload = jsonEncode({
        'version': 1,
        'uid': uid,
        'accounts': {
          uid: {
            'email': 'legacy@example.test',
            'salt': 'legacy-salt',
            'digest': Object.hash('legacy-pass', 'legacy-salt').toString(),
            'username': 'legacy',
            'nickname': 'Legacy',
            'cashPaise': 1500,
            'digitalPaise': 250,
            'entries': {
              entryId: {
                'kind': 'credit',
                'wallet': 'cash',
                'destination': null,
                'amountPaise': 1500,
                'note': 'Legacy cash',
                'occurredAt': DateTime.utc(2025, 6, 1).millisecondsSinceEpoch,
                'revision': 0,
                'adjustmentDirection': 0,
              },
            },
            'receipts': {
              entryId: jsonEncode({
                'operationId': entryId,
                'kind': 'credit',
                'wallet': 'cash',
                'amountPaise': 1500,
                'note': 'Legacy cash',
                'occurredAt': DateTime.utc(2025, 6, 1).millisecondsSinceEpoch,
              }),
            },
          },
        },
      });

      final reopened = await MockWorkspace.open(storage);
      expect((await reopened.watch().first).uid, uid);
      final home = await reopened.homeFor(uid).load();
      expect(home.balance?.cashPaise, 1500);
      expect(home.balance?.digitalPaise, 250);
      final entries = (await reopened.ledgerFor(uid).fetchPage()).entries;
      expect(entries, hasLength(1));
      expect(entries.single.note, 'Legacy cash');
      expect(entries.single.reversedByEntryId, isNull);
      expect(entries.single.reversesEntryId, isNull);
    },
  );
}
