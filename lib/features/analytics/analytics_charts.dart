import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../app/trackx_typography.dart';
import '../../core/format_rupees.dart';
import '../categories/category_selector.dart';
import '../home/home_view_model.dart';
import 'cash_flow.dart';

String _maskedRupees(int paise, {required bool showAmounts}) =>
    showAmounts ? formatRupees(paise) : '₹ ••••.••';

class CreditDebitBarChart extends StatefulWidget {
  const CreditDebitBarChart({
    super.key,
    required this.buckets,
    required this.label,
    this.showAmounts = true,
  });

  final List<CashFlowBucket> buckets;
  final String Function(DateTime) label;
  final bool showAmounts;

  @override
  State<CreditDebitBarChart> createState() => _CreditDebitBarChartState();
}

class _CreditDebitBarChartState extends State<CreditDebitBarChart> {
  final _scroll = ScrollController(keepScrollOffset: false);
  int? _highlighted;
  double? _viewport;
  late int _highest = _computeHighest(widget.buckets);

  static int _computeHighest(List<CashFlowBucket> buckets) => buckets.fold(
    0,
    (highest, bucket) =>
        max(highest, max(bucket.creditPaise, bucket.debitPaise)),
  );

  @override
  void didUpdateWidget(covariant CreditDebitBarChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.buckets != widget.buckets) {
      _viewport = null;
      _highlighted = null;
      _highest = _computeHighest(widget.buckets);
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
    final highest = _highest;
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
                  child: RepaintBoundary(
                    child: BarChart(
                      BarChartData(
                        minY: 0,
                        maxY: max(1.0, highest / 100 * 1.12),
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
                                '$direction ${_maskedRupees(amount, showAmounts: widget.showAmounts)}',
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
              ),
            ],
          );
        },
      ),
    );
  }
}

class BalanceTrendCard extends StatelessWidget {
  const BalanceTrendCard({
    super.key,
    required this.report,
    required this.balance,
    required this.label,
    required this.now,
    this.showAmounts = true,
    this.onRecordTransaction,
  });

  final CashFlowReport report;
  final WalletBalance? balance;
  final String Function(DateTime) label;
  final DateTime now;
  final bool showAmounts;
  final VoidCallback? onRecordTransaction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final figures = TrackXTypography.financial(theme.textTheme.bodySmall!);
    final points = balanceTrend(
      report,
      currentTotalPaise: report.walletFilter == null
          ? balance?.totalPaise
          : balance?.balanceFor(report.walletFilter!),
      now: now,
    );

    if (points.isEmpty) {
      return FinanceState(
        icon: Icons.show_chart_rounded,
        title: 'Balance trend unavailable for this period.',
        detail: 'Historical balance trend is shown for the active reporting period.',
      );
    }

    final hasNonZero = points.any((point) => point.totalPaise != 0);
    if (!hasNonZero) {
      return FinanceState(
        icon: Icons.show_chart_rounded,
        title: 'No balance history yet.',
        detail:
            'Balance trend populates automatically when you record activity.',
        action: onRecordTransaction == null
            ? null
            : TextButton(
                onPressed: onRecordTransaction,
                child: const Text('Go to Home to record'),
              ),
      );
    }

