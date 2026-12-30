import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import 'tutorial_feature_sheet.dart';
import 'tutorial_models.dart';

class HelpTutorialsPage extends StatelessWidget {
  const HelpTutorialsPage({
    super.key,
    required this.onReplayWalkthrough,
    this.onReplayCategoryTutorial,
    this.availableFeatures,
  });

  final VoidCallback onReplayWalkthrough;
  final VoidCallback? onReplayCategoryTutorial;
  final Set<FeatureTutorialId>? availableFeatures;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final features = TutorialCatalog.featureTutorials
        .where(
          (f) => availableFeatures == null || availableFeatures!.contains(f.id),
        )
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Help & tutorials')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            TrackXSpace.gutter,
            TrackXSpace.s,
            TrackXSpace.gutter,
            TrackXSpace.xxl,
          ),
          children: [
            FinancePanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const FinanceIcon(Icons.explore_outlined),
                      const SizedBox(width: TrackXSpace.m),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Application walkthrough',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Interactive guided tour using sample balances. Your real records are never modified.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: TrackXSpace.m),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        onReplayWalkthrough();
                      },
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Replay walkthrough'),
                    ),
                  ),
                ],
              ),
            ),
            if (onReplayCategoryTutorial case final replayCategories?) ...[
              const SizedBox(height: TrackXSpace.m),
              FinancePanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const FinanceIcon(Icons.category_outlined),
                        const SizedBox(width: TrackXSpace.m),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Category tutorial',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '6-step guided tour of Home shortcuts, category creation, transaction selection, and category analytics.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: TrackXSpace.m),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          replayCategories();
                        },
                        icon: const Icon(Icons.play_circle_outline_rounded),
                        label: const Text('Replay category tutorial'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: TrackXSpace.xl),
            const FinanceHeading('Feature tutorials'),
            const SizedBox(height: TrackXSpace.s),
            FinancePanel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < features.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      leading: Icon(features[i].icon),
                      title: Text(features[i].title),
                      subtitle: Text(features[i].subtitle),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          showFeatureTutorialSheet(context, features[i]),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: TrackXSpace.xl),
            const FinanceHeading('Quick start guide'),
            const SizedBox(height: TrackXSpace.s),
            FinancePanel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (
                    var i = 0;
                    i < TutorialCatalog.quickStartItems.length;
                    i++
                  ) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      leading: Icon(TutorialCatalog.quickStartItems[i].icon),
                      title: Text(TutorialCatalog.quickStartItems[i].title),
                      subtitle: Text(TutorialCatalog.quickStartItems[i].steps),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
