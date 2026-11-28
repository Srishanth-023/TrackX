import 'package:flutter/material.dart';

import '../onboarding/account_setup.dart';
import '../onboarding/session_gate.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.active,
    required this.readProfile,
    required this.clearCache,
    required this.signOut,
    required this.hasUnconfirmedOperation,
  });

  final bool active;
  final Future<ProfileDraft> Function() readProfile;
  final VoidCallback clearCache;
  final Future<void> Function() signOut;
  final bool hasUnconfirmedOperation;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Future<ProfileDraft>? _profile;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _profile = widget.readProfile();
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _profile = widget.readProfile();
  }

  void _clearCache() {
    widget.clearCache();
    setState(() {
      _profile = widget.readProfile();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Temporary in-app data cleared.')),
    );
  }

  Future<void> _clearData() async {
    if (_clearing || widget.hasUnconfirmedOperation) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear data on this device?'),
        content: const Text(
          'TrackX will clear temporary app data and sign out. Your cloud account and transactions will be available the next time you sign in.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear and sign out'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted || widget.hasUnconfirmedOperation) return;

    setState(() => _clearing = true);
    try {
      widget.clearCache();
      await widget.signOut();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('TrackX couldn’t sign you out. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    const version = String.fromEnvironment(
      'FLUTTER_BUILD_NAME',
      defaultValue: '0.1.0',
    );
    final canSignOut = !_clearing && !widget.hasUnconfirmedOperation;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text('General', style: Theme.of(context).textTheme.titleLarge),
        FutureBuilder<ProfileDraft>(
          future: _profile,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator(
                semanticsLabel: 'Loading profile',
              );
            }
            final profile = snapshot.data;
            if (profile == null) {
              return ListTile(
                title: const Text('Profile unavailable'),
                trailing: IconButton(
                  tooltip: 'Retry profile',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => setState(() {
                    _profile = widget.readProfile();
                  }),
                ),
              );
            }
            return Column(
              children: [
                ListTile(
                  title: const Text('Username'),
                  subtitle: Text(profile.username),
                ),
                ListTile(
                  title: const Text('Nickname'),
                  subtitle: Text(profile.nickname),
                ),
              ],
            );
          },
        ),
        const ListTile(
          title: Text('Currency'),
          subtitle: Text('Indian rupee (INR)'),
        ),
        const ListTile(title: Text('App version'), subtitle: Text(version)),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.cached),
          title: const Text('Clear Cache'),
          subtitle: const Text('Refresh temporary app data'),
          enabled: !_clearing,
          onTap: _clearCache,
        ),
        ListTile(
          leading: const Icon(Icons.phonelink_erase),
          title: const Text('Clear Data'),
          subtitle: const Text('Clear this device and sign out'),
          enabled: canSignOut,
          onTap: canSignOut ? _clearData : null,
        ),
        if (widget.hasUnconfirmedOperation)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text('Confirm the pending transaction before signing out.'),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SignOutButton(signOut: canSignOut ? widget.signOut : null),
        ),
      ],
    );
  }
}
