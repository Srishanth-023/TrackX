import 'package:cloud_firestore/cloud_firestore.dart';

import '../features/ledger/ledger.dart';

class FirebaseLedgerRepository implements LedgerRepository {
  FirebaseLedgerRepository(FirebaseFirestore firestore, String uid)
    : _user = firestore.collection('users').doc(uid);

  final DocumentReference<Map<String, dynamic>> _user;

  @override
  Future<void> commit(LedgerIntent intent) async {
    intent.validate();
    final id = intent.operationId;
    final wallet = _user.collection('wallets').doc('current');
    final entry = _user.collection('transactions').doc(id);
    final operation = _user.collection('operations').doc(id);
    final occurredAt = Timestamp.fromDate(intent.occurredAt);
    final payload = <String, Object?>{
      'action': intent.kind == EntryKind.adjustment ? 'adjust' : 'create',
      'entryId': id,
      'kind': intent.kind.name,
      'wallet': intent.wallet.name,
      'amountPaise': intent.amountPaise,
      'note': intent.note,
      'occurredAt': occurredAt,
      'expectedRevision': -1,
      'resultRevision': 0,
    };

    for (var attempt = 0; ; attempt++) {
      int? attemptedRevision;
      try {
        await _user.firestore.runTransaction((transaction) async {
          final receipt = (await transaction.get(operation)).data();
          if (receipt != null) {
            if (payload.entries.every(
              (field) => receipt[field.key] == field.value,
            )) {
              return;
            }
            throw const LedgerFailure(
              'This operation ID belongs to a different request.',
            );
          }
          final balances = (await transaction.get(wallet)).data();
          final existingEntry = await transaction.get(entry);
          if (existingEntry.exists) {
            throw const LedgerFailure('TrackX couldn’t verify this operation.');
          }
          final cash = balances?['cashPaise'];
          final digital = balances?['digitalPaise'];
          final revision = balances?['revision'];
          if (cash is! int ||
              digital is! int ||
              revision is! int ||
              cash < 0 ||
              cash > maxWalletPaise ||
              digital < 0 ||
              digital > maxWalletPaise ||
              revision < 0 ||
              revision >= 2147483647) {
            throw const LedgerFailure(
              'TrackX couldn’t verify the wallet balances.',
            );
          }
          attemptedRevision = revision;
          final isCash = intent.wallet == WalletKind.cash;
          final delta = ledgerDelta(intent, isCash ? cash : digital);
          final audit = FieldValue.serverTimestamp();
          transaction.set(entry, {
            'kind': intent.kind.name,
            'wallet': intent.wallet.name,
            'amountPaise': delta.abs(),
            'adjustmentDirection': intent.kind == EntryKind.adjustment
                ? delta.sign
                : 0,
            'note': intent.note,
            'occurredAt': occurredAt,
            'createdAt': audit,
            'updatedAt': audit,
            'revision': 0,
            'schemaVersion': 1,
            'lastOperationId': id,
          });
          transaction.update(wallet, {
            (isCash ? 'cashPaise' : 'digitalPaise'): FieldValue.increment(
              delta,
            ),
            'revision': FieldValue.increment(1),
            'lastOperationId': id,
            'updatedAt': audit,
          });
          transaction.set(operation, {...payload, 'createdAt': audit});
        });
        return;
      } on FirebaseException catch (error) {
        if (error.code == 'permission-denied') {
          // A concurrent wallet change can invalidate a calculated adjustment
          // before Firestore applies its transaction preconditions.
          final revisionAtCommit = attemptedRevision;
          if (attempt < 2 &&
              revisionAtCommit != null &&
              await _walletChanged(wallet, revisionAtCommit)) {
            continue;
          }
          throw const LedgerFailure(
            'TrackX couldn’t authorize this transaction.',
          );
        }
        throw const LedgerFailure(
          'TrackX couldn’t confirm the transaction. Retry to check its status.',
          uncertain: true,
        );
      }
    }
  }

  Future<bool> _walletChanged(
    DocumentReference<Map<String, dynamic>> wallet,
    int revision,
  ) async {
    try {
      final latest = (await wallet.get(const GetOptions(source: Source.server)))
          .data()?['revision'];
      return latest is int && latest != revision;
    } on FirebaseException {
      return false;
    }
  }
}