    final minPaise = points.map((p) => p.totalPaise).reduce(min);
    final maxPaise = points.map((p) => p.totalPaise).reduce(max);
    final span = maxPaise - minPaise;
    final pad = max(100, (span * 0.15).round());
    final minY = max(0, minPaise - pad) / 100;
    final maxY = (maxPaise + pad) / 100;
    final lineColor = theme.brightness == Brightness.dark
        ? colors.primary
        : TrackXColors.hero;
    final step = max(1, (points.length / 5).ceil());

    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: TrackXSpace.l,
            runSpacing: TrackXSpace.xs,
            children: [
              Text(
                'Start ${_maskedRupees(points.first.totalPaise, showAmounts: showAmounts)}',
                style: figures,
              ),
              Text(
                'Latest ${_maskedRupees(points.last.totalPaise, showAmounts: showAmounts)}',
                style: figures.copyWith(color: lineColor),
              ),
            ],
          ),
          const SizedBox(height: TrackXSpace.m),
          Semantics(
            label: showAmounts
                ? 'Balance trend chart from ${formatRupees(points.first.totalPaise)} to ${formatRupees(points.last.totalPaise)}.'
                : 'Balance trend chart. Amounts hidden.',
            child: SizedBox(
              height: 180,
              child: RepaintBoundary(
                child: LineChart(
                  LineChartData(
                    minX: 0,
                    maxX: max(1, points.length - 1).toDouble(),
                    minY: minY,
                    maxY: maxY <= minY ? minY + 10 : maxY,
                    borderData: FlBorderData(show: false),
                    gridData: const FlGridData(drawVerticalLine: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(),
                      leftTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          interval: 1,
                          getTitlesWidget: (value, meta) {
                            final index = value.toInt();
                            if (index < 0 ||
                                index >= points.length ||
                                (index % step != 0 &&
                                    index != points.length - 1)) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                label(points[index].timestamp),
                                style: theme.textTheme.labelSmall,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    lineTouchData: LineTouchData(
                      touchTooltipData: LineTouchTooltipData(
                        fitInsideHorizontally: true,
                        fitInsideVertically: true,
                        getTooltipColor: (_) => colors.surfaceContainerHigh,
                        getTooltipItems: (spots) => [
                          for (final spot in spots)
                            LineTooltipItem(
                              '${label(points[spot.x.toInt()].timestamp)} · ${_maskedRupees(points[spot.x.toInt()].totalPaise, showAmounts: showAmounts)}',
                              TrackXTypography.chartTooltip(
                                theme.textTheme,
                                colors.onSurface,
                              ),
                            ),
                        ],
                      ),
                    ),
                    lineBarsData: [
                      LineChartBarData(
                        spots: [
                          for (var index = 0; index < points.length; index++)
                            FlSpot(
                              index.toDouble(),
                              points[index].totalPaise / 100,
                            ),
                        ],
                        isCurved: points.length > 2,
                        preventCurveOverShooting: true,
                        color: lineColor,
                        barWidth: 2.5,
                        isStrokeCapRound: true,
                        dotData: FlDotData(show: points.length <= 2),
                        belowBarData: BarAreaData(
                          show: true,
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              lineColor.withValues(alpha: 0.16),
                              lineColor.withValues(alpha: 0.01),
                            ],
                          ),
                        ),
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
        ],
      ),
    );
  }
}

class CashDigitalDonutCard extends StatefulWidget {
  const CashDigitalDonutCard({
    super.key,
    required this.balance,
    this.showAmounts = true,
    this.onRecordTransaction,
  });

  final WalletBalance? balance;
  final bool showAmounts;
  final VoidCallback? onRecordTransaction;

  @override
  State<CashDigitalDonutCard> createState() => _CashDigitalDonutCardState();
}

class _CashDigitalDonutCardState extends State<CashDigitalDonutCard> {
  int? _touched;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final figures = TrackXTypography.financial(theme.textTheme.bodyMedium!);
    final wallet = widget.balance;

    if (wallet == null) {
      return const FinanceState(
        icon: Icons.pie_chart_outline_rounded,
        title: 'Wallet balances unavailable.',
        detail: 'Check your connection and refresh to see Cash vs Digital.',
      );
    }

    final cash = wallet.cashPaise;
    final digital = wallet.digitalPaise;
    final total = wallet.totalPaise;

    if (cash == 0 && digital == 0) {
      return FinanceState(
        icon: Icons.pie_chart_outline_rounded,
        title: 'No wallet balances yet.',
        detail: 'Add funds to Cash or Digital to see your wallet distribution.',
        action: widget.onRecordTransaction == null
            ? null
            : TextButton(
                onPressed: widget.onRecordTransaction,
                child: const Text('Go to Home to record'),
              ),
      );
    }

    final validProportions = cash >= 0 && digital >= 0 && total > 0;
    final cashShare = validProportions ? (100 * cash / total).round() : 0;
    final digitalShare = validProportions ? 100 - cashShare : 0;
    final dark = theme.brightness == Brightness.dark;
    final cashColor = dark ? colors.primary : TrackXColors.hero;
    final digitalColor = dark
        ? const Color(0xFF6B63B5)
        : const Color(0xFFA59EF2);
    final digitalLabel = wallet.isSingleDigital
        ? wallet.digitalWallets.first.name
        : 'Digital (${wallet.digitalWallets.length})';

    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (validProportions) ...[
            SizedBox(
              height: 172,
              child: RepaintBoundary(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        centerSpaceRadius: 46,
                        sectionsSpace: cash > 0 && digital > 0 ? 3 : 0,
                        pieTouchData: PieTouchData(
                          touchCallback: (event, response) {
                            final next = event.isInterestedForInteractions
                                ? response?.touchedSection?.touchedSectionIndex
                                : null;
                            if (next != _touched) {
                              setState(() => _touched = next);
                            }
                          },
                        ),
                        sections: [
                          if (cash > 0)
                            PieChartSectionData(
                              value: cash.toDouble(),
                              color: cashColor,
                              radius: _touched == 0 ? 28 : 23,
                              showTitle: false,
                            ),
                          if (digital > 0)
                            PieChartSectionData(
                              value: digital.toDouble(),
                              color: digitalColor,
                              radius: _touched == (cash > 0 ? 1 : 0) ? 28 : 23,
                              showTitle: false,
                            ),
                        ],
                      ),
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Total', style: theme.textTheme.labelSmall),
                        Text(
                          _maskedRupees(total, showAmounts: widget.showAmounts),
                          style: TrackXTypography.financial(
                            theme.textTheme.titleSmall!,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: TrackXSpace.m),
          ],
          _LegendRow(
            color: cashColor,
            label: 'Cash',
            value:
                '${_maskedRupees(cash, showAmounts: widget.showAmounts)}${validProportions ? ' · $cashShare%' : ''}',
            style: figures,
          ),
          const SizedBox(height: TrackXSpace.xs),
          _LegendRow(
            color: digitalColor,
            label: digitalLabel,
            value:
                '${_maskedRupees(digital, showAmounts: widget.showAmounts)}${validProportions ? ' · $digitalShare%' : ''}',
            style: figures,
          ),
        ],
      ),
    );
  }
}

