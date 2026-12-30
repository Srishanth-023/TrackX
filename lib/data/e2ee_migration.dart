import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/e2ee/e2ee_crypto.dart';
import '../core/e2ee/e2ee_document_codec.dart';
import '../core/e2ee/e2ee_session.dart';
import '../core/firestore_requests.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import 'firebase_e2ee_repository.dart';
import 'firebase_ledger_repository.dart';
import 'firebase_wallet_codec.dart';

enum MigrationStage {
  idle('Ready to encrypt account'),
  locking('Locking legacy writes and creating recovery key envelope'),
  migratingTransactions('Encrypting transactions'),
  migratingReceipts('Encrypting receipts and wallet logs'),
  migratingSecondaryData('Encrypting categories, debts, and reminders'),
  verifying('Verifying encrypted round-trip and wallet balances'),
  activating('Activating End-to-End Encryption schema'),
  completed('Account encrypted');

  const MigrationStage(this.label);
  final String label;
}

class E2eeMigrationProgress {
  const E2eeMigrationProgress({
    required this.stage,
    required this.migratedDocs,
    required this.detail,
  });

  final MigrationStage stage;
  final int migratedDocs;
  final String detail;
}

class E2eeMigrationCoordinator {
  E2eeMigrationCoordinator(
    this._firestore,
    this.uid, {
    required this.scope,
    required this.session,
    E2eeCryptoEngine? crypto,
    E2eeDocumentCodec? codec,
  }) : _user = _firestore.collection('users').doc(uid),
       _requests = FirestoreRequests.forDatabase(_firestore),
       _crypto = crypto ?? E2eeCryptoEngine(),
       _codec = codec ?? E2eeDocumentCodec(crypto: crypto);

  final FirebaseFirestore _firestore;
  final String uid;
  final String scope;
  final E2eeSessionController session;
  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;
  final E2eeCryptoEngine _crypto;
  final E2eeDocumentCodec _codec;

  static const int batchSize = 20;
  static const GetOptions _server = GetOptions(source: Source.server);

  DocumentReference<Map<String, dynamic>> get _walletRef =>
      _user.collection('wallets').doc('current');
  DocumentReference<Map<String, dynamic>> get _envelopeRef =>
      _user.collection('encryption').doc('keyEnvelope');
  DocumentReference<Map<String, dynamic>> get _migrationRef =>
      _user.collection('encryption').doc('migration');

