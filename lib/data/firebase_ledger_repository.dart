import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/firestore_requests.dart';
import '../features/ledger/ledger.dart';
import '../features/settings/financial_export.dart';

class FirebaseLedgerRepository implements LedgerRepository {
  FirebaseLedgerRepository(FirebaseFirestore firestore, String uid)
    : _user = firestore.collection('users').doc(uid),
      _requests = FirestoreRequests.forDatabase(firestore);

  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;

  FinancialExport exportFor(
    bool Function() isCurrentAccount, {
    required String environment,
  }) => FinancialExport(
    identity: (
      realm: 'firebase:$environment:${_user.firestore.app.options.projectId}',
      uid: _user.id,
    ),
    isCurrentAccount: isCurrentAccount,
    ledger: this,
    readState: _readExportState,
    readReceipts: _readExportReceipts,
  );

  Future<ExportState> _readExportState() async {
    const server = GetOptions(source: Source.server);
    final snapshots = await _requests.read(
      () => Future.wait([
        _user.get(server),
        _user.collection('wallets').doc('current').get(server),
      ]),
    );
    final [profileSnapshot, walletSnapshot] = snapshots;
    final profile = profileSnapshot.data();
    final wallet = walletSnapshot.data();
    final profileTime = profile?['updatedAt'];
    final walletTime = wallet?['updatedAt'];
    if (profile == null ||
        wallet == null ||
        profileSnapshot.metadata.hasPendingWrites ||
        walletSnapshot.metadata.hasPendingWrites ||
        profile['schemaVersion'] is! int ||
        profile['schemaVersion'] != 1 ||
        profile['currency'] != 'INR' ||
        wallet['schemaVersion'] is! int ||
        wallet['schemaVersion'] != 1 ||
        profile['username'] is! String ||
        profile['nickname'] is! String ||
        wallet['cashPaise'] is! int ||
        wallet['digitalPaise'] is! int ||
        wallet['revision'] is! int ||
        wallet['lastOperationId'] is! String ||
        profileTime is! Timestamp ||
        walletTime is! Timestamp) {
      throw const ExportFailure(
        'TrackX couldn’t verify the account for export.',
      );
    }
    final cash = wallet['cashPaise'] as int;
    final digital = wallet['digitalPaise'] as int;
    verifyWalletInvariant(cash, digital);
    return (
      username: profile['username'] as String,
      nickname: profile['nickname'] as String,
      cashPaise: cash,
      digitalPaise: digital,
      revision: wallet['revision'] as int,
      lastOperationId: wallet['lastOperationId'] as String,
      profileStamp: '${profileTime.seconds}:${profileTime.nanoseconds}',
      walletStamp: '${walletTime.seconds}:${walletTime.nanoseconds}',
    );
  }

