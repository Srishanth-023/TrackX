import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/firestore_requests.dart';
import '../features/debts/debts.dart';
import '../features/ledger/ledger.dart';
import '../features/reminders/reminders.dart';
import '../features/wallets/wallets.dart';
import 'firebase_ledger_repository.dart';
import 'firebase_wallet_codec.dart';

class FirebaseDebtRepository implements DebtRepository {
  FirebaseDebtRepository(FirebaseFirestore firestore, String uid)
    : _user = firestore.collection('users').doc(uid),
      _requests = FirestoreRequests.forDatabase(firestore);

  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;

  CollectionReference<Map<String, dynamic>> get _debts =>
      _user.collection('debts');

  CollectionReference<Map<String, dynamic>> get _repayments =>
      _user.collection('debtRepayments');

  @override
  Future<List<DebtRecord>> fetchDebts() async {
    final snap = await _requests.read(
      () => _debts
          .orderBy('lentAt', descending: true)
          .limit(100)
          .get(const GetOptions(source: Source.server)),
    );
    return snap.docs.map(_decodeDebt).toList(growable: false);
  }

  @override
  Future<List<DebtRepayment>> fetchRepayments({String? debtId}) async {
    Query<Map<String, dynamic>> q = _repayments;
    if (debtId != null) {
      q = q.where('debtId', isEqualTo: debtId);
    }
    final snap = await _requests.read(
      () => q
          .orderBy('occurredAt', descending: true)
          .limit(100)
          .get(const GetOptions(source: Source.server)),
    );
    return snap.docs.map(_decodeRepayment).toList(growable: false);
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
    final occurredAt = Timestamp.fromDate(lentAt.toUtc());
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
          if (data?['entryId'] == operationId && data?['debtId'] == debtId) {
            return;
          }
          throw const LedgerFailure(
            'This operation ID belongs to a different request.',
          );
        }
        final walletSnap = await tx.get(walletRef);
        final parsedWallet = decodeFirestoreWalletBalance(walletSnap);
        final intent = LedgerIntent(
          operationId: operationId,
          kind: EntryKind.debt,
          walletId: sourceWalletId,
          walletNameSnapshot: parsedWallet.nameFor(sourceWalletId),
          debtId: debtId,
          amountPaise: amountPaise,
          note: cappedNote,
          occurredAt: lentAt,
        )..validateAt(lentAt);

        final mutation = planLedgerMutation(
          intent,
          cashPaise: parsedWallet.cashPaise,
          digitalBalances: parsedWallet.activeDigitalBalances,
        );
        final staged = mutation.entry;
        final audit = FieldValue.serverTimestamp();
        final walletSnapName = parsedWallet.nameFor(sourceWalletId);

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
          'serverCreatedAt': audit,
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
            walletUpdate['digitalWallets.${entryDelta.key}.updatedAt'] = audit;
          }
        }
        tx.update(walletRef, walletUpdate);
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
    final stamp = Timestamp.fromDate(occurredAt.toUtc());

    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final existingOp = await tx.get(opRef);
        if (existingOp.exists) {
          final data = existingOp.data();
          if (data?['entryId'] == operationId && data?['debtId'] == debtId) {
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
        final debt = _decodeDebt(debtSnap);
        if (debt.cancelled) {
          throw const LedgerFailure('This debt has already been cancelled.');
        }
        if (amountPaise > debt.outstandingPaise) {
          throw const LedgerFailure(
            'Repayment amount cannot exceed the remaining outstanding debt.',
          );
        }
        final walletSnap = await tx.get(walletRef);
        final parsedWallet = decodeFirestoreWalletBalance(walletSnap);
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
          occurredAt: occurredAt,
        )..validateAt(occurredAt);

        final mutation = planLedgerMutation(
          intent,
          cashPaise: parsedWallet.cashPaise,
          digitalBalances: parsedWallet.activeDigitalBalances,
        );
        final staged = mutation.entry;
        final audit = FieldValue.serverTimestamp();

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
          'serverCreatedAt': audit,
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
            walletUpdate['digitalWallets.${entryDelta.key}.updatedAt'] = audit;
          }
        }
        tx.update(walletRef, walletUpdate);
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
    await _requests.run(
      () => _debts.doc(debtId).update({
        'borrowerName': name,
        'expectedRepaymentDay': expectedRepaymentDay,
        'note': note.trim(),
        'reminderEnabled': reminderEnabled,
        'reminderTimeMinutes': reminderTimeMinutes,
        'updatedAt': FieldValue.serverTimestamp(),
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
    final ledger = FirebaseLedgerRepository(_user.firestore, _user.id);
    final originalSnap = await _requests.read(
      () => _user
          .collection('transactions')
          .doc(debt.entryId)
          .get(const GetOptions(source: Source.server)),
    );
    if (!originalSnap.exists) {
      throw const LedgerFailure('The original debt transaction was not found.');
    }
    final d = originalSnap.data()!;
    final original = LedgerEntry(
      id: originalSnap.id,
      kind: EntryKind.debt,
      walletId: d['wallet'] as String,
      walletNameSnapshot: d['walletNameSnapshot'] as String?,
      debtId: debt.id,
      amountPaise: d['amountPaise'] as int,
      note: (d['note'] as String?) ?? '',
      occurredAt: (d['occurredAt'] as Timestamp).toDate().toUtc(),
      revision: (d['revision'] as int?) ?? 0,
      adjustmentDirection: 0,
      reversedByEntryId: d['reversedByEntryId'] as String?,
    );
    await ledger.commit(LedgerIntent.reverse(original));
  }

  DebtRecord _decodeDebt(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data()!;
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

  DebtRepayment _decodeRepayment(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data()!;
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
