import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../app/trackx_typography.dart';

import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../home/home_view_model.dart';
import 'ledger.dart';

class LedgerDialog extends StatefulWidget {
  const LedgerDialog({
    super.key,
    required this.kind,
    required this.repository,
    required this.onUnconfirmed,
    this.onCommitted,
    this.wallet = WalletKind.cash,
    this.balancePaise,
    this.cashPaise,
    this.digitalPaise,
    this.readBalance,
    this.retry,
    this.entry,
  });

  final EntryKind kind;
  final LedgerRepository repository;
  final ValueChanged<LedgerIntent?> onUnconfirmed;
  final ValueChanged<LedgerIntent>? onCommitted;
  final WalletKind wallet;
  final int? balancePaise;
  final int? cashPaise;
  final int? digitalPaise;
  final Future<WalletBalance?> Function()? readBalance;
  final LedgerIntent? retry;
  final LedgerEntry? entry;

  @override
  State<LedgerDialog> createState() => _LedgerDialogState();
}

class _LedgerDialogState extends State<LedgerDialog> {
  final _form = GlobalKey<FormState>();
  late WalletKind _wallet =
      widget.retry?.wallet ?? widget.entry?.wallet ?? widget.wallet;
  late LedgerIntent? _intent = widget.retry;
  late bool _unconfirmed = widget.retry != null;
  late final _amount = TextEditingController(
    text: _input(widget.retry?.amountPaise ?? _initialPaise),
  );
  late final _note = TextEditingController(
    text: widget.retry?.note ?? widget.entry?.note,
  );
  late DateTime? _occurrence =
      widget.retry?.occurredAt ?? widget.entry?.occurredAt;
  String? _error;
  bool _busy = false;
  late WalletBalance? _balance = switch ((
    widget.cashPaise,
    widget.digitalPaise,
  )) {
    (final cash?, final digital?) => WalletBalance(
      cashPaise: cash,
      digitalPaise: digital,
    ),
    _ => null,
  };
  bool _loadingBalance = false;

  bool get _transfer => widget.kind == EntryKind.transfer;

  int? get _initialPaise =>
      widget.entry?.amountPaise ??
      (widget.kind == EntryKind.adjustment ? widget.balancePaise : null);

  String? _input(int? paise) {
    if (paise == null) return null;
    return '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    if (_transfer && _balance == null) _refreshBalance();
  }

  Future<void> _refreshBalance() async {
    final readBalance = widget.readBalance;
    if (!_transfer || readBalance == null || _loadingBalance) return;
    setState(() => _loadingBalance = true);
    WalletBalance? balance;
    try {
      balance = await readBalance();
    } on Exception {
      // Saving still uses the authoritative wallet transaction.
    } finally {
      if (mounted) {
        setState(() {
          _balance = balance;
          _loadingBalance = false;
        });
      }
    }
  }

