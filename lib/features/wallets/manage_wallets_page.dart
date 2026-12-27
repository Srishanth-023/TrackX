import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../core/firestore_requests.dart';
import '../../core/format_rupees.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import '../ledger/ledger_dialog.dart';
import '../reminders/reminders.dart';
import 'wallets.dart';

class ManageWalletsPage extends StatefulWidget {
  const ManageWalletsPage({
    super.key,
    required this.readBalance,
    required this.ledger,
    required this.walletManager,
    this.reminders,
    this.onChanged,
  });

  final Future<WalletBalance?> Function() readBalance;
  final LedgerRepository ledger;
  final WalletManagementRepository walletManager;
  final ReminderRepository? reminders;
  final VoidCallback? onChanged;

  @override
  State<ManageWalletsPage> createState() => _ManageWalletsPageState();
}

class _ManageWalletsPageState extends State<ManageWalletsPage> {
  Future<({WalletBalance? balance, List<FinancialReminder> reminders})>? _load;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load = _fetch();
  }

  Future<({WalletBalance? balance, List<FinancialReminder> reminders})>
  _fetch() async {
    final balance = await widget.readBalance();
    final reminders = await widget.reminders?.fetchReminders() ?? const [];
    return (balance: balance, reminders: reminders);
  }

  void _reload({bool notifyParent = false}) {
    if (notifyParent) widget.onChanged?.call();
    setState(() {
      _load = _fetch();
    });
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  String _errorMessage(Object error) => switch (error) {
    LedgerFailure(:final message) => message,
    FirestoreFailure(:final message) => message,
    _ => 'TrackX couldn’t complete that wallet update. Try again.',
  };

  Future<void> _addWallet(WalletBalance balance) async {
    if (_busy || !balance.canAddDigitalWallet) return;
    final existingNames = [
      ...balance.digitalWallets.map((w) => w.name),
      ...balance.archivedWallets.map((w) => w.name),
    ];
    final draft = await showFinanceSheet<_WalletDraft>(
      context: context,
      protectInput: true,
      builder: (_) => _WalletEditorSheet(
        title: 'Add Digital wallet',
        existingNames: existingNames,
        allowOpeningBalance: true,
        initialIcon: WalletIcon.bank,
        initialColor: WalletColor
            .values[balance.digitalWallets.length % WalletColor.values.length],
      ),
    );
    if (!mounted || draft == null) return;
    setState(() => _busy = true);
    try {
      await widget.walletManager.addDigitalWallet(
        operationId: LedgerIntent.newOperationId(),
        walletId: newDigitalWalletId(),
        name: draft.name,
        openingBalancePaise: draft.openingPaise,
        icon: draft.icon,
        color: draft.color,
      );
      _message('Added ${draft.name}.');
      _reload(notifyParent: true);
    } on Exception catch (e) {
      _message(_errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editWallet(
    WalletBalance balance,
    DigitalWalletAccount wallet,
  ) async {
    if (_busy) return;
    final existingNames = [
      for (final w in balance.digitalWallets)
        if (w.id != wallet.id) w.name,
      ...balance.archivedWallets.map((w) => w.name),
    ];
    final draft = await showFinanceSheet<_WalletDraft>(
      context: context,
      protectInput: true,
      builder: (_) => _WalletEditorSheet(
        title: 'Customize ${wallet.name}',
        initialName: wallet.name,
        existingNames: existingNames,
        allowOpeningBalance: false,
        initialIcon: wallet.icon,
        initialColor: wallet.color,
      ),
    );
    if (!mounted || draft == null) return;
    setState(() => _busy = true);
    try {
      await widget.walletManager.updateDigitalWallet(
        operationId: LedgerIntent.newOperationId(),
        walletId: wallet.id,
        name: draft.name,
        icon: draft.icon,
        color: draft.color,
      );
      _message('Updated ${draft.name}.');
      _reload(notifyParent: true);
    } on Exception catch (e) {
      _message(_errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _moveWallet(WalletBalance balance, int index, int delta) async {
    final next = index + delta;
    if (_busy || next < 0 || next >= balance.digitalWallets.length) return;
    final ids = balance.activeDigitalIds.toList();
    final item = ids.removeAt(index);
    ids.insert(next, item);
    setState(() => _busy = true);
    try {
      await widget.walletManager.reorderDigitalWallets(
        operationId: LedgerIntent.newOperationId(),
        orderedIds: ids,
      );
      _reload(notifyParent: true);
    } on Exception catch (e) {
      _message(_errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _adjustBalance(WalletBalance balance, String walletId) async {
    if (_busy) return;
    final saved = await showFinanceSheet<bool>(
      context: context,
      protectInput: true,
      builder: (_) => LedgerDialog(
        kind: EntryKind.adjustment,
        walletId: walletId,
        balance: balance,
        balancePaise: balance.balanceFor(walletId),
        readBalance: widget.readBalance,
        repository: widget.ledger,
        onUnconfirmed: (_) {},
      ),
    );
    if (saved == true) _reload(notifyParent: true);
  }

  Future<void> _archiveWallet(
    WalletBalance balance,
    DigitalWalletAccount wallet,
    List<FinancialReminder> allReminders,
  ) async {
    if (_busy) return;
    if (!balance.canArchiveDigitalWallet) {
      _message('Keep at least one active Digital wallet.');
      return;
    }

    if (wallet.balancePaise > 0) {
      final transferNow = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            '${wallet.name} has ${formatRupees(wallet.balancePaise)}',
          ),
          content: const Text(
            'Transfer the remaining balance to another active wallet before archiving. TrackX never deletes or writes off remaining balances.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Transfer balance'),
            ),
          ],
        ),
      );
      if (!mounted || transferNow != true) return;
      final transferred = await showFinanceSheet<bool>(
        context: context,
        protectInput: true,
        builder: (_) => LedgerDialog(
          kind: EntryKind.transfer,
          walletId: wallet.id,
          initialAmountPaise: wallet.balancePaise,
          balance: balance,
          readBalance: widget.readBalance,
          repository: widget.ledger,
          onUnconfirmed: (_) {},
        ),
      );
      if (transferred == true) _reload(notifyParent: true);
      return;
    }

    final linked = allReminders
        .where(
          (r) => r.walletId == wallet.id && r.status == ReminderStatus.active,
        )
        .toList();
    if (linked.isNotEmpty) {
      final resolved = await showDialog<bool>(
        context: context,
        builder: (context) => _ReminderArchiveDialog(
          wallet: wallet,
          reminders: linked,
          otherWallets: balance.activeSummaries
              .where((w) => w.id != wallet.id)
              .toList(),
          repo: widget.reminders!,
        ),
      );
      if (resolved == true) {
        _reload(notifyParent: true);
      }
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Archive ${wallet.name}?'),
        content: const Text(
          'Transaction history, analytics, and receipts remain intact. You can restore it later if you have fewer than 5 active Digital wallets.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    setState(() => _busy = true);
    try {
      await widget.walletManager.archiveDigitalWallet(
        operationId: LedgerIntent.newOperationId(),
        walletId: wallet.id,
      );
      _message('Archived ${wallet.name}.');
      _reload(notifyParent: true);
    } on Exception catch (e) {
      _message(_errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreWallet(
    WalletBalance balance,
    DigitalWalletAccount archived,
  ) async {
    if (_busy || !balance.canAddDigitalWallet) return;
    setState(() => _busy = true);
    try {
      await widget.walletManager.restoreDigitalWallet(
        operationId: LedgerIntent.newOperationId(),
        walletId: archived.id,
      );
      _message('Restored ${archived.name}.');
      _reload(notifyParent: true);
    } on Exception catch (e) {
      _message(_errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    return Scaffold(
      appBar: AppBar(title: const Text('Manage wallets')),
      body: SafeArea(
        child: FutureBuilder<({WalletBalance? balance, List<FinancialReminder> reminders})>(
          future: _load,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done &&
                snapshot.data == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.all(TrackXSpace.gutter),
                child: FinanceState(
                  icon: Icons.cloud_off_outlined,
                  title: _errorMessage(snapshot.error!),
                  action: FilledButton.tonal(
                    onPressed: _reload,
                    child: const Text('Try again'),
                  ),
                ),
              );
            }
            final balance = snapshot.data?.balance;
            if (balance == null) {
              return const Center(
                child: Text('Wallet information is unavailable right now.'),
              );
            }
            final reminders = snapshot.data?.reminders ?? const [];
            final canAdd = balance.canAddDigitalWallet;
            return RefreshIndicator(
              onRefresh: () async => _reload(),
              child: ListView(
                padding: const EdgeInsets.all(TrackXSpace.gutter),
                children: [
                  FinanceHeading(
                    'Digital wallets (${balance.digitalWallets.length}/$maxActiveDigitalWallets)',
                    description:
                        'Track up to $maxActiveDigitalWallets active bank or UPI accounts alongside Cash.',
                    action: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      onPressed: canAdd && !_busy
                          ? () => _addWallet(balance)
                          : null,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add wallet'),
                    ),
                  ),
                  if (!canAdd) ...[
                    const SizedBox(height: TrackXSpace.s),
                    FinancePanel(
                      padding: const EdgeInsets.all(TrackXSpace.m),
                      child: Text(
                        'Limit reached: You already have $maxActiveDigitalWallets active Digital wallets (6 total including Cash). Archive an unused wallet with ₹0.00 balance to add another.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                  const SizedBox(height: TrackXSpace.m),
                  for (var i = 0; i < balance.digitalWallets.length; i++) ...[
                    Builder(
                      builder: (context) {
                        final w = balance.digitalWallets[i];
                        final accent = w.color.resolve(brightness);
                        final compactActionStyle = TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.padded,
                          textStyle: theme.textTheme.labelMedium,
                        );
                        return FinancePanel(
                          padding: const EdgeInsets.fromLTRB(
                            TrackXSpace.m,
                            TrackXSpace.m,
                            TrackXSpace.s,
                            TrackXSpace.xs,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 20,
                                    backgroundColor: accent.withValues(
                                      alpha: 0.14,
                                    ),
                                    foregroundColor: accent,
                                    child: Icon(w.icon.iconData, size: 20),
                                  ),
                                  const SizedBox(width: TrackXSpace.m),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          w.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleMedium,
                                        ),
                                        const SizedBox(height: 2),
                                        FinanceAmount(
                                          w.balancePaise,
                                          style: theme.textTheme.bodyMedium,
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (balance.digitalWallets.length > 1)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Move ${w.name} up',
                                          visualDensity: VisualDensity.compact,
                                          constraints: const BoxConstraints(
                                            minWidth: 36,
                                            minHeight: 36,
                                          ),
                                          onPressed: !_busy && i > 0
                                              ? () =>
                                                    _moveWallet(balance, i, -1)
                                              : null,
                                          icon: const Icon(
                                            Icons.keyboard_arrow_up_rounded,
                                            size: 20,
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Move ${w.name} down',
                                          visualDensity: VisualDensity.compact,
                                          constraints: const BoxConstraints(
                                            minWidth: 36,
                                            minHeight: 36,
                                          ),
                                          onPressed:
                                              !_busy &&
                                                  i <
                                                      balance
                                                              .digitalWallets
                                                              .length -
                                                          1
                                              ? () => _moveWallet(balance, i, 1)
                                              : null,
                                          icon: const Icon(
                                            Icons.keyboard_arrow_down_rounded,
                                            size: 20,
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                              const SizedBox(height: TrackXSpace.s),
                              Divider(
                                height: 1,
                                thickness: 0.7,
                                color: theme.colorScheme.outlineVariant
                                    .withValues(alpha: 0.6),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: TrackXSpace.xs,
                                runSpacing: 2,
                                alignment: WrapAlignment.spaceBetween,
                                children: [
                                  TextButton.icon(
                                    style: compactActionStyle,
                                    onPressed: _busy
                                        ? null
                                        : () => _editWallet(balance, w),
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 16,
                                    ),
                                    label: const Text('Edit'),
                                  ),
                                  TextButton.icon(
                                    style: compactActionStyle,
                                    onPressed: _busy
                                        ? null
                                        : () => _adjustBalance(balance, w.id),
                                    icon: const Icon(
                                      Icons.tune_outlined,
                                      size: 16,
                                    ),
                                    label: const Text('Adjust'),
                                  ),
                                  if (balance.canArchiveDigitalWallet)
                                    TextButton.icon(
                                      style: compactActionStyle.copyWith(
                                        foregroundColor: WidgetStatePropertyAll(
                                          theme.colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () => _archiveWallet(
                                              balance,
                                              w,
                                              reminders,
                                            ),
                                      icon: const Icon(
                                        Icons.archive_outlined,
                                        size: 16,
                                      ),
                                      label: const Text('Archive'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: TrackXSpace.s),
                  ],
                  const SizedBox(height: TrackXSpace.m),
                  const FinanceHeading('Cash wallet'),
                  const SizedBox(height: TrackXSpace.s),
                  FinancePanel(
                    padding: const EdgeInsets.all(TrackXSpace.m),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: WalletColor.emerald
                              .resolve(brightness)
                              .withValues(alpha: 0.14),
                          foregroundColor: WalletColor.emerald.resolve(
                            brightness,
                          ),
                          child: const Icon(Icons.payments_outlined),
                        ),
                        const SizedBox(width: TrackXSpace.m),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Cash', style: theme.textTheme.titleMedium),
                              FinanceAmount(balance.cashPaise),
                              Text(
                                'Permanent cash ledger',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => _adjustBalance(balance, cashWalletId),
                          child: const Text('Adjust'),
                        ),
                      ],
                    ),
                  ),
                  if (balance.archivedWallets.isNotEmpty) ...[
                    const SizedBox(height: TrackXSpace.l),
                    FinanceHeading(
                      'Archived wallets (${balance.archivedWallets.length})',
                      description:
                          'Historical transactions and analytics stay searchable cleanly.',
                    ),
                    const SizedBox(height: TrackXSpace.s),
                    for (final w in balance.archivedWallets) ...[
                      FinancePanel(
                        padding: const EdgeInsets.symmetric(
                          horizontal: TrackXSpace.m,
                          vertical: TrackXSpace.s,
                        ),
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(w.icon.iconData),
                          title: Text(
                            w.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: const Text('Archived · ₹0.00 balance'),
                          trailing: FilledButton.tonal(
                            onPressed: canAdd && !_busy
                                ? () => _restoreWallet(balance, w)
                                : null,
                            child: const Text('Restore'),
                          ),
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.s),
                    ],
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _WalletDraft {
  const _WalletDraft({
    required this.name,
    required this.openingPaise,
    required this.icon,
    required this.color,
  });
  final String name;
  final int openingPaise;
  final WalletIcon icon;
  final WalletColor color;
}

class _WalletEditorSheet extends StatefulWidget {
  const _WalletEditorSheet({
    required this.title,
    required this.existingNames,
    required this.allowOpeningBalance,
    required this.initialIcon,
    required this.initialColor,
    this.initialName = '',
  });

  final String title;
  final String initialName;
  final List<String> existingNames;
  final bool allowOpeningBalance;
  final WalletIcon initialIcon;
  final WalletColor initialColor;

  @override
  State<_WalletEditorSheet> createState() => _WalletEditorSheetState();
}

class _WalletEditorSheetState extends State<_WalletEditorSheet> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initialName);
  late final _opening = TextEditingController(text: '0.00');
  late WalletIcon _icon = widget.initialIcon;
  late WalletColor _color = widget.initialColor;

  @override
  void dispose() {
    _name.dispose();
    _opening.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return FinanceSheet(
      title: widget.title,
      body: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              autofocus: true,
              maxLength: maxWalletNameLength,
              decoration: const InputDecoration(
                labelText: 'Wallet name',
                hintText: 'e.g. Canara Bank, HDFC Bank, SBI',
              ),
              validator: (v) => validateWalletName(
                v ?? '',
                existingNames: widget.existingNames,
              ),
            ),
            if (widget.allowOpeningBalance) ...[
              const SizedBox(height: TrackXSpace.s),
              TextFormField(
                controller: _opening,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Opening balance',
                  prefixText: '₹ ',
                  helperText:
                      'Defaults to ₹0.00. Nonzero balances are recorded as an auditable adjustment.',
                  helperMaxLines: 3,
                ),
                validator: (v) {
                  final raw = (v ?? '').trim();
                  if (raw.isEmpty) return 'Enter 0.00 or an opening balance.';
                  final paise = parseRupees(raw);
                  if (paise == null || paise < 0 || paise > maxWalletPaise) {
                    return 'Enter an amount from ₹0.00 to ₹10,00,000.00.';
                  }
                  return null;
                },
              ),
            ],
            const SizedBox(height: TrackXSpace.m),
            Text('Icon', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: TrackXSpace.xs),
            Wrap(
              spacing: TrackXSpace.s,
              runSpacing: TrackXSpace.s,
              children: [
                for (final item in WalletIcon.values)
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(item.label),
                    avatar: Icon(
                      item.iconData,
                      size: 18,
                      color: _icon == item
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    selected: _icon == item,
                    side: BorderSide(
                      color: _icon == item
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.outlineVariant,
                    ),
                    onSelected: (_) => setState(() => _icon = item),
                  ),
              ],
            ),
            const SizedBox(height: TrackXSpace.m),
            Text('Colour', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: TrackXSpace.xs),
            Wrap(
              spacing: TrackXSpace.s,
              runSpacing: TrackXSpace.s,
              children: [
                for (final c in WalletColor.values)
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(c.label),
                    avatar: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: c.resolve(brightness),
                        shape: BoxShape.circle,
                        border: _color == c
                            ? Border.all(
                                color: Theme.of(context).colorScheme.surface,
                                width: 1.5,
                              )
                            : null,
                      ),
                      child: _color == c
                          ? const Icon(
                              Icons.check,
                              size: 11,
                              color: Colors.white,
                            )
                          : null,
                    ),
                    selected: _color == c,
                    side: BorderSide(
                      color: _color == c
                          ? c.resolve(brightness)
                          : Theme.of(context).colorScheme.outlineVariant,
                    ),
                    onSelected: (_) => setState(() => _color = c),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (_form.currentState?.validate() != true) return;
            Navigator.pop(
              context,
              _WalletDraft(
                name: _name.text.trim(),
                openingPaise: widget.allowOpeningBalance
                    ? (parseRupees(_opening.text) ?? 0)
                    : 0,
                icon: _icon,
                color: _color,
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _ReminderArchiveDialog extends StatefulWidget {
  const _ReminderArchiveDialog({
    required this.wallet,
    required this.reminders,
    required this.otherWallets,
    required this.repo,
  });

  final DigitalWalletAccount wallet;
  final List<FinancialReminder> reminders;
  final List<WalletSummary> otherWallets;
  final ReminderRepository repo;

  @override
  State<_ReminderArchiveDialog> createState() => _ReminderArchiveDialogState();
}

class _ReminderArchiveDialogState extends State<_ReminderArchiveDialog> {
  late String _targetWalletId = widget.otherWallets.first.id;
  bool _busy = false;

  Future<void> _apply({required bool pause}) async {
    setState(() => _busy = true);
    try {
      for (final r in widget.reminders) {
        await widget.repo.saveReminder(
          FinancialReminder(
            id: r.id,
            title: r.title,
            category: r.category,
            amountPaise: r.amountPaise,
            walletId: pause ? r.walletId : _targetWalletId,
            frequency: r.frequency,
            interval: r.interval,
            startDay: r.startDay,
            endDay: r.endDay,
            timeMinutes: r.timeMinutes,
            monthEndPolicy: r.monthEndPolicy,
            advanceDays: r.advanceDays,
            note: r.note,
            status: pause ? ReminderStatus.paused : r.status,
            snoozedOccurrenceKey: r.snoozedOccurrenceKey,
            snoozedUntil: r.snoozedUntil,
          ),
        );
      }
      if (mounted) Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Active reminders use ${widget.wallet.name}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.reminders.length} active reminder(s) point to ${widget.wallet.name}: ${widget.reminders.map((r) => r.title).join(', ')}. Pause them or choose a new wallet before archiving.',
            ),
            const SizedBox(height: TrackXSpace.m),
            DropdownButtonFormField<String>(
              initialValue: _targetWalletId,
              decoration: const InputDecoration(
                labelText: 'Reassign to wallet',
              ),
              items: [
                for (final w in widget.otherWallets)
                  DropdownMenuItem(value: w.id, child: Text(w.name)),
              ],
              onChanged: _busy
                  ? null
                  : (v) {
                      if (v != null) setState(() => _targetWalletId = v);
                    },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => _apply(pause: true),
          child: const Text('Pause all'),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _apply(pause: false),
          child: const Text('Reassign all'),
        ),
      ],
    );
  }
}
