import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../core/format_rupees.dart';
import '../home/home_view_model.dart';
import 'ledger.dart';

class ReversalSheet extends StatefulWidget {
  const ReversalSheet({
    super.key,
    required this.intent,
    required this.repository,
    required this.onUnconfirmed,
    this.original,
    this.readBalance,
    this.showAmount = true,
  });

  final LedgerIntent intent;
  final LedgerRepository repository;
  final ValueChanged<LedgerIntent?> onUnconfirmed;
  final LedgerEntry? original;
  final Future<WalletBalance?> Function()? readBalance;
  final bool showAmount;

  @override
  State<ReversalSheet> createState() => _ReversalSheetState();
}

class _ReversalSheetState extends State<ReversalSheet> {
  bool _busy = false;
  bool _uncertain = false;
  String? _error;
  late final _projection = _projectBalance();

  @override
  void initState() {
    super.initState();
    if (widget.original == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _submit();
      });
    }
  }

  Future<int> _projectBalance() async {
    final balance = await widget.readBalance?.call();
    if (balance == null) {
      throw const LedgerFailure(
        'TrackX couldn’t verify the wallet balance. Reopen this transaction to try again.',
      );
    }
    final result = planLedgerMutation(
      widget.intent,
      cashPaise: balance.cashPaise,
      digitalBalances: balance.activeDigitalBalances,
      previous: widget.original,
    );
    final wid = widget.intent.walletId;
    return (balance.balanceFor(wid) ?? 0) +
        (widget.intent.walletCategory == WalletKind.cash
            ? result.cashDelta
            : (result.digitalDeltas[wid] ?? 0));
  }

  Future<void> _submit() async {
    if (_busy || (_error != null && !_uncertain)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.commit(widget.intent);
      widget.onUnconfirmed(null);
      if (mounted) Navigator.of(context).pop(true);
    } on LedgerFailure catch (failure) {
      _showFailure(failure.message, uncertain: failure.uncertain);
    } on Exception {
      _showFailure(
        'TrackX couldn’t confirm the reversal. Retry to check its status.',
        uncertain: true,
      );
    }
  }

  void _showFailure(String message, {required bool uncertain}) {
    widget.onUnconfirmed(uncertain ? widget.intent : null);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _uncertain = uncertain;
      _error = message;
    });
  }

  Widget _sheet({int? projected, bool loading = false, String? previewError}) {
    final intent = widget.intent;
    final original = widget.original;
    final amount = formatRupees(intent.amountPaise);
    final showProgress = _busy || (original == null && _error == null);
    return PopScope(
      canPop: !showProgress,
      child: FinanceSheet(
        title: 'Reverse transaction',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.showAmount
                  ? '$amount · ${intent.walletNameSnapshot ?? (intent.walletCategory == WalletKind.cash ? 'Cash' : 'Digital')}'
                  : (intent.walletNameSnapshot ??
                        (intent.walletCategory == WalletKind.cash
                            ? 'Cash'
                            : 'Digital')),
            ),
            if (original != null) ...[
              const SizedBox(height: TrackXSpace.s),
              Text(
                original.kind == EntryKind.credit
                    ? 'Reversing this credit removes the amount from this wallet.'
                    : 'Reversing this debit returns the amount to this wallet.',
              ),
              const SizedBox(height: TrackXSpace.s),
              if (projected != null)
                Text('Expected balance: ${formatRupees(projected)}'),
            ],
            if (showProgress || loading) ...[
              const SizedBox(height: TrackXSpace.m),
              Semantics(
                liveRegion: true,
                child: Text(
                  showProgress
                      ? 'Checking the reversal…'
                      : 'Checking your wallet balance…',
                ),
              ),
              const SizedBox(height: TrackXSpace.s),
              const LinearProgressIndicator(),
            ],
            if ((_error ?? previewError) case final message?) ...[
              const SizedBox(height: TrackXSpace.m),
              Semantics(liveRegion: true, child: Text(message)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: showProgress ? null : () => Navigator.of(context).pop(),
            child: Text(
              _error == null && original != null ? 'Cancel' : 'Close',
            ),
          ),
          if (_uncertain || (original != null && _error == null))
            FilledButton(
              onPressed: _busy || (!_uncertain && projected == null)
                  ? null
                  : _submit,
              child: Text(_uncertain ? 'Retry' : 'Confirm reversal'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.original == null) return _sheet();
    return FutureBuilder<int>(
      future: _projection,
      builder: (context, snapshot) => _sheet(
        projected: snapshot.data,
        loading: snapshot.connectionState != ConnectionState.done,
        previewError: switch (snapshot.error) {
          final LedgerFailure error => error.message,
          null => null,
          _ =>
            'TrackX couldn’t read the balance. Reopen this transaction to try again.',
        },
      ),
    );
  }
}