  LedgerIntent _newIntent(String id, int paise) => LedgerIntent(
    operationId: id,
    kind: widget.kind,
    wallet: _wallet,
    destination: _transfer ? _wallet.other : null,
    amountPaise: paise,
    note: _note.text.trim(),
    occurredAt: _occurrence ?? DateTime.now(),
    entryId: widget.entry?.id,
    expectedRevision: widget.entry?.revision,
  );

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || (!_unconfirmed && _form.currentState?.validate() != true)) {
      return;
    }
    final intent =
        _intent ??
        _newIntent(LedgerIntent.newOperationId(), parseRupees(_amount.text)!);
    _intent = intent;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.commit(intent);
      widget.onUnconfirmed(null);
      if (mounted) widget.onCommitted?.call(intent);
      if (mounted) {
        if (!MediaQuery.disableAnimationsOf(context)) {
          HapticFeedback.selectionClick();
        }
        Navigator.of(context).pop(true);
      }
    } on LedgerFailure catch (error) {
      _showFailure(error.message, uncertain: error.uncertain);
    } on Exception {
      _showFailure(
        'TrackX couldn’t confirm the transaction. Retry to check its status.',
        uncertain: true,
      );
    }
  }

  void _showFailure(String message, {required bool uncertain}) {
    widget.onUnconfirmed(uncertain ? _intent : null);
    if (!mounted) return;
    setState(() {
      _error = message;
      _busy = false;
      _unconfirmed = uncertain;
      if (!uncertain) _intent = null;
    });
    if (!uncertain) _refreshBalance();
  }

  void _setWallet(WalletKind wallet) => setState(() {
    _wallet = wallet;
    _error = null;
  });

  Widget _transferPreview(BuildContext context) {
    final balance = _balance;
    final paise = parseRupees(_amount.text);
    final figures = TrackXTypography.financial(
      Theme.of(context).textTheme.bodyMedium!,
    );
    String? message;
    WalletBalance? projected;
    if (_unconfirmed) {
      message = 'Retry to confirm whether this transfer was saved.';
    } else if (_loadingBalance) {
      message = 'Checking wallet balances…';
    } else if (balance == null) {
      message = 'TrackX will check both balances when you confirm.';
    } else if (paise == null || paise == 0) {
      message = 'Enter an amount to preview both balances.';
    } else {
      try {
        final mutation = planLedgerMutation(
          _newIntent('', paise),
          cashPaise: balance.cashPaise,
          digitalPaise: balance.digitalPaise,
          previous: widget.entry,
        );
        projected = WalletBalance(
          cashPaise: balance.cashPaise + mutation.cashDelta,
          digitalPaise: balance.digitalPaise + mutation.digitalDelta,
        );
      } on LedgerFailure catch (failure) {
        message = failure.message;
      }
    }
    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FinanceHeading('Transfer preview'),
          const SizedBox(height: TrackXSpace.s),
          if (projected != null) ...[
            Text('Cash  ${formatRupees(projected.cashPaise)}', style: figures),
            Text(
              'Digital  ${formatRupees(projected.digitalPaise)}',
              style: figures,
            ),
            const SizedBox(height: TrackXSpace.xs),
            Text(
              'Total stays ${formatRupees(projected.totalPaise)}',
              style: figures.copyWith(fontWeight: FontWeight.w600),
            ),
          ] else
            Text(message!),
        ],
      ),
    );
  }

  Future<void> _chooseOccurrence() async {
    final current = reportingTime(_occurrence ?? DateTime.now());
    final now = reportingTime(DateTime.now());
    final today = DateTime(now.year, now.month, now.day);
    final selected = DateTime(current.year, current.month, current.day);
    final date = await showDatePicker(
      context: context,
      initialDate: selected.isAfter(today) ? today : selected,
      firstDate: DateTime(current.year < 1900 ? current.year : 1900),
      lastDate: today,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current.hour, minute: current.minute),
    );
    if (time == null || !mounted) return;
    final chosen = reportingDate(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (chosen.isAfter(DateTime.now())) {
      setState(
        () => _error = 'Choose a date and time that has already occurred.',
      );
      return;
    }
    setState(() {
      _occurrence = chosen;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final figures = TrackXTypography.financial(theme.textTheme.bodyMedium!);
    final adjustment = widget.kind == EntryKind.adjustment;
    final entry = widget.entry;
    final editing = entry != null || widget.retry?.isEdit == true;
    final editable = !_busy && !_unconfirmed;
    final current = _wallet == WalletKind.cash
        ? _balance?.cashPaise
        : _balance?.digitalPaise;
    final fieldText = _input(_initialPaise) ?? '';
    final changed =
        editable &&
        (_amount.text != fieldText ||
            _note.text != (entry?.note ?? '') ||
            _wallet != (entry?.wallet ?? widget.wallet) ||
            _occurrence != entry?.occurredAt);
    return PopScope(
      canPop: !_busy && !changed,
      child: FinanceSheet(
        title: adjustment
            ? 'Edit ${_wallet.label} balance'
            : _transfer && !editing
            ? 'Transfer between wallets'
            : editing
            ? 'Edit ${widget.kind.label.toLowerCase()}'
            : widget.kind.label,
        body: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_transfer && !editing) ...[
                const Text('Move money between Cash and Digital.'),
                const SizedBox(height: TrackXSpace.s),
              ],
              if (entry != null) ...[
                Text(
                  'Saved: ${formatRupees(entry.amountPaise)} · ${entry.walletLabel}',
                  style: figures,
                ),
                Text(
                  '${reportingDateLabel(entry.occurredAt)} at ${reportingClock(entry.occurredAt)}',
                ),
                const SizedBox(height: 12),
              ],
              if (_transfer) ...[
                Row(
                  children: [
                    const Expanded(child: Text('From wallet')),
                    IconButton(
                      tooltip: 'Switch transfer direction',
                      icon: const Icon(Icons.swap_vert_rounded),
                      onPressed: editable
                          ? () => _setWallet(_wallet.other)
                          : null,
                    ),
                  ],
                ),
                _walletPicker(_wallet, editable ? _setWallet : null),
                if (current != null) ...[
                  const SizedBox(height: TrackXSpace.s),
                  Text(
                    'Available in ${_wallet.label}: ${formatRupees(current)}',
                    style: figures,
                  ),
                ],
                const SizedBox(height: TrackXSpace.m),
                const Text('To wallet'),
                const SizedBox(height: TrackXSpace.xs),
                _walletPicker(
                  _wallet.other,
                  editable ? (target) => _setWallet(target.other) : null,
                ),
                const SizedBox(height: TrackXSpace.l),
              ],
              TextFormField(
                controller: _amount,
                autofocus: editable && !editing && !_transfer,
                onChanged: (_) => setState(() {}),
                enabled: editable,
                style: TrackXTypography.financial(
                  theme.textTheme.headlineSmall!,
                ),
                textInputAction: adjustment
                    ? TextInputAction.done
                    : TextInputAction.next,
                onFieldSubmitted: adjustment && editable
                    ? (_) => _save()
                    : null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: adjustment ? 'New balance' : 'Amount',
                  prefixText: '₹ ',
                ),
                validator: (value) {
                  final input = value?.trim() ?? '';
                  final paise = parseRupees(input);
                  if (_transfer) {
                    if (input.isEmpty) return 'Enter an amount to transfer.';
                    if (paise == 0 || input.startsWith('-')) {
                      return 'Enter an amount greater than ₹0.00.';
                    }
                    if (RegExp(r'^\d+\.\d{3,}$').hasMatch(input)) {
                      return 'Use up to two decimal places.';
                    }
                  }
                  if (paise == null || (!adjustment && paise == 0)) {
                    return 'Enter a valid amount up to ₹10,00,000.00.';
                  }
                  return null;
                },
              ),
              if (!adjustment && !_transfer) ...[
                const SizedBox(height: TrackXSpace.l),
                Text('Wallet', style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: TrackXSpace.s),
                _walletPicker(_wallet, editable ? _setWallet : null),
                if (current != null) ...[
                  const SizedBox(height: TrackXSpace.s),
                  Text(
                    'Available in ${_wallet.label}: ${formatRupees(current)}',
                    style: figures,
                  ),
                ],
              ],
              if (!adjustment) ...[
                const SizedBox(height: TrackXSpace.l),
                TextFormField(
                  controller: _note,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.done,
                  enabled: editable,
                  maxLength: maxNoteLength,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                  ),
                  validator: (value) =>
                      (value?.runes.length ?? 0) > maxNoteLength
                      ? 'Use up to 200 characters.'
                      : null,
                ),
              ],
              if (_occurrence case final occurrence? when editing)
                TextButton(
                  onPressed: editable ? _chooseOccurrence : null,
                  child: Text(
                    '${reportingDateLabel(occurrence)} · ${reportingClock(occurrence)} IST',
                  ),
                ),
              if (_transfer) ...[
                const SizedBox(height: TrackXSpace.m),
                _transferPreview(context),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: TrackXSpace.s),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(_unconfirmed ? 'Close' : 'Cancel'),
          ),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(
              _busy
                  ? 'Saving…'
                  : _unconfirmed
                  ? 'Retry'
                  : _transfer && !editing
                  ? 'Confirm transfer'
                  : 'Save',
            ),
          ),
        ],
      ),
    );
  }

  Widget _walletPicker(
    WalletKind selected,
    ValueChanged<WalletKind>? onChanged,
  ) => SegmentedButton<WalletKind>(
    segments: [
      for (final wallet in WalletKind.values)
        ButtonSegment(value: wallet, label: Text(wallet.label)),
    ],
    selected: {selected},
    showSelectedIcon: false,
    onSelectionChanged: onChanged == null
        ? null
        : (selection) => onChanged(selection.single),
  );
}
