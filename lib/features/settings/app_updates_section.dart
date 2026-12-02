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
      final retryAt = updates.retryAt;
      final failure = updates.failure;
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
                    title: Semantics(
                      liveRegion: true,
                      child: Text(
                        updates.checking
                            ? 'Checking for updates…'
                            : failure != null
                            ? 'Update check unavailable'
                            : release != null
                            ? 'Update available'
                            : updates.checked
                            ? 'You’re up to date'
                            : 'Check for a new version',
                      ),
                    ),
                    subtitle: Text(
                      installed == null
                          ? 'Installed version unavailable'
                          : 'Installed ${installed.version} · Build ${installed.build}',
                    ),
                  ),
                  if (!updates.checking && retryAt != null)
                    Text(_retryMessage(context, retryAt))
                  else if (!updates.checking && failure != null)
                    Text(failure, style: Theme.of(context).textTheme.bodyMedium)
                  else if (updates.lastSuccessfulCheck case final checked?)
                    Text('Last checked ${_formatCheckTime(context, checked)}'),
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
                        onPressed: () => showNotes(context, release),
                        child: const Text('What’s new'),
                      ),
                      const SizedBox(height: TrackXSpace.m),
                    ],
                    FilledButton.icon(
                      onPressed: updates.checking
                          ? null
                          : () => _showDownload(context, release),
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('Download update'),
                    ),
                    const SizedBox(height: TrackXSpace.xs),
                  ],
                  TextButton(
                    onPressed: updates.checking
                        ? null
                        : () => _checkManually(context),
                    child: updates.checking
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: TrackXSpace.s),
                              Flexible(child: Text('Checking…')),
                            ],
                          )
                        : const Text('Check for updates'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );

  String _formatCheckTime(BuildContext context, DateTime instant) {
    final local = instant.toLocal();
    final formats = MaterialLocalizations.of(context);
    final time = TimeOfDay.fromDateTime(local).format(context);
    return '${formats.formatMediumDate(local)} at $time';
  }

  String _retryMessage(BuildContext context, DateTime retryAt) =>
      'GitHub limited update checks. Try again after ${_formatCheckTime(context, retryAt)}.';

  Future<void> _checkManually(BuildContext context) async {
    final outcome = await updates.check(manual: true);
    if (!context.mounted) return;
    final retryAt = updates.retryAt;
    final message = switch (outcome) {
      UpdateCheckOutcome.cached =>
        'TrackX checked less than a minute ago. Showing the latest result.',
      UpdateCheckOutcome.rateLimited when retryAt != null => _retryMessage(
        context,
        retryAt,
      ),
      _ => null,
    };
    if (message == null) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> showNotes(BuildContext context, UpdateRelease release) =>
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
