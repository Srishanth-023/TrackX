import 'package:flutter/material.dart';

import '../core/format_rupees.dart';
import '../core/reporting_time.dart';
import '../features/categories/categories.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import 'trackx_theme.dart';
import 'trackx_typography.dart';

class FinanceAmount extends StatelessWidget {
  const FinanceAmount(
    this.paise, {
    super.key,
    this.style,
    this.visible = true,
    this.signed = false,
  });

  final int paise;
  final TextStyle? style;
  final bool visible;
  final bool signed;

  String get _text => visible
      ? '${signed && paise > 0 ? '+' : ''}${formatRupees(paise)}'
      : '₹ ••••.••';

  TextStyle _style(BuildContext context) => TrackXTypography.financial(
    Theme.of(context).textTheme.titleMedium!.merge(style),
  );

  @override
  Widget build(BuildContext context) => Text(
    _text,
    semanticsLabel: visible ? null : 'Balance hidden',
    style: _style(context),
  );
}

class FinanceHeading extends StatelessWidget {
  const FinanceHeading(
    this.title, {
    super.key,
    this.description,
    this.screen = false,
    this.action,
  });

  final String title;
  final String? description;
  final bool screen;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: screen
                      ? theme.textTheme.headlineMedium
                      : theme.textTheme.titleLarge,
                ),
              ),
              if (description != null) ...[
                const SizedBox(height: TrackXSpace.xs),
                Text(
                  description!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        ?action,
      ],
    );
  }
}

class FinancePanel extends StatelessWidget {
  const FinancePanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(TrackXSpace.l),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: padding, child: child),
  );
}

class FinanceState extends StatelessWidget {
  const FinanceState({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FinanceIcon(icon),
          const SizedBox(height: TrackXSpace.m),
          Text(title, style: theme.textTheme.titleMedium),
          if (detail != null) ...[
            const SizedBox(height: TrackXSpace.xs),
            Text(
              detail!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (action != null) ...[
            const SizedBox(height: TrackXSpace.s),
            action!,
          ],
        ],
      ),
    );
  }
}

class FinanceSkeleton extends StatelessWidget {
  const FinanceSkeleton({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    label: label,
    child: FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (fraction, height) in [
            (0.36, 13.0),
            (0.64, 27.0),
            (0.86, 11.0),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: TrackXSpace.xs),
              child: FractionallySizedBox(
                widthFactor: fraction,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: SizedBox(height: height),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class FinanceIcon extends StatelessWidget {
  const FinanceIcon(this.icon, {super.key, this.color, this.background});

  final IconData icon;
  final Color? color;
  final Color? background;
  static const extent = 36.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background ?? colors.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: SizedBox.square(
        dimension: extent,
        child: Icon(icon, size: 19, color: color ?? colors.onPrimaryContainer),
      ),
    );
  }
}

class TransactionRow extends StatelessWidget {
  const TransactionRow({
    super.key,
    required this.entry,
    this.wallets,
    this.categories,
    this.onTap,
    this.showAmount = true,
    this.showDate = false,
  });

  final LedgerEntry entry;
  final WalletBalance? wallets;
  final CategoryRegistry? categories;
  final VoidCallback? onTap;
  final bool showAmount;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TrackXColors.of(context);
    final reversed = entry.reversedByEntryId != null;
    final displayKind = reversed ? EntryKind.reversal : entry.kind;
    final (icon, color, container) = switch (displayKind) {
      EntryKind.reversal => (
        Icons.undo_rounded,
        theme.colorScheme.onSurfaceVariant,
        theme.colorScheme.surfaceContainer,
      ),
      EntryKind.credit => (
        Icons.south_west,
        palette.credit,
        palette.creditContainer,
      ),
      EntryKind.debit => (
        Icons.north_east,
        palette.debit,
        palette.debitContainer,
      ),
      EntryKind.adjustment => (
        Icons.tune,
        theme.colorScheme.primary,
        theme.colorScheme.primaryContainer,
      ),
      EntryKind.transfer => (
        Icons.swap_horiz_rounded,
        theme.colorScheme.primary,
        theme.colorScheme.primaryContainer,
      ),
      EntryKind.debt => (
        Icons.handshake_outlined,
        palette.debit,
        palette.debitContainer,
      ),
      EntryKind.repayment => (
        Icons.handshake_outlined,
        palette.credit,
        palette.creditContainer,
      ),
    };
    final transfer = entry.kind == EntryKind.transfer;
    final resolvedLabel = entry.walletLabelFor(wallets);
    final allowsCategory =
        entry.kind == EntryKind.credit ||
        entry.kind == EntryKind.debit ||
        entry.kind == EntryKind.reversal;
    final resolvedCategory = allowsCategory && entry.categoryId != null
        ? (categories?.resolveForEntry(entry).name ??
              entry.categoryNameSnapshot)
        : null;
    final title = transfer
        ? resolvedLabel
        : entry.note.isEmpty
        ? (resolvedCategory ?? entry.kind.label)
        : entry.note;
    final details = [
      if (transfer || entry.note.isNotEmpty || resolvedCategory != null)
        entry.kind.label,
      if (resolvedCategory != null && entry.note.isNotEmpty) resolvedCategory,
      if (!transfer) resolvedLabel,
      if (reversed) 'Reversed',
      if (showDate) reportingDateLabel(entry.occurredAt),
      reportingClock(entry.occurredAt),
    ].join(' · ');
    final amount = FinanceAmount(
      transfer ? entry.amountPaise : entry.signedPaise,
      visible: showAmount,
      signed: !transfer,
      style: theme.textTheme.titleMedium?.copyWith(color: color),
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: TrackXSpace.m,
          horizontal: TrackXSpace.l,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final text = TextPainter(
              text: TextSpan(text: amount._text, style: amount._style(context)),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            const minimumDetailsWidth = 104.0;
            final stack =
                text.width +
                    FinanceIcon.extent +
                    TrackXSpace.m +
                    TrackXSpace.s +
                    minimumDetailsWidth >
                constraints.maxWidth;
            text.dispose();
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FinanceIcon(icon, color: color, background: container),
                const SizedBox(width: TrackXSpace.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: TrackXSpace.xs),
                      Text(
                        details,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (stack) ...[
                        const SizedBox(height: TrackXSpace.xs),
                        amount,
                      ],
                    ],
                  ),
                ),
                if (!stack) ...[const SizedBox(width: TrackXSpace.s), amount],
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<T?> showFinanceSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool protectInput = false,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  isDismissible: !protectInput,
  enableDrag: !protectInput,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: builder,
);

class FinanceSheet extends StatelessWidget {
  const FinanceSheet({
    super.key,
    required this.title,
    required this.body,
    required this.actions,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          TrackXSpace.gutter,
          0,
          TrackXSpace.gutter,
          TrackXSpace.l,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FinanceHeading(title),
                    const SizedBox(height: TrackXSpace.m),
                    body,
                  ],
                ),
              ),
            ),
            const SizedBox(height: TrackXSpace.m),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: TrackXSpace.s,
              overflowSpacing: TrackXSpace.s,
              children: actions,
            ),
          ],
        ),
      ),
    ),
  );
}

class FinanceBanner extends StatelessWidget {
  const FinanceBanner({
    super.key,
    required this.icon,
    required this.color,
    required this.child,
  });

  final IconData icon;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(TrackXSpace.cardRadius),
      border: Border.all(color: color.withValues(alpha: 0.28)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(TrackXSpace.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: TrackXSpace.m),
          Expanded(child: child),
        ],
      ),
    ),
  );
}
