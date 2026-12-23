import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/reporting_time.dart';
import '../debts/debts.dart';
import '../home/home_view_model.dart';
import '../settings/notification_settings.dart';
import '../wallets/wallets.dart';
import 'reminders.dart';

/// Builds deterministic offline alarm payloads for active reminders over the
/// upcoming scheduling window without storing sensitive tokens or full ledgers.
List<Map<String, Object?>> buildCustomReminderSyncPayload({
  required List<FinancialReminder> reminders,
  required List<ReminderOccurrenceRecord> occurrences,
  List<DebtRecord> debts = const [],
  WalletBalance? balance,
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  final horizon = reportingTime(current).add(const Duration(days: 45));
  final byKey = <String, ReminderOccurrenceRecord>{
    for (final occ in occurrences)
      reminderOccurrenceDocId(occ.reminderId, occ.occurrenceKey): occ,
  };

  final payload = <Map<String, Object?>>[];
  for (final reminder in reminders) {
    if (reminder.isPaused) continue;
    final walletName =
        balance?.nameFor(reminder.walletId) ??
        (reminder.walletId == cashWalletId
            ? 'Cash'
            : reminder.walletId == defaultDigitalWalletId
            ? 'Digital'
            : reminder.walletId);

    // Emit any active snoozed occurrences first.
    var addedForReminder = 0;
    for (final occ in occurrences) {
      if (occ.reminderId != reminder.id) continue;
      if (occ.state != OccurrenceState.snoozed) continue;
      final until = occ.snoozedUntil;
      if (until == null || !until.isAfter(current)) continue;
      payload.add({
        'reminderId': reminder.id,
        'occurrenceKey': occ.occurrenceKey,
        'title': reminder.title,
        'walletId': reminder.walletId,
        'walletName': walletName,
        'note': reminder.note,
        'amountPaise': reminder.amountPaise,
        'scheduledAtMillis': occ.scheduledAt.millisecondsSinceEpoch,
        'triggerAtMillis': until.millisecondsSinceEpoch,
        'snoozeMinutes': reminder.snoozeMinutes,
        'isAdvance': false,
      });
      addedForReminder++;
    }

    final upcoming = reminder.generateOccurrences(
      fromInclusive: current.subtract(const Duration(hours: 24)),
      toInclusive: horizon,
      maxCount: 6,
    );
    for (final item in upcoming) {
      if (addedForReminder >= 4) break;
      final rec = byKey[reminderOccurrenceDocId(reminder.id, item.key)];
      if (rec != null && rec.state.isTerminal) continue;

      if (reminder.advanceDays > 0) {
        final advanceAt = item.scheduledAt.subtract(
          Duration(days: reminder.advanceDays),
        );
        if (advanceAt.isAfter(current)) {
          payload.add({
            'reminderId': reminder.id,
            'occurrenceKey': item.key,
            'title': reminder.title,
            'walletId': reminder.walletId,
            'walletName': walletName,
            'note': reminder.note,
            'amountPaise': reminder.amountPaise,
            'scheduledAtMillis': item.scheduledAt.millisecondsSinceEpoch,
            'triggerAtMillis': advanceAt.millisecondsSinceEpoch,
            'snoozeMinutes': reminder.snoozeMinutes,
            'isAdvance': true,
          });
        }
      }

      if (item.scheduledAt.isAfter(current)) {
        payload.add({
          'reminderId': reminder.id,
          'occurrenceKey': item.key,
          'title': reminder.title,
          'walletId': reminder.walletId,
          'walletName': walletName,
          'note': reminder.note,
          'amountPaise': reminder.amountPaise,
          'scheduledAtMillis': item.scheduledAt.millisecondsSinceEpoch,
          'triggerAtMillis': item.scheduledAt.millisecondsSinceEpoch,
          'snoozeMinutes': reminder.snoozeMinutes,
          'isAdvance': false,
        });
        addedForReminder++;
      }
    }
  }
  for (final debt in debts) {
    final triggerAt = debt.dueReminderTriggerAt();
    if (triggerAt == null || !triggerAt.isAfter(current)) continue;
    final walletName =
        balance?.nameFor(
          debt.sourceWalletId,
          snapshot: debt.sourceWalletNameSnapshot,
        ) ??
        debt.sourceWalletNameSnapshot ??
        'Wallet';
    payload.add({
      'reminderId': debt.id,
      'occurrenceKey': debt.expectedRepaymentDay!,
      'title': 'Repayment due · ${debt.borrowerName}',
      'walletId': debt.sourceWalletId,
      'walletName': walletName,
      'note': debt.note,
      'amountPaise': debt.outstandingPaise,
      'scheduledAtMillis': triggerAt.millisecondsSinceEpoch,
      'triggerAtMillis': triggerAt.millisecondsSinceEpoch,
      'snoozeMinutes': 60,
      'isAdvance': false,
    });
  }
  return payload;
}

Future<void> syncCustomRemindersToPlatform({
  required ReminderRepository repository,
  required Future<WalletBalance?> Function() readBalance,
  AccountNotifications? notifications,
  List<FinancialReminder>? reminders,
  List<ReminderOccurrenceRecord>? occurrences,
  List<DebtRecord>? debts,
  DebtRepository? debtRepository,
  WalletBalance? balance,
}) async {
  if (notifications == null ||
      ![
        TargetPlatform.android,
        TargetPlatform.iOS,
      ].contains(defaultTargetPlatform)) {
    return;
  }
  try {
    final loadedReminders = reminders ?? await repository.fetchReminders();
    final loadedOccurrences =
        occurrences ?? await repository.fetchOccurrences();
    final loadedDebts =
        debts ?? await debtRepository?.fetchDebts() ?? const <DebtRecord>[];
    final loadedBalance = balance ?? await readBalance();
    final items = buildCustomReminderSyncPayload(
      reminders: loadedReminders,
      occurrences: loadedOccurrences,
      debts: loadedDebts,
      balance: loadedBalance,
    );
    await notifications.call<void>('syncCustomReminders', {'items': items});
  } on MissingPluginException {
    // Host-side widget tests run without Android platform bindings.
  } on PlatformException {
    // Notification syncing failure must never disrupt ledger/UI operations.
  } on Exception {
    // Non-fatal background alarm sync error.
  }
}

Future<int> consumeOfflineReminderActions({
  required ReminderRepository repository,
  AccountNotifications? notifications,
}) async {
  if (notifications == null ||
      ![
        TargetPlatform.android,
        TargetPlatform.iOS,
      ].contains(defaultTargetPlatform)) {
    return 0;
  }
  try {
    final rawActions = await AccountNotifications.channel
        .invokeListMethod<Map<Object?, Object?>>('consumeReminderActions');
    if (rawActions == null || rawActions.isEmpty) return 0;
    final reminders = await repository.fetchReminders();
    final byId = {for (final r in reminders) r.id: r};
    var applied = 0;
    for (final raw in rawActions) {
      final action = raw['action'] as String?;
      final reminderId = raw['reminderId'] as String?;
      final occurrenceKey = raw['occurrenceKey'] as String?;
      final scheduledMillis = raw['scheduledAtMillis'] as int?;
      if (action == null ||
          reminderId == null ||
          occurrenceKey == null ||
          scheduledMillis == null ||
          scheduledMillis <= 0) {
        continue;
      }
      final reminder = byId[reminderId];
      if (reminder == null) continue;
      final scheduledAt = DateTime.fromMillisecondsSinceEpoch(scheduledMillis);
      if (action == 'skip') {
        await repository.skipOccurrence(
          reminder: reminder,
          occurrenceKey: occurrenceKey,
          scheduledAt: scheduledAt,
        );
        applied++;
      } else if (action == 'snooze') {
        final untilMillis = raw['snoozedUntilMillis'] as int?;
        if (untilMillis == null || untilMillis <= 0) continue;
        await repository.snoozeOccurrence(
          reminder: reminder,
          occurrenceKey: occurrenceKey,
          scheduledAt: scheduledAt,
          snoozedUntil: DateTime.fromMillisecondsSinceEpoch(untilMillis),
        );
        applied++;
      }
    }
    return applied;
  } on MissingPluginException {
    return 0;
  } on PlatformException {
    return 0;
  }
}
