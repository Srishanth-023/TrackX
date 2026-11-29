import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_header.dart';
import '../../app/trackx_theme.dart';
import '../../app/trackx_typography.dart';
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
    this.preview = false,
    this.onMonthlySnapshot,
    this.onRecordTransaction,
  });

  final LedgerRepository ledger;
  final HomeViewModel home;
  final bool active;
  final int cacheRevision;
  final bool preview;
  final ValueChanged<CashFlowReport>? onMonthlySnapshot;
  final VoidCallback? onRecordTransaction;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  ReportPeriod _period = ReportPeriod.general;
  DateTime _anchor = DateTime.now();
  Future<({CashFlowReport report, WalletBalance? balance})>? _result;
  int _generation = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _result = _load();
  }

  @override
  void didUpdateWidget(covariant AnalyticsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cacheRevision != widget.cacheRevision ||
        oldWidget.ledger != widget.ledger) {
      _generation++;
      _result = null;
    } else if (!widget.active && _loading) {
      _generation++;
      _result = null;
    }
    if (widget.active && _result == null) _result = _load();
  }

  Future<({CashFlowReport report, WalletBalance? balance})> _load() async {
    final period = _period;
    final anchor = _anchor;
    final generation = ++_generation;
    bool isCurrent() => mounted && widget.active && generation == _generation;
    _loading = true;
    try {
      final report = await loadCashFlow(
        widget.ledger,
        period,
        anchor,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) throw const LedgerFailure('Report selection changed.');
      final balance = period == ReportPeriod.general && !widget.preview
          ? await widget.home.wallet.readBalance()
          : null;
      if (period == ReportPeriod.monthly &&
          report.window.contains(DateTime.now())) {
        widget.onMonthlySnapshot?.call(report);
      }
      return (report: report, balance: balance);
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  void _change(ReportPeriod period, DateTime anchor) {
    setState(() {
      _period = period;
      _anchor = anchor;
      _result = _load();
    });
  }

  Future<void> _chooseReportDate() async {
    final current = reportingTime(_anchor);
    final now = reportingTime(DateTime.now());
    final today = DateTime(now.year, now.month, now.day);
    final selected = DateTime(current.year, current.month, current.day);
    final date = await showDatePicker(
      context: context,
      helpText: 'Jump to report date',
      initialDate: selected.isAfter(today) ? today : selected,
      firstDate: DateTime(current.year < 1900 ? current.year : 1900),
      lastDate: today,
    );
    if (!mounted || date == null) return;
    if (date.year == current.year &&
        date.month == current.month &&
        date.day == current.day) {
      return;
    }
    _change(_period, reportingDate(date.year, date.month, date.day));
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && _result == null) return const SizedBox.shrink();
    final window = reportWindow(_period, _anchor);
    final start = reportingDateLabel(window.start);
    final end = reportingDateLabel(
      window.end.subtract(const Duration(microseconds: 1)),
    );
    return ListView(
      key: const PageStorageKey<String>('analytics'),
      padding: const EdgeInsets.fromLTRB(
        TrackXSpace.gutter,
        TrackXSpace.l,
        TrackXSpace.gutter,
        TrackXSpace.xl,
      ),
      children: [
        TrackXHeader(
          active: widget.active,
          title: 'Analytics',
          subtitle: 'Understand your money better.',
          icon: Icons.bar_chart_outlined,
          actions: [
            TrackXHeaderAction(
              icon: Icons.calendar_today_outlined,
              tooltip: 'Choose report date',
              onPressed: _chooseReportDate,
            ),
            TrackXHeaderAction(
              icon: Icons.refresh,
              tooltip: 'Refresh report',
              onPressed: () => _change(_period, _anchor),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.preview) const Text('Visual preview · sample layout'),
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
                      '${start == end ? start : '$start – $end'}\nAsia/Kolkata',
                      style: Theme.of(context).textTheme.labelLarge,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next period',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () =>
                        _change(_period, shiftReport(_period, _anchor, 1)),
                  ),
                ],
              ),
              Wrap(
                spacing: TrackXSpace.s,
                runSpacing: TrackXSpace.xs,
                children: [
                  for (final period in ReportPeriod.values)
                    ChoiceChip(
                      label: Text(
                        period == ReportPeriod.general
                            ? 'Overview'
                            : period.label,
                      ),
                      selected: period == _period,
                      showCheckmark: false,
                      onSelected: (selected) {
                        if (selected) _change(period, _anchor);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.m),
        FutureBuilder<({CashFlowReport report, WalletBalance? balance})>(
          future: _result,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const FinanceSkeleton(label: 'Loading report');
            }
            final result = snapshot.data;
            if (result == null) {
              final error = snapshot.error;
              return FinanceState(
                icon: Icons.cloud_off_outlined,
                title: error is LedgerFailure
                    ? error.message
                    : 'This report is unavailable.',
                action: TextButton(
                  onPressed: () => _change(_period, _anchor),
                  child: const Text('Refresh report'),
                ),
              );
            }
            return _CashFlowContent(
              period: _period,
              report: result.report,
              balance: result.balance,
              onRecordTransaction: widget.onRecordTransaction,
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
    this.onRecordTransaction,
  });

  final VoidCallback? onRecordTransaction;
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
    final theme = Theme.of(context);
    final label = theme.textTheme.labelMedium!;
    final figures = TrackXTypography.financial(theme.textTheme.bodyMedium!);
    final palette = TrackXColors.of(context);
    final hasActivity = report.creditPaise != 0 || report.debitPaise != 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Net flow', style: theme.textTheme.labelLarge),
              const SizedBox(height: TrackXSpace.xs),
              FinanceAmount(
                report.netPaise,
                style: theme.textTheme.headlineLarge,
              ),
              const SizedBox(height: TrackXSpace.m),
              Wrap(
                spacing: TrackXSpace.l,
                runSpacing: TrackXSpace.s,
                children: [
                  Text(
                    'Credits  ${formatRupees(report.creditPaise)}',
                    style: figures.copyWith(color: palette.credit),
                  ),
                  Text(
                    'Debits  ${formatRupees(report.debitPaise)}',
                    style: figures.copyWith(color: palette.debit),
                  ),
                ],
              ),
              if (report.adjustments > 0) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  '${report.adjustments} balance adjustments excluded from cash flow.',
                ),
              ],
              if (report.transfers > 0) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  report.transfers == 1
                      ? '1 internal transfer excluded from cash flow.'
                      : '${report.transfers} internal transfers excluded from cash flow.',
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.l),
        const FinanceHeading('Cash flow'),
        const SizedBox(height: TrackXSpace.s),
        if (!hasActivity)
          FinanceState(
            icon: Icons.bar_chart,
            title: 'No credits or debits in this period.',
            detail: 'Record transactions to see your cash flow here.',
            action: onRecordTransaction == null
                ? null
                : TextButton(
                    onPressed: onRecordTransaction,
                    child: const Text('Go to Home to record'),
                  ),
          )
        else
          FinancePanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: TrackXSpace.l,
                  children: [
                    Text(
                      'Credit · left bar',
                      style: label.copyWith(color: palette.credit),
                    ),
                    Text(
                      'Debit · right bar',
                      style: label.copyWith(color: palette.debit),
                    ),
                  ],
                ),
                const SizedBox(height: TrackXSpace.s),
                _FlowChart(buckets: report.buckets, label: _bucketLabel),
              ],
            ),
          ),
        if (hasActivity) ...[
          ExpansionTile(
            key: const PageStorageKey<String>('amounts-by-interval'),
            title: const Text('Amounts by interval'),
            children: [
              for (final bucket in report.buckets)
                ListTile(
                  dense: true,
                  title: Text(_bucketLabel(bucket.start)),
                  subtitle: Text(
                    'Credit ${formatRupees(bucket.creditPaise)} · Debit ${formatRupees(bucket.debitPaise)}',
                    style: TrackXTypography.financial(
                      theme.textTheme.bodySmall!,
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: TrackXSpace.s),
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const FinanceHeading('Spending by wallet'),
              const SizedBox(height: TrackXSpace.s),
              Text(
                'Cash  ${formatRupees(report.cashDebitPaise)}',
                style: figures,
              ),
              Text(
                'Digital  ${formatRupees(report.digitalDebitPaise)}',
                style: figures,
              ),
              if (report.cashDebitPaise != report.digitalDebitPaise)
                Text(
                  report.cashDebitPaise > report.digitalDebitPaise
                      ? 'More spending came from Cash this period.'
                      : 'More spending came from Digital this period.',
                ),
            ],
          ),
        ),
        if (balance case final wallet?) ...[
          const SizedBox(height: TrackXSpace.l),
          _WalletDistribution(balance: wallet),
        ],
      ],
    );
  }
}

