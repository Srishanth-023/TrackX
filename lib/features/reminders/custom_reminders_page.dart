import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../core/firestore_requests.dart';
import '../../core/reporting_time.dart';
import '../categories/categories.dart';
import '../categories/category_selector.dart';
import '../home/home_page.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import '../settings/notification_settings.dart';
import '../wallets/wallets.dart';
import 'reminder_scheduler.dart';
import 'reminders.dart';

class CustomRemindersPage extends StatefulWidget {
  const CustomRemindersPage({
    super.key,
    required this.reminders,
    required this.readBalance,
    this.categories,
    this.notifications,
    this.onRecordDebit,
    this.pendingIntent,
    this.onChanged,
  });

  final ReminderRepository reminders;
  final Future<WalletBalance?> Function() readBalance;
  final CategoryRepository? categories;
  final AccountNotifications? notifications;
  final Future<void> Function(DebitPrefill prefill)? onRecordDebit;
  final LedgerIntent? pendingIntent;
  final VoidCallback? onChanged;

  @override
  State<CustomRemindersPage> createState() => _CustomRemindersPageState();
}

typedef _LoadedReminders = ({
  WalletBalance? balance,
  List<FinancialReminder> reminders,
  List<ReminderOccurrenceRecord> occurrences,
  List<TransactionCategory> categories,
});

class _CustomRemindersPageState extends State<CustomRemindersPage> {
  Future<_LoadedReminders>? _load;
  bool _busy = false;
  int _prefillToken = 1;

  @override
  void initState() {
    super.initState();
    _load = _fetch();
  }

  Future<_LoadedReminders> _fetch() async {
    await consumeOfflineReminderActions(
      repository: widget.reminders,
      notifications: widget.notifications,
    );
    final results = await (
      widget.readBalance(),
      widget.reminders.fetchReminders(),
      widget.reminders.fetchOccurrences(),
      widget.categories == null
          ? Future.value(DefaultCategoryCatalog.allDefaults)
          : widget.categories!
                .fetchCategories(includeArchived: true)
                .catchError((Object _) => DefaultCategoryCatalog.allDefaults),
    ).wait;
    unawaited(
      syncCustomRemindersToPlatform(
        repository: widget.reminders,
        readBalance: widget.readBalance,
        notifications: widget.notifications,
        balance: results.$1,
        reminders: results.$2,
        occurrences: results.$3,
      ),
    );
    return (
      balance: results.$1,
      reminders: results.$2,
      occurrences: results.$3,
      categories: results.$4,
    );
  }

  Future<void> _reload() async {
    final next = _fetch();
    setState(() {
      _load = next;
    });
    await next;
  }

  List<ResolvedReminderOccurrence> _buildQueue(_LoadedReminders data) {
    final now = DateTime.now();
    final windowStart = reportingTime(now).subtract(const Duration(days: 7));
    final windowEnd = reportingTime(now).add(const Duration(days: 30));
    final recordByKey = <String, ReminderOccurrenceRecord>{
      for (final occ in data.occurrences)
        reminderOccurrenceDocId(occ.reminderId, occ.occurrenceKey): occ,
    };
    final items = <ResolvedReminderOccurrence>[];
    for (final reminder in data.reminders) {
      if (reminder.isPaused) continue;
      final occs = reminder.generateOccurrences(
        fromInclusive: windowStart,
        toInclusive: windowEnd,
        maxCount: 8,
      );
      for (final item in occs) {
        final docId = reminderOccurrenceDocId(reminder.id, item.key);
        final rec = recordByKey[docId];
        final pending =
            widget.pendingIntent?.reminderId == reminder.id &&
                widget.pendingIntent?.reminderOccurrenceKey == item.key
            ? widget.pendingIntent
            : null;
        final state = resolveOccurrenceState(
          scheduledAt: item.scheduledAt,
          now: now,
          record: rec,
          pendingIntent: pending,
        );
        items.add(
          ResolvedReminderOccurrence(
            reminder: reminder,
            occurrenceKey: item.key,
            scheduledAt: item.scheduledAt,
            state: state,
            record: rec,
            pendingIntent: pending,
          ),
        );
      }
    }
    items.sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
    return items;
  }

