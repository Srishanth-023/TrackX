import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../core/firestore_requests.dart';
import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import '../reminders/reminders.dart';
import '../wallets/wallets.dart';
import 'debts.dart';

Future<bool?> showCreateDebtSheet({
  required BuildContext context,
  required WalletBalance balance,
  required DebtRepository debts,
}) => showFinanceSheet<bool>(
  context: context,
  protectInput: true,
  builder: (_) => _DebtFormSheet(balance: balance, debts: debts),
);

class DebtManagementPage extends StatefulWidget {
  const DebtManagementPage({
    super.key,
    required this.debts,
    required this.readBalance,
    this.onChanged,
  });

  final DebtRepository debts;
  final Future<WalletBalance?> Function() readBalance;
  final VoidCallback? onChanged;

  @override
  State<DebtManagementPage> createState() => _DebtManagementPageState();
}

typedef _LoadedDebts = ({
  WalletBalance? balance,
  List<DebtRecord> debts,
  List<DebtRepayment> repayments,
});

class _DebtManagementPageState extends State<DebtManagementPage> {
  Future<_LoadedDebts>? _load;
  DebtStatus? _filter;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load = _fetch();
  }

  Future<_LoadedDebts> _fetch() async {
    final results = await (
      widget.readBalance(),
      widget.debts.fetchDebts(),
      widget.debts.fetchRepayments(),
    ).wait;
    return (balance: results.$1, debts: results.$2, repayments: results.$3);
  }

  Future<void> _reload() async {
    final next = _fetch();
    setState(() {
      _load = next;
    });
    await next;
  }

  Future<void> _createDebt(WalletBalance balance) async {
    if (_busy) return;
    final created = await showCreateDebtSheet(
      context: context,
      balance: balance,
      debts: widget.debts,
    );
    if (created == true && mounted) {
      widget.onChanged?.call();
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Debt recorded.')));
    }
  }

  Future<void> _editDebt(WalletBalance balance, DebtRecord debt) async {
    if (_busy) return;
    final saved = await showFinanceSheet<bool>(
      context: context,
      protectInput: true,
      builder: (_) =>
          _DebtFormSheet(balance: balance, debts: widget.debts, existing: debt),
    );
    if (saved == true && mounted) {
      widget.onChanged?.call();
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Debt details updated.')));
    }
  }

  Future<void> _recordRepayment(WalletBalance balance, DebtRecord debt) async {
    if (_busy || debt.outstandingPaise <= 0 || debt.cancelled) return;
    final recorded = await showFinanceSheet<bool>(
      context: context,
      protectInput: true,
      builder: (_) =>
          _RepaymentSheet(balance: balance, debts: widget.debts, debt: debt),
    );
    if (recorded == true && mounted) {
      widget.onChanged?.call();
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Repayment recorded.')));
    }
  }

  Future<void> _cancelDebt(DebtRecord debt) async {
    if (_busy || debt.cancelled) return;
    if (debt.repaidPaise > 0) {
      _showError('Reverse repayments before cancelling this debt.');
      return;
    }
    final ok = await showFinanceSheet<bool>(
      context: context,
      builder: (dialogContext) => FinanceSheet(
        title: 'Cancel recorded debt?',
        body: Text(
          'This will safely reverse the ${formatRupees(debt.amountLentPaise)} deduction for ${debt.borrowerName} and mark the debt as cancelled.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reverse & cancel'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.debts.cancelDebt(
        operationId: LedgerIntent.newOperationId(),
        debt: debt,
      );
      widget.onChanged?.call();
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Debt cancelled & reversed.')),
      );
    } on Exception catch (error) {
      if (!mounted) return;
      _showError(_errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _errorMessage(Object? error) => switch (error) {
    LedgerFailure(:final message) => message,
    FirestoreFailure(:final message) => message,
    _ => 'TrackX couldn’t complete that debt update. Try again.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Debt management')),
      floatingActionButton: FutureBuilder<_LoadedDebts>(
        future: _load,
        builder: (context, snapshot) {
          final balance = snapshot.data?.balance;
          if (balance == null) return const SizedBox.shrink();
          return FloatingActionButton.extended(
            onPressed: _busy ? null : () => _createDebt(balance),
            icon: const Icon(Icons.add),
            label: const Text('Lend money'),
          );
        },
      ),
      body: FutureBuilder<_LoadedDebts>(
        future: _load,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(TrackXSpace.gutter),
              child: FinanceSkeleton(label: 'Loading debts'),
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
          final now = DateTime.now();
          final summary = DebtSummary.summarize(data.debts, now: now);
          final filtered = _filter == null
              ? data.debts
              : data.debts
                    .where((d) => d.statusAt(now) == _filter)
                    .toList(growable: false);
          final repaymentsByDebt = <String, List<DebtRepayment>>{};
          for (final rep in data.repayments) {
            repaymentsByDebt.putIfAbsent(rep.debtId, () => []).add(rep);
          }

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
                FinancePanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Total outstanding',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.xs),
                      FinanceAmount(
                        summary.totalOutstandingPaise,
                        style: theme.textTheme.headlineMedium,
                      ),
                      const SizedBox(height: TrackXSpace.m),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Total lent',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                FinanceAmount(
                                  summary.totalLentPaise,
                                  style: theme.textTheme.titleSmall,
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Recovered',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                FinanceAmount(
                                  summary.totalRecoveredPaise,
                                  style: theme.textTheme.titleSmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (summary.overdueCount > 0) ...[
                        const SizedBox(height: TrackXSpace.s),
                        Text(
                          '${summary.overdueCount} overdue repayment${summary.overdueCount == 1 ? '' : 's'}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: TrackXSpace.m),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        showCheckmark: false,
                        label: const Text('All'),
                        selected: _filter == null,
                        onSelected: (selected) {
                          if (selected) setState(() => _filter = null);
                        },
                      ),
                      for (final status in [
                        DebtStatus.outstanding,
                        DebtStatus.partiallyRepaid,
                        DebtStatus.overdue,
                        DebtStatus.fullyRepaid,
                      ]) ...[
                        const SizedBox(width: TrackXSpace.s),
                        ChoiceChip(
                          showCheckmark: false,
                          label: Text(status.label),
                          selected: _filter == status,
                          onSelected: (selected) {
                            if (selected) setState(() => _filter = status);
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: TrackXSpace.m),
                if (filtered.isEmpty)
                  FinanceState(
                    icon: Icons.handshake_outlined,
                    title: data.debts.isEmpty
                        ? 'No debts recorded yet.'
                        : 'No matching debts.',
                    detail: data.debts.isEmpty
                        ? 'Track money you lend to others and record partial or full repayments.'
                        : 'Select another status filter above to inspect your records.',
                  )
                else
                  for (final debt in filtered) ...[
                    _DebtCard(
                      debt: debt,
                      balance: data.balance,
                      repayments: repaymentsByDebt[debt.id] ?? const [],
                      now: now,
                      busy: _busy,
                      onRepay:
                          data.balance == null ||
                              debt.outstandingPaise <= 0 ||
                              debt.cancelled
                          ? null
                          : () => _recordRepayment(data.balance!, debt),
                      onEdit: data.balance == null || debt.cancelled
                          ? null
                          : () => _editDebt(data.balance!, debt),
                      onCancel: debt.cancelled || debt.repaidPaise > 0
                          ? null
                          : () => _cancelDebt(debt),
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

class _DebtCard extends StatelessWidget {
  const _DebtCard({
    required this.debt,
    required this.balance,
    required this.repayments,
    required this.now,
    required this.busy,
    this.onRepay,
    this.onEdit,
    this.onCancel,
  });

  final DebtRecord debt;
  final WalletBalance? balance;
  final List<DebtRepayment> repayments;
  final DateTime now;
  final bool busy;
  final VoidCallback? onRepay;
  final VoidCallback? onEdit;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = TrackXColors.of(context);
    final status = debt.statusAt(now);
    final badgeColor = switch (status) {
      DebtStatus.overdue => colors.error,
      DebtStatus.fullyRepaid => palette.credit,
      DebtStatus.partiallyRepaid => colors.tertiary,
      DebtStatus.cancelled => colors.onSurfaceVariant,
      DebtStatus.outstanding => colors.primary,
    };
    final walletName =
        balance?.nameFor(
          debt.sourceWalletId,
          snapshot: debt.sourceWalletNameSnapshot,
        ) ??
        debt.sourceWalletNameSnapshot ??
        (isCashWalletId(debt.sourceWalletId) ? 'Cash' : 'Digital');
    final actionStyle = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.padded,
      textStyle: theme.textTheme.labelMedium,
    );

    return FinancePanel(
      padding: const EdgeInsets.fromLTRB(
        TrackXSpace.m,
        TrackXSpace.m,
        TrackXSpace.m,
        TrackXSpace.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: badgeColor.withValues(alpha: 0.14),
                foregroundColor: badgeColor,
                child: const Icon(Icons.person_outline_rounded, size: 19),
              ),
              const SizedBox(width: TrackXSpace.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      debt.borrowerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      '$walletName · ${reportingDateLabel(debt.lentAt)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  FinanceAmount(
                    debt.outstandingPaise,
                    style: theme.textTheme.titleMedium,
                  ),
                  Container(
                    margin: const EdgeInsets.only(top: 2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      status.label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: badgeColor,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: TrackXSpace.s),
          Wrap(
            spacing: TrackXSpace.m,
            runSpacing: 2,
            children: [
              Text(
                'Lent ${formatRupees(debt.amountLentPaise)}',
                style: theme.textTheme.bodySmall,
              ),
              if (debt.repaidPaise > 0)
                Text(
                  'Recovered ${formatRupees(debt.repaidPaise)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.credit,
                  ),
                ),
              if (debt.expectedRepaymentDay case final due?)
                Text(
                  'Due $due',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: status == DebtStatus.overdue
                        ? colors.error
                        : colors.onSurfaceVariant,
                  ),
                ),
              if (debt.reminderEnabled &&
                  !debt.isFullyRepaid &&
                  !debt.cancelled)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.notifications_active_outlined,
                      size: 14,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      'Reminder on',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.primary,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (debt.note.isNotEmpty) ...[
            const SizedBox(height: TrackXSpace.xs),
            Text(
              debt.note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          if (repayments.isNotEmpty) ...[
            const SizedBox(height: TrackXSpace.xs),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: TrackXSpace.xs),
              title: Text(
                'Repayment history (${repayments.length})',
                style: theme.textTheme.labelMedium,
              ),
              children: [
                for (final rep in repayments)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${balance?.nameFor(rep.walletId, snapshot: rep.walletNameSnapshot) ?? rep.walletNameSnapshot ?? rep.walletId} · ${reportingDateLabel(rep.occurredAt)}${rep.reversed ? ' · Reversed' : ''}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: rep.reversed
                                  ? colors.error
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        FinanceAmount(
                          rep.amountPaise,
                          style: theme.textTheme.bodySmall?.copyWith(
                            decoration: rep.reversed
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          if (onRepay != null || onEdit != null || onCancel != null) ...[
            const SizedBox(height: TrackXSpace.xs),
            Divider(
              height: 1,
              thickness: 0.7,
              color: colors.outlineVariant.withValues(alpha: 0.6),
            ),
            Wrap(
              spacing: TrackXSpace.xs,
              alignment: WrapAlignment.spaceBetween,
              children: [
                if (onRepay != null)
                  TextButton.icon(
                    style: actionStyle,
                    onPressed: busy ? null : onRepay,
                    icon: const Icon(Icons.payments_outlined, size: 16),
                    label: const Text('Record repayment'),
                  ),
                if (onEdit != null)
                  TextButton.icon(
                    style: actionStyle,
                    onPressed: busy ? null : onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit'),
                  ),
                if (onCancel != null)
                  TextButton.icon(
                    style: actionStyle.copyWith(
                      foregroundColor: WidgetStatePropertyAll(colors.error),
                    ),
                    onPressed: busy ? null : onCancel,
                    icon: const Icon(Icons.undo_rounded, size: 16),
                    label: const Text('Cancel debt'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DebtFormSheet extends StatefulWidget {
  const _DebtFormSheet({
    required this.balance,
    required this.debts,
    this.existing,
  });

  final WalletBalance balance;
  final DebtRepository debts;
  final DebtRecord? existing;

  @override
  State<_DebtFormSheet> createState() => _DebtFormSheetState();
}

class _DebtFormSheetState extends State<_DebtFormSheet> {
  final _borrower = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  late String _walletId;
  late DateTime _lentDate;
  DateTime? _dueDate;
  late bool _reminderEnabled;
  late TimeOfDay _reminderTime;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _borrower.text = existing.borrowerName;
      _note.text = existing.note;
      _walletId = existing.sourceWalletId;
      _lentDate = reportingTime(existing.lentAt);
      final parsedDue = existing.expectedRepaymentDay == null
          ? null
          : parseDayKey(existing.expectedRepaymentDay!);
      _dueDate = parsedDue == null
          ? null
          : DateTime(parsedDue.year, parsedDue.month, parsedDue.day);
      _reminderEnabled = existing.reminderEnabled;
      _reminderTime = TimeOfDay(
        hour: existing.reminderTimeMinutes ~/ 60,
        minute: existing.reminderTimeMinutes % 60,
      );
    } else {
      final now = reportingTime(DateTime.now());
      _lentDate = DateTime(now.year, now.month, now.day);
      _walletId = widget.balance.primaryDigital.id;
      _reminderEnabled = false;
      _reminderTime = const TimeOfDay(hour: 9, minute: 0);
    }
  }

  @override
  void dispose() {
    _borrower.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickLentDate() async {
    final now = reportingTime(DateTime.now());
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _lentDate.isAfter(today) ? today : _lentDate,
      firstDate: DateTime(2020),
      lastDate: today,
    );
    if (!mounted || picked == null) return;
    setState(() => _lentDate = picked);
  }

  Future<void> _pickDueDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate ?? _lentDate.add(const Duration(days: 7)),
      firstDate: _lentDate,
      lastDate: DateTime(2100),
    );
    if (!mounted || picked == null) return;
    setState(() => _dueDate = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _reminderTime,
    );
    if (!mounted || picked == null) return;
    setState(() => _reminderTime = picked);
  }

  Future<void> _submit() async {
    if (_saving) return;
    final name = _borrower.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter the borrower’s name.');
      return;
    }
    if (name.runes.length > maxBorrowerNameLength) {
      setState(
        () => _error =
            'Borrower name can be up to $maxBorrowerNameLength characters.',
      );
      return;
    }
    if (_reminderEnabled && _dueDate == null) {
      setState(
        () => _error = 'Choose an expected repayment date for the reminder.',
      );
      return;
    }
    int amountPaise = 0;
    if (widget.existing == null) {
      final parsed = parseRupees(_amount.text);
      if (parsed == null || parsed <= 0) {
        setState(() => _error = 'Enter a valid amount greater than ₹0.');
        return;
      }
      final available = widget.balance.balanceFor(_walletId) ?? 0;
      if (parsed > available) {
        setState(() => _error = 'Selected wallet has insufficient funds.');
        return;
      }
      amountPaise = parsed;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final dueKey = _dueDate == null ? null : formatDayKey(_dueDate!);
      final reminderMins = _reminderTime.hour * 60 + _reminderTime.minute;
      if (widget.existing case final existing?) {
        await widget.debts.updateDebt(
          debtId: existing.id,
          borrowerName: name,
          expectedRepaymentDay: dueKey,
          note: _note.text.trim(),
          reminderEnabled: _reminderEnabled,
          reminderTimeMinutes: reminderMins,
        );
      } else {
        final now = reportingTime(DateTime.now());
        final isToday =
            _lentDate.year == now.year &&
            _lentDate.month == now.month &&
            _lentDate.day == now.day;
        final lentAt = isToday
            ? DateTime.now()
            : reportingDate(_lentDate.year, _lentDate.month, _lentDate.day, 12);
        await widget.debts.createDebt(
          operationId: LedgerIntent.newOperationId(),
          debtId: newDebtId(),
          borrowerName: name,
          amountPaise: amountPaise,
          sourceWalletId: _walletId,
          lentAt: lentAt,
          expectedRepaymentDay: dueKey,
          note: _note.text.trim(),
          reminderEnabled: _reminderEnabled,
          reminderTimeMinutes: reminderMins,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = switch (error) {
          LedgerFailure(:final message) => message,
          FirestoreFailure(:final message) => message,
          _ => 'TrackX couldn’t save this debt. Try again.',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final walletChoices = [
      (
        id: cashWalletId,
        label: 'Cash (${formatRupees(widget.balance.cashPaise)})',
      ),
      for (final w in widget.balance.digitalWallets)
        (id: w.id, label: '${w.name} (${formatRupees(w.balancePaise)})'),
    ];
    final isEdit = widget.existing != null;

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
                  tooltip: 'Clear due date',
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

    return FinanceSheet(
      title: isEdit ? 'Edit debt details' : 'Lend money',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _borrower,
            textCapitalization: TextCapitalization.words,
            maxLength: maxBorrowerNameLength,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Borrower name',
              hintText: 'e.g. Rohan Sharma',
              counterText: '',
            ),
          ),
          if (!isEdit) ...[
            const SizedBox(height: TrackXSpace.m),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Amount lent (INR)',
                prefixText: '₹ ',
              ),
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
          ],
          const SizedBox(height: TrackXSpace.m),
          Row(
            children: [
              if (!isEdit) ...[
                Expanded(
                  child: pickerTile(
                    label: 'Date lent',
                    value: formatDayKey(_lentDate),
                    icon: Icons.calendar_today_outlined,
                    onTap: _pickLentDate,
                  ),
                ),
                const SizedBox(width: TrackXSpace.s),
              ],
              Expanded(
                child: pickerTile(
                  label: 'Expected repayment',
                  value: _dueDate == null
                      ? 'Optional'
                      : formatDayKey(_dueDate!),
                  icon: Icons.event_available_outlined,
                  onTap: _pickDueDate,
                  onClear: _dueDate == null
                      ? null
                      : () => setState(() {
                          _dueDate = null;
                          _reminderEnabled = false;
                        }),
                ),
              ),
            ],
          ),
          const SizedBox(height: TrackXSpace.s),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Repayment reminder'),
            subtitle: const Text('Notify on expected repayment date'),
            value: _reminderEnabled,
            onChanged: (value) => setState(() => _reminderEnabled = value),
          ),
          if (_reminderEnabled)
            Padding(
              padding: const EdgeInsets.only(bottom: TrackXSpace.s),
              child: pickerTile(
                label: 'Reminder time',
                value: _reminderTime.format(context),
                icon: Icons.schedule_outlined,
                onTap: _pickTime,
              ),
            ),
          const SizedBox(height: TrackXSpace.s),
          TextField(
            controller: _note,
            textCapitalization: TextCapitalization.sentences,
            maxLength: maxNoteLength,
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              hintText: 'Reason or agreement details',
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
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(
            _saving
                ? 'Saving…'
                : isEdit
                ? 'Save changes'
                : 'Confirm debt',
          ),
        ),
      ],
    );
  }
}

class _RepaymentSheet extends StatefulWidget {
  const _RepaymentSheet({
    required this.balance,
    required this.debts,
    required this.debt,
  });

  final WalletBalance balance;
  final DebtRepository debts;
  final DebtRecord debt;

  @override
  State<_RepaymentSheet> createState() => _RepaymentSheetState();
}

class _RepaymentSheetState extends State<_RepaymentSheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  late String _walletId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _amount.text = _editableRupees(widget.debt.outstandingPaise);
    _walletId = widget.balance.isActiveWallet(widget.debt.sourceWalletId)
        ? widget.debt.sourceWalletId
        : widget.balance.primaryDigital.id;
  }

  String _editableRupees(int paise) {
    final whole = paise ~/ 100;
    final rem = paise % 100;
    return rem == 0 ? '$whole' : '$whole.${rem.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final amountPaise = parseRupees(_amount.text);
    if (amountPaise == null || amountPaise <= 0) {
      setState(() => _error = 'Enter a valid repayment amount.');
      return;
    }
    if (amountPaise > widget.debt.outstandingPaise) {
      setState(
        () => _error =
            'Cannot exceed outstanding ${formatRupees(widget.debt.outstandingPaise)}.',
      );
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.debts.recordRepayment(
        operationId: LedgerIntent.newOperationId(),
        debtId: widget.debt.id,
        amountPaise: amountPaise,
        receivingWalletId: _walletId,
        occurredAt: DateTime.now(),
        note: _note.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = switch (error) {
          LedgerFailure(:final message) => message,
          FirestoreFailure(:final message) => message,
          _ => 'TrackX couldn’t record this repayment. Try again.',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final walletChoices = [
      (id: cashWalletId, label: 'Cash'),
      for (final w in widget.balance.digitalWallets) (id: w.id, label: w.name),
    ];
    return FinanceSheet(
      title: 'Record repayment',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${widget.debt.borrowerName} · Outstanding ${formatRupees(widget.debt.outstandingPaise)}',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: TrackXSpace.m),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Received amount (INR)',
              prefixText: '₹ ',
              suffixIcon: TextButton(
                onPressed: () => setState(
                  () => _amount.text = _editableRupees(
                    widget.debt.outstandingPaise,
                  ),
                ),
                child: const Text('Full'),
              ),
            ),
          ),
          const SizedBox(height: TrackXSpace.m),
          DropdownButtonFormField<String>(
            initialValue: _walletId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Receiving wallet'),
            items: [
              for (final w in walletChoices)
                DropdownMenuItem(value: w.id, child: Text(w.label)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _walletId = value);
            },
          ),
          const SizedBox(height: TrackXSpace.m),
          TextField(
            controller: _note,
            textCapitalization: TextCapitalization.sentences,
            maxLength: maxNoteLength,
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              counterText: '',
            ),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: TrackXSpace.m),
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving…' : 'Confirm repayment'),
        ),
      ],
    );
  }
}
