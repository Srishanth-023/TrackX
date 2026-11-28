import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../app/trackx_typography.dart';

import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import 'ledger.dart';

class LedgerDialog extends StatefulWidget {
  const LedgerDialog({
    super.key,
    required this.kind,
    required this.repository,
    required this.onUnconfirmed,
    this.wallet = WalletKind.cash,
    this.balancePaise,
    this.cashPaise,
    this.digitalPaise,
    this.retry,
    this.entry,
  });

  final EntryKind kind;
  final LedgerRepository repository;
  final ValueChanged<LedgerIntent?> onUnconfirmed;
  final WalletKind wallet;
  final int? balancePaise;
  final int? cashPaise;
  final int? digitalPaise;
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

  int? get _initialPaise =>
      widget.entry?.amountPaise ??
      (widget.kind == EntryKind.adjustment ? widget.balancePaise : null);

  String? _input(int? paise) {
    if (paise == null) return null;
    return '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';
  }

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
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: widget.kind,
          wallet: _wallet,
          amountPaise: parseRupees(_amount.text)!,
          note: _note.text.trim(),
          occurredAt: _occurrence ?? DateTime.now(),
          entryId: widget.entry?.id,
          expectedRevision: widget.entry?.revision,
        );
    _intent = intent;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.commit(intent);
      widget.onUnconfirmed(null);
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
        ? widget.cashPaise
        : widget.digitalPaise;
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
            : editing
            ? 'Edit ${widget.kind.label.toLowerCase()}'
            : widget.kind.label,
        body: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (entry != null) ...[
                Text(
                  'Saved: ${formatRupees(entry.amountPaise)} · ${entry.wallet.label}',
                  style: figures,
                ),
                Text(
                  '${reportingDateLabel(entry.occurredAt)} at ${reportingClock(entry.occurredAt)}',
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _amount,
                autofocus: editable && !editing,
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
                  final paise = parseRupees(value ?? '');
                  if (paise == null || (!adjustment && paise == 0)) {
                    return 'Enter a valid amount up to ₹10,00,000.00.';
                  }
                  return null;
                },
              ),
              if (!adjustment) ...[
                const SizedBox(height: TrackXSpace.l),
                Text('Wallet', style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: TrackXSpace.s),
                SegmentedButton<WalletKind>(
                  segments: [
                    for (final wallet in WalletKind.values)
                      ButtonSegment(value: wallet, label: Text(wallet.label)),
                  ],
                  selected: {_wallet},
                  showSelectedIcon: false,
                  onSelectionChanged: editable
                      ? (selection) =>
                            setState(() => _wallet = selection.single)
                      : null,
                ),
                if (current != null) ...[
                  const SizedBox(height: TrackXSpace.s),
                  Text(
                    'Available in ${_wallet.label}: ${formatRupees(current)}',
                    style: figures,
                  ),
                ],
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
                  : 'Save',
            ),
          ),
        ],
      ),
    );
  }
}