  Future<List<Map<String, Object?>>> _readExportReceipts() async {
    final ordered = _user
        .collection('operations')
        .orderBy(FieldPath.documentId);
    final receipts = <Map<String, Object?>>[];
    QueryDocumentSnapshot<Map<String, dynamic>>? last;
    while (true) {
      final source = last == null ? ordered : ordered.startAfterDocument(last);
      final page = await _requests.read(
        () => source.limit(100).get(const GetOptions(source: Source.server)),
      );
      if (page.metadata.hasPendingWrites) {
        throw const ExportFailure('Wait for pending changes before exporting.');
      }
      for (final document in page.docs) {
        final data = document.data();
        final expected = data['expectedRevision'];
        final occurs = data['occurredAt'];
        final created = data['createdAt'];
        final adjusted = data['kind'] == EntryKind.adjustment.name;
        final reversed = data['kind'] == EntryKind.reversal.name;
        if (expected is! int ||
            expected < -1 ||
            data['resultRevision'] is! int ||
            data['resultRevision'] != (reversed ? 0 : expected + 1) ||
            occurs is! Timestamp ||
            created is! Timestamp ||
            data['action'] !=
                (reversed
                    ? 'reverse'
                    : (expected >= 0
                          ? 'edit'
                          : (adjusted ? 'adjust' : 'create'))) ||
            ((expected == -1 || reversed) && data['entryId'] != document.id) ||
            (reversed &&
                (expected < 0 || data['reversesEntryId'] is! String))) {
          throw const ExportFailure(
            'A saved operation receipt could not be verified.',
          );
        }
        receipts.add({
          'version': 1,
          'operationId': document.id,
          'kind': data['kind'],
          'wallet': data['wallet'],
          if (data.containsKey('destination'))
            'destination': data['destination'],
          'amountPaise': data['amountPaise'],
          'note': data['note'],
          'occurredAt': occurs.millisecondsSinceEpoch,
          'entryId': reversed
              ? data['reversesEntryId']
              : (expected >= 0 ? data['entryId'] : null),
          'expectedRevision': expected >= 0 ? expected : null,
          'serverCreatedAt': {
            'seconds': created.seconds,
            'nanoseconds': created.nanoseconds,
          },
        });
        if (receipts.length > maxExportRecords) {
          throw const ExportFailure(
            'This account exceeds 10,000 backup operations.',
          );
        }
      }
      if (page.size < 100) return receipts;
      last = page.docs.last;
    }
  }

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
    final results = await _requests.read(
      () => query.limit(limit).get(const GetOptions(source: Source.server)),
    );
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
    final destination = WalletKind.values
        .where((value) => value.name == data['destination'])
        .firstOrNull;
    final amount = data['amountPaise'];
    final note = data['note'];
    final occurrence = data['occurredAt'];
    final revision = data['revision'];
    final direction = data['adjustmentDirection'];
    final reverses = data['reversesEntryId'];
    final reversedBy = data['reversedByEntryId'];
    final reversal = kind == EntryKind.reversal;
    if (data['schemaVersion'] is! int ||
        data['schemaVersion'] != 1 ||
        kind == null ||
        wallet == null ||
        (kind == EntryKind.transfer
            ? destination != wallet.other
            : data.containsKey('destination')) ||
        amount is! int ||
        amount < 1 ||
        amount > maxWalletPaise ||
        note is! String ||
        note.runes.length > maxNoteLength ||
        occurrence is! Timestamp ||
        revision is! int ||
        revision < 0 ||
        direction is! int ||
        (kind == EntryKind.adjustment || reversal
            ? direction.abs() != 1
            : direction != 0) ||
        (reversal
            ? !_validLinkedId(reverses, document.id) ||
                  revision != 0 ||
                  note.isNotEmpty
            : data.containsKey('reversesEntryId')) ||
        (data.containsKey('reversedByEntryId') &&
            (!kind.canReverse || !_validLinkedId(reversedBy, document.id)))) {
      throw const LedgerFailure('TrackX couldn’t read a saved transaction.');
    }
    return LedgerEntry(
      id: document.id,
      kind: kind,
      wallet: wallet,
      destination: destination,
      amountPaise: amount,
      note: note,
      occurredAt: occurrence.toDate().toUtc(),
      revision: revision,
      adjustmentDirection: direction,
      reversesEntryId: reverses as String?,
      reversedByEntryId: reversedBy as String?,
    );
  }

  bool _validLinkedId(Object? value, String self) =>
      value is String &&
      value != self &&
      RegExp(r'^[0-9a-f]{32}$').hasMatch(value);

  @override
  Future<void> commit(LedgerIntent intent) async {
    intent.validateAt(intent.occurredAt);
    final id = intent.operationId;
    final entryId = intent.resultEntryId;
    final expected = intent.expectedRevision ?? -1;
    final wallet = _user.collection('wallets').doc('current');
    final entries = _user.collection('transactions');
    final entry = entries.doc(entryId);
    final original = intent.isReversal ? entries.doc(intent.entryId!) : null;
    final operation = _user.collection('operations').doc(id);
    final occurredAt = Timestamp.fromDate(intent.occurredAt);
    final action = intent.isReversal
        ? 'reverse'
        : intent.isEdit
        ? 'edit'
        : intent.kind == EntryKind.adjustment
        ? 'adjust'
        : 'create';
    final payload = <String, Object?>{
      'action': action,
      'entryId': entryId,
      'kind': intent.kind.name,
      'wallet': intent.wallet.name,
      if (intent.destination case final target?) 'destination': target.name,
      'amountPaise': intent.amountPaise,
      'note': intent.note,
      'occurredAt': occurredAt,
      'expectedRevision': expected,
      'resultRevision': intent.resultRevision,
      if (intent.isReversal) 'reversesEntryId': intent.entryId,
    };

    for (var attempt = 0; ; attempt++) {
      int? attemptedRevision;
      try {
        await _requests.run(
          () => _user.firestore.runTransaction((transaction) async {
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
            // A matching receipt is authoritative even if the local clock moved.
            intent.validate();
            final balances = (await transaction.get(wallet)).data();
            final previousDocument = await transaction.get(entry);
            if (previousDocument.exists != intent.isEdit) {
              throw const LedgerFailure(
                'TrackX couldn’t verify this operation.',
              );
            }
            final previous = original != null
                ? _decodeEntry(await transaction.get(original))
                : (intent.isEdit ? _decodeEntry(previousDocument) : null);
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
            final mutation = planLedgerMutation(
              intent,
              cashPaise: cash,
              digitalPaise: digital,
              previous: previous,
            );
            final staged = mutation.entry;
            final audit = FieldValue.serverTimestamp();
            final entryFields = <String, Object?>{
              'kind': staged.kind.name,
              'wallet': staged.wallet.name,
              if (staged.destination case final target?)
                'destination': target.name,
              'amountPaise': staged.amountPaise,
              'adjustmentDirection': staged.adjustmentDirection,
              'note': staged.note,
              'occurredAt': occurredAt,
              'updatedAt': audit,
              'revision': staged.revision,
              'reversesEntryId': ?staged.reversesEntryId,
              'lastOperationId': id,
            };
            if (!intent.isEdit) {
              transaction.set(entry, {
                ...entryFields,
                'createdAt': audit,
                'schemaVersion': 1,
              });
            } else {
              transaction.update(entry, entryFields);
            }
            if (original != null) {
              transaction.update(original, {'reversedByEntryId': id});
            }
            transaction.update(wallet, {
              if (mutation.cashDelta != 0)
                'cashPaise': FieldValue.increment(mutation.cashDelta),
              if (mutation.digitalDelta != 0)
                'digitalPaise': FieldValue.increment(mutation.digitalDelta),
              'revision': FieldValue.increment(1),
              'lastOperationId': id,
              'updatedAt': audit,
            });
            transaction.set(operation, {...payload, 'createdAt': audit});
          }),
        );
        return;
      } on FirestoreFailure catch (error) {
        if (error.issue == FirestoreIssue.permission) {
          // A concurrent wallet change can invalidate the calculated delta
          // before Firestore applies its transaction preconditions.
          final revisionAtCommit = attemptedRevision;
          if (attempt < 2 &&
              revisionAtCommit != null &&
              await _walletChanged(wallet, revisionAtCommit)) {
            continue;
          }
          try {
            final receipt = (await _requests.read(
              () => operation.get(const GetOptions(source: Source.server)),
            )).data();
            if (receipt != null &&
                payload.entries.every(
                  (field) => receipt[field.key] == field.value,
                )) {
              return;
            }
          } on FirestoreFailure catch (failure) {
            throw _unconfirmed(failure);
          }
          throw const LedgerFailure(
            'TrackX couldn’t authorize this transaction.',
          );
        }
        throw _unconfirmed(error);
      }
    }
  }

  LedgerFailure _unconfirmed(FirestoreFailure error) => LedgerFailure(
    '${error.message} Use Check transaction status to reconcile this operation.',
    uncertain: true,
  );

  Future<bool> _walletChanged(
    DocumentReference<Map<String, dynamic>> wallet,
    int revision,
  ) async {
    try {
      final latest = (await _requests.read(
        () => wallet.get(const GetOptions(source: Source.server)),
      )).data()?['revision'];
      return latest is int && latest != revision;
    } on FirestoreFailure {
      return false;
    }
  }
}