class _WalletDistribution extends StatelessWidget {
  const _WalletDistribution({required this.balance});

  final WalletBalance balance;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final figures = TrackXTypography.financial(theme.textTheme.bodyMedium!);
    final (cash, digital) = (balance.cashPaise, balance.digitalPaise);
    final positive = cash > 0 && digital > 0;
    final cashShare = positive ? (100 * cash / balance.totalPaise).round() : 0;
    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FinanceHeading(
            'Wallet distribution',
            description: 'Current balance',
          ),
          if (positive)
            SizedBox(
              height: 144,
              child: PieChart(
                PieChartData(
                  centerSpaceRadius: 38,
                  sectionsSpace: 3,
                  sections: [
                    PieChartSectionData(
                      value: cash.toDouble(),
                      color: colors.primary,
                      radius: 21,
                      showTitle: false,
                    ),
                    PieChartSectionData(
                      value: digital.toDouble(),
                      color: colors.outline,
                      radius: 21,
                      showTitle: false,
                    ),
                  ],
                ),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
              ),
            ),
          const SizedBox(height: TrackXSpace.s),
          Text(
            'Cash  ${formatRupees(cash)}${positive ? ' · $cashShare%' : ''}',
            style: figures,
          ),
          Text(
            'Digital  ${formatRupees(digital)}${positive ? ' · ${100 - cashShare}%' : ''}',
            style: figures,
          ),
        ],
      ),
    );
  }
}

