import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import 'app_updates.dart';

class AppUpdatesSection extends StatelessWidget {
  const AppUpdatesSection({super.key, required this.updates});

  final AppUpdates updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final release = updates.failure == null ? updates.release : null;
      final installed = updates.installed;
      final localizations = MaterialLocalizations.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('App updates', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: TrackXSpace.s),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(TrackXSpace.l),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.system_update_outlined),
                    title: Text(
                      release != null
                          ? 'Update available'
                          : updates.checking
                          ? 'Checking for updates…'
                          : updates.failure != null
                          ? 'Update check unavailable'
                          : updates.checked
                          ? 'You’re up to date'
                          : 'Check for a new version',
                    ),
                    subtitle: Text(
                      installed == null
                          ? 'Installed version unavailable'
                          : 'Installed ${installed.version} · Build ${installed.build}',
                    ),
                  ),
                  if (updates.failure case final message?)
                    Text(
                      message,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  if (release != null) ...[
                    Text(
                      release.build == null
                          ? 'Available ${release.version}'
                          : 'Available ${release.version} · Build ${release.build}',
                    ),
                    Text(
                      '${localizations.formatMediumDate(release.published.toLocal())}'
                      ' · ${(release.bytes / (1024 * 1024)).toStringAsFixed(1)} MB',
                    ),
                    const SizedBox(height: TrackXSpace.m),
                    if (release.notes.isNotEmpty) ...[
                      OutlinedButton(
                        onPressed: () => _showNotes(context, release),
                        child: const Text('What’s new'),
                      ),
                      const SizedBox(height: TrackXSpace.m),
                    ],
                    FilledButton.icon(
                      onPressed: () => _showDownload(context, release),
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('Download update'),
                    ),
                    const SizedBox(height: TrackXSpace.xs),
                  ],
                  TextButton(
                    onPressed: updates.checking
                        ? null
                        : () => updates.check(manual: true),
                    child: const Text('Check for updates'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );

  Future<void> _showNotes(BuildContext context, UpdateRelease release) =>
      showFinanceSheet<void>(
        context: context,
        builder: (context) => FinanceSheet(
          title: release.name,
          body: SelectableText(release.notes),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      );

  Future<void> _showDownload(
    BuildContext context,
    UpdateRelease release,
  ) async {
    final confirmed = await showFinanceSheet<bool>(
      context: context,
      builder: (context) => FinanceSheet(
        title: 'Download from GitHub',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Your browser downloads the APK. Open the completed download to '
              'review and install the update with Android. Keep TrackX installed.',
            ),
            const SizedBox(height: TrackXSpace.m),
            const Text('SHA-256 for checking the downloaded file'),
            SelectableText(release.sha256),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Open GitHub download'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !context.mounted ||
        updates.failure != null ||
        updates.release != release) {
      return;
    }
    try {
      await release.openDownload();
    } on Exception {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Couldn’t open the GitHub download.')),
      );
    }
  }
}
