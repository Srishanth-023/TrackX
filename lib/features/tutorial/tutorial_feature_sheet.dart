import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import 'tutorial_models.dart';

Future<void> showFeatureTutorialSheet(
  BuildContext context,
  FeatureTutorialContent content,
) {
  return showFinanceSheet<void>(
    context: context,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final colors = theme.colorScheme;
      return FinanceSheet(
        title: content.title,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              content.subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: TrackXSpace.m),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FinanceIcon(content.icon),
                const SizedBox(width: TrackXSpace.m),
                Expanded(
                  child: Text(
                    content.summary,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: TrackXSpace.l),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(TrackXSpace.cardRadius),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(TrackXSpace.m),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < content.points.length; i++) ...[
                      if (i > 0) const SizedBox(height: TrackXSpace.s),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.check_circle_outline_rounded,
                              size: 16,
                              color: colors.primary,
                            ),
                          ),
                          const SizedBox(width: TrackXSpace.s),
                          Expanded(
                            child: Text(
                              content.points[i],
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(sheetContext).pop(),
            child: const Text('Got it'),
          ),
        ],
      );
    },
  );
}

class FeatureTutorialHost extends StatefulWidget {
  const FeatureTutorialHost({super.key, required this.child, this.onEnter});

  final Widget child;
  final Future<void> Function(BuildContext context)? onEnter;

  @override
  State<FeatureTutorialHost> createState() => _FeatureTutorialHostState();
}

class _FeatureTutorialHostState extends State<FeatureTutorialHost> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    if (widget.onEnter != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _shown) return;
        _shown = true;
        unawaited(widget.onEnter!(context));
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
