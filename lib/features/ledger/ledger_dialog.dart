import 'package:flutter/material.dart';

import 'ledger.dart';

class LedgerDialog extends StatefulWidget {
  const LedgerDialog({
    super.key,
    required this.kind,
    required this.repository,
    required this.onUnconfirmed,
    this.wallet = WalletKind.cash,
    this.balancePaise,
    this.retry,
  });

  final EntryKind kind;
  final LedgerRepository repository;
  final ValueChanged<LedgerIntent?> onUnconfirmed;
  final WalletKind wallet;
  final int? balancePaise;
  final LedgerIntent? retry;

  @override
  State<LedgerDialog> createState() => _LedgerDialogState();
}

class _LedgerDialogState extends State<LedgerDialog> {
  final _form = GlobalKey<FormState>();
  late WalletKind _wallet = widget.retry?.wallet ?? widget.wallet;
  late LedgerIntent? _intent = widget.retry;
  late bool _unconfirmed = widget.retry != null;
  late final _amount = TextEditingController(
    text: _input(widget.retry?.amountPaise ?? widget.balancePaise),
  );
  late final _note = TextEditingController(text: widget.retry?.note);
  String? _error;
  bool _busy = false;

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
          occurredAt: DateTime.now(),
        );
    _intent = intent;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.commit(intent);
      widget.onUnconfirmed(null);
      if (mounted) Navigator.of(context).pop(true);
    } on LedgerFailure catch (error) {
      _showFailure(error.message, uncertain: _unconfirmed || error.uncertain);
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

  @override
  Widget build(BuildContext context) {
    final adjustment = widget.kind == EntryKind.adjustment;
    final editable = !_busy && !_unconfirmed;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(
          adjustment ? 'Edit ${_wallet.label} balance' : widget.kind.label,
        ),
        content: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!adjustment) ...[
                  DropdownButtonFormField<WalletKind>(
                    initialValue: _wallet,
                    decoration: const InputDecoration(labelText: 'Wallet'),
                    items: [
                      for (final wallet in WalletKind.values)
                        DropdownMenuItem(
                          value: wallet,
                          child: Text(wallet.label),
                        ),
                    ],
                    onChanged: editable
                        ? (wallet) {
                            if (wallet != null) {
                              setState(() => _wallet = wallet);
                            }
                          }
                        : null,
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  controller: _amount,
                  enabled: editable,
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
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _note,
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
                if (_error case final error?)
                  Semantics(liveRegion: true, child: Text(error)),
              ],
            ),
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
