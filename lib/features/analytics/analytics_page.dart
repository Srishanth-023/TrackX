import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import 'cash_flow.dart';

class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({
    super.key,
    required this.ledger,
    required this.home,
    required this.active,
    required this.cacheRevision,
  });

  final LedgerRepository ledger;
  final HomeViewModel home;
  final bool active;
  final int cacheRevision;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  ReportPeriod _period = ReportPeriod.general;
  DateTime _anchor = DateTime.now();
  Future<({CashFlowReport report, WalletBalance? balance})>? _result;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) _result = _load();
  }

  @override
  void didUpdateWidget(covariant AnalyticsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final cacheCleared = oldWidget.cacheRevision != widget.cacheRevision;
    if (cacheCleared) _result = null;
    if (widget.active &&
        (cacheCleared ||
            !oldWidget.active ||
            oldWidget.ledger != widget.ledger)) {
      _result = _load();
    }
  }

  Future<({CashFlowReport report, WalletBalance? balance})> _load() async {
    final period = _period;
    final anchor = _anchor;
    final generation = ++_generation;
    bool isCurrent() => mounted && widget.active && generation == _generation;
    final report = await loadCashFlow(
      widget.ledger,
      period,
      anchor,
      isCurrent: isCurrent,
    );
    if (!isCurrent()) throw const LedgerFailure('Report selection changed.');
    final balance = period == ReportPeriod.general
        ? await widget.home.wallet.readBalance()
        : null;
    return (report: report, balance: balance);
  }

  void _change(ReportPeriod period, DateTime anchor) {
    setState(() {
      _period = period;
      _anchor = anchor;
      _result = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    final window = reportWindow(_period, _anchor);
    final start = reportingDateLabel(window.start);
    final end = reportingDateLabel(
      window.end.subtract(const Duration(microseconds: 1)),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        DropdownButtonFormField<ReportPeriod>(
          initialValue: _period,
          decoration: const InputDecoration(labelText: 'Report period'),
          items: [
            for (final period in ReportPeriod.values)
              DropdownMenuItem(value: period, child: Text(period.label)),
          ],
          onChanged: (period) {
            if (period != null) _change(period, _anchor);
          },
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton(
              tooltip: 'Previous period',
              icon: const Icon(Icons.chevron_left),
              onPressed: () =>
                  _change(_period, shiftReport(_period, _anchor, -1)),
            ),
            Expanded(
              child: Text(
                start == end ? start : '$start – $end',
                textAlign: TextAlign.center,
              ),
            ),
            IconButton(
              tooltip: 'Next period',
              icon: const Icon(Icons.chevron_right),
              onPressed: () =>
                  _change(_period, shiftReport(_period, _anchor, 1)),
            ),
            IconButton(
              tooltip: 'Refresh report',
              icon: const Icon(Icons.refresh),
              onPressed: () => _change(_period, _anchor),
            ),
          ],
        ),
        const Text('Asia/Kolkata'),
        const SizedBox(height: 12),
        FutureBuilder<({CashFlowReport report, WalletBalance? balance})>(
          future: _result,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: 'Loading report',
                  ),
                ),
              );
            }
            final result = snapshot.data;
            if (result == null) {
              final error = snapshot.error;
              return Text(
                error is LedgerFailure ? error.message : 'This report is unavailable. Check your connection and refresh.',
              );
            }
            return _CashFlowContent(
              period: _period,
              report: result.report,
              balance: result.balance,
            );
          },
        ),
      ],
    );
  }
}

class _CashFlowContent extends StatelessWidget {
  const _CashFlowContent({
    required this.period,
    required this.report,
    required this.balance,
  });

  final ReportPeriod period;
  final CashFlowReport report;
  final WalletBalance? balance;

  String _bucketLabel(DateTime instant) {
    final local = reportingTime(instant);
    return switch (period) {
      ReportPeriod.daily => reportingClock(instant),
      ReportPeriod.yearly => reportingDateLabel(instant).split(' ')[1],
      _ => '${local.day}/${local.month}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final summary = [
      if (balance case final wallet?) ...[
        ('Current balance', wallet.totalPaise),
        ('Current Cash', wallet.cashPaise),
        ('Current Digital', wallet.digitalPaise),
      ],
      ('Credits', report.creditPaise),
      ('Debits', report.debitPaise),
      ('Net flow', report.netPaise),
      ('Cash spending', report.cashDebitPaise),
      ('Digital spending', report.digitalDebitPaise),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (label, amount) in summary)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text('$label  ${formatRupees(amount)}'),
                  ),
                if (report.adjustments > 0)
                  Text(
                    '${report.adjustments} balance adjustments excluded from cash flow.',
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (report.creditPaise == 0 && report.debitPaise == 0)
          const Text('No credits or debits in this period.')
        else ...[
          _FlowChart(buckets: report.buckets, label: _bucketLabel),
          ExpansionTile(
            title: const Text('Amounts by interval'),
            children: [
              for (final bucket in report.buckets)
                ListTile(
                  dense: true,
                  title: Text(_bucketLabel(bucket.start)),
                  subtitle: Text(
                    'Credit ${formatRupees(bucket.creditPaise)} · Debit ${formatRupees(bucket.debitPaise)}',
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _FlowChart extends StatelessWidget {
  const _FlowChart({required this.buckets, required this.label});

  final List<CashFlowBucket> buckets;
  final String Function(DateTime) label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final highest = buckets.fold(
      0,
      (highest, bucket) =>
          max(highest, max(bucket.creditPaise, bucket.debitPaise)),
    );
    return Semantics(
      label: 'Cash flow chart. Credit and debit amounts are available by interval below.',
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: max(constraints.maxWidth, buckets.length * 32.0),
            height: 220,
            child: BarChart(
              BarChartData(
                minY: 0,
                maxY: highest / 100 * 1.12,
                borderData: FlBorderData(show: false),
                gridData: const FlGridData(drawVerticalLine: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(),
                  leftTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (value, meta) {
                        final index = value.toInt();
                        if (index < 0 ||
                            index >= buckets.length ||
                            index % 2 != 0) {
                          return const SizedBox.shrink();
                        }
                        return Text(
                          label(buckets[index].start),
                          style: Theme.of(context).textTheme.labelSmall,
                        );
                      },
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (group, groupIndex, rod, rodIndex) {
                      final bucket = buckets[group.x];
                      final amount = rodIndex == 0
                          ? bucket.creditPaise
                          : bucket.debitPaise;
                      final direction = rodIndex == 0 ? 'Credit' : 'Debit';
                      return BarTooltipItem(
                        '$direction ${formatRupees(amount)}',
                        TextStyle(color: colors.onSurface),
                      );
                    },
                    getTooltipColor: (group) => colors.surfaceContainerHigh,
                  ),
                ),
                barGroups: [
                  for (var index = 0; index < buckets.length; index++)
                    BarChartGroupData(
                      x: index,
                      barRods: [
                        BarChartRodData(
                          toY: buckets[index].creditPaise / 100,
                          color: colors.primary,
                          width: 7,
                        ),
                        BarChartRodData(
                          toY: buckets[index].debitPaise / 100,
                          color: colors.error,
                          width: 7,
                        ),
                      ],
                    ),
                ],
              ),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
            ),
          ),
        ),
      ),
    );
  }
}
