import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../onboarding/account_setup.dart';
import '../onboarding/session_gate.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.active,
    this.readProfile,
    required this.clearCache,
    this.signOut,
    required this.hasUnconfirmedOperation,
    this.appearance = ThemeMode.light,
    this.onAppearance,
    this.profileRevision = 0,
  });

  final bool active;
  final Future<ProfileDraft> Function()? readProfile;
  final VoidCallback clearCache;
  final Future<void> Function()? signOut;
  final bool hasUnconfirmedOperation;
  final ThemeMode appearance;
  final ValueChanged<ThemeMode>? onAppearance;
  final int profileRevision;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _scroll = ScrollController();
  Future<ProfileDraft>? _profile;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _profile = widget.readProfile?.call();
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && _profile == null) {
      _profile = widget.readProfile?.call();
    }
    if (widget.profileRevision != oldWidget.profileRevision) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _clearCache() {
    widget.clearCache();
    final profile = widget.readProfile?.call();
    setState(() {
      _profile = profile;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Temporary in-app data cleared.')),
    );
  }

  Future<void> _clearData() async {
    final signOut = widget.signOut;
    if (_clearing || widget.hasUnconfirmedOperation || signOut == null) return;
    setState(() => _clearing = true);
    try {
      final approved = await showFinanceSheet<bool>(
        context: context,
        builder: (context) => FinanceSheet(
          title: 'Clear data on this device?',
          body: const Text(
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
      if (approved != true || !mounted || widget.hasUnconfirmedOperation) {
        return;
      }
      widget.clearCache();
      await signOut();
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
    const version = String.fromEnvironment(
      'FLUTTER_BUILD_NAME',
      defaultValue: '0.1.0',
    );
    final canSignOut =
        !_clearing && !widget.hasUnconfirmedOperation && widget.signOut != null;
    return ListView(
      key: const PageStorageKey<String>('settings'),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(
        TrackXSpace.gutter,
        TrackXSpace.l,
        TrackXSpace.gutter,
        TrackXSpace.xl,
      ),
      children: [
        const FinanceHeading('Settings', screen: true),
        const SizedBox(height: TrackXSpace.l),
        _SettingsSection(
          title: 'Profile and account',
          children: [
            if (widget.readProfile == null)
              const ListTile(
                leading: Icon(Icons.person_outline),
                title: Text('Guest preview'),
                subtitle: Text(
                  'Profile and cloud account controls appear after sign-in.',
                ),
              )
            else
              FutureBuilder<ProfileDraft>(
                future: _profile,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(TrackXSpace.m),
                      child: FinanceSkeleton(label: 'Loading profile'),
                    );
                  }
                  final profile = snapshot.data;
                  if (profile == null) {
                    return ListTile(
                      title: const Text('Profile unavailable'),
                      trailing: IconButton(
                        tooltip: 'Retry profile',
                        icon: const Icon(Icons.refresh),
                        onPressed: () {
                          final profile = widget.readProfile?.call();
                          setState(() {
                            _profile = profile;
                          });
                        },
                      ),
                    );
                  }
                  return Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.badge_outlined),
                        title: const Text('Username'),
                        subtitle: Text(profile.username),
                      ),
                      ListTile(
                        leading: const Icon(Icons.person_outline),
                        title: const Text('Nickname'),
                        subtitle: Text(profile.nickname),
                      ),
                    ],
                  );
                },
              ),
          ],
        ),
        if (widget.onAppearance != null)
          _SettingsSection(
            title: 'Personalization',
            children: [
              Padding(
                padding: const EdgeInsets.all(TrackXSpace.l),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Appearance',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: TrackXSpace.s),
                    Wrap(
                      spacing: TrackXSpace.s,
                      runSpacing: TrackXSpace.xs,
                      children: [
                        for (final (mode, label) in [
                          (ThemeMode.light, 'Light'),
                          (ThemeMode.dark, 'Dark'),
                          (ThemeMode.system, 'System'),
                        ])
                          ChoiceChip(
                            label: Text(label),
                            selected: widget.appearance == mode,
                            onSelected: (selected) {
                              if (selected) widget.onAppearance?.call(mode);
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        const _SettingsSection(
          title: 'General preferences',
          children: [
            ListTile(
              leading: Icon(Icons.currency_rupee),
              title: Text('Currency'),
              subtitle: Text('Indian rupee (INR)'),
            ),
            ListTile(
              leading: Icon(Icons.schedule),
              title: Text('Reporting time zone'),
              subtitle: Text('Asia/Kolkata'),
            ),
          ],
        ),
        _SettingsSection(
          title: 'Data and storage',
          children: [
            ListTile(
              leading: const Icon(Icons.cached),
              title: const Text('Clear Cache'),
              subtitle: const Text('Refresh temporary app data'),
              enabled: !_clearing,
              onTap: _clearCache,
            ),
            if (widget.signOut != null)
              ListTile(
                leading: const Icon(Icons.phonelink_erase),
                title: const Text('Clear Data'),
                subtitle: const Text('Clear this device and sign out'),
                enabled: canSignOut,
                onTap: canSignOut ? _clearData : null,
              ),
            if (widget.hasUnconfirmedOperation)
              const Padding(
                padding: EdgeInsets.all(TrackXSpace.l),
                child: Text(
                  'Confirm the pending transaction before signing out.',
                ),
              ),
          ],
        ),
        _SettingsSection(
          title: 'Security and privacy',
          children: [
            const ListTile(
              leading: Icon(Icons.shield_outlined),
              title: Text('Account access'),
              subtitle: Text(
                'Sign in with your email. To recover access, use Forgot password on the sign-in screen.',
              ),
            ),
            if (widget.signOut != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: TrackXSpace.l),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SignOutButton(
                    signOut: canSignOut ? widget.signOut : null,
                  ),
                ),
              ),
          ],
        ),
        const _SettingsSection(
          title: 'About TrackX',
          children: [
            ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('App version'),
              subtitle: Text(version),
            ),
          ],
        ),
      ],
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: TrackXSpace.l),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinanceHeading(title),
        const SizedBox(height: TrackXSpace.s),
        FinancePanel(
          padding: EdgeInsets.zero,
          child: Column(children: children),
        ),
      ],
    ),
  );
}