class _FlowChart extends StatefulWidget {
  const _FlowChart({required this.buckets, required this.label});

  final List<CashFlowBucket> buckets;
  final String Function(DateTime) label;

  @override
  State<_FlowChart> createState() => _FlowChartState();
}

class _FlowChartState extends State<_FlowChart> {
  final _scroll = ScrollController(keepScrollOffset: false);
  int? _highlighted;
  double? _viewport;

  @override
  void didUpdateWidget(covariant _FlowChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.buckets != widget.buckets) {
      _viewport = null;
      _highlighted = null;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _showLatestActivity(double viewport, double width) {
    if (_viewport == viewport) return;
    _viewport = viewport;
    final buckets = widget.buckets;
    final active = buckets.lastIndexWhere(
      (bucket) => bucket.creditPaise > 0 || bucket.debitPaise > 0,
    );
    if (active < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          widget.buckets != buckets ||
          _viewport != viewport) {
        return;
      }
      final focus = (active + .5) * width / buckets.length;
      final limit = _scroll.position.maxScrollExtent;
      _scroll.jumpTo((focus - viewport * .75).clamp(0.0, limit).toDouble());
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final buckets = widget.buckets;
    final palette = TrackXColors.of(context);
    final highest = buckets.fold(
      0,
      (highest, bucket) =>
          max(highest, max(bucket.creditPaise, bucket.debitPaise)),
    );
    return Semantics(
      label: 'Cash flow chart. Credit and debit amounts are available by interval below.',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = max(constraints.maxWidth, buckets.length * 32.0);
          _showLatestActivity(constraints.maxWidth, width);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (width > constraints.maxWidth)
                Text(
                  'Scroll to explore all intervals',
                  style: theme.textTheme.bodySmall,
                ),
              SingleChildScrollView(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: width,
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
                                widget.label(buckets[index].start),
                                style: Theme.of(context).textTheme.labelSmall,
                              );
                            },
                          ),
                        ),
                      ),
                      barTouchData: BarTouchData(
                        touchCallback: (event, response) {
                          final next = event.isInterestedForInteractions
                              ? response?.spot?.touchedBarGroupIndex
                              : null;
                          if (next != _highlighted) {
                            setState(() => _highlighted = next);
                          }
                        },
                        touchTooltipData: BarTouchTooltipData(
                          fitInsideHorizontally: true,
                          fitInsideVertically: true,
                          getTooltipItem: (group, groupIndex, rod, rodIndex) {
                            final bucket = buckets[group.x];
                            final amount = rodIndex == 0
                                ? bucket.creditPaise
                                : bucket.debitPaise;
                            final direction = rodIndex == 0
                                ? 'Credit'
                                : 'Debit';
                            return BarTooltipItem(
                              '$direction ${formatRupees(amount)}',
                              TrackXTypography.chartTooltip(
                                theme.textTheme,
                                colors.onSurface,
                              ),
                            );
                          },
                          getTooltipColor: (group) =>
                              colors.surfaceContainerHigh,
                        ),
                      ),
                      barGroups: [
                        for (var index = 0; index < buckets.length; index++)
                          BarChartGroupData(
                            x: index,
                            barRods: [
                              BarChartRodData(
                                toY: buckets[index].creditPaise / 100,
                                color:
                                    _highlighted == null ||
                                        _highlighted == index
                                    ? palette.credit
                                    : palette.credit.withValues(alpha: .38),
                                width: 7,
                              ),
                              BarChartRodData(
                                toY: buckets[index].debitPaise / 100,
                                color:
                                    _highlighted == null ||
                                        _highlighted == index
                                    ? palette.debit
                                    : palette.debit.withValues(alpha: .38),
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
            ],
          );
        },
      ),
    );
  }
}
