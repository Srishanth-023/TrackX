import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/e2ee/e2ee_crypto.dart';
import '../core/e2ee/e2ee_document_codec.dart';
import '../core/e2ee/e2ee_session.dart';
import '../core/firestore_requests.dart';
import '../features/debts/debts.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/reminders/reminders.dart';
import '../features/wallets/wallets.dart';
import 'firebase_ledger_repository.dart';
import 'firebase_wallet_codec.dart';

class FirebaseDebtRepository implements DebtRepository {
  FirebaseDebtRepository(
    FirebaseFirestore firestore,
    String uid, {
    this.e2ee,
    E2eeDocumentCodec? codec,
  }) : _user = firestore.collection('users').doc(uid),
       _requests = FirestoreRequests.forDatabase(firestore),
       _codec = codec ?? E2eeDocumentCodec();

  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;
  final E2eeSessionController? e2ee;
  final E2eeDocumentCodec _codec;

  static const GetOptions _server = GetOptions(source: Source.server);

  CollectionReference<Map<String, dynamic>> get _debts =>
      _user.collection('debts');

  CollectionReference<Map<String, dynamic>> get _repayments =>
      _user.collection('debtRepayments');

  E2eeKeyring _requireKeyring() {
    final keyring = e2ee?.keyring;
    if (keyring == null || keyring.isDisposed || keyring.uid != _user.id) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Unlock encryption keys to access debt records.',
      );
    }
    return keyring;
  }

  Future<bool> _isEncryptedAccount() async {
    final snap = await _requests.read(
      () => _user.collection('wallets').doc('current').get(_server),
    );
    return snap.data()?['schemaVersion'] == e2eeSchemaVersion;
  }

  @override
  Future<List<DebtRecord>> fetchDebts() async {
    if (await _isEncryptedAccount()) {
      final snap = await _requests.read(
        () =>
            _debts.orderBy('lentYm', descending: true).limit(100).get(_server),
      );
      final list = <DebtRecord>[];
      for (final doc in snap.docs) {
        list.add(await _decodeDebt(doc));
      }
      list.sort((a, b) => b.lentAt.compareTo(a.lentAt));
      return list;
    }
    final snap = await _requests.read(
      () => _debts.orderBy('lentAt', descending: true).limit(100).get(_server),
    );
    final list = <DebtRecord>[];
    for (final doc in snap.docs) {
      list.add(await _decodeDebt(doc));
    }
    return list;
  }

  @override
  Future<List<DebtRepayment>> fetchRepayments({String? debtId}) async {
    if (await _isEncryptedAccount()) {
      Query<Map<String, dynamic>> q = _repayments;
      if (debtId != null) {
        q = q.where('debtId', isEqualTo: debtId);
      }
      final snap = await _requests.read(
        () => q.orderBy('occurredYm', descending: true).limit(100).get(_server),
      );
      final list = <DebtRepayment>[];
      for (final doc in snap.docs) {
        list.add(await _decodeRepayment(doc));
      }
      list.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
      return list;
    }
    Query<Map<String, dynamic>> q = _repayments;
    if (debtId != null) {
      q = q.where('debtId', isEqualTo: debtId);
    }
    final snap = await _requests.read(
      () => q.orderBy('occurredAt', descending: true).limit(100).get(_server),
    );
    final list = <DebtRepayment>[];
    for (final doc in snap.docs) {
      list.add(await _decodeRepayment(doc));
    }
    return list;
  }

  @override
  Future<void> createDebt({
    required String operationId,
    required String debtId,
    required String borrowerName,
    required int amountPaise,
    required String sourceWalletId,
    required DateTime lentAt,
    String? expectedRepaymentDay,
    String note = '',
    bool reminderEnabled = false,
    int reminderTimeMinutes = 540,
  }) async {
    final name = borrowerName.trim();
    if (name.isEmpty || name.runes.length > maxBorrowerNameLength) {
      throw const LedgerFailure('Enter a valid borrower name.');
    }
    if (!isValidDebtId(debtId)) {
      throw const LedgerFailure('TrackX couldn’t identify this debt record.');
    }
    if (!isValidWalletId(sourceWalletId)) {
      throw const LedgerFailure('Select an active source wallet.');
    }
    if (amountPaise < 1 || amountPaise > maxWalletPaise) {
      throw const LedgerFailure('Enter a valid amount.');
    }
    if (expectedRepaymentDay != null &&
        parseDayKey(expectedRepaymentDay) == null) {
      throw const LedgerFailure('Choose a valid expected repayment date.');
    }
    final trimmedNote = note.trim();
    if (trimmedNote.runes.length > maxNoteLength) {
      throw const LedgerFailure('Note is too long.');
    }

    final walletRef = _user.collection('wallets').doc('current');
    final opRef = _user.collection('operations').doc(operationId);
    final entryRef = _user.collection('transactions').doc(operationId);
    final debtRef = _debts.doc(debtId);
    final utcLentAt = lentAt.toUtc();
    final occurredAt = Timestamp.fromDate(utcLentAt);
    final occurredAtMs = utcLentAt.millisecondsSinceEpoch;
    final lentYm = utcYearMonthBucket(utcLentAt);
    final ledgerNote = trimmedNote.isEmpty
        ? 'Lent to $name'
        : 'Lent to $name · $trimmedNote';
    final cappedNote = ledgerNote.runes.length > maxNoteLength
        ? String.fromCharCodes(ledgerNote.runes.take(maxNoteLength))
        : ledgerNote;

    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final existingOp = await tx.get(opRef);
        if (existingOp.exists) {
          final data = existingOp.data();
          final existingEntry = data?['entryId'];
          if (existingEntry == operationId &&
              (data?['debtId'] == debtId ||
                  data?['schemaVersion'] == e2eeSchemaVersion)) {
            return;
          }
          throw const LedgerFailure(
            'This operation ID belongs to a different request.',
          );
        }
        final walletSnap = await tx.get(walletRef);
        final isEncrypted =
            walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion;
        final keyring = isEncrypted ? _requireKeyring() : null;
        final parsedWallet = await decodeAnyFirestoreWalletBalance(
          walletSnap,
          keyring: keyring,
          codec: _codec,
        );
        final walletSnapName = parsedWallet.nameFor(sourceWalletId);
        final intent = LedgerIntent(
          operationId: operationId,
          kind: EntryKind.debt,
          walletId: sourceWalletId,
          walletNameSnapshot: walletSnapName,
          debtId: debtId,
          amountPaise: amountPaise,
          note: cappedNote,
          occurredAt: utcLentAt,
        )..validateAt(utcLentAt);

        final mutation = planLedgerMutation(
          intent,
          cashPaise: parsedWallet.cashPaise,
          digitalBalances: parsedWallet.activeDigitalBalances,
        );
        final staged = mutation.entry;
        final audit = FieldValue.serverTimestamp();

        if (isEncrypted) {
          final kr = keyring!;
          final nextBalance = WalletBalance(
            cashPaise: parsedWallet.cashPaise + mutation.cashDelta,
            digitalWallets: [
              for (final w in parsedWallet.digitalWallets)
                w.copyWith(
                  balancePaise:
                      w.balancePaise + (mutation.digitalDeltas[w.id] ?? 0),
                ),
            ],
            schemaVersion: e2eeSchemaVersion,
            revision: parsedWallet.revision + 1,
            lastOperationId: operationId,
          );
          final encWallet = await encodeEncryptedWalletFields(
            nextBalance,
            lastOperationId: operationId,
            revision: parsedWallet.revision + 1,
            keyring: kr,
            codec: _codec,
          );
          final encOp = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.ledger,
            recordType: E2eeRecordType.operation,
            docId: operationId,
            payload: {
              'kind': 'debt',
              'wallet': staged.walletId,
              'walletNameSnapshot': walletSnapName,
              'debtId': debtId,
              'amountPaise': staged.amountPaise,
              'note': staged.note,
              'occurredAtMs': occurredAtMs,
            },
            binding: 'act:create|entry:$operationId|exp:-1|res:0',
          );
          final encTx = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.ledger,
            recordType: E2eeRecordType.transaction,
            docId: operationId,
            payload: {
              'kind': 'debt',
              'wallet': staged.walletId,
              'walletNameSnapshot': walletSnapName,
              'debtId': debtId,
              'amountPaise': staged.amountPaise,
              'adjustmentDirection': 0,
              'note': staged.note,
              'occurredAtMs': occurredAtMs,
            },
            binding: 'op:$operationId|rev:0|ym:$lentYm',
          );
          final encDebt = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.debts,
            recordType: E2eeRecordType.debt,
            docId: debtId,
            payload: {
              'borrowerName': name,
              'amountLentPaise': amountPaise,
              'repaidPaise': 0,
              'sourceWalletId': staged.walletId,
              'sourceWalletNameSnapshot': walletSnapName,
              'lentAtMs': occurredAtMs,
              'expectedRepaymentDay': expectedRepaymentDay,
              'note': trimmedNote,
              'reminderEnabled': reminderEnabled,
              'reminderTimeMinutes': reminderTimeMinutes,
              'cancelled': false,
            },
            binding: 'entry:$operationId|ym:$lentYm',
          );

          tx.set(opRef, {
            ...encOp,
            'action': 'create',
            'entryId': operationId,
            'expectedRevision': -1,
            'resultRevision': 0,
            'createdAt': audit,
          });
          tx.set(entryRef, {
            ...encTx,
            'revision': 0,
            'lastOperationId': operationId,
            'occurredYm': lentYm,
            'createdAt': audit,
            'updatedAt': audit,
          });
          tx.set(debtRef, {
            ...encDebt,
            'lentYm': lentYm,
            'entryId': operationId,
            'createdAt': audit,
            'updatedAt': audit,
          });
          tx.update(walletRef, {...encWallet, 'updatedAt': audit});
        } else {
          tx.set(opRef, {
            'action': 'create',
            'entryId': operationId,
            'kind': 'debt',
            'wallet': staged.walletId,
            if (parsedWallet.schemaVersion >= 2)
              'walletNameSnapshot': walletSnapName,
            'debtId': debtId,
            'amountPaise': staged.amountPaise,
            'note': staged.note,
            'occurredAt': occurredAt,
            'expectedRevision': -1,
            'resultRevision': 0,
            'createdAt': audit,
          });
          tx.set(entryRef, {
            'kind': 'debt',
            'wallet': staged.walletId,
            if (parsedWallet.schemaVersion >= 2)
              'walletNameSnapshot': walletSnapName,
            'debtId': debtId,
            'amountPaise': staged.amountPaise,
            'adjustmentDirection': 0,
            'note': staged.note,
            'occurredAt': occurredAt,
            'updatedAt': audit,
            'createdAt': audit,
            'revision': 0,
            'lastOperationId': operationId,
            'schemaVersion': parsedWallet.schemaVersion,
          });
          tx.set(debtRef, {
            'schemaVersion': 1,
            'borrowerName': name,
            'amountLentPaise': amountPaise,
            'repaidPaise': 0,
            'sourceWalletId': staged.walletId,
            'sourceWalletNameSnapshot': walletSnapName,
            'lentAt': occurredAt,
            'expectedRepaymentDay': expectedRepaymentDay,
            'note': trimmedNote,
            'reminderEnabled': reminderEnabled,
            'reminderTimeMinutes': reminderTimeMinutes,
            'entryId': operationId,
            'cancelled': false,
            'createdAt': audit,
            'updatedAt': audit,
          });

          final walletUpdate = <String, Object?>{
            if (mutation.cashDelta != 0)
              'cashPaise': FieldValue.increment(mutation.cashDelta),
            if (mutation.digitalDelta != 0)
              'digitalPaise': FieldValue.increment(mutation.digitalDelta),
            'revision': FieldValue.increment(1),
            'lastOperationId': operationId,
            'updatedAt': audit,
          };
          if (parsedWallet.schemaVersion >= 2) {
            for (final entryDelta in mutation.digitalDeltas.entries) {
              walletUpdate['digitalWallets.${entryDelta.key}.balancePaise'] =
                  FieldValue.increment(entryDelta.value);
              walletUpdate['digitalWallets.${entryDelta.key}.updatedAt'] =
                  audit;
            }
          }
          tx.update(walletRef, walletUpdate);
        }
      }),
    );
  }

  @override
  Future<void> recordRepayment({
    required String operationId,
    required String debtId,
    required int amountPaise,
    required String receivingWalletId,
    required DateTime occurredAt,
    String note = '',
  }) async {
    if (!isValidDebtId(debtId)) {
      throw const LedgerFailure('TrackX couldn’t identify this debt record.');
    }
    if (!isValidWalletId(receivingWalletId)) {
      throw const LedgerFailure('Select an active receiving wallet.');
    }
    if (amountPaise < 1 || amountPaise > maxWalletPaise) {
      throw const LedgerFailure('Enter a valid repayment amount.');
    }
    final trimmedNote = note.trim();
    if (trimmedNote.runes.length > maxNoteLength) {
      throw const LedgerFailure('Note is too long.');
    }

    final walletRef = _user.collection('wallets').doc('current');
    final opRef = _user.collection('operations').doc(operationId);
    final entryRef = _user.collection('transactions').doc(operationId);
    final debtRef = _debts.doc(debtId);
    final repRef = _repayments.doc(operationId);
    final utcOccurredAt = occurredAt.toUtc();
    final stamp = Timestamp.fromDate(utcOccurredAt);
    final occurredAtMs = utcOccurredAt.millisecondsSinceEpoch;
    final occurredYm = utcYearMonthBucket(utcOccurredAt);

    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final existingOp = await tx.get(opRef);
        if (existingOp.exists) {
          final data = existingOp.data();
          if (data?['entryId'] == operationId &&
              (data?['debtId'] == debtId ||
                  data?['schemaVersion'] == e2eeSchemaVersion)) {
            return;
          }
          throw const LedgerFailure(
            'This operation ID belongs to a different request.',
          );
        }
        final debtSnap = await tx.get(debtRef);
        if (!debtSnap.exists) {
          throw const LedgerFailure('This debt record could not be found.');
        }
        final debt = await _decodeDebt(debtSnap);
        if (debt.cancelled) {
          throw const LedgerFailure('This debt has already been cancelled.');
        }
        if (amountPaise > debt.outstandingPaise) {
          throw const LedgerFailure(
            'Repayment amount cannot exceed the remaining outstanding debt.',
          );
        }
        final walletSnap = await tx.get(walletRef);
        final isEncrypted =
            walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion;
        final keyring = isEncrypted ? _requireKeyring() : null;
        final parsedWallet = await decodeAnyFirestoreWalletBalance(
          walletSnap,
          keyring: keyring,
          codec: _codec,
        );
        final walletSnapName = parsedWallet.nameFor(receivingWalletId);
        final ledgerNote = trimmedNote.isEmpty
            ? 'Repayment from ${debt.borrowerName}'
            : 'Repayment from ${debt.borrowerName} · $trimmedNote';
        final cappedNote = ledgerNote.runes.length > maxNoteLength
            ? String.fromCharCodes(ledgerNote.runes.take(maxNoteLength))
            : ledgerNote;

        final intent = LedgerIntent(
          operationId: operationId,
          kind: EntryKind.repayment,
          walletId: receivingWalletId,
          walletNameSnapshot: walletSnapName,
          debtId: debtId,
          amountPaise: amountPaise,
          note: cappedNote,
          occurredAt: utcOccurredAt,
        )..validateAt(utcOccurredAt);

        final mutation = planLedgerMutation(
          intent,
          cashPaise: parsedWallet.cashPaise,
          digitalBalances: parsedWallet.activeDigitalBalances,
        );
        final staged = mutation.entry;
        final audit = FieldValue.serverTimestamp();

        if (isEncrypted) {
          final kr = keyring!;
          final nextBalance = WalletBalance(
            cashPaise: parsedWallet.cashPaise + mutation.cashDelta,
            digitalWallets: [
              for (final w in parsedWallet.digitalWallets)
                w.copyWith(
                  balancePaise:
                      w.balancePaise + (mutation.digitalDeltas[w.id] ?? 0),
                ),
            ],
            schemaVersion: e2eeSchemaVersion,
            revision: parsedWallet.revision + 1,
            lastOperationId: operationId,
          );
          final encWallet = await encodeEncryptedWalletFields(
            nextBalance,
            lastOperationId: operationId,
            revision: parsedWallet.revision + 1,
            keyring: kr,
            codec: _codec,
          );
          final encOp = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.ledger,
            recordType: E2eeRecordType.operation,
            docId: operationId,
            payload: {
              'kind': 'repayment',
              'wallet': staged.walletId,
              'walletNameSnapshot': walletSnapName,
              'debtId': debtId,
              'amountPaise': staged.amountPaise,
              'note': staged.note,
              'occurredAtMs': occurredAtMs,
            },
            binding: 'act:create|entry:$operationId|exp:-1|res:0',
          );
          final encTx = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.ledger,
            recordType: E2eeRecordType.transaction,
            docId: operationId,
            payload: {
              'kind': 'repayment',
              'wallet': staged.walletId,
              'walletNameSnapshot': walletSnapName,
              'debtId': debtId,
              'amountPaise': staged.amountPaise,
              'adjustmentDirection': 0,
              'note': staged.note,
              'occurredAtMs': occurredAtMs,
            },
            binding: 'op:$operationId|rev:0|ym:$occurredYm',
          );
          final encRep = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.debts,
            recordType: E2eeRecordType.debtRepayment,
            docId: operationId,
            payload: {
              'amountPaise': amountPaise,
              'walletId': staged.walletId,
              'walletNameSnapshot': walletSnapName,
              'note': trimmedNote,
              'occurredAtMs': occurredAtMs,
              'reversed': false,
            },
            binding: 'debt:$debtId|ym:$occurredYm',
          );
          final debtRaw = debtSnap.data()!;
          final lentYm = debtRaw['lentYm'] as int;
          final encDebt = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.debts,
            recordType: E2eeRecordType.debt,
            docId: debtId,
            payload: {
              'borrowerName': debt.borrowerName,
              'amountLentPaise': debt.amountLentPaise,
              'repaidPaise': debt.repaidPaise + amountPaise,
              'sourceWalletId': debt.sourceWalletId,
              'sourceWalletNameSnapshot': debt.sourceWalletNameSnapshot,
              'lentAtMs': debt.lentAt.millisecondsSinceEpoch,
              'expectedRepaymentDay': debt.expectedRepaymentDay,
              'note': debt.note,
              'reminderEnabled': debt.reminderEnabled,
              'reminderTimeMinutes': debt.reminderTimeMinutes,
              'cancelled': debt.cancelled,
            },
            binding: 'entry:${debt.entryId}|ym:$lentYm',
          );

          tx.set(opRef, {
            ...encOp,
            'action': 'create',
            'entryId': operationId,
            'expectedRevision': -1,
            'resultRevision': 0,
            'createdAt': audit,
          });
          tx.set(entryRef, {
            ...encTx,
            'revision': 0,
            'lastOperationId': operationId,
            'occurredYm': occurredYm,
            'createdAt': audit,
            'updatedAt': audit,
          });
          tx.set(repRef, {
            ...encRep,
            'debtId': debtId,
            'occurredYm': occurredYm,
            'createdAt': audit,
            'updatedAt': audit,
          });
          tx.update(debtRef, {...encDebt, 'updatedAt': audit});
          tx.update(walletRef, {...encWallet, 'updatedAt': audit});
        } else {
          tx.set(opRef, {
            'action': 'create',
            'entryId': operationId,
            'kind': 'repayment',
            'wallet': staged.walletId,
            if (parsedWallet.schemaVersion >= 2)
              'walletNameSnapshot': walletSnapName,
            'debtId': debtId,
            'amountPaise': staged.amountPaise,
            'note': staged.note,
            'occurredAt': stamp,
            'expectedRevision': -1,
            'resultRevision': 0,
            'createdAt': audit,
          });
          tx.set(entryRef, {
            'kind': 'repayment',
            'wallet': staged.walletId,
            if (parsedWallet.schemaVersion >= 2)
              'walletNameSnapshot': walletSnapName,
            'debtId': debtId,
            'amountPaise': staged.amountPaise,
            'adjustmentDirection': 0,
            'note': staged.note,
            'occurredAt': stamp,
            'updatedAt': audit,
            'createdAt': audit,
            'revision': 0,
            'lastOperationId': operationId,
            'schemaVersion': parsedWallet.schemaVersion,
          });
          tx.set(repRef, {
            'schemaVersion': 1,
            'debtId': debtId,
            'amountPaise': amountPaise,
            'walletId': staged.walletId,
            'walletNameSnapshot': walletSnapName,
            'note': trimmedNote,
            'occurredAt': stamp,
            'reversed': false,
            'createdAt': audit,
            'updatedAt': audit,
          });
          tx.update(debtRef, {
            'repaidPaise': FieldValue.increment(amountPaise),
            'updatedAt': audit,
          });

          final walletUpdate = <String, Object?>{
            if (mutation.cashDelta != 0)
              'cashPaise': FieldValue.increment(mutation.cashDelta),
            if (mutation.digitalDelta != 0)
              'digitalPaise': FieldValue.increment(mutation.digitalDelta),
            'revision': FieldValue.increment(1),
            'lastOperationId': operationId,
            'updatedAt': audit,
          };
          if (parsedWallet.schemaVersion >= 2) {
            for (final entryDelta in mutation.digitalDeltas.entries) {
              walletUpdate['digitalWallets.${entryDelta.key}.balancePaise'] =
                  FieldValue.increment(entryDelta.value);
              walletUpdate['digitalWallets.${entryDelta.key}.updatedAt'] =
                  audit;
            }
          }
          tx.update(walletRef, walletUpdate);
        }
      }),
    );
  }

  @override
  Future<void> updateDebt({
    required String debtId,
    required String borrowerName,
    String? expectedRepaymentDay,
    required String note,
    required bool reminderEnabled,
    required int reminderTimeMinutes,
  }) async {
    final name = borrowerName.trim();
    if (name.isEmpty || name.runes.length > maxBorrowerNameLength) {
      throw const LedgerFailure('Enter a valid borrower name.');
    }
    if (expectedRepaymentDay != null &&
        parseDayKey(expectedRepaymentDay) == null) {
      throw const LedgerFailure('Choose a valid expected repayment date.');
    }
    final debtRef = _debts.doc(debtId);
    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final snap = await tx.get(debtRef);
        final raw = snap.data();
        if (!snap.exists || raw == null) {
          throw const LedgerFailure('This debt record could not be found.');
        }
        if (raw['schemaVersion'] == e2eeSchemaVersion) {
          final current = await _decodeDebt(snap);
          final kr = _requireKeyring();
          final lentYm = raw['lentYm'] as int;
          final sealed = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.debts,
            recordType: E2eeRecordType.debt,
            docId: debtId,
            payload: {
              'borrowerName': name,
              'amountLentPaise': current.amountLentPaise,
              'repaidPaise': current.repaidPaise,
              'sourceWalletId': current.sourceWalletId,
              'sourceWalletNameSnapshot': current.sourceWalletNameSnapshot,
              'lentAtMs': current.lentAt.millisecondsSinceEpoch,
              'expectedRepaymentDay': expectedRepaymentDay,
              'note': note.trim(),
              'reminderEnabled': reminderEnabled,
              'reminderTimeMinutes': reminderTimeMinutes,
              'cancelled': current.cancelled,
            },
            binding: 'entry:${current.entryId}|ym:$lentYm',
          );
          tx.update(debtRef, {
            ...sealed,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } else {
          tx.update(debtRef, {
            'borrowerName': name,
            'expectedRepaymentDay': expectedRepaymentDay,
            'note': note.trim(),
            'reminderEnabled': reminderEnabled,
            'reminderTimeMinutes': reminderTimeMinutes,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      }),
    );
  }

  @override
  Future<void> cancelDebt({
    required String operationId,
    required DebtRecord debt,
  }) async {
    if (debt.cancelled) return;
    if (debt.repaidPaise > 0) {
      throw const LedgerFailure(
        'Reverse repayments before cancelling this debt.',
      );
    }
    final ledger = FirebaseLedgerRepository(
      _user.firestore,
      _user.id,
      e2ee: e2ee,
      codec: _codec,
    );
    final originalSnap = await _requests.read(
      () => _user.collection('transactions').doc(debt.entryId).get(_server),
    );
    if (!originalSnap.exists) {
      throw const LedgerFailure('The original debt transaction was not found.');
    }
    final original = await ledger.decodeEntry(originalSnap);
    await ledger.commit(LedgerIntent.reverse(original));
  }

  Future<DebtRecord> _decodeDebt(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final d = doc.data()!;
    if (d['schemaVersion'] == e2eeSchemaVersion) {
      final kr = _requireKeyring();
      final entryId = d['entryId'] as String;
      final lentYm = d['lentYm'] as int;
      final plain = await _codec.decryptDocument(
        keyring: kr,
        domain: E2eeDomain.debts,
        recordType: E2eeRecordType.debt,
        docId: doc.id,
        data: d,
        binding: 'entry:$entryId|ym:$lentYm',
      );
      return DebtRecord(
        id: doc.id,
        borrowerName: plain['borrowerName'] as String,
        amountLentPaise: plain['amountLentPaise'] as int,
        repaidPaise: (plain['repaidPaise'] as int?) ?? 0,
        sourceWalletId: plain['sourceWalletId'] as String,
        sourceWalletNameSnapshot: plain['sourceWalletNameSnapshot'] as String?,
        lentAt: DateTime.fromMillisecondsSinceEpoch(
          plain['lentAtMs'] as int,
          isUtc: true,
        ),
        expectedRepaymentDay: plain['expectedRepaymentDay'] as String?,
        note: (plain['note'] as String?) ?? '',
        reminderEnabled: plain['reminderEnabled'] == true,
        reminderTimeMinutes: (plain['reminderTimeMinutes'] as int?) ?? 540,
        entryId: entryId,
        cancelled: plain['cancelled'] == true,
        createdAt: (d['createdAt'] as Timestamp?)?.toDate().toUtc(),
        updatedAt: (d['updatedAt'] as Timestamp?)?.toDate().toUtc(),
      );
    }
    return DebtRecord(
      id: doc.id,
      borrowerName: d['borrowerName'] as String,
      amountLentPaise: d['amountLentPaise'] as int,
      repaidPaise: (d['repaidPaise'] as int?) ?? 0,
      sourceWalletId: d['sourceWalletId'] as String,
      sourceWalletNameSnapshot: d['sourceWalletNameSnapshot'] as String?,
      lentAt: (d['lentAt'] as Timestamp).toDate().toUtc(),
      expectedRepaymentDay: d['expectedRepaymentDay'] as String?,
      note: (d['note'] as String?) ?? '',
      reminderEnabled: d['reminderEnabled'] == true,
      reminderTimeMinutes: (d['reminderTimeMinutes'] as int?) ?? 540,
      entryId: d['entryId'] as String,
      cancelled: d['cancelled'] == true,
      createdAt: (d['createdAt'] as Timestamp?)?.toDate().toUtc(),
      updatedAt: (d['updatedAt'] as Timestamp?)?.toDate().toUtc(),
    );
  }

  Future<DebtRepayment> _decodeRepayment(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final d = doc.data()!;
    if (d['schemaVersion'] == e2eeSchemaVersion) {
      final kr = _requireKeyring();
      final debtId = d['debtId'] as String;
      final ym = d['occurredYm'] as int;
      final plain = await _codec.decryptDocument(
        keyring: kr,
        domain: E2eeDomain.debts,
        recordType: E2eeRecordType.debtRepayment,
        docId: doc.id,
        data: d,
        binding: 'debt:$debtId|ym:$ym',
      );
      return DebtRepayment(
        id: doc.id,
        debtId: debtId,
        amountPaise: plain['amountPaise'] as int,
        walletId: plain['walletId'] as String,
        walletNameSnapshot: plain['walletNameSnapshot'] as String?,
        note: (plain['note'] as String?) ?? '',
        occurredAt: DateTime.fromMillisecondsSinceEpoch(
          plain['occurredAtMs'] as int,
          isUtc: true,
        ),
        reversed: plain['reversed'] == true,
      );
    }
    return DebtRepayment(
      id: doc.id,
      debtId: d['debtId'] as String,
      amountPaise: d['amountPaise'] as int,
      walletId: d['walletId'] as String,
      walletNameSnapshot: d['walletNameSnapshot'] as String?,
      note: (d['note'] as String?) ?? '',
      occurredAt: (d['occurredAt'] as Timestamp).toDate().toUtc(),
      reversed: d['reversed'] == true,
    );
  }
}
