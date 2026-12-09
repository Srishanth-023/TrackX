import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/firestore_requests.dart';
import '../features/ledger/ledger.dart';
import '../features/reminders/reminders.dart';
import '../features/wallets/wallets.dart';

class FirebaseReminderRepository implements ReminderRepository {
  FirebaseReminderRepository(FirebaseFirestore firestore, String uid)
    : _user = firestore.collection('users').doc(uid),
      _requests = FirestoreRequests.forDatabase(firestore);

  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;

  CollectionReference<Map<String, dynamic>> get _reminders =>
      _user.collection('reminders');

  CollectionReference<Map<String, dynamic>> get _occurrences =>
      _user.collection('reminderOccurrences');

  @override
  Future<List<FinancialReminder>> fetchReminders() async {
    final snap = await _requests.read(
      () => _reminders
          .orderBy('createdAt', descending: true)
          .limit(100)
          .get(const GetOptions(source: Source.server)),
    );
    return snap.docs.map(_decodeReminder).toList(growable: false);
  }

  @override
  Future<List<ReminderOccurrenceRecord>> fetchOccurrences({
    String? reminderId,
  }) async {
    Query<Map<String, dynamic>> q = _occurrences;
    if (reminderId != null) {
      q = q.where('reminderId', isEqualTo: reminderId);
    }
    final snap = await _requests.read(
      () => q
          .orderBy('scheduledAt', descending: true)
          .limit(100)
          .get(const GetOptions(source: Source.server)),
    );
    return snap.docs.map(_decodeOccurrence).toList(growable: false);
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
    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final existing = await tx.get(ref);
        final audit = FieldValue.serverTimestamp();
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
    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final snap = await tx.get(docRef);
        final existingState = snap.data()?['state'];
        if (existingState == 'recorded' || existingState == 'skipped') {
          return;
        }
        final audit = FieldValue.serverTimestamp();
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
    await _requests.run(
      () => _user.firestore.runTransaction((tx) async {
        final snap = await tx.get(docRef);
        final existingState = snap.data()?['state'];
        if (existingState == 'recorded' || existingState == 'skipped') {
          return;
        }
        final audit = FieldValue.serverTimestamp();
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

  FinancialReminder _decodeReminder(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final d = doc.data()!;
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
      snoozedUntil: (d['snoozedUntil'] as Timestamp?)?.toDate().toUtc(),
      createdAt: (d['createdAt'] as Timestamp?)?.toDate().toUtc(),
      updatedAt: (d['updatedAt'] as Timestamp?)?.toDate().toUtc(),
    );
  }

  ReminderOccurrenceRecord _decodeOccurrence(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final d = doc.data()!;
    final state = switch (d['state']) {
      'recorded' => OccurrenceState.recorded,
      'skipped' => OccurrenceState.skipped,
      'snoozed' => OccurrenceState.snoozed,
      _ => OccurrenceState.due,
    };
    return ReminderOccurrenceRecord(
      reminderId: d['reminderId'] as String,
      occurrenceKey: d['occurrenceKey'] as String,
      scheduledAt: (d['scheduledAt'] as Timestamp).toDate().toUtc(),
      state: state,
      walletId: d['walletId'] as String,
      snoozedUntil: (d['snoozedUntil'] as Timestamp?)?.toDate().toUtc(),
      entryId: d['entryId'] as String?,
      operationId: d['operationId'] as String?,
      recordedAmountPaise: d['recordedAmountPaise'] as int?,
      reversedByEntryId: d['reversedByEntryId'] as String?,
      createdAt: (d['createdAt'] as Timestamp?)?.toDate().toUtc(),
      updatedAt: (d['updatedAt'] as Timestamp?)?.toDate().toUtc(),
    );
  }
}