class SpendingByMethodCard extends StatelessWidget {
  const SpendingByMethodCard({
    super.key,
    required this.cashDebitPaise,
    required this.digitalDebitPaise,
    this.showAmounts = true,
    this.onRecordTransaction,
  });

  final int cashDebitPaise;
  final int digitalDebitPaise;
  final bool showAmounts;
  final VoidCallback? onRecordTransaction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final total = cashDebitPaise + digitalDebitPaise;

    if (total <= 0) {
      return FinanceState(
        icon: Icons.payments_outlined,
        title: 'No spending in this period.',
        detail: 'Debits from Cash or Digital appear here. Transfers and adjustments are excluded.',
        action: onRecordTransaction == null
            ? null
            : TextButton(
                onPressed: onRecordTransaction,
                child: const Text('Go to Home to record'),
              ),
      );
    }

    final cashPercent = (100 * cashDebitPaise / total).round();
    final digitalPercent = 100 - cashPercent;
    final dark = theme.brightness == Brightness.dark;
    final cashColor = dark ? colors.primary : TrackXColors.hero;
    final digitalColor = dark
        ? const Color(0xFF6B63B5)
        : const Color(0xFFA59EF2);

    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MethodBar(
            label: 'Cash',
            amountPaise: cashDebitPaise,
            percent: cashPercent,
            fraction: cashDebitPaise / total,
            color: cashColor,
            showAmounts: showAmounts,
          ),
          const SizedBox(height: TrackXSpace.m),
          _MethodBar(
            label: 'Digital',
            amountPaise: digitalDebitPaise,
            percent: digitalPercent,
            fraction: digitalDebitPaise / total,
            color: digitalColor,
            showAmounts: showAmounts,
          ),
          if (cashDebitPaise != digitalDebitPaise) ...[
            const SizedBox(height: TrackXSpace.m),
            Text(
              cashDebitPaise > digitalDebitPaise
                  ? 'More spending came from Cash this period.'
                  : 'More spending came from Digital this period.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

class _MethodBar extends StatelessWidget {
  const _MethodBar({
    required this.label,
    required this.amountPaise,
    required this.percent,
    required this.fraction,
    required this.color,
    required this.showAmounts,
  });

  final String label;
  final int amountPaise;
  final int percent;
  final double fraction;
  final Color color;
  final bool showAmounts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final figures = TrackXTypography.financial(theme.textTheme.bodyMedium!);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: showAmounts
          ? '$label spending ${formatRupees(amountPaise)}, $percent percent'
          : '$label spending $percent percent, amount hidden',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: TrackXSpace.s,
              runSpacing: TrackXSpace.xs,
              children: [
                Text(label, style: theme.textTheme.titleSmall),
                Text(
                  '${_maskedRupees(amountPaise, showAmounts: showAmounts)} · $percent%',
                  style: figures,
                ),
              ],
            ),
          ),
          const SizedBox(height: TrackXSpace.xs),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 10,
              width: double.infinity,
              color: colors.surfaceContainer,
              alignment: AlignmentDirectional.centerStart,
              child: AnimatedFractionallySizedBox(
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                widthFactor: fraction.clamp(0.0, 1.0),
                child: Container(color: color),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.color,
    required this.label,
    required this.value,
    required this.style,
  });

  final Color color;
  final String label;
  final String value;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: TrackXSpace.s,
      runSpacing: TrackXSpace.xs,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: TrackXSpace.s),
            Text(label, style: style),
          ],
        ),
        Text(value, style: style),
      ],
    ),
  );
}

class MultiWalletDistributionCard extends StatefulWidget {
  const MultiWalletDistributionCard({
    super.key,
    required this.balance,
    this.showAmounts = true,
    this.onRecordTransaction,
  });

