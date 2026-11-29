import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/data/recoverable_ledger.dart';
import 'package:trackx/features/ledger/ledger.dart';

class _Store implements PendingLedgerStore {
  String? value;
  bool failWrite = false;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String payload) async {
    if (failWrite) throw const FormatException();
    value = payload;
  }

  @override
  Future<void> clear(String payload) async {
    expect(value, payload);
    value = null;
  }
}

class _ReceiptedLedger implements LedgerRepository {
  _ReceiptedLedger(this.store);

  final _Store store;
  final receipts = <String>{};
  bool loseResponse = true;

  @override
  Future<void> commit(LedgerIntent intent) async {
    expect(store.value, contains(intent.operationId));
    receipts.add(intent.operationId);
    if (loseResponse) {
      throw const LedgerFailure('Response lost.', uncertain: true);
    }
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async => const LedgerPage([], null);
}

LedgerIntent _intent({bool transfer = false}) => LedgerIntent(
  operationId: LedgerIntent.newOperationId(),
  kind: transfer ? EntryKind.transfer : EntryKind.debit,
  wallet: WalletKind.digital,
  destination: transfer ? WalletKind.cash : null,
  amountPaise: 425,
  note: 'Synthetic ₹ note',
  occurredAt: DateTime.utc(2024, 2, 29, 12, 30, 45, 7),
  entryId: LedgerIntent.newOperationId(),
  expectedRevision: 3,
);

void main() {
  test(
    'the restored pending transfer retains the other wallet and canonical ID',
    () async {
      final store = _Store();
      final server = _ReceiptedLedger(store);
      final original = _intent(transfer: true);
      await expectLater(
        RecoverableLedger(server, store).commit(original),
        throwsA(isA<LedgerFailure>()),
      );
      final restored = RecoverableLedger(server, store);
      final pending = (await restored.loadPending())!;
      expect(pending.toRecoveryJson(), original.toRecoveryJson());
      expect(pending.destination, WalletKind.cash);
      server.loseResponse = false;
      await restored.commit(pending);
      expect(server.receipts, {original.operationId});
      expect(await restored.loadPending(), isNull);
    },
  );
  test(
    'lost response survives replacing the repository and replays once',
    () async {
      final store = _Store();
      final server = _ReceiptedLedger(store);
      final intent = _intent();
      await expectLater(
        RecoverableLedger(server, store).commit(intent),
        throwsA(isA<LedgerFailure>()),
      );
      final restoredLedger = RecoverableLedger(server, store);
      final restored = (await restoredLedger.loadPending())!;
      expect(restored.operationId, intent.operationId);
      expect(restored.amountPaise, intent.amountPaise);
      expect(restored.note, intent.note);
      expect(restored.occurredAt, intent.occurredAt);
      expect(restored.kind, intent.kind);
      expect(restored.wallet, intent.wallet);
      expect(restored.entryId, intent.entryId);
      expect(restored.expectedRevision, intent.expectedRevision);

      await expectLater(
        restoredLedger.commit(_intent()),
        throwsA(isA<LedgerFailure>()),
      );
      server.loseResponse = false;
      await restoredLedger.commit(restored);
      expect(server.receipts, {intent.operationId});
      expect(await restoredLedger.loadPending(), isNull);
    },
  );

  test('a failed local record write prevents the financial request', () async {
    final store = _Store()..failWrite = true;
    final server = _ReceiptedLedger(store);
    final ledger = RecoverableLedger(server, store);
    await expectLater(ledger.commit(_intent()), throwsA(isA<LedgerFailure>()));
    expect(server.receipts, isEmpty);
  });
}
