import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/e2ee/e2ee_crypto.dart';
import '../core/e2ee/e2ee_document_codec.dart';
import '../core/e2ee/e2ee_session.dart';
import '../core/firestore_requests.dart';
import '../features/ledger/ledger.dart';
import '../features/reminders/reminders.dart';
import '../features/wallets/wallets.dart';

class FirebaseReminderRepository implements ReminderRepository {
  FirebaseReminderRepository(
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

  CollectionReference<Map<String, dynamic>> get _reminders =>
      _user.collection('reminders');

  CollectionReference<Map<String, dynamic>> get _occurrences =>
      _user.collection('reminderOccurrences');

  E2eeKeyring _requireKeyring() {
    final keyring = e2ee?.keyring;
    if (keyring == null || keyring.isDisposed || keyring.uid != _user.id) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Unlock encryption keys to access recurring reminders.',
      );
    }
    return keyring;
  }

  Future<bool> _isEncryptedAccount() async {
    final wallet = await _requests.read(
      () => _user.collection('wallets').doc('current').get(_server),
    );
    return wallet.data()?['schemaVersion'] == e2eeSchemaVersion;
  }

  @override
  Future<List<FinancialReminder>> fetchReminders() async {
    final snap = await _requests.read(
      () => _reminders
          .orderBy('createdAt', descending: true)
          .limit(100)
          .get(_server),
    );
    final list = <FinancialReminder>[];
    for (final doc in snap.docs) {
      list.add(await _decodeReminder(doc));
    }
    return list;
  }

  @override
  Future<List<ReminderOccurrenceRecord>> fetchOccurrences({
    String? reminderId,
  }) async {
    if (await _isEncryptedAccount()) {
      Query<Map<String, dynamic>> q = _occurrences;
      if (reminderId != null) {
        q = q.where('reminderId', isEqualTo: reminderId);
      }
      final snap = await _requests.read(
        () => q.orderBy('createdAt', descending: true).limit(100).get(_server),
      );
      final list = <ReminderOccurrenceRecord>[];
      for (final doc in snap.docs) {
        list.add(await _decodeOccurrence(doc));
      }
      list.sort((a, b) => b.scheduledAt.compareTo(a.scheduledAt));
      return list;
    }
    Query<Map<String, dynamic>> q = _occurrences;
    if (reminderId != null) {
      q = q.where('reminderId', isEqualTo: reminderId);
    }
    final snap = await _requests.read(
      () => q.orderBy('scheduledAt', descending: true).limit(100).get(_server),
    );
    final list = <ReminderOccurrenceRecord>[];
    for (final doc in snap.docs) {
      list.add(await _decodeOccurrence(doc));
    }
    return list;
  }

  @override
  Future<void> saveReminder(FinancialReminder reminder) async {
    if (!isValidReminderId(reminder.id)) {
      throw const LedgerFailure('TrackX couldn’t identify this reminder.');
    }
    final title = reminder.title.trim();
    if (title.isEmpty || title.runes.length > maxReminderTitleLength) {
      throw const LedgerFailure('Enter a valid reminder title.');
    }
    if (!isValidWalletId(reminder.walletId)) {
      throw const LedgerFailure('Select a valid wallet.');
    }
    if (reminder.amountPaise < 1 || reminder.amountPaise > maxWalletPaise) {
      throw const LedgerFailure('Enter a valid expected amount.');
    }
    final ref = _reminders.doc(reminder.id);
    final walletRef = _user.collection('wallets').doc('current');
    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final existing = await tx.get(ref);
        final walletSnap = await tx.get(walletRef);
        final isEncrypted =
            walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion ||
            existing.data()?['schemaVersion'] == e2eeSchemaVersion;
        final audit = FieldValue.serverTimestamp();
        if (isEncrypted) {
          final kr = _requireKeyring();
          final sealed = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.reminders,
            recordType: E2eeRecordType.reminder,
            docId: reminder.id,
            payload: {
              'title': title,
              'category': reminder.category.name,
              'amountPaise': reminder.amountPaise,
              'walletId': reminder.walletId,
              'frequency': reminder.frequency.storageName,
              'interval': reminder.interval,
              'startDay': reminder.startDay,
              'endDay': reminder.endDay,
              'timeMinutes': reminder.timeMinutes,
              'monthEndPolicy': reminder.monthEndPolicy.storageName,
              'advanceDays': reminder.advanceDays,
              'snoozeMinutes': reminder.snoozeMinutes,
              'note': reminder.note.trim(),
              'status': reminder.status.name,
              if (reminder.defaultDebitCategoryId != null)
                'defaultDebitCategoryId': reminder.defaultDebitCategoryId,
              if (reminder.defaultDebitCategoryId != null &&
                  reminder.defaultDebitCategoryNameSnapshot != null)
                'defaultDebitCategoryNameSnapshot':
                    reminder.defaultDebitCategoryNameSnapshot,
              if (reminder.snoozedOccurrenceKey != null)
                'snoozedOccurrenceKey': reminder.snoozedOccurrenceKey,
              if (reminder.snoozedUntil != null)
                'snoozedUntilMs': reminder.snoozedUntil!.millisecondsSinceEpoch,
            },
            binding: 'reminder',
          );
          if (existing.exists) {
            tx.update(ref, {
              ...sealed,
              'createdAt': existing.data()!['createdAt'],
              'updatedAt': audit,
            });
          } else {
            tx.set(ref, {...sealed, 'createdAt': audit, 'updatedAt': audit});
          }
          return;
        }
        final fields = <String, Object?>{
          'schemaVersion': 1,
          'title': title,
          'category': reminder.category.name,
          'amountPaise': reminder.amountPaise,
          'walletId': reminder.walletId,
          'frequency': reminder.frequency.storageName,
          'interval': reminder.interval,
          'startDay': reminder.startDay,
          'endDay': reminder.endDay,
          'timeMinutes': reminder.timeMinutes,
          'monthEndPolicy': reminder.monthEndPolicy.storageName,
          'advanceDays': reminder.advanceDays,
          'snoozeMinutes': reminder.snoozeMinutes,
          'note': reminder.note.trim(),
          'status': reminder.status.name,
          if (reminder.defaultDebitCategoryId != null)
            'defaultDebitCategoryId': reminder.defaultDebitCategoryId
          else if (existing.exists)
            'defaultDebitCategoryId': FieldValue.delete(),
          if (reminder.defaultDebitCategoryId != null &&
              reminder.defaultDebitCategoryNameSnapshot != null)
            'defaultDebitCategoryNameSnapshot':
                reminder.defaultDebitCategoryNameSnapshot
          else if (existing.exists)
            'defaultDebitCategoryNameSnapshot': FieldValue.delete(),
          'snoozedOccurrenceKey': reminder.snoozedOccurrenceKey,
          'snoozedUntil': reminder.snoozedUntil == null
              ? null
              : Timestamp.fromDate(reminder.snoozedUntil!),
          'updatedAt': audit,
        };
        if (existing.exists) {
          tx.update(ref, {
            ...fields,
            'createdAt': existing.data()!['createdAt'],
          });
        } else {
          tx.set(ref, {...fields, 'createdAt': audit});
        }
      }),
    );
  }

  @override
  Future<void> deleteReminder(String reminderId) async {
    await _requests.run(() => _reminders.doc(reminderId).delete());
  }

  @override
  Future<void> skipOccurrence({
    required FinancialReminder reminder,
    required String occurrenceKey,
    required DateTime scheduledAt,
  }) async {
    final docRef = _occurrences.doc(
      reminderOccurrenceDocId(reminder.id, occurrenceKey),
    );
    final walletRef = _user.collection('wallets').doc('current');
    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final snap = await tx.get(docRef);
        final walletSnap = await tx.get(walletRef);
        final existingState = snap.data()?['state'];
        if (existingState == 'recorded' || existingState == 'skipped') {
          return;
        }
        final isEncrypted =
            walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion ||
            snap.data()?['schemaVersion'] == e2eeSchemaVersion;
        final audit = FieldValue.serverTimestamp();
        if (isEncrypted) {
          final kr = _requireKeyring();
          final sealed = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.reminders,
            recordType: E2eeRecordType.reminderOccurrence,
            docId: docRef.id,
            payload: {
              'occurrenceKey': occurrenceKey,
              'scheduledAtMs': scheduledAt.toUtc().millisecondsSinceEpoch,
              'walletId': reminder.walletId,
            },
            binding: 'rem:${reminder.id}|st:skipped|op:',
          );
          final fields = {
            ...sealed,
            'reminderId': reminder.id,
            'state': 'skipped',
            'updatedAt': audit,
          };
          if (snap.exists) {
            tx.update(docRef, fields);
          } else {
            tx.set(docRef, {...fields, 'createdAt': audit});
          }
          return;
        }
        final fields = <String, Object?>{
          'schemaVersion': 1,
          'reminderId': reminder.id,
          'occurrenceKey': occurrenceKey,
          'scheduledAt': Timestamp.fromDate(scheduledAt),
          'state': 'skipped',
          'walletId': reminder.walletId,
          'updatedAt': audit,
        };
        if (snap.exists) {
          tx.update(docRef, {...fields, 'snoozedUntil': FieldValue.delete()});
        } else {
          tx.set(docRef, {...fields, 'createdAt': audit});
        }
      }),
    );
  }

  @override
  Future<void> snoozeOccurrence({
    required FinancialReminder reminder,
    required String occurrenceKey,
    required DateTime scheduledAt,
    required DateTime snoozedUntil,
  }) async {
    final docRef = _occurrences.doc(
      reminderOccurrenceDocId(reminder.id, occurrenceKey),
    );
    final walletRef = _user.collection('wallets').doc('current');
    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final snap = await tx.get(docRef);
        final walletSnap = await tx.get(walletRef);
        final existingState = snap.data()?['state'];
        if (existingState == 'recorded' || existingState == 'skipped') {
          return;
        }
        final isEncrypted =
            walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion ||
            snap.data()?['schemaVersion'] == e2eeSchemaVersion;
        final audit = FieldValue.serverTimestamp();
        if (isEncrypted) {
          final kr = _requireKeyring();
          final sealed = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.reminders,
            recordType: E2eeRecordType.reminderOccurrence,
            docId: docRef.id,
            payload: {
              'occurrenceKey': occurrenceKey,
              'scheduledAtMs': scheduledAt.toUtc().millisecondsSinceEpoch,
              'walletId': reminder.walletId,
              'snoozedUntilMs': snoozedUntil.toUtc().millisecondsSinceEpoch,
            },
            binding: 'rem:${reminder.id}|st:snoozed|op:',
          );
          final fields = {
            ...sealed,
            'reminderId': reminder.id,
            'state': 'snoozed',
            'updatedAt': audit,
          };
          if (snap.exists) {
            tx.update(docRef, fields);
          } else {
            tx.set(docRef, {...fields, 'createdAt': audit});
          }
          return;
        }
        final fields = <String, Object?>{
          'schemaVersion': 1,
          'reminderId': reminder.id,
          'occurrenceKey': occurrenceKey,
          'scheduledAt': Timestamp.fromDate(scheduledAt),
          'state': 'snoozed',
          'walletId': reminder.walletId,
          'snoozedUntil': Timestamp.fromDate(snoozedUntil),
          'updatedAt': audit,
        };
        if (snap.exists) {
          tx.update(docRef, fields);
        } else {
          tx.set(docRef, {...fields, 'createdAt': audit});
        }
      }),
    );
  }

  Future<FinancialReminder> _decodeReminder(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final raw = doc.data()!;
    if (raw['schemaVersion'] == e2eeSchemaVersion) {
      final kr = _requireKeyring();
      final d = await _codec.decryptDocument(
        keyring: kr,
        domain: E2eeDomain.reminders,
        recordType: E2eeRecordType.reminder,
        docId: doc.id,
        data: raw,
        binding: 'reminder',
      );
      final snoozeMs = d['snoozedUntilMs'];
      return FinancialReminder(
        id: doc.id,
        title: d['title'] as String,
        category: ReminderCategory.fromStorage(d['category']),
        amountPaise: d['amountPaise'] as int,
        walletId: d['walletId'] as String,
        frequency: RecurrenceFrequency.fromStorage(d['frequency']),
        interval: (d['interval'] as int?) ?? 1,
        startDay: d['startDay'] as String,
        endDay: d['endDay'] as String?,
        timeMinutes: d['timeMinutes'] as int,
        monthEndPolicy: MonthEndPolicy.fromStorage(d['monthEndPolicy']),
        advanceDays: (d['advanceDays'] as int?) ?? 0,
        snoozeMinutes: (d['snoozeMinutes'] as int?) ?? 60,
        note: (d['note'] as String?) ?? '',
        status: ReminderStatus.fromStorage(d['status']),
        defaultDebitCategoryId: d['defaultDebitCategoryId'] as String?,
        defaultDebitCategoryNameSnapshot:
            d['defaultDebitCategoryNameSnapshot'] as String?,
        snoozedOccurrenceKey: d['snoozedOccurrenceKey'] as String?,
        snoozedUntil: snoozeMs is int
            ? DateTime.fromMillisecondsSinceEpoch(snoozeMs, isUtc: true)
            : null,
        createdAt: (raw['createdAt'] as Timestamp?)?.toDate().toUtc(),
        updatedAt: (raw['updatedAt'] as Timestamp?)?.toDate().toUtc(),
      );
    }
    return FinancialReminder(
      id: doc.id,
      title: raw['title'] as String,
      category: ReminderCategory.fromStorage(raw['category']),
      amountPaise: raw['amountPaise'] as int,
      walletId: raw['walletId'] as String,
      frequency: RecurrenceFrequency.fromStorage(raw['frequency']),
      interval: (raw['interval'] as int?) ?? 1,
      startDay: raw['startDay'] as String,
      endDay: raw['endDay'] as String?,
      timeMinutes: raw['timeMinutes'] as int,
      monthEndPolicy: MonthEndPolicy.fromStorage(raw['monthEndPolicy']),
      advanceDays: (raw['advanceDays'] as int?) ?? 0,
      snoozeMinutes: (raw['snoozeMinutes'] as int?) ?? 60,
      note: (raw['note'] as String?) ?? '',
      status: ReminderStatus.fromStorage(raw['status']),
      defaultDebitCategoryId: raw['defaultDebitCategoryId'] as String?,
      defaultDebitCategoryNameSnapshot:
          raw['defaultDebitCategoryNameSnapshot'] as String?,
      snoozedOccurrenceKey: raw['snoozedOccurrenceKey'] as String?,
      snoozedUntil: (raw['snoozedUntil'] as Timestamp?)?.toDate().toUtc(),
      createdAt: (raw['createdAt'] as Timestamp?)?.toDate().toUtc(),
      updatedAt: (raw['updatedAt'] as Timestamp?)?.toDate().toUtc(),
    );
  }

  Future<ReminderOccurrenceRecord> _decodeOccurrence(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final raw = doc.data()!;
    if (raw['schemaVersion'] == e2eeSchemaVersion) {
      final kr = _requireKeyring();
      final remId = raw['reminderId'] as String;
      final stateStr = raw['state'] as String;
      final opId = (raw['operationId'] as String?) ?? '';
      final d = await _codec.decryptDocument(
        keyring: kr,
        domain: E2eeDomain.reminders,
        recordType: E2eeRecordType.reminderOccurrence,
        docId: doc.id,
        data: raw,
        binding: 'rem:$remId|st:$stateStr|op:$opId',
      );
      final state = switch (stateStr) {
        'recorded' => OccurrenceState.recorded,
        'skipped' => OccurrenceState.skipped,
        'snoozed' => OccurrenceState.snoozed,
        _ => OccurrenceState.due,
      };
      final snoozeMs = d['snoozedUntilMs'];
      return ReminderOccurrenceRecord(
        reminderId: remId,
        occurrenceKey: d['occurrenceKey'] as String,
        scheduledAt: DateTime.fromMillisecondsSinceEpoch(
          d['scheduledAtMs'] as int,
          isUtc: true,
        ),
        state: state,
        walletId: d['walletId'] as String,
        snoozedUntil: snoozeMs is int
            ? DateTime.fromMillisecondsSinceEpoch(snoozeMs, isUtc: true)
            : null,
        entryId: raw['entryId'] as String?,
        operationId: raw['operationId'] as String?,
        recordedAmountPaise: d['recordedAmountPaise'] as int?,
        reversedByEntryId: raw['reversedByEntryId'] as String?,
        createdAt: (raw['createdAt'] as Timestamp?)?.toDate().toUtc(),
        updatedAt: (raw['updatedAt'] as Timestamp?)?.toDate().toUtc(),
      );
    }
    final state = switch (raw['state']) {
      'recorded' => OccurrenceState.recorded,
      'skipped' => OccurrenceState.skipped,
      'snoozed' => OccurrenceState.snoozed,
      _ => OccurrenceState.due,
    };
    return ReminderOccurrenceRecord(
      reminderId: raw['reminderId'] as String,
      occurrenceKey: raw['occurrenceKey'] as String,
      scheduledAt: (raw['scheduledAt'] as Timestamp).toDate().toUtc(),
      state: state,
      walletId: raw['walletId'] as String,
      snoozedUntil: (raw['snoozedUntil'] as Timestamp?)?.toDate().toUtc(),
      entryId: raw['entryId'] as String?,
      operationId: raw['operationId'] as String?,
      recordedAmountPaise: raw['recordedAmountPaise'] as int?,
      reversedByEntryId: raw['reversedByEntryId'] as String?,
      createdAt: (raw['createdAt'] as Timestamp?)?.toDate().toUtc(),
      updatedAt: (raw['updatedAt'] as Timestamp?)?.toDate().toUtc(),
    );
  }
}
