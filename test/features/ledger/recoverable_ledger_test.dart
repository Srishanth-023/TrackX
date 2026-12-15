import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/firestore_requests.dart';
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
  _ReceiptedLedger(this.store, {this.requests});

  final _Store store;
  final receipts = <String>{};
  final FirestoreRequests? requests;
  int mutations = 0;
  bool loseResponse = true;

  @override
  Future<void> commit(LedgerIntent intent) async {
    expect(store.value, contains(intent.operationId));
    final requestGate = requests;
    if (requestGate != null) {
      try {
        await requestGate.run(() async {
          if (receipts.add(intent.operationId)) mutations++;
          if (loseResponse) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'resource-exhausted',
            );
          }
        });
      } on FirestoreFailure catch (error) {
        throw LedgerFailure(error.message, uncertain: true);
      }
      return;
    }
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
    'quota interruption keeps the exact pending receipt until recovery',
    () async {
      var now = DateTime.utc(2026, 11, 30);
      final requests = FirestoreRequests(now: () => now);
      final store = _Store();
      final server = _ReceiptedLedger(store, requests: requests);
      final intent = _intent(transfer: true);
      final uncertain = throwsA(
        isA<LedgerFailure>().having(
          (error) => error.uncertain,
          'uncertain',
          isTrue,
        ),
      );
      await expectLater(
        RecoverableLedger(server, store).commit(intent),
        uncertain,
      );

      final restored = RecoverableLedger(server, store);
      final pending = (await restored.loadPending())!;
      expect(pending.toRecoveryJson(), intent.toRecoveryJson());
      server.loseResponse = false;
      await expectLater(restored.commit(pending), uncertain);
      expect(server.mutations, 1);
      expect(await restored.loadPending(), isNotNull);

      now = now.add(const Duration(seconds: 80));
      await restored.commit(pending);
      expect(server.mutations, 1);
      expect(server.receipts, {intent.operationId});
      expect(await restored.loadPending(), isNull);
    },
  );
  test(
    'a pending reversal can replay its original payload after restart',
    () async {
      final store = _Store();
      final server = _ReceiptedLedger(store);
      final original = LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.reversal,
        wallet: WalletKind.digital,
        amountPaise: 425,
        note: '',
        occurredAt: DateTime.utc(2024, 2, 29),
        entryId: LedgerIntent.newOperationId(),
        expectedRevision: 3,
      );
      await expectLater(
        RecoverableLedger(server, store).commit(original),
        throwsA(
          isA<LedgerFailure>().having(
            (error) => error.uncertain,
            'uncertain',
            isTrue,
          ),
        ),
      );
      final restored = RecoverableLedger(server, store);
      final pending = (await restored.loadPending())!;
      expect(pending.toRecoveryJson(), original.toRecoveryJson());
      server.loseResponse = false;
      await restored.commit(pending);
      expect(server.receipts, {original.operationId});
      expect(await restored.loadPending(), isNull);
    },
  );

  test(
    'a malformed record stays intact and reports an uncertain recovery failure',
    () async {
      final store = _Store();
      final server = _ReceiptedLedger(store);
      final raw = jsonEncode({
        ..._intent().toRecoveryJson(),
        'amountPaise': 'wrong type',
      });
      store.value = raw;
      await expectLater(
        RecoverableLedger(server, store).loadPending(),
        throwsA(
          isA<LedgerFailure>().having(
            (error) => error.uncertain,
            'uncertain',
            isTrue,
          ),
        ),
      );
      expect(store.value, raw);
      expect(server.receipts, isEmpty);
    },
  );

  test(
    'a device clock change never hides a persisted operation awaiting confirmation',
    () async {
      final store = _Store();
      final server = _ReceiptedLedger(store);
      final raw = jsonEncode({
        ..._intent().toRecoveryJson(),
        'occurredAt': DateTime.now()
            .add(const Duration(days: 1))
            .millisecondsSinceEpoch,
      });
      store.value = raw;
      expect(await RecoverableLedger(server, store).loadPending(), isNotNull);
      expect(store.value, raw);
    },
  );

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
      expect(pending.destinationCategory, WalletKind.cash);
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
      expect(restored.walletCategory, intent.walletCategory);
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