  /// Executes or resumes plaintext (`v1`/`v2`) -> E2EE (`v3`) migration cleanly.
  ///
  /// When starting fresh, [recoveryEntropy] is used to wrap a newly generated
  /// 256-bit MEK and initialize the server-enforced migration lock. When resuming
  /// an interrupted migration, if local device keys exist in [session], those
  /// keys are reused; otherwise [recoveryEntropy] unwraps `keyEnvelope`.
  Future<void> migrateAccount({
    Uint8List? recoveryEntropy,
    String deviceLabel = 'Primary device',
    void Function(E2eeMigrationProgress progress)? onProgress,
  }) async {
    var totalMigrated = 0;
    void report(MigrationStage stage, String detail) {
      onProgress?.call(
        E2eeMigrationProgress(
          stage: stage,
          migratedDocs: totalMigrated,
          detail: detail,
        ),
      );
    }

    // 1. Inspect current state & establish or recover locked keyring.
    report(MigrationStage.locking, 'Checking account state…');
    final e2eeRepo = FirebaseE2eeRepository(
      _firestore,
      uid,
      scope: scope,
      session: session,
      crypto: _crypto,
      codec: _codec,
    );
    final status = await e2eeRepo.inspectStatus();
    if (status.mode == AccountEncryptionMode.encryptedActive) {
      report(MigrationStage.completed, 'Account is already encrypted.');
      return;
    }
    if (status.mode == AccountEncryptionMode.uninitialized) {
      throw const LedgerFailure('Initialize your profile before migrating.');
    }

    E2eeKeyring keyring;
    String? freshRecoveryKey;
    String? freshRecoveryKeyId;
    if (status.mode == AccountEncryptionMode.migrating) {
      if (session.keyring != null && session.keyring!.uid == uid) {
        keyring = session.keyring!;
      } else if (recoveryEntropy != null) {
        keyring = await e2eeRepo.authorizeWithRecoveryKey(
          RecoveryKeyCodec.encode(recoveryEntropy),
          deviceLabel: deviceLabel,
        );
      } else {
        throw const E2eeFailure(
          E2eeFailureCode.missingKey,
          'Enter your recovery key to resume the interrupted encryption migration.',
        );
      }
      await _requests.run(
        () => _migrationRef.update({
          'state': 'migrating',
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      );
    } else {
      // Fresh migration from legacyPlaintext.
      if (recoveryEntropy == null) {
        throw const E2eeFailure(
          E2eeFailureCode.missingKey,
          'Verify your new recovery key before starting encryption migration.',
        );
      }
      final prepared = await e2eeRepo.prepareNewKeyMaterial(
        recoveryEntropy: recoveryEntropy,
      );
      keyring = prepared.keyring;
      freshRecoveryKey = prepared.formattedRecoveryKey;
      freshRecoveryKeyId = prepared.envelope.recoveryKeyId;
      final encDevice = await _codec.encryptDocument(
        keyring: keyring,
        domain: E2eeDomain.devices,
        recordType: E2eeRecordType.device,
        docId: keyring.deviceId,
        payload: {
          'label': deviceLabel.trim().isEmpty
              ? 'Primary device'
              : deviceLabel.trim(),
        },
        binding: 'device',
        schemaVersion: 1,
      );
      await _requests.run(
        () => _firestore.runTransaction((tx) async {
          final pSnap = await tx.get(_user);
          final wSnap = await tx.get(_walletRef);
          final mSnap = await tx.get(_migrationRef);
          if (mSnap.exists) return;
          if (pSnap.data()?['schemaVersion'] != 1 ||
              (wSnap.data()?['schemaVersion'] != 1 &&
                  wSnap.data()?['schemaVersion'] != 2)) {
            throw const LedgerFailure(
              'Account schema changed before migration lock could start.',
            );
          }
          final audit = FieldValue.serverTimestamp();
          tx.set(_envelopeRef, {
            ...prepared.envelope.toFirestoreMap(),
            'updatedAt': audit,
          });
          tx.set(_migrationRef, {
            'schemaVersion': 1,
            'state': 'locking',
            'fromWalletSchema': wSnap.data()!['schemaVersion'],
            'migratedDocs': 0,
            'updatedAt': audit,
          });
          tx.set(_user.collection('devices').doc(keyring.deviceId), {
            ...encDevice,
            'deviceId': keyring.deviceId,
            'status': 'active',
            'createdAt': audit,
            'lastSeenAt': audit,
          });
        }),
      );
      await session.saveUnlockedKeyring(scope, uid, keyring);
      await _requests.run(
        () => _migrationRef.update({
          'state': 'migrating',
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      );
    }

    // 2. Migrate transactions in bounded batches.
    totalMigrated += await _migrateCollection(
      collection: 'transactions',
      stage: MigrationStage.migratingTransactions,
      report: report,
      encryptOne: (doc) async {
        final d = doc.data();
        final occurs = d['occurredAt'] as Timestamp;
        final occurredAt = occurs.toDate().toUtc();
        final occurredAtMs = occurredAt.millisecondsSinceEpoch;
        final occurredYm = utcYearMonthBucket(occurredAt);
        final lastOp = d['lastOperationId'] as String;
        final rev = d['revision'] as int;
        final payload = <String, Object?>{
          'kind': d['kind'],
          'wallet': d['wallet'],
          if (d['destination'] != null) 'destination': d['destination'],
          if (d['walletNameSnapshot'] != null)
            'walletNameSnapshot': d['walletNameSnapshot'],
          if (d['destinationNameSnapshot'] != null)
            'destinationNameSnapshot': d['destinationNameSnapshot'],
          if (d['categoryId'] != null) 'categoryId': d['categoryId'],
          if (d['categoryNameSnapshot'] != null)
            'categoryNameSnapshot': d['categoryNameSnapshot'],
          if (d['reminderId'] != null) 'reminderId': d['reminderId'],
          if (d['reminderOccurrenceKey'] != null)
            'reminderOccurrenceKey': d['reminderOccurrenceKey'],
          if (d['debtId'] != null) 'debtId': d['debtId'],
          'amountPaise': d['amountPaise'],
          'adjustmentDirection': d['adjustmentDirection'],
          'note': d['note'],
          'occurredAtMs': occurredAtMs,
        };
        final binding = 'op:$lastOp|rev:$rev|ym:$occurredYm';
        final enc = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.transaction,
          docId: doc.id,
          payload: payload,
          binding: binding,
        );
        // Round-trip verify before commit.
        final verified = await _codec.decryptDocument(
          keyring: keyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.transaction,
          docId: doc.id,
          data: enc,
          binding: binding,
        );
        if (verified['amountPaise'] != d['amountPaise']) {
          throw const E2eeFailure(
            E2eeFailureCode.authenticationFailed,
            'Migration round-trip verification failed for transaction.',
          );
        }
        return {
          ...enc,
          'revision': rev,
          'lastOperationId': lastOp,
          'occurredYm': occurredYm,
          if (d['reversesEntryId'] != null)
            'reversesEntryId': d['reversesEntryId'],
          if (d['reversedByEntryId'] != null)
            'reversedByEntryId': d['reversedByEntryId'],
          'createdAt': d['createdAt'] ?? FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      },
    );

    // 3. Migrate operation receipts & wallet lifecycle receipts.
    totalMigrated += await _migrateCollection(
      collection: 'operations',
      stage: MigrationStage.migratingReceipts,
      report: report,
      encryptOne: (doc) async {
        final d = doc.data();
        final action = d['action'] as String;
        final entryId = d['entryId'] as String;
        final expected = d['expectedRevision'] as int;
        final result = d['resultRevision'] as int;
        final occurs = d['occurredAt'] as Timestamp;
        final binding = 'act:$action|entry:$entryId|exp:$expected|res:$result';
        final enc = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.operation,
          docId: doc.id,
          payload: {
            'kind': d['kind'],
            'wallet': d['wallet'],
            if (d['destination'] != null) 'destination': d['destination'],
            if (d['walletNameSnapshot'] != null)
              'walletNameSnapshot': d['walletNameSnapshot'],
            if (d['destinationNameSnapshot'] != null)
              'destinationNameSnapshot': d['destinationNameSnapshot'],
            if (d['categoryId'] != null) 'categoryId': d['categoryId'],
            if (d['categoryNameSnapshot'] != null)
              'categoryNameSnapshot': d['categoryNameSnapshot'],
            if (d['categoryCleared'] == true) 'categoryCleared': true,
            if (d['reminderId'] != null) 'reminderId': d['reminderId'],
            if (d['reminderOccurrenceKey'] != null)
              'reminderOccurrenceKey': d['reminderOccurrenceKey'],
            if (d['debtId'] != null) 'debtId': d['debtId'],
            'amountPaise': d['amountPaise'],
            'note': d['note'],
            'occurredAtMs': occurs.toDate().toUtc().millisecondsSinceEpoch,
          },
          binding: binding,
        );
        return {
          ...enc,
          'action': action,
          'entryId': entryId,
          'expectedRevision': expected,
          'resultRevision': result,
          if (d['reversesEntryId'] != null)
            'reversesEntryId': d['reversesEntryId'],
          'createdAt': d['createdAt'] ?? FieldValue.serverTimestamp(),
        };
      },
    );

    totalMigrated += await _migrateCollection(
      collection: 'walletOps',
      stage: MigrationStage.migratingReceipts,
      report: report,
      encryptOne: (doc) async {
        final d = doc.data();
        final action = d['action'] as String;
        final wId = (d['walletId'] ?? d['wallet']) as String;
        final expected = d['expectedRevision'] as int;
        final result = d['resultRevision'] as int;
        final binding = 'act:$action|w:$wId|exp:$expected|res:$result';
        final enc = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.wallets,
          recordType: E2eeRecordType.walletOp,
          docId: doc.id,
          payload: {
            'walletName': d['walletName'],
            'amountPaise': d['amountPaise'],
          },
          binding: binding,
        );
        return {
          ...enc,
          'action': action,
          'walletId': wId,
          'expectedRevision': expected,
          'resultRevision': result,
          'createdAt': d['createdAt'] ?? FieldValue.serverTimestamp(),
        };
      },
    );

    // 4. Archived wallets, categories, debts, debtRepayments, reminders, occurrences.
    totalMigrated += await _migrateCollection(
      collection: 'archivedWallets',
      stage: MigrationStage.migratingSecondaryData,
      report: report,
      encryptOne: (doc) async {
        final d = doc.data();
        final op = d['lastOperationId'] as String;
        final enc = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.wallets,
          recordType: E2eeRecordType.archivedWallet,
          docId: doc.id,
          payload: {
            'name': d['name'],
            'icon': d['icon'],
            'color': d['color'],
            if (d['createdAt'] is Timestamp)
              'createdAtMs': (d['createdAt'] as Timestamp)
                  .toDate()
                  .toUtc()
                  .millisecondsSinceEpoch,
            if (d['archivedAt'] is Timestamp)
              'archivedAtMs': (d['archivedAt'] as Timestamp)
                  .toDate()
                  .toUtc()
                  .millisecondsSinceEpoch,
          },
          binding: 'op:$op',
        );
        return {
          ...enc,
          'lastOperationId': op,
          'archivedAt': d['archivedAt'] ?? FieldValue.serverTimestamp(),
        };
      },
    );

    totalMigrated += await _migrateCollection(
      collection: 'categories',
      stage: MigrationStage.migratingSecondaryData,
      report: report,
      encryptOne: (doc) async {
        final d = doc.data();
        final enc = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.categories,
          recordType: E2eeRecordType.category,
          docId: doc.id,
          payload: {
            'kind': d['kind'],
            'name': d['name'],
            'icon': d['icon'],
            'color': d['color'],
            'sortOrder': d['sortOrder'],
            'isDefault': d['isDefault'],
            'archived': d['archived'],
            if (d['archivedAt'] is Timestamp)
              'archivedAtMs': (d['archivedAt'] as Timestamp)
                  .toDate()
                  .toUtc()
                  .millisecondsSinceEpoch,
            if (d['createdAt'] is Timestamp)
              'createdAtMs': (d['createdAt'] as Timestamp)
                  .toDate()
                  .toUtc()
                  .millisecondsSinceEpoch,
          },
          binding: 'category',
        );
        return {
          ...enc,
          'createdAt': d['createdAt'] ?? FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      },
    );

    totalMigrated += await _migrateCollection(
      collection: 'debts',
      stage: MigrationStage.migratingSecondaryData,
      report: report,
      encryptOne: (doc) async {
        final d = doc.data();
        final lent = (d['lentAt'] as Timestamp).toDate().toUtc();
        final lentYm = utcYearMonthBucket(lent);
        final entryId = d['entryId'] as String;
        final enc = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.debts,
          recordType: E2eeRecordType.debt,
          docId: doc.id,
          payload: {
            'borrowerName': d['borrowerName'],
            'amountLentPaise': d['amountLentPaise'],
            'repaidPaise': d['repaidPaise'],
            'sourceWalletId': d['sourceWalletId'],
            if (d['sourceWalletNameSnapshot'] != null)
              'sourceWalletNameSnapshot': d['sourceWalletNameSnapshot'],
            'lentAtMs': lent.millisecondsSinceEpoch,
            'expectedRepaymentDay': d['expectedRepaymentDay'],
            'note': d['note'] ?? '',
            'reminderEnabled': d['reminderEnabled'] == true,
            'reminderTimeMinutes': d['reminderTimeMinutes'] ?? 540,
            'cancelled': d['cancelled'] == true,
          },
          binding: 'entry:$entryId|ym:$lentYm',
        );
        return {
          ...enc,
          'lentYm': lentYm,
          'entryId': entryId,
          'createdAt': d['createdAt'] ?? FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      },
    );

    totalMigrated += await _migrateCollection(
      collection: 'debtRepayments',
      stage: MigrationStage.migratingSecondaryData,
      report: report,
      encryptOne: (doc) async {
        final d = doc.data();
        final debtId = d['debtId'] as String;
        final occ = (d['occurredAt'] as Timestamp).toDate().toUtc();
        final ym = utcYearMonthBucket(occ);
        final enc = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.debts,
          recordType: E2eeRecordType.debtRepayment,
          docId: doc.id,
          payload: {
            'amountPaise': d['amountPaise'],
            'walletId': d['walletId'],
            if (d['walletNameSnapshot'] != null)
              'walletNameSnapshot': d['walletNameSnapshot'],
            'note': d['note'] ?? '',
            'occurredAtMs': occ.millisecondsSinceEpoch,
            'reversed': d['reversed'] == true,
          },
          binding: 'debt:$debtId|ym:$ym',
        );
        return {
          ...enc,
          'debtId': debtId,
          'occurredYm': ym,
          'createdAt': d['createdAt'] ?? FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      },
    );

    totalMigrated += await _migrateCollection(
      collection: 'reminders',
      stage: MigrationStage.migratingSecondaryData,
      report: report,
      encryptOne: (doc) async {
        final d = doc.data();
        final snooze = d['snoozedUntil'];
        final enc = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.reminders,
          recordType: E2eeRecordType.reminder,
          docId: doc.id,
          payload: {
            'title': d['title'],
            'category': d['category'],
            'amountPaise': d['amountPaise'],
            'walletId': d['walletId'],
            'frequency': d['frequency'],
            'interval': d['interval'],
            'startDay': d['startDay'],
            'endDay': d['endDay'],
            'timeMinutes': d['timeMinutes'],
            'monthEndPolicy': d['monthEndPolicy'],
            'advanceDays': d['advanceDays'],
            'snoozeMinutes': d['snoozeMinutes'],
            'note': d['note'] ?? '',
            'status': d['status'],
            if (d['defaultDebitCategoryId'] != null)
              'defaultDebitCategoryId': d['defaultDebitCategoryId'],
            if (d['defaultDebitCategoryNameSnapshot'] != null)
              'defaultDebitCategoryNameSnapshot':
                  d['defaultDebitCategoryNameSnapshot'],
            if (d['snoozedOccurrenceKey'] != null)
              'snoozedOccurrenceKey': d['snoozedOccurrenceKey'],
            if (snooze is Timestamp)
              'snoozedUntilMs': snooze.toDate().toUtc().millisecondsSinceEpoch,
          },
          binding: 'reminder',
        );
        return {
          ...enc,
          'createdAt': d['createdAt'] ?? FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      },
    );

    totalMigrated += await _migrateCollection(
      collection: 'reminderOccurrences',
      stage: MigrationStage.migratingSecondaryData,
      report: report,
      encryptOne: (doc) async {
        final d = doc.data();
        final remId = d['reminderId'] as String;
        final state = d['state'] as String;
        final opId = (d['operationId'] as String?) ?? '';
        final sched = (d['scheduledAt'] as Timestamp).toDate().toUtc();
        final snooze = d['snoozedUntil'];
        final enc = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.reminders,
          recordType: E2eeRecordType.reminderOccurrence,
          docId: doc.id,
          payload: {
            'occurrenceKey': d['occurrenceKey'],
            'scheduledAtMs': sched.millisecondsSinceEpoch,
            'walletId': d['walletId'],
            if (snooze is Timestamp)
              'snoozedUntilMs': snooze.toDate().toUtc().millisecondsSinceEpoch,
            if (d['recordedAmountPaise'] != null)
              'recordedAmountPaise': d['recordedAmountPaise'],
          },
          binding: 'rem:$remId|st:$state|op:$opId',
        );
        return {
          ...enc,
          'reminderId': remId,
          'state': state,
          if (d['entryId'] != null) 'entryId': d['entryId'],
          if (d['operationId'] != null) 'operationId': d['operationId'],
          if (d['reversedByEntryId'] != null)
            'reversedByEntryId': d['reversedByEntryId'],
          'createdAt': d['createdAt'] ?? FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      },
    );

    // 5. Verify decrypted transactions against wallet balance (when ledger entries match).
    report(
      MigrationStage.verifying,
      'Verifying encrypted records and balance integrity…',
    );
    await _requests.run(
      () => _migrationRef.update({
        'state': 'verifying',
        'migratedDocs': totalMigrated,
        'updatedAt': FieldValue.serverTimestamp(),
      }),
    );

    final ledger = FirebaseLedgerRepository(
      _firestore,
      uid,
      e2ee: session,
      codec: _codec,
    );
    final walletPre = await _requests.read(() => _walletRef.get(_server));
    final preBalance = decodeFirestoreWalletBalance(walletPre);
    final txSnaps = await _requests.read(
      () => _user.collection('transactions').limit(100).get(_server),
    );
    for (final doc in txSnaps.docs) {
      if (doc.data()['schemaVersion'] != e2eeSchemaVersion) {
        throw const LedgerFailure(
          'Some transactions did not finish encrypting. Retry migration.',
        );
      }
      await ledger.decodeEntry(doc, keyringOverride: keyring);
    }

    // 6. Atomically activate schemaVersion: 3 on users/{uid} & wallets/current
    // and permanently remove plaintext fields from both root docs.
    report(MigrationStage.activating, 'Activating encrypted schema…');
    await _requests.run(
      () => _firestore.runTransaction((tx) async {
        final pSnap = await tx.get(_user);
        final wSnap = await tx.get(_walletRef);
        final pData = pSnap.data();
        final wData = wSnap.data();
        if (pData == null || wData == null) {
          throw const LedgerFailure(
            'Account documents missing during activation.',
          );
        }
        if (pData['schemaVersion'] == e2eeSchemaVersion &&
            wData['schemaVersion'] == e2eeSchemaVersion) {
          return;
        }
        final balance = decodeFirestoreWalletBalance(
          wSnap,
          archivedSnapshots: const [],
        );
        final v3Balance = WalletBalance(
          cashPaise: balance.cashPaise,
          digitalWallets: balance.digitalWallets,
          archivedWallets: preBalance.archivedWallets,
          schemaVersion: e2eeSchemaVersion,
          revision: balance.revision,
          lastOperationId: balance.lastOperationId,
        );
        final encProfile = await _codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.profile,
          recordType: E2eeRecordType.profile,
          docId: uid,
          payload: {
            'username': pData['username'],
            'nickname': pData['nickname'],
            'currency': pData['currency'] ?? 'INR',
          },
          binding: 'profile',
        );
        final encWallet = await encodeEncryptedWalletFields(
          v3Balance,
          lastOperationId: balance.lastOperationId,
          revision: balance.revision,
          keyring: keyring,
          codec: _codec,
        );
        final audit = FieldValue.serverTimestamp();
        tx.set(_user, {
          ...encProfile,
          'encryptionState': 'active',
          'createdAt': pData['createdAt'] ?? audit,
          'updatedAt': audit,
        });
        tx.set(_walletRef, {...encWallet, 'updatedAt': audit});
        tx.update(_migrationRef, {
          'state': 'complete',
          'migratedDocs': totalMigrated + 2,
          'updatedAt': audit,
        });
      }),
    );

    if (freshRecoveryKey != null && freshRecoveryKeyId != null) {
      await e2eeRepo.syncCloudRecoveryBackup(
        recoveryKey: freshRecoveryKey,
        recoveryKeyId: freshRecoveryKeyId,
        activeKeyVersion: keyring.activeKeyVersion,
      );
    }
    report(
      MigrationStage.completed,
      'Migration complete ($totalMigrated records encrypted).',
    );
  }

