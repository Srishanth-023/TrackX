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

  LedgerEntry _decodeEntry(DocumentSnapshot<Map<String, dynamic>> document) {
    final data = document.data();
    if (data == null) {
      throw const LedgerFailure('This transaction is unavailable.');
    }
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
    final entryId = intent.entryId ?? id;
    final expected = intent.expectedRevision ?? -1;
    final wallet = _user.collection('wallets').doc('current');
    final entry = _user.collection('transactions').doc(entryId);
    final operation = _user.collection('operations').doc(id);
    final occurredAt = Timestamp.fromDate(intent.occurredAt);
    final action = intent.isEdit
        ? 'edit'
        : intent.kind == EntryKind.adjustment
        ? 'adjust'
        : 'create';
    final payload = <String, Object?>{
      'action': action,
      'entryId': entryId,
      'kind': intent.kind.name,
      'wallet': intent.wallet.name,
      'amountPaise': intent.amountPaise,
      'note': intent.note,
      'occurredAt': occurredAt,
      'expectedRevision': expected,
      'resultRevision': expected + 1,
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
          final previousDocument = await transaction.get(entry);
          if (previousDocument.exists != intent.isEdit) {
            throw const LedgerFailure('TrackX couldn’t verify this operation.');
          }
          final previous = intent.isEdit
              ? _decodeEntry(previousDocument)
              : null;
          if (previous != null &&
              (previous.revision != expected || previous.kind != intent.kind)) {
            throw const LedgerFailure(
              'This transaction changed. Reload it before editing.',
            );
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
          final delta = previous == null
              ? ledgerDelta(intent, isCash ? cash : digital)
              : intent.kind == EntryKind.credit
              ? intent.amountPaise
              : -intent.amountPaise;
          final previousCash =
              previous != null && previous.wallet == WalletKind.cash
              ? previous.signedPaise
              : 0;
          final previousDigital =
              previous != null && previous.wallet == WalletKind.digital
              ? previous.signedPaise
              : 0;
          final cashDelta = (isCash ? delta : 0) - previousCash;
          final digitalDelta = (isCash ? 0 : delta) - previousDigital;
          validateWalletBalance(cash + cashDelta);
          validateWalletBalance(digital + digitalDelta);
          final audit = FieldValue.serverTimestamp();
          final entryFields = <String, Object?>{
            'kind': intent.kind.name,
            'wallet': intent.wallet.name,
            'amountPaise': delta.abs(),
            'adjustmentDirection': intent.kind == EntryKind.adjustment
                ? delta.sign
                : 0,
            'note': intent.note,
            'occurredAt': occurredAt,
            'updatedAt': audit,
            'revision': expected + 1,
            'lastOperationId': id,
          };
          if (previous == null) {
            transaction.set(entry, {
              ...entryFields,
              'createdAt': audit,
              'schemaVersion': 1,
            });
          } else {
            transaction.update(entry, entryFields);
          }
          transaction.update(wallet, {
            if (cashDelta != 0) 'cashPaise': FieldValue.increment(cashDelta),
            if (digitalDelta != 0)
              'digitalPaise': FieldValue.increment(digitalDelta),
            'revision': FieldValue.increment(1),
            'lastOperationId': id,
            'updatedAt': audit,
          });
          transaction.set(operation, {...payload, 'createdAt': audit});
        });
        return;
      } on FirebaseException catch (error) {
        if (error.code == 'permission-denied') {
          // A concurrent wallet change can invalidate the calculated delta
          // before Firestore applies its transaction preconditions.
          final revisionAtCommit = attemptedRevision;
          if (attempt < 2 &&
              revisionAtCommit != null &&
              await _walletChanged(wallet, revisionAtCommit)) {
            continue;
          }
          try {
            final receipt = (await operation.get(
              const GetOptions(source: Source.server),
            )).data();
            if (receipt != null &&
                payload.entries.every(
                  (field) => receipt[field.key] == field.value,
                )) {
              return;
            }
          } on FirebaseException {
            throw const LedgerFailure(
              'TrackX couldn’t authorize this transaction. Retry to confirm its status.',
              uncertain: true,
            );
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
