import 'package:flutter/material.dart';

import '../../core/format_rupees.dart';
import 'home_view_model.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.viewModel,
    required this.hasSampleData,
  });

  final HomeViewModel viewModel;
  final bool hasSampleData;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late Future<HomeSnapshot> _snapshot = widget.viewModel.load();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return FutureBuilder<HomeSnapshot>(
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
                  onPressed: () {
                    final snapshot = widget.viewModel.load();
                    setState(() {
                      _snapshot = snapshot;
                    });
                  },
                  child: const Text('Try again'),
                ),
              ),
            ],
          );
        }
        final home = snapshot.data;
        final balance = home?.balance;
        final nickname = home?.nickname;
        return ListView(
          key: const PageStorageKey<String>('home'),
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
              ),
              const SizedBox(height: 8),
              _BalanceCard(
                label: 'Digital',
                paise: balance.digitalPaise,
                icon: Icons.account_balance_wallet_outlined,
              ),
            ],
            const SizedBox(height: 16),
            const Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: null,
                    child: Text('Credit'),
                  ),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: null,
                    child: Text('Debit'),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({
    required this.label,
    required this.paise,
    this.icon,
    this.isTotal = false,
  });

  final String label;
  final int paise;
  final IconData? icon;
  final bool isTotal;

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
          ],
        ),
      ),
    );
  }
}