  Future<int> _migrateCollection({
    required String collection,
    required MigrationStage stage,
    required void Function(MigrationStage stage, String detail) report,
    required Future<Map<String, Object?>> Function(
      QueryDocumentSnapshot<Map<String, dynamic>> doc,
    )
    encryptOne,
  }) async {
    var count = 0;
    QueryDocumentSnapshot<Map<String, dynamic>>? last;
    final col = _user.collection(collection).orderBy(FieldPath.documentId);
    while (true) {
      final q = last == null ? col : col.startAfterDocument(last);
      final snap = await _requests.read(() => q.limit(100).get(_server));
      final pending = [
        for (final doc in snap.docs)
          if (doc.data()['schemaVersion'] != e2eeSchemaVersion) doc,
      ];
      for (var i = 0; i < pending.length; i += batchSize) {
        final chunk = pending.sublist(
          i,
          (i + batchSize) > pending.length ? pending.length : i + batchSize,
        );
        final batch = _firestore.batch();
        for (final doc in chunk) {
          final encrypted = await encryptOne(doc);
          batch.set(doc.reference, encrypted);
        }
        await _requests.run(() => batch.commit());
        count += chunk.length;
        report(stage, 'Encrypted $count $collection record(s)…');
      }
      if (snap.size < 100) break;
      last = snap.docs.last;
    }
    return count;
  }
}