  Future<void> _openForm(
    WalletBalance balance, {
    FinancialReminder? existing,
    List<TransactionCategory>? categories,
  }) async {
    if (_busy) return;
    final saved = await showFinanceSheet<FinancialReminder>(
      context: context,
      protectInput: true,
      builder: (_) => _ReminderFormSheet(
        balance: balance,
        existing: existing,
        categories: categories ?? DefaultCategoryCatalog.allDefaults,
        categoryRepository: widget.categories,
      ),
    );
    if (saved == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.reminders.saveReminder(saved);
      widget.onChanged?.call();
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            existing == null
                ? 'Reminder "${saved.title}" added.'
                : 'Reminder "${saved.title}" updated.',
          ),
        ),
      );
    } on Exception catch (error) {
      if (!mounted) return;
      _showError(_errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _togglePause(FinancialReminder reminder) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = FinancialReminder(
        id: reminder.id,
        title: reminder.title,
        category: reminder.category,
        amountPaise: reminder.amountPaise,
        walletId: reminder.walletId,
        frequency: reminder.frequency,
        interval: reminder.interval,
        startDay: reminder.startDay,
        endDay: reminder.endDay,
        timeMinutes: reminder.timeMinutes,
        monthEndPolicy: reminder.monthEndPolicy,
        advanceDays: reminder.advanceDays,
        snoozeMinutes: reminder.snoozeMinutes,
        note: reminder.note,
        status: reminder.isPaused
            ? ReminderStatus.active
            : ReminderStatus.paused,
        defaultDebitCategoryId: reminder.defaultDebitCategoryId,
        defaultDebitCategoryNameSnapshot:
            reminder.defaultDebitCategoryNameSnapshot,
        createdAt: reminder.createdAt,
      );
      await widget.reminders.saveReminder(updated);
      widget.onChanged?.call();
      await _reload();
    } on Exception catch (error) {
      if (!mounted) return;
      _showError(_errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteReminder(FinancialReminder reminder) async {
    if (_busy) return;
    final ok = await showFinanceSheet<bool>(
      context: context,
      builder: (context) => FinanceSheet(
        title: 'Delete reminder?',
        body: Text(
          'Delete "${reminder.title}"? Previously recorded transactions and history remain untouched in your ledger.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete reminder'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.reminders.deleteReminder(reminder.id);
      widget.onChanged?.call();
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Deleted "${reminder.title}".')));
    } on Exception catch (error) {
      if (!mounted) return;
      _showError(_errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _skip(ResolvedReminderOccurrence item) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.reminders.skipOccurrence(
        reminder: item.reminder,
        occurrenceKey: item.occurrenceKey,
        scheduledAt: item.scheduledAt,
      );
      widget.onChanged?.call();
      await _reload();
    } on Exception catch (error) {
      if (!mounted) return;
      _showError(_errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _snooze(ResolvedReminderOccurrence item) async {
    if (_busy) return;
    setState(() => _busy = true);
    final minutes = item.reminder.snoozeMinutes;
    try {
      await widget.reminders.snoozeOccurrence(
        reminder: item.reminder,
        occurrenceKey: item.occurrenceKey,
        scheduledAt: item.scheduledAt,
        snoozedUntil: DateTime.now().add(Duration(minutes: minutes)),
      );
      widget.onChanged?.call();
      await _reload();
      if (!mounted) return;
      final label = minutes >= 60 && minutes % 60 == 0
          ? '${minutes ~/ 60}h'
          : '${minutes}m';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Reminder snoozed for $label.')));
    } on Exception catch (error) {
      if (!mounted) return;
      _showError(_errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _record(
    ResolvedReminderOccurrence item,
    WalletBalance? balance,
  ) async {
    final handler = widget.onRecordDebit;
    if (handler == null) return;
    final activeWallet = balance?.digitalById(item.reminder.walletId);
    if (activeWallet?.archived == true && balance != null) {
      if (!mounted) return;
      final shouldEdit = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Associated wallet is archived'),
          content: Text(
            '"${activeWallet!.name}" is currently archived. Reassign this reminder to an active Digital wallet or pause it before recording.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Reassign wallet'),
            ),
          ],
        ),
      );
      if (shouldEdit == true && mounted) {
        await _openForm(balance, existing: item.reminder);
      }
      return;
    }
    Navigator.of(context).pop();
    await handler(
      DebitPrefill(
        token: _prefillToken++,
        amountPaise: item.reminder.amountPaise,
        walletId: item.reminder.walletId,
        note: item.reminder.note.isNotEmpty
            ? item.reminder.note
            : item.reminder.title,
        categoryId: item.reminder.defaultDebitCategoryId,
        categoryNameSnapshot: item.reminder.defaultDebitCategoryNameSnapshot,
        reminderId: item.reminder.id,
        reminderOccurrenceKey: item.occurrenceKey,
        reminderTitle: item.reminder.title,
      ),
    );
  }

  void _showError(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _errorMessage(Object? error) => switch (error) {
    LedgerFailure(:final message) => message,
    FirestoreFailure(:final message) => message,
    _ => 'TrackX couldn’t complete that reminder update. Try again.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Custom & SIP reminders')),
      floatingActionButton: FutureBuilder<_LoadedReminders>(
        future: _load,
        builder: (context, snapshot) {
          final balance = snapshot.data?.balance;
          final categories =
              snapshot.data?.categories ?? DefaultCategoryCatalog.allDefaults;
          final count = snapshot.data?.reminders.length ?? 0;
          if (balance == null || count >= maxRemindersPerAccount) {
            return const SizedBox.shrink();
          }
          return FloatingActionButton.extended(
            onPressed: _busy
                ? null
                : () => _openForm(balance, categories: categories),
            icon: const Icon(Icons.add),
            label: const Text('New reminder'),
          );
        },
      ),
      body: FutureBuilder<_LoadedReminders>(
        future: _load,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(TrackXSpace.gutter),
              child: FinanceSkeleton(label: 'Loading reminders'),
            );
          }
          if (snapshot.hasError || snapshot.data == null) {
            return Padding(
              padding: const EdgeInsets.all(TrackXSpace.gutter),
              child: FinanceState(
                icon: Icons.cloud_off_outlined,
                title: _errorMessage(snapshot.error),
                action: TextButton(
                  onPressed: _reload,
                  child: const Text('Try again'),
                ),
              ),
            );
          }
          final data = snapshot.data!;
          final balance = data.balance;
          final queue = _buildQueue(data);
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                TrackXSpace.gutter,
                TrackXSpace.m,
                TrackXSpace.gutter,
                96,
              ),
              children: [
                if (data.reminders.length >= maxRemindersPerAccount) ...[
                  FinancePanel(
                    child: Text(
                      'Maximum of $maxRemindersPerAccount custom reminders reached. Delete an unused schedule before adding another.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: TrackXSpace.m),
                ],
                const FinanceHeading(
                  'Upcoming & recent schedule',
                  description:
                      'Manual confirmation required — TrackX never debits a wallet automatically.',
                ),
                const SizedBox(height: TrackXSpace.s),
                if (queue.isEmpty)
                  FinanceState(
                    icon: Icons.event_available_outlined,
                    title: data.reminders.isEmpty
                        ? 'No custom reminders yet.'
                        : 'No occurrences in the next 30 days.',
                    detail: data.reminders.isEmpty
                        ? 'Create reminders for SIPs, recurring stocks, EMIs, or automatic bank deductions.'
                        : 'Active recurring dates appear here ahead of their due date.',
                  )
                else
                  for (final item in queue) ...[
                    _OccurrenceCard(
                      item: item,
                      balance: balance,
                      busy: _busy,
                      onRecord: widget.onRecordDebit == null
                          ? null
                          : () => _record(item, balance),
                      onSnooze: () => _snooze(item),
                      onSkip: () => _skip(item),
                    ),
                    const SizedBox(height: TrackXSpace.s),
                  ],
                const SizedBox(height: TrackXSpace.l),
                const FinanceHeading('Saved reminder schedules'),
                const SizedBox(height: TrackXSpace.s),
                if (data.reminders.isEmpty)
                  FinancePanel(
                    child: Text(
                      'Tap "New reminder" below to schedule recurring reminders.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  for (final reminder in data.reminders) ...[
                    _ScheduleCard(
                      reminder: reminder,
                      balance: balance,
                      busy: _busy,
                      onTogglePause: () => _togglePause(reminder),
                      onEdit: balance == null
                          ? null
                          : () => _openForm(
                              balance,
                              existing: reminder,
                              categories: data.categories,
                            ),
                      onDelete: () => _deleteReminder(reminder),
                    ),
                    const SizedBox(height: TrackXSpace.s),
                  ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _OccurrenceCard extends StatelessWidget {
  const _OccurrenceCard({
    required this.item,
    required this.balance,
    required this.busy,
    this.onRecord,
    required this.onSnooze,
    required this.onSkip,
  });

  final ResolvedReminderOccurrence item;
  final WalletBalance? balance;
  final bool busy;
  final VoidCallback? onRecord;
  final VoidCallback onSnooze;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = TrackXColors.of(context);
    final reminder = item.reminder;
    final walletName =
        balance?.nameFor(reminder.walletId) ??
        (reminder.walletId == cashWalletId ? 'Cash' : 'Digital');
    final isArchived =
        balance?.digitalById(reminder.walletId)?.archived == true;
    final isReversed = item.record?.isReversed == true;
    final (badgeText, badgeColor) = switch (item.state) {
      OccurrenceState.due => ('Due', colors.error),
      OccurrenceState.missed => ('Missed', colors.error),
      OccurrenceState.snoozed => ('Snoozed', colors.tertiary),
      OccurrenceState.recorded => (
        isReversed ? 'Recorded · Debit reversed' : 'Recorded',
        palette.credit,
      ),
      OccurrenceState.skipped => ('Skipped', colors.onSurfaceVariant),
      OccurrenceState.pendingVerification => (
        'Pending verification',
        colors.tertiary,
      ),
      OccurrenceState.upcoming => ('Upcoming', colors.primary),
    };

    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(reminder.category.icon, size: 20, color: colors.primary),
              const SizedBox(width: TrackXSpace.s),
              Expanded(
                child: Text(reminder.title, style: theme.textTheme.titleSmall),
              ),
              FinanceAmount(
                reminder.amountPaise,
                style: theme.textTheme.titleSmall,
              ),
            ],
          ),
          const SizedBox(height: TrackXSpace.xs),
          Wrap(
            spacing: TrackXSpace.s,
            runSpacing: TrackXSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '$walletName${isArchived ? ' (Archived)' : ''} · ${reportingDateLabel(item.scheduledAt)} · ${reportingClock(item.scheduledAt)} IST',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badgeText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          if (item.canAct) ...[
            const SizedBox(height: TrackXSpace.s),
            Wrap(
              spacing: TrackXSpace.s,
              runSpacing: TrackXSpace.xs,
              children: [
                if (onRecord != null)
                  FilledButton.tonalIcon(
                    onPressed: busy ? null : onRecord,
                    icon: const Icon(Icons.north_east_rounded, size: 16),
                    label: const Text('Record debit'),
                  ),
                TextButton(
                  onPressed: busy ? null : onSnooze,
                  child: const Text('Remind later'),
                ),
                TextButton(
                  onPressed: busy ? null : onSkip,
                  child: const Text('Skip'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({
    required this.reminder,
    required this.balance,
    required this.busy,
    required this.onTogglePause,
    required this.onEdit,
    required this.onDelete,
  });

  final FinancialReminder reminder;
  final WalletBalance? balance;
  final bool busy;
  final VoidCallback onTogglePause;
  final VoidCallback? onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final walletName =
        balance?.nameFor(reminder.walletId) ??
        (reminder.walletId == cashWalletId ? 'Cash' : 'Digital');
    final isArchived =
        balance?.digitalById(reminder.walletId)?.archived == true;

    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(reminder.category.icon, color: colors.primary),
              const SizedBox(width: TrackXSpace.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(reminder.title, style: theme.textTheme.titleMedium),
                    Text(
                      '${reminder.category.label} · $walletName${isArchived ? ' (Archived)' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isArchived
                            ? colors.error
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              FinanceAmount(
                reminder.amountPaise,
                style: theme.textTheme.titleMedium,
              ),
            ],
          ),
          const SizedBox(height: TrackXSpace.s),
          Text(reminder.scheduleSummary(), style: theme.textTheme.bodySmall),
          if (reminder.note.isNotEmpty) ...[
            const SizedBox(height: TrackXSpace.xs),
            Text(
              'Note: ${reminder.note}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: TrackXSpace.s),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Switch(
                      value: !reminder.isPaused,
                      onChanged: busy ? null : (_) => onTogglePause(),
                    ),
                    const SizedBox(width: TrackXSpace.xs),
                    Text(reminder.isPaused ? 'Paused' : 'Active'),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Edit reminder',
                onPressed: busy ? null : onEdit,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Delete reminder',
                onPressed: busy ? null : onDelete,
                icon: Icon(Icons.delete_outline, color: colors.error),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReminderFormSheet extends StatefulWidget {
  const _ReminderFormSheet({
    required this.balance,
    this.existing,
    this.categories,
    this.categoryRepository,
  });

  final WalletBalance balance;
  final FinancialReminder? existing;
  final List<TransactionCategory>? categories;
  final CategoryRepository? categoryRepository;

  @override
  State<_ReminderFormSheet> createState() => _ReminderFormSheetState();
}

class _ReminderFormSheetState extends State<_ReminderFormSheet> {
  final _title = TextEditingController();
  final _amount = TextEditingController();
  final _interval = TextEditingController(text: '1');
  final _note = TextEditingController();

  late ReminderCategory _category =
      widget.existing?.category ?? ReminderCategory.sip;
  late String _walletId;
  late RecurrenceFrequency _frequency =
      widget.existing?.frequency ?? RecurrenceFrequency.monthly;
  late MonthEndPolicy _monthEndPolicy =
      widget.existing?.monthEndPolicy ?? MonthEndPolicy.lastValidDay;
  late int _advanceDays = widget.existing?.advanceDays ?? 1;
  late int _snoozeMinutes = widget.existing?.snoozeMinutes ?? 60;
  late DateTime _startDate;
  DateTime? _endDate;
  late TimeOfDay _time;
  late String? _defaultDebitCategoryId =
      widget.existing?.defaultDebitCategoryId;
  late String? _defaultDebitCategoryName =
      widget.existing?.defaultDebitCategoryNameSnapshot;
  late List<TransactionCategory> _categories =
      widget.categories ?? DefaultCategoryCatalog.allDefaults;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _title.text = existing.title;
      _amount.text = _editableRupees(existing.amountPaise);
      _interval.text = '${existing.interval}';
      _note.text = existing.note;
      final start = parseDayKey(existing.startDay);
      _startDate = start == null
          ? _todayReporting()
          : DateTime(start.year, start.month, start.day);
      final end = existing.endDay == null
          ? null
          : parseDayKey(existing.endDay!);
      _endDate = end == null ? null : DateTime(end.year, end.month, end.day);
      _time = TimeOfDay(
        hour: existing.timeMinutes ~/ 60,
        minute: existing.timeMinutes % 60,
      );
      _walletId =
          widget.balance.digitalById(existing.walletId)?.archived == false ||
              existing.walletId == cashWalletId
          ? existing.walletId
          : widget.balance.primaryDigital.id;
    } else {
      _startDate = _todayReporting();
      _time = const TimeOfDay(hour: 9, minute: 0);
      _walletId = widget.balance.primaryDigital.id;
    }
  }

  DateTime _todayReporting() {
    final now = reportingTime(DateTime.now());
    return DateTime(now.year, now.month, now.day);
  }

  String _editableRupees(int paise) {
    final whole = paise ~/ 100;
    final rem = paise % 100;
    return rem == 0 ? '$whole' : '$whole.${rem.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _interval.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _startDate = picked;
      if (_endDate != null && _endDate!.isBefore(picked)) {
        _endDate = picked;
      }
    });
  }

  Future<void> _pickEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate ?? _startDate.add(const Duration(days: 30)),
      firstDate: _startDate,
      lastDate: DateTime(2100),
    );
    if (!mounted || picked == null) return;
    setState(() => _endDate = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (!mounted || picked == null) return;
    setState(() => _time = picked);
  }

  void _submit() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Enter a reminder title.');
      return;
    }
    if (title.runes.length > maxReminderTitleLength) {
      setState(
        () => _error =
            'Reminder title can be up to $maxReminderTitleLength characters.',
      );
      return;
    }
    final amountPaise = parseRupees(_amount.text);
    if (amountPaise == null || amountPaise <= 0) {
      setState(() => _error = 'Enter a valid amount greater than ₹0.');
      return;
    }
    if (amountPaise > maxWalletPaise) {
      setState(() => _error = 'Amount exceeds wallet limit.');
      return;
    }
    var interval = 1;
    if (_frequency == RecurrenceFrequency.customDays ||
        _frequency == RecurrenceFrequency.customMonths) {
      interval = int.tryParse(_interval.text.trim()) ?? 0;
      if (interval < 1 || interval > 365) {
        setState(() => _error = 'Enter a repeat interval between 1 and 365.');
        return;
      }
    }
    if (_endDate != null && _endDate!.isBefore(_startDate)) {
      setState(() => _error = 'End date must be on or after start date.');
      return;
    }

    Navigator.of(context).pop(
      FinancialReminder(
        id: widget.existing?.id ?? newReminderId(),
        title: title,
        category: _category,
        amountPaise: amountPaise,
        walletId: _walletId,
        frequency: _frequency,
        interval: interval,
        startDay: formatDayKey(_startDate),
        endDay: _endDate == null ? null : formatDayKey(_endDate!),
        timeMinutes: _time.hour * 60 + _time.minute,
        monthEndPolicy: _monthEndPolicy,
        advanceDays: _advanceDays,
        snoozeMinutes: _snoozeMinutes,
        note: _note.text.trim(),
        status: widget.existing?.status ?? ReminderStatus.active,
        defaultDebitCategoryId: _defaultDebitCategoryId,
        defaultDebitCategoryNameSnapshot: _defaultDebitCategoryId == null
            ? null
            : (_categories
                      .where((c) => c.id == _defaultDebitCategoryId)
                      .firstOrNull
                      ?.name ??
                  _defaultDebitCategoryName),
        createdAt: widget.existing?.createdAt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final walletChoices = [
      for (final w in widget.balance.digitalWallets) (id: w.id, label: w.name),
      (id: cashWalletId, label: 'Cash'),
    ];
    final showMonthEndPolicy =
        _frequency.usesMonthEndPolicy && _startDate.day >= 29;

    Widget pickerTile({
      required String label,
      required String value,
      required IconData icon,
      required VoidCallback onTap,
      VoidCallback? onClear,
    }) => Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
      child: InkWell(
        borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: TrackXSpace.m,
            vertical: 10,
          ),
          decoration: BoxDecoration(
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: colors.primary),
              const SizedBox(width: TrackXSpace.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (onClear != null)
                IconButton(
                  tooltip: 'Clear end date',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.close_rounded, size: 17),
                  onPressed: onClear,
                ),
            ],
          ),
        ),
      ),
    );

    ChoiceChip optionChip({
      required String label,
      required bool selected,
      required VoidCallback onSelected,
    }) => ChoiceChip(
      showCheckmark: false,
      label: Text(label),
      selected: selected,
      side: BorderSide(
        color: selected ? colors.primary : colors.outlineVariant,
      ),
      onSelected: (value) {
        if (value) onSelected();
      },
    );

    return FinanceSheet(
      title: widget.existing == null ? 'New reminder' : 'Edit reminder',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.words,
            maxLength: maxReminderTitleLength,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Reminder title',
              hintText: 'e.g. Nifty 50 SIP or Car EMI',
              counterText: '',
            ),
          ),
          const SizedBox(height: TrackXSpace.m),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Expected debit amount (INR)',
              prefixText: '₹ ',
            ),
          ),
          const SizedBox(height: TrackXSpace.m),
          DropdownButtonFormField<ReminderCategory>(
            initialValue: _category,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              for (final c in ReminderCategory.values)
                DropdownMenuItem(
                  value: c,
                  child: Row(
                    children: [
                      Icon(c.icon, size: 18, color: colors.primary),
                      const SizedBox(width: TrackXSpace.s),
                      Flexible(
                        child: Text(c.label, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _category = value);
            },
          ),
          const SizedBox(height: TrackXSpace.m),
          DropdownButtonFormField<String>(
            initialValue: _walletId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Source wallet'),
            items: [
              for (final w in walletChoices)
                DropdownMenuItem(
                  value: w.id,
                  child: Text(w.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _walletId = value);
            },
          ),
          const SizedBox(height: TrackXSpace.m),
          CompactCategorySelector(
            kind: CategoryKind.debit,
            categories: _categories,
            selectedId: _defaultDebitCategoryId,
            snapshotName: _defaultDebitCategoryName,
            repository: widget.categoryRepository,
            onSelected: (choice) => setState(() {
              _defaultDebitCategoryId = choice.id;
              _defaultDebitCategoryName = choice.name;
            }),
            onCreated: (created) => setState(() {
              _categories = [..._categories, created];
            }),
          ),
          const SizedBox(height: TrackXSpace.m),
          DropdownButtonFormField<RecurrenceFrequency>(
            initialValue: _frequency,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Repeat schedule'),
            items: [
              for (final f in RecurrenceFrequency.values)
                DropdownMenuItem(value: f, child: Text(f.label)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _frequency = value);
            },
          ),
          if (_frequency == RecurrenceFrequency.customDays ||
              _frequency == RecurrenceFrequency.customMonths) ...[
            const SizedBox(height: TrackXSpace.m),
            TextField(
              controller: _interval,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: _frequency == RecurrenceFrequency.customDays
                    ? 'Repeat every N days'
                    : 'Repeat every N months',
              ),
            ),
          ],
          const SizedBox(height: TrackXSpace.m),
          Text('Schedule', style: theme.textTheme.labelLarge),
          const SizedBox(height: TrackXSpace.xs),
          Row(
            children: [
              Expanded(
                child: pickerTile(
                  label: 'Start date',
                  value: formatDayKey(_startDate),
                  icon: Icons.calendar_today_outlined,
                  onTap: _pickStartDate,
                ),
              ),
              const SizedBox(width: TrackXSpace.s),
              Expanded(
                child: pickerTile(
                  label: 'Time',
                  value: _time.format(context),
                  icon: Icons.schedule_outlined,
                  onTap: _pickTime,
                ),
              ),
            ],
          ),
          const SizedBox(height: TrackXSpace.s),
          pickerTile(
            label: 'End date',
            value: _endDate == null
                ? 'Optional · No end date'
                : formatDayKey(_endDate!),
            icon: Icons.event_busy_outlined,
            onTap: _pickEndDate,
            onClear: _endDate == null
                ? null
                : () => setState(() => _endDate = null),
          ),
          if (showMonthEndPolicy) ...[
            const SizedBox(height: TrackXSpace.m),
            DropdownButtonFormField<MonthEndPolicy>(
              initialValue: _monthEndPolicy,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Shorter months (e.g. Feb / 30-day months)',
              ),
              items: [
                for (final p in MonthEndPolicy.values)
                  DropdownMenuItem(value: p, child: Text(p.label)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _monthEndPolicy = value);
              },
            ),
          ],
          const SizedBox(height: TrackXSpace.m),
          Text('Advance notice', style: theme.textTheme.labelLarge),
          const SizedBox(height: TrackXSpace.xs),
          Wrap(
            spacing: TrackXSpace.s,
            runSpacing: TrackXSpace.xs,
            children: [
              for (final days in [0, 1, 2, 3, 7])
                optionChip(
                  label: days == 0 ? 'On due day' : '${days}d before',
                  selected: _advanceDays == days,
                  onSelected: () => setState(() => _advanceDays = days),
                ),
            ],
          ),
          const SizedBox(height: TrackXSpace.m),
          Text('Snooze duration', style: theme.textTheme.labelLarge),
          const SizedBox(height: TrackXSpace.xs),
          Wrap(
            spacing: TrackXSpace.s,
            runSpacing: TrackXSpace.xs,
            children: [
              for (final (mins, label) in [
                (15, '15 min'),
                (30, '30 min'),
                (60, '1 hour'),
                (120, '2 hours'),
              ])
                optionChip(
                  label: label,
                  selected: _snoozeMinutes == mins,
                  onSelected: () => setState(() => _snoozeMinutes = mins),
                ),
            ],
          ),
          const SizedBox(height: TrackXSpace.m),
          TextField(
            controller: _note,
            textCapitalization: TextCapitalization.sentences,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: 'Default debit note (optional)',
              hintText: 'Applied when confirming the debit',
              counterText: '',
            ),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: TrackXSpace.m),
            Text(error, style: TextStyle(color: colors.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(
            widget.existing == null ? 'Save reminder' : 'Update reminder',
          ),
        ),
      ],
    );
  }
}
