import 'package:flutter/material.dart';

import '../features/analytics/analytics_page.dart';
import '../features/home/home_page.dart';
import '../features/ledger/ledger.dart';
import '../features/logs/logs_page.dart';
import '../features/onboarding/account_setup.dart';
import '../features/settings/settings_page.dart';
import 'app_dependencies.dart';

enum _Destination {
  home('Home', Icons.home_outlined, Icons.home),
  analytics('Analytics', Icons.bar_chart_outlined, Icons.bar_chart),
  logs('Logs', Icons.receipt_long_outlined, Icons.receipt_long),
  settings('Settings', Icons.settings_outlined, Icons.settings);

  const _Destination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.dependencies,
    this.signOut,
    this.readProfile,
    this.ledger,
    this.initialPending,
  });

  final AppDependencies dependencies;
  final Future<void> Function()? signOut;
  final Future<ProfileDraft> Function()? readProfile;
  final LedgerRepository? ledger;
  final LedgerIntent? initialPending;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late _Destination _selected = _unconfirmedLog
      ? _Destination.logs
      : _Destination.home;
  int _homeRevision = 0;
  int _cacheRevision = 0;
  late bool _unconfirmedHome = widget.initialPending?.isEdit == false;
  late bool _unconfirmedLog = widget.initialPending?.isEdit == true;

  void _clearCache() {
    setState(() {
      _cacheRevision++;
      _homeRevision++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(_selected.label)),
      body: SafeArea(
        top: false,
        bottom: false,
        child: IndexedStack(
          index: _selected.index,
          sizing: StackFit.expand,
          children: [
            HomePage(
              viewModel: widget.dependencies.home,
              hasSampleData: widget.dependencies.hasSampleData,
              ledger: widget.ledger,
              refreshRevision: _homeRevision,
              active: _selected == _Destination.home,
              initialPending: widget.initialPending?.isEdit == false
                  ? widget.initialPending
                  : null,
              blockedByOtherOperation: _unconfirmedLog,
              onUnconfirmed: (pending) =>
                  setState(() => _unconfirmedHome = pending),
            ),
            if (widget.ledger case final ledger?)
              AnalyticsPage(
                ledger: ledger,
                home: widget.dependencies.home,
                active: _selected == _Destination.analytics,
                cacheRevision: _cacheRevision,
              )
            else
              const _EmptyPage(message: 'No spending data to chart yet.'),
            if (widget.ledger case final ledger?)
              LogsPage(
                ledger: ledger,
                active: _selected == _Destination.logs,
                onLedgerChanged: () => setState(() => _homeRevision++),
                cacheRevision: _cacheRevision,
                initialPending: widget.initialPending?.isEdit == true
                    ? widget.initialPending
                    : null,
                blockedByOtherOperation: _unconfirmedHome,
                onUnconfirmed: (pending) =>
                    setState(() => _unconfirmedLog = pending),
              )
            else
              const _EmptyPage(message: 'No ledger entries to show yet.'),
            if ((widget.signOut, widget.readProfile) case (
              final signOut?,
              final readProfile?,
            ))
              SettingsPage(
                active: _selected == _Destination.settings,
                readProfile: readProfile,
                clearCache: _clearCache,
                signOut: signOut,
                hasUnconfirmedOperation: _unconfirmedHome || _unconfirmedLog,
              )
            else
              const _EmptyPage(
                message: 'Preferences are unavailable in this build.',
              ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        animationDuration: disableAnimations ? Duration.zero : null,
        selectedIndex: _selected.index,
        onDestinationSelected: (index) {
          final selected = _Destination.values[index];
          if (_selected == selected) return;
          setState(() => _selected = selected);
        },
        destinations: [
          for (final destination in _Destination.values)
            NavigationDestination(
              icon: Icon(destination.icon),
              selectedIcon: Icon(destination.selectedIcon),
              label: destination.label,
            ),
        ],
      ),
    );
  }
}

class _EmptyPage extends StatelessWidget {
  const _EmptyPage({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [Text(message)],
    );
  }
}
