import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/analytics/cash_flow.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/onboarding/auth_session.dart';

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

  test('mock login persists sessions, isolates accounts and resets the password locally', () async {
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
    await reopened.updateProfile(uid, profile, ProfileDraft('alex-new', 'Lex'));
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

    final other = await reopened.createAccount('sample@example.test', password);
    await reopened.initialize(other, ProfileDraft('sample', 'Sample'));
    expect((await reopened.ledgerFor(other).fetchPage()).entries, hasLength(4));
    expect((await reopened.homeFor(other).load()).balance?.totalPaise, 1781500);
    await expectLater(reopened.ledgerFor(uid).fetchPage(), onboardingFailure);
    await reopened.signOut();
    await reopened.signIn(email, 'new-mock-password');
    expect((await reopened.homeFor(uid).load()).nickname, 'Lex');
    expect((await reopened.ledgerFor(uid).fetchPage()).entries, isEmpty);
  });

  test('mock ledger persists integer balances, uses revisions and replays exactly once', () async {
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
    await ledger.commit(intent(EntryKind.adjustment, WalletKind.cash, 200000));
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
  });

  test('built-in demo mock credential signs in immediately and persists password changes', () async {
    final storage = _MemoryStorage();
    final workspace = await MockWorkspace.open(storage);
    await workspace.signIn(MockWorkspace.demoEmail, MockWorkspace.demoPassword);
    final session = await workspace.watch().first;
    final uid = session.uid!;
    expect(session.email, 'demo@example.test');
    expect(await workspace.isInitialized(uid), isTrue);
    final home = await workspace.homeFor(uid).load();
    expect(home.nickname, 'Demo');
    expect(home.balance?.totalPaise, 1781500);
    expect((await workspace.ledgerFor(uid).fetchPage()).entries, hasLength(4));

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
    await reopened.signIn(MockWorkspace.demoEmail, MockWorkspace.demoPassword);
  });
}