  final WalletBalance balance;
  final bool showAmounts;
  final VoidCallback? onRecordTransaction;

  @override
  State<MultiWalletDistributionCard> createState() =>
      _MultiWalletDistributionCardState();
}

class _MultiWalletDistributionCardState
    extends State<MultiWalletDistributionCard> {
  int? _touched;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final figures = TrackXTypography.financial(theme.textTheme.bodyMedium!);
    final wallet = widget.balance;
    final dark = theme.brightness == Brightness.dark;
    final items = <({String label, int balancePaise, Color color})>[
      (
        label: 'Cash',
        balancePaise: wallet.cashPaise,
        color: dark ? colors.primary : TrackXColors.hero,
      ),
      for (final w in wallet.digitalWallets)
        (
          label: w.name,
          balancePaise: w.balancePaise,
          color: w.color.resolve(theme.brightness),
        ),
    ];
    final total = wallet.totalPaise;
    if (total <= 0) {
      return FinanceState(
        icon: Icons.pie_chart_outline_rounded,
        title: 'No wallet balances yet.',
        detail:
            'Add funds to Cash or any Digital wallet to compare balances here.',
        action: widget.onRecordTransaction == null
            ? null
            : TextButton(
                onPressed: widget.onRecordTransaction,
                child: const Text('Go to Home to record'),
              ),
      );
    }

    final nonZero = items.where((item) => item.balancePaise > 0).toList();
    final validProportions =
        items.every((item) => item.balancePaise >= 0) && nonZero.isNotEmpty;

    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (validProportions) ...[
            SizedBox(
              height: 180,
              child: RepaintBoundary(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        centerSpaceRadius: 48,
                        sectionsSpace: nonZero.length > 1 ? 2.5 : 0,
                        pieTouchData: PieTouchData(
                          touchCallback: (event, response) {
                            final next = event.isInterestedForInteractions
                                ? response?.touchedSection?.touchedSectionIndex
                                : null;
                            if (next != _touched) {
                              setState(() => _touched = next);
                            }
                          },
                        ),
                        sections: [
                          for (var i = 0; i < nonZero.length; i++)
                            PieChartSectionData(
                              value: nonZero[i].balancePaise.toDouble(),
                              color: nonZero[i].color,
                              radius: _touched == i ? 28 : 23,
                              showTitle: false,
                            ),
                        ],
                      ),
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Total', style: theme.textTheme.labelSmall),
                        Text(
                          _maskedRupees(total, showAmounts: widget.showAmounts),
                          style: TrackXTypography.financial(
                            theme.textTheme.titleSmall!,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: TrackXSpace.m),
          ],
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: TrackXSpace.xs),
            _LegendRow(
              color: items[i].color,
              label: items[i].label,
              value:
                  '${_maskedRupees(items[i].balancePaise, showAmounts: widget.showAmounts)}${validProportions ? ' · ${(100 * items[i].balancePaise / total).round()}%' : ''}',
              style: figures,
            ),
          ],
          const SizedBox(height: TrackXSpace.s),
          Text(
            'Combined Digital subtotal: ${_maskedRupees(wallet.digitalPaise, showAmounts: widget.showAmounts)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class WalletComparisonCard extends StatefulWidget {
  const WalletComparisonCard({
    super.key,
    required this.breakdown,
    this.showAmounts = true,
    this.selectedWalletId,
    this.onSelectWallet,
    this.onRecordTransaction,
  });

  final List<WalletPeriodStats> breakdown;
  final bool showAmounts;
  final String? selectedWalletId;
  final ValueChanged<String?>? onSelectWallet;
  final VoidCallback? onRecordTransaction;

  @override
  State<WalletComparisonCard> createState() => _WalletComparisonCardState();
}

class _WalletComparisonCardState extends State<WalletComparisonCard> {
  int? _highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = TrackXColors.of(context);
    final items = widget.breakdown
        .where((w) => !w.archived || w.creditPaise > 0 || w.debitPaise > 0)
        .toList(growable: false);
    final hasAnyFlow = items.any((w) => w.creditPaise > 0 || w.debitPaise > 0);

    if (items.isEmpty || !hasAnyFlow) {
      return FinanceState(
        icon: Icons.bar_chart_rounded,
        title: 'No wallet comparison activity yet.',
        detail: 'Credits and debits per wallet appear here once recorded in this period.',
        action: widget.onRecordTransaction == null
            ? null
            : TextButton(
                onPressed: widget.onRecordTransaction,
                child: const Text('Go to Home to record'),
              ),
      );
    }

    final highest = items
        .map((w) => max(w.creditPaise, w.debitPaise))
        .fold<int>(0, max);

    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: TrackXSpace.l,
            children: [
              Text(
                'Credit · left bar',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: palette.credit,
                ),
              ),
              Text(
                'Debit · right bar',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: palette.debit,
                ),
              ),
            ],
          ),
          const SizedBox(height: TrackXSpace.s),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = max(constraints.maxWidth, items.length * 76.0);
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: width,
                  height: 210,
                  child: RepaintBoundary(
                    child: BarChart(
                      BarChartData(
                        minY: 0,
                        maxY: max(1.0, highest / 100 * 1.15),
                        borderData: FlBorderData(show: false),
                        gridData: const FlGridData(drawVerticalLine: false),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(),
                          leftTitles: const AxisTitles(),
                          rightTitles: const AxisTitles(),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 32,
                              getTitlesWidget: (value, meta) {
                                final index = value.toInt();
                                if (index < 0 || index >= items.length) {
                                  return const SizedBox.shrink();
                                }
                                final stat = items[index];
                                final text = stat.label.length > 10
                                    ? '${stat.label.substring(0, 9)}…'
                                    : stat.label;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    text,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall,
                                  ),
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
                            getTooltipColor: (_) => colors.surfaceContainerHigh,
                            getTooltipItem: (group, groupIndex, rod, rodIndex) {
                              final stat = items[group.x];
                              final direction = rodIndex == 0
                                  ? 'Credit'
                                  : 'Debit';
                              final paise = rodIndex == 0
                                  ? stat.creditPaise
                                  : stat.debitPaise;
                              return BarTooltipItem(
                                '${stat.label}\n$direction ${_maskedRupees(paise, showAmounts: widget.showAmounts)}',
                                TrackXTypography.chartTooltip(
                                  theme.textTheme,
                                  colors.onSurface,
                                ),
                              );
                            },
                          ),
                        ),
                        barGroups: [
                          for (var i = 0; i < items.length; i++)
                            BarChartGroupData(
                              x: i,
                              barRods: [
                                BarChartRodData(
                                  toY: items[i].creditPaise / 100,
                                  color:
                                      _highlighted == null || _highlighted == i
                                      ? palette.credit
                                      : palette.credit.withValues(alpha: .35),
                                  width: 10,
                                ),
                                BarChartRodData(
                                  toY: items[i].debitPaise / 100,
                                  color:
                                      _highlighted == null || _highlighted == i
                                      ? palette.debit
                                      : palette.debit.withValues(alpha: .35),
                                  width: 10,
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
              );
            },
          ),
          const Divider(height: TrackXSpace.l),
          for (final stat in items)
            InkWell(
              borderRadius: BorderRadius.circular(TrackXSpace.cardRadius),
              onTap: widget.onSelectWallet == null
                  ? null
                  : () => widget.onSelectWallet!(
                      widget.selectedWalletId == stat.walletId
                          ? null
                          : stat.walletId,
                    ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: TrackXSpace.xs,
                  horizontal: TrackXSpace.xs,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  stat.label,
                                  style: theme.textTheme.titleSmall,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (stat.archived) ...[
                                const SizedBox(width: TrackXSpace.xs),
                                Text(
                                  'Archived',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          Text(
                            'In ${_maskedRupees(stat.creditPaise, showAmounts: widget.showAmounts)} · Out ${_maskedRupees(stat.debitPaise, showAmounts: widget.showAmounts)}',
                            style: TrackXTypography.financial(
                              theme.textTheme.bodySmall!,
                            ).copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        FinanceAmount(
                          stat.netPaise,
                          visible: widget.showAmounts,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          '${stat.transactionCount} tx',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class FlowTrendLineChart extends StatefulWidget {
  const FlowTrendLineChart({
    super.key,
    required this.buckets,
    required this.isCredit,
    required this.label,
    this.showAmounts = true,
  });

  final List<CashFlowBucket> buckets;
  final bool isCredit;
  final String Function(DateTime) label;
  final bool showAmounts;

  @override
  State<FlowTrendLineChart> createState() => _FlowTrendLineChartState();
}

class _FlowTrendLineChartState extends State<FlowTrendLineChart> {
  final _scroll = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int _val(CashFlowBucket b) => widget.isCredit ? b.creditPaise : b.debitPaise;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TrackXColors.of(context);
    final accent = widget.isCredit ? palette.credit : palette.debit;
    final buckets = widget.buckets;
    final maxVal = buckets.fold<int>(0, (m, b) => max(m, _val(b)));

    return Semantics(
      label:
          '${widget.isCredit ? 'Income' : 'Expenditure'} trend chart across intervals.',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = max(constraints.maxWidth, buckets.length * 30.0);
          return SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              height: 200,
              child: RepaintBoundary(
                child: LineChart(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 240),
                  LineChartData(
                    minY: 0,
                    maxY: max(1.0, maxVal / 100 * 1.15),
                    gridData: const FlGridData(drawVerticalLine: false),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(),
                      leftTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          interval: 1,
                          getTitlesWidget: (value, meta) {
                            final idx = value.toInt();
                            if (idx < 0 ||
                                idx >= buckets.length ||
                                (buckets.length > 8 && idx % 2 != 0)) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                widget.label(buckets[idx].start),
                                style: theme.textTheme.labelSmall,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    lineTouchData: LineTouchData(
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipItems: (spots) => [
                          for (final s in spots)
                            LineTooltipItem(
                              '${widget.label(buckets[s.spotIndex].start)}\n${_maskedRupees(_val(buckets[s.spotIndex]), showAmounts: widget.showAmounts)}',
                              TrackXTypography.financial(
                                theme.textTheme.labelSmall!,
                              ).copyWith(color: Colors.white),
                            ),
                        ],
                      ),
                    ),
                    lineBarsData: [
                      LineChartBarData(
                        spots: [
                          for (var i = 0; i < buckets.length; i++)
                            FlSpot(i.toDouble(), _val(buckets[i]) / 100),
                        ],
                        isCurved: true,
                        preventCurveOverShooting: true,
                        color: accent,
                        barWidth: 2.5,
                        dotData: FlDotData(show: buckets.length <= 16),
                        belowBarData: BarAreaData(
                          show: true,
                          color: accent.withValues(alpha: 0.14),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class CategoryDistributionCard extends StatefulWidget {
  const CategoryDistributionCard({
    super.key,
    required this.stats,
    required this.totalPaise,
    required this.isCredit,
    this.showAmounts = true,
    this.selectedCategoryId,
    this.onTapCategory,
  });

  final List<CategoryPeriodStats> stats;
  final int totalPaise;
  final bool isCredit;
  final bool showAmounts;
  final String? selectedCategoryId;
  final ValueChanged<CategoryPeriodStats>? onTapCategory;

  @override
  State<CategoryDistributionCard> createState() =>
      _CategoryDistributionCardState();
}

class _CategoryDistributionCardState extends State<CategoryDistributionCard> {
  int _touched = -1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = TrackXColors.of(context);
    final brightness = theme.brightness;
    final stats = widget.stats.where((s) => s.totalPaise > 0).toList();
    final total = widget.totalPaise;

    if (stats.isEmpty || total <= 0) {
      return FinanceState(
        icon: Icons.pie_chart_outline_rounded,
        title: widget.isCredit
            ? 'No categorized or uncategorized income in this period.'
            : 'No expenditure recorded in this period.',
        detail:
            'Entries in this period will populate the breakdown automatically.',
      );
    }

    final donutItems = <({String label, int paise, Color color})>[];
    if (stats.length <= 6) {
      for (final s in stats) {
        donutItems.add((
          label: s.name,
          paise: s.totalPaise,
          color: s.color.resolve(brightness),
        ));
      }
    } else {
      for (final s in stats.take(5)) {
        donutItems.add((
          label: s.name,
          paise: s.totalPaise,
          color: s.color.resolve(brightness),
        ));
      }
      final tailPaise = stats.skip(5).fold<int>(0, (a, b) => a + b.totalPaise);
      donutItems.add((
        label: 'Others (${stats.length - 5})',
        paise: tailPaise,
        color: colors.outlineVariant,
      ));
    }

    final barAccent = widget.isCredit ? palette.credit : palette.debit;
    final highestPaise = stats.first.totalPaise;

    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 148,
                height: 148,
                child: PieChart(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 240),
                  PieChartData(
                    centerSpaceRadius: 38,
                    sectionsSpace: 2,
                    pieTouchData: PieTouchData(
                      touchCallback: (event, resp) {
                        if (!event.isInterestedForInteractions) {
                          if (_touched != -1) setState(() => _touched = -1);
                          return;
                        }
                        final idx =
                            resp?.touchedSection?.touchedSectionIndex ?? -1;
                        if (idx != _touched) setState(() => _touched = idx);
                        if (event is FlTapUpEvent &&
                            idx >= 0 &&
                            idx < stats.length &&
                            (stats.length <= 6 || idx < 5)) {
                          widget.onTapCategory?.call(stats[idx]);
                        }
                      },
                    ),
                    sections: [
                      for (var i = 0; i < donutItems.length; i++)
                        PieChartSectionData(
                          value: donutItems[i].paise.toDouble(),
                          color: donutItems[i].color,
                          radius: _touched == i ? 28 : 22,
                          showTitle: false,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: TrackXSpace.l),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final item in donutItems) ...[
                      Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: item.color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              item.label,
                              style: theme.textTheme.bodySmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${((item.paise * 100) / total).toStringAsFixed(0)}%',
                            style: TrackXTypography.financial(
                              theme.textTheme.labelSmall!,
                            ).copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: TrackXSpace.l),
          if (widget.onTapCategory != null)
            Padding(
              padding: const EdgeInsets.only(bottom: TrackXSpace.s),
              child: Text(
                'Tap any category to view matching transactions in Logs.',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          for (final item in stats)
            Padding(
              padding: const EdgeInsets.only(bottom: TrackXSpace.s),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: widget.onTapCategory == null
                    ? null
                    : () => widget.onTapCategory!(item),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          CategoryBadge(
                            icon: item.icon,
                            color: item.color,
                            size: 28,
                          ),
                          const SizedBox(width: TrackXSpace.s),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        item.name,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w500,
                                            ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (item.archived) ...[
                                      const SizedBox(width: 6),
                                      Text(
                                        'Archived',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ],
                                ),
                                Text(
                                  '${item.transactionCount} ${item.transactionCount == 1 ? 'entry' : 'entries'} · ${((item.totalPaise * 100) / total).toStringAsFixed(1)}%',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          FinanceAmount(
                            item.totalPaise,
                            visible: widget.showAmounts,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: barAccent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: highestPaise == 0
                              ? 0
                              : (item.totalPaise / highestPaise).clamp(
                                  0.0,
                                  1.0,
                                ),
                          minHeight: 6,
                          color: item.color.resolve(brightness),
                          backgroundColor: colors.surfaceContainerHighest,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class WalletFlowBreakdownCard extends StatelessWidget {
  const WalletFlowBreakdownCard({
    super.key,
    required this.stats,
    required this.isCredit,
    this.showAmounts = true,
    this.onTapWallet,
  });

  final List<WalletPeriodStats> stats;
  final bool isCredit;
  final bool showAmounts;
  final ValueChanged<WalletPeriodStats>? onTapWallet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = TrackXColors.of(context);
    final accent = isCredit ? palette.credit : palette.debit;
    final activeStats = stats
        .where((s) => (isCredit ? s.creditPaise : s.debitPaise) > 0)
        .toList(growable: false);
    if (activeStats.isEmpty) {
      return const FinanceState(
        icon: Icons.account_balance_wallet_outlined,
        title: 'No wallet activity in this period.',
      );
    }
    final total = activeStats.fold<int>(
      0,
      (sum, s) => sum + (isCredit ? s.creditPaise : s.debitPaise),
    );
    final top = activeStats
        .map((s) => isCredit ? s.creditPaise : s.debitPaise)
        .reduce(max);
    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final w in activeStats)
            Padding(
              padding: const EdgeInsets.only(bottom: TrackXSpace.s),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onTapWallet == null ? null : () => onTapWallet!(w),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              w.archived ? '${w.label} (Archived)' : w.label,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Text(
                            total == 0
                                ? '0%'
                                : '${(((isCredit ? w.creditPaise : w.debitPaise) * 100) / total).toStringAsFixed(0)}%',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: TrackXSpace.s),
                          FinanceAmount(
                            isCredit ? w.creditPaise : w.debitPaise,
                            visible: showAmounts,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: accent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: top == 0
                              ? 0
                              : ((isCredit ? w.creditPaise : w.debitPaise) /
                                        top)
                                    .clamp(0.0, 1.0),
                          minHeight: 6,
                          color: accent,
                          backgroundColor: colors.surfaceContainerHighest,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class WalletBalanceTrendCard extends StatelessWidget {
  const WalletBalanceTrendCard({
    super.key,
    required this.points,
    required this.walletLabel,
    required this.accent,
    required this.label,
    this.showAmounts = true,
  });

  final List<BalancePoint> points;
  final String walletLabel;
  final Color accent;
  final String Function(DateTime) label;
  final bool showAmounts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (points.length < 2) {
      return const FinanceState(
        icon: Icons.show_chart_rounded,
        title: 'Insufficient current-period points for wallet trend.',
        detail: 'Historical balance trends appear only for active wallets when today falls inside the selected reporting period.',
      );
    }
    var low = points.first.totalPaise;
    var high = points.first.totalPaise;
    for (final p in points) {
      if (p.totalPaise < low) low = p.totalPaise;
      if (p.totalPaise > high) high = p.totalPaise;
    }
    final pad = max(100, ((high - low) * 0.15).round());
    return FinancePanel(
      child: SizedBox(
        height: 190,
        child: RepaintBoundary(
          child: LineChart(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            LineChartData(
              minY: max(0.0, (low - pad) / 100),
              maxY: (high + pad) / 100,
              gridData: const FlGridData(drawVerticalLine: false),
              borderData: FlBorderData(show: false),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                leftTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: max(1, (points.length / 4).floor()).toDouble(),
                    getTitlesWidget: (value, _) {
                      final idx = value.toInt();
                      if (idx < 0 || idx >= points.length) {
                        return const SizedBox.shrink();
                      }
                      return Text(
                        label(points[idx].timestamp),
                        style: theme.textTheme.labelSmall,
                      );
                    },
                  ),
                ),
              ),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipItems: (spots) => [
                    for (final s in spots)
                      LineTooltipItem(
                        '$walletLabel · ${label(points[s.spotIndex].timestamp)}\n${_maskedRupees(points[s.spotIndex].totalPaise, showAmounts: showAmounts)}',
                        TrackXTypography.financial(theme.textTheme.labelSmall!)
                            .copyWith(color: Colors.white),
                      ),
                  ],
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: [
                    for (var i = 0; i < points.length; i++)
                      FlSpot(i.toDouble(), points[i].totalPaise / 100),
                  ],
                  isCurved: true,
                  preventCurveOverShooting: true,
                  color: accent,
                  barWidth: 2.4,
                  dotData: const FlDotData(show: false),
                  belowBarData: BarAreaData(
                    show: true,
                    color: accent.withValues(alpha: 0.12),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive bar comparison for top active categories using `fl_chart`.
class CategoryComparisonBarChart extends StatefulWidget {
  const CategoryComparisonBarChart({
    super.key,
    required this.stats,
    required this.totalPaise,
    this.showAmounts = true,
    this.onTapCategory,
  });

  final List<CategoryPeriodStats> stats;
  final int totalPaise;
  final bool showAmounts;
  final ValueChanged<CategoryPeriodStats>? onTapCategory;

  @override
  State<CategoryComparisonBarChart> createState() =>
      _CategoryComparisonBarChartState();
}

class _CategoryComparisonBarChartState
    extends State<CategoryComparisonBarChart> {
  int? _touched;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;
    final items = widget.stats
        .where((s) => s.totalPaise > 0)
        .take(8)
        .toList(growable: false);
    if (items.isEmpty || widget.totalPaise <= 0) {
      return const SizedBox.shrink();
    }
    final highest = items.first.totalPaise;

    return Semantics(
      label: 'Category comparison bar chart',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = max(constraints.maxWidth, items.length * 64.0);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              height: 220,
              child: RepaintBoundary(
                child: BarChart(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  BarChartData(
                    minY: 0,
                    maxY: max(1.0, highest / 100 * 1.15),
                    borderData: FlBorderData(show: false),
                    gridData: const FlGridData(drawVerticalLine: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(),
                      leftTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 42,
                          getTitlesWidget: (value, meta) {
                            final idx = value.toInt();
                            if (idx < 0 || idx >= items.length) {
                              return const SizedBox.shrink();
                            }
                            final item = items[idx];
                            final short = item.name.length > 9
                                ? '${item.name.substring(0, 8)}…'
                                : item.name;
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    item.icon.iconData,
                                    size: 13,
                                    color: item.color.resolve(brightness),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    short,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall,
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    barTouchData: BarTouchData(
                      touchCallback: (event, response) {
                        final idx = event.isInterestedForInteractions
                            ? response?.spot?.touchedBarGroupIndex
                            : null;
                        if (idx != _touched) setState(() => _touched = idx);
                        if (event is FlTapUpEvent &&
                            idx != null &&
                            idx >= 0 &&
                            idx < items.length) {
                          widget.onTapCategory?.call(items[idx]);
                        }
                      },
                      touchTooltipData: BarTouchTooltipData(
                        fitInsideHorizontally: true,
                        fitInsideVertically: true,
                        getTooltipColor: (_) => colors.surfaceContainerHigh,
                        getTooltipItem: (group, groupIndex, rod, rodIndex) {
                          final item = items[group.x];
                          final share = widget.totalPaise == 0
                              ? 0
                              : (item.totalPaise * 100 / widget.totalPaise)
                                    .toStringAsFixed(0);
                          return BarTooltipItem(
                            '${item.name}\n${_maskedRupees(item.totalPaise, showAmounts: widget.showAmounts)} · $share%',
                            TrackXTypography.chartTooltip(
                              theme.textTheme,
                              colors.onSurface,
                            ),
                          );
                        },
                      ),
                    ),
                    barGroups: [
                      for (var i = 0; i < items.length; i++)
                        BarChartGroupData(
                          x: i,
                          barRods: [
                            BarChartRodData(
                              toY: items[i].totalPaise / 100,
                              width: 18,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(6),
                              ),
                              color: (_touched == null || _touched == i)
                                  ? items[i].color.resolve(brightness)
                                  : items[i].color
                                        .resolve(brightness)
                                        .withValues(alpha: 0.38),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
