import 'package:cloud_firestore/cloud_firestore.dart';

import '../features/ledger/ledger.dart';

class FirebaseLedgerRepository implements LedgerRepository {
  FirebaseLedgerRepository(FirebaseFirestore firestore, String uid)
    : _user = firestore.collection('users').doc(uid);

  final DocumentReference<Map<String, dynamic>> _user;

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    Query<Map<String, dynamic>> query = _user.collection('transactions');
    if (start != null) {
      query = query.where(
        'occurredAt',
        isGreaterThanOrEqualTo: Timestamp.fromDate(start),
      );
    }
    if (end != null) {
      query = query.where('occurredAt', isLessThan: Timestamp.fromDate(end));
    }
    query = query
        .orderBy('occurredAt', descending: true)
        .orderBy(FieldPath.documentId, descending: true);
    if (after != null) {
      query = query.startAfter([
        Timestamp.fromDate(after.occurredAt),
        after.id,
      ]);
    }
    final results = await query
        .limit(limit)
        .get(const GetOptions(source: Source.server));
    final entries = List<LedgerEntry>.unmodifiable(
      results.docs.map(_decodeEntry),
    );
    final last = entries.length == limit ? entries.last : null;
    return LedgerPage(
      entries,
      last == null ? null : LedgerCursor(last.occurredAt, last.id),
    );
  }

  LedgerEntry _decodeEntry(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data();
    final kind = EntryKind.values
        .where((value) => value.name == data['kind'])
        .firstOrNull;
    final wallet = WalletKind.values
        .where((value) => value.name == data['wallet'])
        .firstOrNull;
    final amount = data['amountPaise'];
    final note = data['note'];
    final occurrence = data['occurredAt'];
    final revision = data['revision'];
    final direction = data['adjustmentDirection'];
    if (kind == null ||
        wallet == null ||
        amount is! int ||
        amount < 1 ||
        amount > maxWalletPaise ||
        note is! String ||
        note.runes.length > maxNoteLength ||
        occurrence is! Timestamp ||
        revision is! int ||
        revision < 0 ||
        direction is! int ||
        (kind == EntryKind.adjustment
            ? direction.abs() != 1
            : direction != 0)) {
      throw const LedgerFailure('TrackX couldn’t read a saved transaction.');
    }
    return LedgerEntry(
      id: document.id,
      kind: kind,
      wallet: wallet,
      amountPaise: amount,
      note: note,
      occurredAt: occurrence.toDate().toUtc(),
      revision: revision,
      adjustmentDirection: direction,
    );
  }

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
