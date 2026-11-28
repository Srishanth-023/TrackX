import 'package:flutter/material.dart';

import '../../core/format_rupees.dart';
import '../ledger/ledger.dart';
import '../ledger/ledger_dialog.dart';
import 'home_view_model.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.viewModel,
    required this.hasSampleData,
    this.ledger,
    this.refreshRevision = 0,
    this.active = true,
    this.onUnconfirmed,
    this.initialPending,
    this.blockedByOtherOperation = false,
  });

  final HomeViewModel viewModel;
  final bool hasSampleData;
  final LedgerRepository? ledger;
  final int refreshRevision;
  final bool active;
  final ValueChanged<bool>? onUnconfirmed;
  final LedgerIntent? initialPending;
  final bool blockedByOtherOperation;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late Future<HomeSnapshot>? _snapshot = widget.active
      ? widget.viewModel.load()
      : null;
  late LedgerIntent? _unconfirmed = widget.initialPending;

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshRevision != oldWidget.refreshRevision ||
        (!oldWidget.active && widget.active)) {
      _snapshot = widget.active ? widget.viewModel.load() : null;
    }
  }

  Future<void> _refresh() async {
    final snapshot = widget.viewModel.load();
    setState(() {
      _snapshot = snapshot;
    });
    try {
      await snapshot;
    } catch (_) {
      // The FutureBuilder renders the read failure and its retry control.
    }
  }

  Future<void> _open(
    EntryKind kind, {
    WalletKind wallet = WalletKind.cash,
    int? balancePaise,
  }) async {
    final ledger = widget.ledger;
    if (ledger == null) return;
    final pending = _unconfirmed;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => LedgerDialog(
        kind: pending?.kind ?? kind,
        wallet: wallet,
        balancePaise: balancePaise,
        retry: pending,
        repository: ledger,
        onUnconfirmed: (intent) {
          if (!mounted) return;
          widget.onUnconfirmed?.call(intent != null);
          setState(() => _unconfirmed = intent);
        },
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Transaction saved.')));
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    final theme = Theme.of(context);

    final content = FutureBuilder<HomeSnapshot>(
      future: _snapshot,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Loading balances',
            ),
          );
        }
        if (snapshot.hasError) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Balances are unavailable.'),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonal(
                  onPressed: _refresh,
                  child: const Text('Try again'),
                ),
              ),
            ],
          );
        }
        final home = snapshot.data;
        final balance = home?.balance;
        final nickname = home?.nickname;
        final canWrite =
            widget.ledger != null &&
            _unconfirmed == null &&
            !widget.blockedByOtherOperation &&
            balance != null;
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            key: const PageStorageKey<String>('home'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (nickname != null)
                Text('Hi, $nickname', style: theme.textTheme.titleLarge),
              if (widget.hasSampleData) ...[
                const SizedBox(height: 4),
                Text('Sample balances', style: theme.textTheme.bodyMedium),
              ],
              const SizedBox(height: 16),
              if (balance == null)
                const Text('No wallet balances are available yet.')
              else ...[
                _BalanceCard(
                  label: 'Total available',
                  paise: balance.totalPaise,
                  isTotal: true,
                ),
                const SizedBox(height: 12),
                _BalanceCard(
                  label: 'Cash',
                  paise: balance.cashPaise,
                  icon: Icons.payments_outlined,
                  edit: canWrite
                      ? () => _open(
                          EntryKind.adjustment,
                          wallet: WalletKind.cash,
                          balancePaise: balance.cashPaise,
                        )
                      : null,
                ),
                const SizedBox(height: 8),
                _BalanceCard(
                  label: 'Digital',
                  paise: balance.digitalPaise,
                  icon: Icons.account_balance_wallet_outlined,
                  edit: canWrite
                      ? () => _open(
                          EntryKind.adjustment,
                          wallet: WalletKind.digital,
                          balancePaise: balance.digitalPaise,
                        )
                      : null,
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: canWrite
                          ? () => _open(EntryKind.credit)
                          : null,
                      child: const Text('Credit'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: canWrite ? () => _open(EntryKind.debit) : null,
                      child: const Text('Debit'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    final pending = _unconfirmed;
    if (pending == null) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextButton(
            onPressed: () => _open(pending.kind),
            child: const Text('Check transaction status'),
          ),
        ),
        Expanded(child: content),
      ],
    );
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({
    required this.label,
    required this.paise,
    this.icon,
    this.isTotal = false,
    this.edit,
  });

  final String label;
  final int paise;
  final IconData? icon;
  final bool isTotal;
  final VoidCallback? edit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      color: isTotal ? colors.primaryContainer : colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (icon != null) ...[
              Icon(icon, color: colors.primary),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: isTotal
                          ? colors.onPrimaryContainer
                          : colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formatRupees(paise),
                    style:
                        (isTotal
                                ? theme.textTheme.headlineLarge
                                : theme.textTheme.titleLarge)
                            ?.copyWith(
                              color: isTotal
                                  ? colors.onPrimaryContainer
                                  : colors.onSurface,
                            ),
                  ),
                ],
              ),
            ),
            if (edit != null)
              IconButton(
                onPressed: edit,
                tooltip: 'Edit $label balance',
                icon: const Icon(Icons.edit_outlined),
              ),
          ],
        ),
      ),
    );
  }
}
