import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/firestore_requests.dart';
import '../features/categories/categories.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/reminders/reminders.dart';
import '../features/settings/financial_export.dart';
import '../features/wallets/wallets.dart';
import 'firebase_wallet_codec.dart';

class FirebaseLedgerRepository
    implements LedgerRepository, WalletManagementRepository {
  FirebaseLedgerRepository(FirebaseFirestore firestore, String uid)
    : _user = firestore.collection('users').doc(uid),
      _requests = FirestoreRequests.forDatabase(firestore);

  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;

  FinancialExport exportFor(
    bool Function() isCurrentAccount, {
    required String environment,
    ReminderRepository? reminders,
    CategoryRepository? categories,
  }) => FinancialExport(
    identity: (
      realm: 'firebase:$environment:${_user.firestore.app.options.projectId}',
      uid: _user.id,
    ),
    isCurrentAccount: isCurrentAccount,
    ledger: this,
    reminders: reminders,
    categories: categories,
    readState: _readExportState,
    readWalletBalance: () async {
      const server = GetOptions(source: Source.server);
      final walletSnap = await _requests.read(
        () => _user.collection('wallets').doc('current').get(server),
      );
      List<DocumentSnapshot<Map<String, dynamic>>> archivedDocs = const [];
      if (walletSnap.data()?['schemaVersion'] == 2) {
        archivedDocs = (await _requests.read(
          () => _user
              .collection('archivedWallets')
              .orderBy('archivedAt', descending: true)
              .limit(100)
              .get(server),
        )).docs;
      }
      return decodeFirestoreWalletBalance(
        walletSnap,
        archivedSnapshots: archivedDocs,
      );
    },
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
        profile['username'] is! String ||
        profile['nickname'] is! String ||
        profileTime is! Timestamp ||
        walletTime is! Timestamp) {
      throw const ExportFailure(
        'TrackX couldn’t verify the account for export.',
      );
    }
    List<DocumentSnapshot<Map<String, dynamic>>> archivedDocs = const [];
    if (wallet['schemaVersion'] == 2) {
      final arch = await _requests.read(
        () => _user
            .collection('archivedWallets')
            .orderBy('archivedAt', descending: true)
            .limit(100)
            .get(server),
      );
      if (arch.metadata.hasPendingWrites) {
        throw const ExportFailure('Wait for pending changes before exporting.');
      }
      archivedDocs = arch.docs;
    }
    final WalletBalance balance;
    try {
      balance = decodeFirestoreWalletBalance(
        walletSnapshot,
        archivedSnapshots: archivedDocs,
      );
      verifyMultiWalletInvariant(balance);
    } on FormatException {
      throw const ExportFailure(
        'TrackX couldn’t verify the account for export.',
      );
    } on LedgerFailure {
      throw const ExportFailure(
        'TrackX couldn’t verify the account for export.',
      );
    }
    return (
      username: profile['username'] as String,
      nickname: profile['nickname'] as String,
      cashPaise: balance.cashPaise,
      digitalPaise: balance.digitalPaise,
      revision: balance.revision,
      lastOperationId: balance.lastOperationId,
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
          if (data.containsKey('walletNameSnapshot'))
            'walletNameSnapshot': data['walletNameSnapshot'],
          if (data.containsKey('destinationNameSnapshot'))
            'destinationNameSnapshot': data['destinationNameSnapshot'],
          if (data.containsKey('reminderId')) 'reminderId': data['reminderId'],
          if (data.containsKey('reminderOccurrenceKey'))
            'reminderOccurrenceKey': data['reminderOccurrenceKey'],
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
      if (page.size < 100) break;
      last = page.docs.last;
    }

    // Also include immutable wallet lifecycle receipts if present.
    final orderedWalletOps = _user
        .collection('walletOps')
        .orderBy(FieldPath.documentId);
    QueryDocumentSnapshot<Map<String, dynamic>>? lastOp;
    while (true) {
      final source = lastOp == null
          ? orderedWalletOps
          : orderedWalletOps.startAfterDocument(lastOp);
      final page = await _requests.read(
        () => source.limit(100).get(const GetOptions(source: Source.server)),
      );
      if (page.metadata.hasPendingWrites) {
        throw const ExportFailure('Wait for pending changes before exporting.');
      }
      for (final document in page.docs) {
        final data = document.data();
        final expected = data['expectedRevision'];
        final created = data['createdAt'];
        final action = data['action'];
        if (expected is! int ||
            expected < 0 ||
            data['resultRevision'] is! int ||
            data['resultRevision'] != expected + 1 ||
            created is! Timestamp ||
            action is! String ||
            data['wallet'] is! String ||
            data['walletName'] is! String ||
            data['amountPaise'] is! int) {
          throw const ExportFailure(
            'A saved wallet receipt could not be verified.',
          );
        }
        receipts.add({
          'version': 2,
          'operationId': document.id,
          'action': action,
          'wallet': data['wallet'],
          'walletName': data['walletName'],
          'amountPaise': data['amountPaise'],
          'expectedRevision': expected,
          'resultRevision': data['resultRevision'],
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
      lastOp = page.docs.last;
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
    final schemaVersion = data['schemaVersion'];
    final kind = EntryKind.values
        .where((value) => value.name == data['kind'])
        .firstOrNull;
    final rawWallet = data['wallet'];
    final rawDest = data['destination'];
    final amount = data['amountPaise'];
    final note = data['note'];
    final occurrence = data['occurredAt'];
    final revision = data['revision'];
    final direction = data['adjustmentDirection'];
    final reverses = data['reversesEntryId'];
    final reversedBy = data['reversedByEntryId'];
    final walletNameSnap = data['walletNameSnapshot'];
    final destNameSnap = data['destinationNameSnapshot'];
    final categoryId = data['categoryId'];
    final categoryNameSnap = data['categoryNameSnapshot'];
    final reminderId = data['reminderId'];
    final occKey = data['reminderOccurrenceKey'];
    final debtId = data['debtId'];
    final reversal = kind == EntryKind.reversal;
    if (schemaVersion is! int ||
        (schemaVersion != 1 && schemaVersion != 2) ||
        kind == null ||
        rawWallet is! String ||
        !isValidWalletId(rawWallet) ||
        (kind == EntryKind.transfer
            ? (rawDest is! String ||
                  !isValidWalletId(rawDest) ||
                  rawDest == rawWallet)
            : data.containsKey('destination')) ||
        (walletNameSnap != null && walletNameSnap is! String) ||
        (destNameSnap != null && destNameSnap is! String) ||
        (categoryId != null &&
            (categoryId is! String ||
                !isValidCategoryId(categoryId) ||
                (kind != EntryKind.credit &&
                    kind != EntryKind.debit &&
                    !reversal))) ||
        (categoryNameSnap != null &&
            (categoryNameSnap is! String ||
                categoryId == null ||
                categoryNameSnap.runes.length > maxCategoryNameLength)) ||
        (reminderId != null && reminderId is! String) ||
        (occKey != null && occKey is! String) ||
        (debtId != null && debtId is! String) ||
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
      walletId: rawWallet,
      destinationId: rawDest as String?,
      walletNameSnapshot: walletNameSnap as String?,
      destinationNameSnapshot: destNameSnap as String?,
      categoryId: categoryId as String?,
      categoryNameSnapshot: categoryNameSnap as String?,
      reminderId: reminderId as String?,
      reminderOccurrenceKey: occKey as String?,
      debtId: debtId as String?,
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

    for (var attempt = 0; ; attempt++) {
      int? attemptedRevision;
      Map<String, Object?>? lastPayload;
      try {
        await _requests.run(
          () => _user.firestore.runTransaction((transaction) async {
            final walletSnap = await transaction.get(wallet);
            final WalletBalance parsedWallet;
            try {
              parsedWallet = decodeFirestoreWalletBalance(walletSnap);
            } on FormatException {
              throw const LedgerFailure(
                'TrackX couldn’t verify the wallet balances.',
              );
            }
            if (parsedWallet.revision >= 2147483647) {
              throw const LedgerFailure(
                'TrackX couldn’t verify the wallet balances.',
              );
            }
            final walletSnapName =
                intent.walletNameSnapshot ??
                parsedWallet.nameFor(intent.walletId);
            final destSnapName = intent.destinationId == null
                ? null
                : (intent.destinationNameSnapshot ??
                      parsedWallet.nameFor(intent.destinationId!));
            final payload = <String, Object?>{
              'action': action,
              'entryId': entryId,
              'kind': intent.kind.name,
              'wallet': intent.walletId,
              'destination': ?intent.destinationId,
              if (parsedWallet.schemaVersion >= 2)
                'walletNameSnapshot': walletSnapName,
              if (parsedWallet.schemaVersion >= 2 && destSnapName != null)
                'destinationNameSnapshot': destSnapName,
              'categoryId': ?intent.categoryId,
              if (intent.categoryId != null &&
                  intent.categoryNameSnapshot != null)
                'categoryNameSnapshot': intent.categoryNameSnapshot,
              if (intent.isEdit && intent.categoryCleared)
                'categoryCleared': true,
              'reminderId': ?intent.reminderId,
              'reminderOccurrenceKey': ?intent.reminderOccurrenceKey,
              'debtId': ?intent.debtId,
              'amountPaise': intent.amountPaise,
              'note': intent.note,
              'occurredAt': occurredAt,
              'expectedRevision': expected,
              'resultRevision': intent.resultRevision,
              if (intent.isReversal) 'reversesEntryId': intent.entryId,
            };
            lastPayload = payload;

            final receipt = (await transaction.get(operation)).data();
            if (receipt != null) {
              if (_receiptMatchesPayload(receipt, payload)) {
                return;
              }
              throw const LedgerFailure(
                'This operation ID belongs to a different request.',
              );
            }
            // A matching receipt is authoritative even if the local clock moved.
            intent.validate();
            final previousDocument = await transaction.get(entry);
            if (previousDocument.exists != intent.isEdit) {
              throw const LedgerFailure(
                'TrackX couldn’t verify this operation.',
              );
            }
            final previous = original != null
                ? _decodeEntry(await transaction.get(original))
                : (intent.isEdit ? _decodeEntry(previousDocument) : null);

            final DocumentReference<Map<String, dynamic>>? occRef;
            final DocumentSnapshot<Map<String, dynamic>>? occSnap;
            final occReminderId = intent.reminderId ?? previous?.reminderId;
            final occKey =
                intent.reminderOccurrenceKey ?? previous?.reminderOccurrenceKey;
            if (occReminderId != null &&
                occKey != null &&
                ((action == 'create' && intent.kind == EntryKind.debit) ||
                    intent.isReversal)) {
              occRef = _user
                  .collection('reminderOccurrences')
                  .doc(reminderOccurrenceDocId(occReminderId, occKey));
              occSnap = await transaction.get(occRef);
            } else {
              occRef = null;
              occSnap = null;
            }

            DocumentReference<Map<String, dynamic>>? debtRef;
            DocumentSnapshot<Map<String, dynamic>>? debtSnap;
            DocumentReference<Map<String, dynamic>>? repRef;
            DocumentSnapshot<Map<String, dynamic>>? repSnap;
            if (intent.isReversal &&
                previous?.debtId != null &&
                (previous!.kind == EntryKind.debt ||
                    previous.kind == EntryKind.repayment)) {
              debtRef = _user.collection('debts').doc(previous.debtId!);
              debtSnap = await transaction.get(debtRef);
              if (previous.kind == EntryKind.repayment) {
                repRef = _user.collection('debtRepayments').doc(previous.id);
                repSnap = await transaction.get(repRef);
              }
            }

            if (occSnap != null && action == 'create') {
              final existingState = occSnap.data()?['state'];
              if (occSnap.exists &&
                  existingState != null &&
                  existingState != 'snoozed') {
                throw LedgerFailure(
                  'This reminder occurrence is already $existingState.',
                );
              }
            }

            attemptedRevision = parsedWallet.revision;
            final mutation = planLedgerMutation(
              intent,
              cashPaise: parsedWallet.cashPaise,
              digitalBalances: parsedWallet.activeDigitalBalances,
              previous: previous,
            );
            final staged = mutation.entry;
            final audit = FieldValue.serverTimestamp();
            final entryFields = <String, Object?>{
              'kind': staged.kind.name,
              'wallet': staged.walletId,
              'destination': ?staged.destinationId,
              if (parsedWallet.schemaVersion >= 2)
                'walletNameSnapshot': walletSnapName,
              if (parsedWallet.schemaVersion >= 2 && destSnapName != null)
                'destinationNameSnapshot': destSnapName,
              if (intent.isEdit && intent.categoryCleared) ...{
                'categoryId': FieldValue.delete(),
                'categoryNameSnapshot': FieldValue.delete(),
              } else if (staged.categoryId != null) ...{
                'categoryId': staged.categoryId,
                'categoryNameSnapshot': ?staged.categoryNameSnapshot,
              },
              'reminderId': ?staged.reminderId,
              'reminderOccurrenceKey': ?staged.reminderOccurrenceKey,
              'debtId': ?staged.debtId,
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
                'schemaVersion': parsedWallet.schemaVersion,
              });
            } else {
              transaction.update(entry, entryFields);
            }
            if (original != null) {
              transaction.update(original, {'reversedByEntryId': id});
            }
            if (occRef != null) {
              if (action == 'create' && intent.kind == EntryKind.debit) {
                final occFields = <String, Object?>{
                  'schemaVersion': 1,
                  'reminderId': occReminderId,
                  'occurrenceKey': occKey,
                  'scheduledAt': occurredAt,
                  'state': 'recorded',
                  'walletId': staged.walletId,
                  'entryId': id,
                  'operationId': id,
                  'recordedAmountPaise': staged.amountPaise,
                  'updatedAt': audit,
                };
                if (occSnap != null && occSnap.exists) {
                  transaction.update(occRef, {
                    ...occFields,
                    'snoozedUntil': FieldValue.delete(),
                  });
                } else {
                  transaction.set(occRef, {...occFields, 'createdAt': audit});
                }
              } else if (intent.isReversal &&
                  occSnap != null &&
                  occSnap.exists &&
                  occSnap.data()?['state'] == 'recorded' &&
                  occSnap.data()?['entryId'] == original?.id) {
                transaction.update(occRef, {
                  'reversedByEntryId': id,
                  'updatedAt': audit,
                });
              }
            }
            if (intent.isReversal &&
                debtRef != null &&
                debtSnap != null &&
                debtSnap.exists) {
              if (previous!.kind == EntryKind.debt) {
                final repaid = (debtSnap.data()?['repaidPaise'] as int?) ?? 0;
                if (repaid > 0) {
                  throw const LedgerFailure(
                    'Reverse repayments before cancelling this debt.',
                  );
                }
                transaction.update(debtRef, {
                  'cancelled': true,
                  'updatedAt': audit,
                });
              } else if (previous.kind == EntryKind.repayment) {
                final currentRepaid =
                    (debtSnap.data()?['repaidPaise'] as int?) ?? 0;
                if (currentRepaid < previous.amountPaise) {
                  throw const LedgerFailure(
                    'Repaid total cannot drop below zero.',
                  );
                }
                transaction.update(debtRef, {
                  'repaidPaise': FieldValue.increment(-previous.amountPaise),
                  'updatedAt': audit,
                });
                if (repRef != null && repSnap != null && repSnap.exists) {
                  transaction.update(repRef, {
                    'reversed': true,
                    'updatedAt': audit,
                  });
                }
              }
            }

            final walletUpdate = <String, Object?>{
              if (mutation.cashDelta != 0)
                'cashPaise': FieldValue.increment(mutation.cashDelta),
              if (mutation.digitalDelta != 0)
                'digitalPaise': FieldValue.increment(mutation.digitalDelta),
              'revision': FieldValue.increment(1),
              'lastOperationId': id,
              'updatedAt': audit,
            };
            if (parsedWallet.schemaVersion == 2) {
              for (final dEntry in mutation.digitalDeltas.entries) {
                walletUpdate['digitalWallets.${dEntry.key}.balancePaise'] =
                    FieldValue.increment(dEntry.value);
                walletUpdate['digitalWallets.${dEntry.key}.updatedAt'] = audit;
              }
            }
            transaction.update(wallet, walletUpdate);
            transaction.set(operation, {...payload, 'createdAt': audit});
          }),
        );
        return;
      } on FirestoreFailure catch (error) {
        if (error.issue == FirestoreIssue.permission) {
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
                lastPayload != null &&
                _receiptMatchesPayload(receipt, lastPayload!)) {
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

  static bool _receiptMatchesPayload(
    Map<String, dynamic> receipt,
    Map<String, Object?> payload,
  ) => payload.entries.every((field) => receipt[field.key] == field.value);

  Future<void> _ensureV2Migrated() async {
    final wallet = _user.collection('wallets').doc('current');
    final opId = LedgerIntent.newOperationId();
    final operation = _user.collection('walletOps').doc(opId);
    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final snap = await transaction.get(wallet);
        final data = snap.data();
        if (data == null) {
          throw const LedgerFailure('TrackX couldn’t verify the wallet.');
        }
        if (data['schemaVersion'] == 2) return;
        if (data['schemaVersion'] != 1) {
          throw const LedgerFailure('Unsupported wallet schema version.');
        }
        final balance = decodeFirestoreWalletBalance(snap);
        final audit = FieldValue.serverTimestamp();
        transaction.update(wallet, {
          'schemaVersion': 2,
          'activeDigitalIds': [defaultDigitalWalletId],
          'digitalWallets': {
            defaultDigitalWalletId: {
              'name': 'Digital',
              'balancePaise': balance.digitalPaise,
              'icon': WalletIcon.bank.name,
              'color': WalletColor.indigo.name,
              'createdAt': audit,
              'updatedAt': audit,
            },
          },
          'revision': FieldValue.increment(1),
          'lastOperationId': opId,
          'updatedAt': audit,
        });
        transaction.set(operation, {
          'action': 'migrate_v2',
          'wallet': defaultDigitalWalletId,
          'walletName': 'Digital',
          'amountPaise': balance.digitalPaise,
          'expectedRevision': balance.revision,
          'resultRevision': balance.revision + 1,
          'createdAt': audit,
        });
      }),
    );
  }

  Future<List<DigitalWalletAccount>> _readArchivedWallets() async {
    final snap = await _requests.read(
      () => _user
          .collection('archivedWallets')
          .orderBy('archivedAt', descending: true)
          .limit(100)
          .get(const GetOptions(source: Source.server)),
    );
    return snap.docs.map((doc) {
      final raw = doc.data();
      return DigitalWalletAccount(
        id: doc.id,
        name: raw['name'] as String? ?? 'Archived wallet',
        balancePaise: 0,
        icon: WalletIcon.fromStorage(raw['icon']),
        color: WalletColor.fromStorage(raw['color']),
        archived: true,
      );
    }).toList();
  }

  @override
  Future<void> addDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    int openingBalancePaise = 0,
    WalletIcon icon = WalletIcon.bank,
    WalletColor color = WalletColor.indigo,
  }) async {
    if (!isValidDigitalWalletId(walletId) ||
        walletId == defaultDigitalWalletId) {
      throw const LedgerFailure('TrackX couldn’t identify the new wallet.');
    }
    if (openingBalancePaise < 0 || openingBalancePaise > maxWalletPaise) {
      throw const LedgerFailure(
        'Opening balance is outside the allowed range.',
      );
    }
    await _ensureV2Migrated();
    final archived = await _readArchivedWallets();
    final trimmed = name.trim();
    final wallet = _user.collection('wallets').doc('current');
    final operation = _user.collection('walletOps').doc(operationId);
    final openingEntry = _user.collection('transactions').doc(operationId);

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        if (receipt != null) {
          if (receipt['action'] == 'wallet_add' &&
              receipt['wallet'] == walletId) {
            return;
          }
          throw const LedgerFailure(
            'This operation ID belongs to a different request.',
          );
        }
        final snap = await transaction.get(wallet);
        final balance = decodeFirestoreWalletBalance(
          snap,
          archivedSnapshots: const [],
        );
        if (!balance.canAddDigitalWallet) {
          throw const LedgerFailure(
            'You can have at most 5 active Digital wallets.',
          );
        }
        if (balance.activeDigitalById(walletId) != null ||
            archived.any((w) => w.id == walletId)) {
          throw const LedgerFailure('That wallet ID already exists.');
        }
        final nameError = validateWalletName(
          trimmed,
          existingNames: [
            ...balance.digitalWallets.map((w) => w.name),
            ...archived.map((w) => w.name),
          ],
        );
        if (nameError != null) throw LedgerFailure(nameError);

        final audit = FieldValue.serverTimestamp();
        transaction.update(wallet, {
          'activeDigitalIds': FieldValue.arrayUnion([walletId]),
          'digitalWallets.$walletId': {
            'name': trimmed,
            'balancePaise': openingBalancePaise,
            'icon': icon.name,
            'color': color.name,
            'createdAt': audit,
            'updatedAt': audit,
          },
          if (openingBalancePaise > 0)
            'digitalPaise': FieldValue.increment(openingBalancePaise),
          'revision': FieldValue.increment(1),
          'lastOperationId': operationId,
          'updatedAt': audit,
        });
        if (openingBalancePaise > 0) {
          transaction.set(openingEntry, {
            'kind': EntryKind.adjustment.name,
            'wallet': walletId,
            'walletNameSnapshot': trimmed,
            'amountPaise': openingBalancePaise,
            'adjustmentDirection': 1,
            'note': '',
            'occurredAt': audit,
            'createdAt': audit,
            'updatedAt': audit,
            'revision': 0,
            'schemaVersion': 2,
            'lastOperationId': operationId,
          });
        }
        transaction.set(operation, {
          'action': 'wallet_add',
          'wallet': walletId,
          'walletName': trimmed,
          'amountPaise': openingBalancePaise,
          'expectedRevision': balance.revision,
          'resultRevision': balance.revision + 1,
          'createdAt': audit,
        });
      }),
    );
  }

  @override
  Future<void> updateDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    required WalletIcon icon,
    required WalletColor color,
  }) async {
    await _ensureV2Migrated();
    final archived = await _readArchivedWallets();
    final trimmed = name.trim();
    final wallet = _user.collection('wallets').doc('current');
    final operation = _user.collection('walletOps').doc(operationId);

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        if (receipt != null) {
          if (receipt['action'] == 'wallet_update' &&
              receipt['wallet'] == walletId &&
              receipt['walletName'] == trimmed) {
            return;
          }
          throw const LedgerFailure(
            'This operation ID belongs to a different request.',
          );
        }
        final balance = decodeFirestoreWalletBalance(
          await transaction.get(wallet),
        );
        final existing = balance.activeDigitalById(walletId);
        if (existing == null) {
          throw const LedgerFailure('Select an active Digital wallet.');
        }
        final nameError = validateWalletName(
          trimmed,
          existingNames: [
            for (final w in balance.digitalWallets)
              if (w.id != walletId) w.name,
            ...archived.map((w) => w.name),
          ],
        );
        if (nameError != null) throw LedgerFailure(nameError);

        final audit = FieldValue.serverTimestamp();
        transaction.update(wallet, {
          'digitalWallets.$walletId.name': trimmed,
          'digitalWallets.$walletId.icon': icon.name,
          'digitalWallets.$walletId.color': color.name,
          'digitalWallets.$walletId.updatedAt': audit,
          'revision': FieldValue.increment(1),
          'lastOperationId': operationId,
          'updatedAt': audit,
        });
        transaction.set(operation, {
          'action': 'wallet_update',
          'wallet': walletId,
          'walletName': trimmed,
          'amountPaise': 0,
          'expectedRevision': balance.revision,
          'resultRevision': balance.revision + 1,
          'createdAt': audit,
        });
      }),
    );
  }

  @override
  Future<void> reorderDigitalWallets({
    required String operationId,
    required List<String> orderedIds,
  }) async {
    await _ensureV2Migrated();
    final wallet = _user.collection('wallets').doc('current');
    final operation = _user.collection('walletOps').doc(operationId);

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        if (receipt != null && receipt['action'] == 'wallet_reorder') return;
        final balance = decodeFirestoreWalletBalance(
          await transaction.get(wallet),
        );
        final currentIds = balance.activeDigitalIds;
        if (orderedIds.length != currentIds.length ||
            orderedIds.toSet().length != currentIds.length ||
            !currentIds.toSet().containsAll(orderedIds)) {
          throw const LedgerFailure(
            'The wallet list changed. Refresh and try again.',
          );
        }
        final audit = FieldValue.serverTimestamp();
        transaction.update(wallet, {
          'activeDigitalIds': orderedIds,
          'revision': FieldValue.increment(1),
          'lastOperationId': operationId,
          'updatedAt': audit,
        });
        transaction.set(operation, {
          'action': 'wallet_reorder',
          'wallet': orderedIds.first,
          'walletName': balance.activeDigitalById(orderedIds.first)!.name,
          'amountPaise': 0,
          'expectedRevision': balance.revision,
          'resultRevision': balance.revision + 1,
          'createdAt': audit,
        });
      }),
    );
  }

  @override
  Future<void> archiveDigitalWallet({
    required String operationId,
    required String walletId,
  }) async {
    await _ensureV2Migrated();
    final wallet = _user.collection('wallets').doc('current');
    final archiveRef = _user.collection('archivedWallets').doc(walletId);
    final operation = _user.collection('walletOps').doc(operationId);

    // Block archiving if any active recurring reminder points to this wallet.
    final activeReminders = await _requests.read(
      () => _user
          .collection('reminders')
          .limit(100)
          .get(const GetOptions(source: Source.server)),
    );
    for (final doc in activeReminders.docs) {
      final data = doc.data();
      if (data['walletId'] == walletId && data['status'] == 'active') {
        throw const LedgerFailure(
          'Pause or reassign active recurring reminders linked to this wallet before archiving.',
        );
      }
    }

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        if (receipt != null &&
            receipt['action'] == 'wallet_archive' &&
            receipt['wallet'] == walletId) {
          return;
        }
        final walletSnap = await transaction.get(wallet);
        final balance = decodeFirestoreWalletBalance(walletSnap);
        final rawMap = walletSnap.data()?['digitalWallets'];
        final rawWalletEntry = rawMap is Map ? rawMap[walletId] : null;
        final rawCreatedAt = rawWalletEntry is Map
            ? rawWalletEntry['createdAt']
            : null;
        if (!balance.canArchiveDigitalWallet) {
          throw const LedgerFailure('Keep at least one active Digital wallet.');
        }
        final target = balance.activeDigitalById(walletId);
        if (target == null) {
          throw const LedgerFailure('Select an active Digital wallet.');
        }
        if (target.balancePaise != 0) {
          throw const LedgerFailure(
            'Transfer the remaining balance to another wallet before archiving.',
          );
        }
        final audit = FieldValue.serverTimestamp();
        final remaining = balance.activeDigitalIds
            .where((id) => id != walletId)
            .toList();
        transaction.update(wallet, {
          'activeDigitalIds': remaining,
          'digitalWallets.$walletId': FieldValue.delete(),
          'revision': FieldValue.increment(1),
          'lastOperationId': operationId,
          'updatedAt': audit,
        });
        transaction.set(archiveRef, {
          'name': target.name,
          'icon': target.icon.name,
          'color': target.color.name,
          'createdAt': rawCreatedAt is Timestamp
              ? rawCreatedAt
              : (target.createdAt == null
                    ? audit
                    : Timestamp.fromDate(target.createdAt!)),
          'archivedAt': audit,
          'lastOperationId': operationId,
        });
        transaction.set(operation, {
          'action': 'wallet_archive',
          'wallet': walletId,
          'walletName': target.name,
          'amountPaise': 0,
          'expectedRevision': balance.revision,
          'resultRevision': balance.revision + 1,
          'createdAt': audit,
        });
      }),
    );
  }

  @override
  Future<void> restoreDigitalWallet({
    required String operationId,
    required String walletId,
  }) async {
    await _ensureV2Migrated();
    final wallet = _user.collection('wallets').doc('current');
    final archiveRef = _user.collection('archivedWallets').doc(walletId);
    final operation = _user.collection('walletOps').doc(operationId);

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        if (receipt != null &&
            receipt['action'] == 'wallet_restore' &&
            receipt['wallet'] == walletId) {
          return;
        }
        final balance = decodeFirestoreWalletBalance(
          await transaction.get(wallet),
        );
        final archSnap = await transaction.get(archiveRef);
        final arch = archSnap.data();
        if (!archSnap.exists || arch == null) {
          throw const LedgerFailure('Archived wallet could not be found.');
        }
        if (!balance.canAddDigitalWallet) {
          throw const LedgerFailure(
            'Archive or keep at most 5 active Digital wallets before restoring.',
          );
        }
        final name = arch['name'] as String;
        final icon = arch['icon'] as String? ?? WalletIcon.bank.name;
        final color = arch['color'] as String? ?? WalletColor.indigo.name;
        final created = arch['createdAt'];
        final audit = FieldValue.serverTimestamp();
        transaction.update(wallet, {
          'activeDigitalIds': FieldValue.arrayUnion([walletId]),
          'digitalWallets.$walletId': {
            'name': name,
            'balancePaise': 0,
            'icon': icon,
            'color': color,
            'createdAt': created is Timestamp ? created : audit,
            'updatedAt': audit,
          },
          'revision': FieldValue.increment(1),
          'lastOperationId': operationId,
          'updatedAt': audit,
        });
        transaction.delete(archiveRef);
        transaction.set(operation, {
          'action': 'wallet_restore',
          'wallet': walletId,
          'walletName': name,
          'amountPaise': 0,
          'expectedRevision': balance.revision,
          'resultRevision': balance.revision + 1,
          'createdAt': audit,
        });
      }),
    );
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
