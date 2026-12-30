import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_environment.dart';
import '../../app/finance_widgets.dart';
import '../../app/trackx_header.dart';
import '../../app/trackx_theme.dart';
import '../../core/app_reliability.dart';
import '../../core/e2ee/e2ee_session.dart';
import '../../core/firestore_requests.dart';
import '../../data/e2ee_migration.dart';
import '../../data/firebase_e2ee_repository.dart';
import '../../data/mock_faults.dart';
import '../categories/categories.dart';
import '../categories/manage_categories_page.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import '../onboarding/account_setup.dart';
import '../onboarding/auth_landing.dart';
import '../onboarding/auth_session.dart';
import '../reminders/reminders.dart';
import '../security/app_security.dart';
import '../tutorial/help_tutorials_page.dart';
import '../tutorial/tutorial_feature_sheet.dart';
import '../tutorial/tutorial_models.dart';
import '../wallets/manage_wallets_page.dart';
import '../wallets/wallets.dart';
import 'account_deletion.dart';
import 'app_security_section.dart';
import 'app_updates.dart';
import 'app_updates_section.dart';
import 'delete_account_page.dart';
import 'e2ee_settings_page.dart';
import 'financial_export.dart';
import 'financial_export_page.dart';
import 'legal_support_pages.dart';
import 'notification_settings.dart';
import 'support_development.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.active,
    this.readProfile,
    this.saveProfile,
    this.email,
    this.resetPassword,
    this.environment,
    this.clearCache,
    this.clearLocalKeys,
    this.signOut,
    required this.hasUnconfirmedOperation,
    this.appearance = ThemeMode.light,
    this.onAppearance,
    this.profileRevision = 0,
    this.mockFaults,
    this.onSeedSampleData,
    this.onResetMockWorkspace,
    this.financialExport,
    this.updates,
    this.notifications,
    this.supportConfig = trackxUpiSupportConfig,
    this.openSupportUpi,
    this.readBalance,
    this.ledger,
    this.walletManager,
    this.reminders,
    this.categories,
    this.onWalletsChanged,
    this.onCategoriesChanged,
    this.onOpenCategories,
    this.onCustomReminders,
    this.security,
    this.sessions,
    this.tutorialPersonalizeKey,
    this.onReplayWalkthrough,
    this.onReplayCategoryTutorial,
    this.availableFeatureTutorials,
    this.onFeatureTutorial,
    this.defaultWalletId,
    this.onDefaultWalletChanged,
    this.accountDeletion,
    this.localCleanup,
    this.onAccountDeleted,
    this.uid,
    this.e2ee,
    this.e2eeRepository,
    this.e2eeMigration,
    this.onEncryptionChanged,
    this.e2eeStatusOverride,
  });

  final bool active;
  final Future<ProfileDraft> Function()? readProfile;
  final Future<void> Function(ProfileDraft, ProfileDraft)? saveProfile;
  final String? email;
  final Future<void> Function()? resetPassword;
  final AppEnvironment? environment;
  final VoidCallback? clearCache;
  final Future<void> Function()? clearLocalKeys;
  final Future<void> Function()? signOut;
  final bool hasUnconfirmedOperation;
  final ThemeMode appearance;
  final ValueChanged<ThemeMode>? onAppearance;
  final int profileRevision;
  final Object? mockFaults;
  final Future<int> Function()? onSeedSampleData;
  final Future<void> Function()? onResetMockWorkspace;
  final FinancialExport? financialExport;
  final AppUpdates? updates;
  final AccountNotifications? notifications;
  final UpiSupportConfig? supportConfig;
  final SupportUpiLaunch? openSupportUpi;
  final Future<WalletBalance?> Function()? readBalance;
  final LedgerRepository? ledger;
  final WalletManagementRepository? walletManager;
  final ReminderRepository? reminders;
  final CategoryRepository? categories;
  final VoidCallback? onWalletsChanged;
  final VoidCallback? onCategoriesChanged;
  final Future<void> Function()? onOpenCategories;
  final Future<void> Function()? onCustomReminders;
  final AppSecurityController? security;
  final AuthSessionRepository? sessions;
  final GlobalKey? tutorialPersonalizeKey;
  final VoidCallback? onReplayWalkthrough;
  final VoidCallback? onReplayCategoryTutorial;
  final Set<FeatureTutorialId>? availableFeatureTutorials;
  final Future<void> Function(BuildContext, FeatureTutorialId)?
  onFeatureTutorial;
  final String? defaultWalletId;
  final Future<void> Function(String?)? onDefaultWalletChanged;
  final AccountDeletionRepository? accountDeletion;
  final LocalAccountCleanup? localCleanup;
  final VoidCallback? onAccountDeleted;
  final String? uid;
  final E2eeSessionController? e2ee;
  final FirebaseE2eeRepository? e2eeRepository;
  final E2eeMigrationCoordinator? e2eeMigration;
  final VoidCallback? onEncryptionChanged;
  final String? e2eeStatusOverride;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _scroll = ScrollController();
  Future<ProfileDraft>? _profile;
  WalletBalance? _walletBalance;
  bool _loadingWallets = false;
  bool _clearing = false;
  bool _sendingReset = false;
  bool _signingOut = false;
  bool _openingExport = false;

  bool get _canSignOut =>
      !_clearing &&
      !_signingOut &&
      !widget.hasUnconfirmedOperation &&
      widget.signOut != null;

  ({String? version, String? build}) _cachedBuildInfo = _defaultBuildInfo();
  late final Future<({String? version, String? build})> _buildInfo =
      _readBuildInfo();

  static ({String? version, String? build}) _defaultBuildInfo() {
    const version = String.fromEnvironment('FLUTTER_BUILD_NAME');
    const build = String.fromEnvironment('FLUTTER_BUILD_NUMBER');
    return (
      version: version.isEmpty ? null : version,
      build: build.isEmpty ? null : build,
    );
  }

  Future<({String? version, String? build})> _readBuildInfo() async {
    try {
      final info = await const MethodChannel('trackx/package')
          .invokeMapMethod<String, String>('version');
      if (info != null) {
        _cachedBuildInfo = (version: info['version'], build: info['build']);
        return _cachedBuildInfo;
      }
    } on PlatformException {
      // Flutter builds also supply their version information at compile time.
    } on MissingPluginException {
      // The Android channel is unavailable to host-side widget tests.
    }
    return _cachedBuildInfo;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_buildInfo);
    if (widget.active) {
      _profile = widget.readProfile?.call();
      _refreshWalletBalance();
      _checkUpdatesAfterFrame();
    }
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && _profile == null) {
      _profile = widget.readProfile?.call();
    }
    if (widget.active &&
        (!oldWidget.active || widget.readBalance != oldWidget.readBalance)) {
      _refreshWalletBalance();
    }
    if (widget.active &&
        (!oldWidget.active || widget.updates != oldWidget.updates)) {
      _checkUpdatesAfterFrame();
    }
    final enteringTutorial =
        widget.tutorialPersonalizeKey != null &&
        oldWidget.tutorialPersonalizeKey == null;
    final activatingTutorialTab =
        widget.tutorialPersonalizeKey != null &&
        widget.active &&
        !oldWidget.active;
    if (widget.profileRevision != oldWidget.profileRevision ||
        enteringTutorial ||
        activatingTutorialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
  }

  void _checkUpdatesAfterFrame() {
    if (widget.updates == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.active) {
        unawaited(
          widget.updates?.check(automaticCooldown: const Duration(minutes: 5)),
        );
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _clearCache() async {
    final approved = await _confirm(
      title: 'Clear Cache?',
      detail: 'TrackX will refresh temporary in-app views. You will stay signed in and your ledger will be preserved.',
      action: 'Clear temporary data',
    );
    if (approved != true || !mounted) return;
    widget.clearCache?.call();
    final profile = widget.readProfile?.call();
    setState(() {
      _profile = profile;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Temporary in-app data cleared.')),
    );
  }

  Future<bool?> _confirm({
    required String title,
    required String detail,
    required String action,
  }) => showFinanceSheet<bool>(
    context: context,
    builder: (context) => FinanceSheet(
      title: title,
      body: Text(detail),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(action),
        ),
      ],
    ),
  );

  Future<void> _resetPassword() async {
    final reset = widget.resetPassword;
    if (_sendingReset || reset == null) return;
    setState(() => _sendingReset = true);
    try {
      final approved = await _confirm(
        title: 'Send a password reset email?',
        detail: widget.email ?? 'Use the email for this TrackX account.',
        action: 'Send email',
      );
      if (approved != true || !mounted) return;
      await reset();
      if (!mounted) return;
      final message = widget.environment == AppEnvironment.emulator
          ? 'Password reset requested. Look for the link in the Auth emulator output.'
          : 'If an account exists, look for a password reset email.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } on Exception catch (error) {
      if (mounted) {
        final message = error is OnboardingFailure
            ? error.message
            : 'Couldn’t request a reset. Check your connection and try again.';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _sendingReset = false);
    }
  }

  Future<void> _clearData() async {
    final signOut = widget.signOut;
    if (!_canSignOut || signOut == null) return;
    setState(() => _clearing = true);
    try {
      final hasPendingBackup = widget.e2ee?.hasPendingRecoveryBackup == true;
      final baseDetail = widget.environment == AppEnvironment.mock
          ? 'TrackX will clear temporary views and sign out. Saved mock accounts and transactions stay on this test device. Your appearance preference stays available.'
          : 'TrackX will discard temporary app data and sign out. Your account and saved transactions remain on the server. This device keeps its appearance preference.';
      final e2eeNote = widget.e2ee?.isUnlocked == true
          ? (hasPendingBackup
                ? '\n\nRecovery warning: You haven’t saved an offline recovery key or passphrase yet. Clearing this device removes your local encryption key and device recovery backup (Block Store), which may permanently lock access unless another authorized device can unlock your account.'
                : '\n\nNote: This removes encryption keys and any device recovery backup stored on this device. You will need your recovery key or passphrase to unlock your data next time you sign in here.')
          : '';
      final approved = await showFinanceSheet<bool>(
        context: context,
        builder: (sheetCtx) => FinanceSheet(
          title: 'Clear data on this device?',
          body: Text('$baseDetail$e2eeNote'),
          actions: [
            if (hasPendingBackup &&
                widget.e2eeRepository != null &&
                widget.e2ee != null)
              TextButton(
                onPressed: () {
                  Navigator.of(sheetCtx).pop(false);
                  unawaited(_openE2eeSettings());
                },
                child: const Text('Back up first'),
              ),
            TextButton(
              onPressed: () => Navigator.of(sheetCtx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(sheetCtx).pop(true),
              child: const Text('Clear and sign out'),
            ),
          ],
        ),
      );
      if (approved != true || !mounted || widget.hasUnconfirmedOperation) {
        return;
      }
      widget.clearCache?.call();
      await widget.clearLocalKeys?.call();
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

  Future<void> _signOut() async {
    final signOut = widget.signOut;
    if (!_canSignOut || signOut == null) return;
    setState(() => _signingOut = true);
    try {
      final approved = await _confirm(
        title: 'Sign out of TrackX?',
        detail: 'You’ll need to sign in again to access your account on this device.',
        action: 'Sign out',
      );
      if (approved != true || !mounted || widget.hasUnconfirmedOperation) {
        return;
      }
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
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Future<void> _openManageWallets(WalletManagementRepository manager) async {
    final readBalance = widget.readBalance;
    final ledger = widget.ledger;
    if (readBalance == null ||
        ledger == null ||
        widget.hasUnconfirmedOperation) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FeatureTutorialHost(
          onEnter: widget.onFeatureTutorial == null
              ? null
              : (ctx) => widget.onFeatureTutorial!(
                  ctx,
                  FeatureTutorialId.walletsAndBalances,
                ),
          child: ManageWalletsPage(
            readBalance: readBalance,
            ledger: ledger,
            walletManager: manager,
            reminders: widget.reminders,
            onChanged: widget.onWalletsChanged,
          ),
        ),
      ),
    );
    await _refreshWalletBalance();
  }

  Future<void> _refreshWalletBalance() async {
    final readBalance = widget.readBalance;
    if (readBalance == null || _loadingWallets) return;
    _loadingWallets = true;
    try {
      final loaded = await readBalance();
      if (mounted && loaded != null) {
        setState(() => _walletBalance = loaded);
      }
    } on Exception {
      // Wallet list falls back cleanly to Cash and Digital when offline.
    } finally {
      _loadingWallets = false;
    }
  }

  String _defaultWalletLabel() {
    final selected = widget.defaultWalletId;
    if (selected == null || selected.isEmpty) {
      return 'No default (ask each time)';
    }
    final balance = _walletBalance;
    if (balance != null) {
      if (!balance.isActiveWallet(selected)) {
        return 'No default (ask each time)';
      }
      return balance.nameFor(selected);
    }
    if (isCashWalletId(selected)) return 'Cash';
    if (selected == defaultDigitalWalletId) return 'Digital';
    return 'Digital wallet';
  }

  Future<void> _chooseDefaultWallet() async {
    final onChanged = widget.onDefaultWalletChanged;
    if (onChanged == null) return;
    if (_walletBalance == null) {
      await _refreshWalletBalance();
      if (!mounted) return;
    }
    final balance = _walletBalance;
    final summaries =
        balance?.activeSummaries ??
        const [
          WalletSummary(
            id: cashWalletId,
            name: 'Cash',
            balancePaise: 0,
            icon: Icons.payments_outlined,
            color: WalletColor.emerald,
          ),
          WalletSummary(
            id: defaultDigitalWalletId,
            name: 'Digital',
            balancePaise: 0,
            icon: Icons.account_balance_wallet_outlined,
            color: WalletColor.indigo,
          ),
        ];
    final current = widget.defaultWalletId;
    final activeSelection =
        current != null && (balance == null || balance.isActiveWallet(current))
        ? current
        : null;
    final chosen = await showFinanceSheet<({bool changed, String? walletId})>(
      context: context,
      builder: (sheetContext) => FinanceSheet(
        title: 'Default transaction wallet',
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Choose whether Credit and Debit pre-select a wallet or ask you each time.',
            ),
            const SizedBox(height: TrackXSpace.m),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.touch_app_outlined),
              title: const Text('No default'),
              subtitle: const Text('Ask me to select a wallet every time'),
              trailing: activeSelection == null
                  ? Icon(
                      Icons.check_rounded,
                      color: Theme.of(sheetContext).colorScheme.primary,
                    )
                  : null,
              onTap: () =>
                  Navigator.of(sheetContext)
                      .pop((changed: true, walletId: null)),
            ),
            const Divider(height: 1),
            for (final wallet in summaries) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(wallet.icon),
                title: Text(wallet.name),
                trailing: activeSelection == wallet.id
                    ? Icon(
                        Icons.check_rounded,
                        color: Theme.of(sheetContext).colorScheme.primary,
                      )
                    : null,
                onTap: () =>
                    Navigator.of(sheetContext)
                        .pop((changed: true, walletId: wallet.id)),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(sheetContext).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (chosen == null || !chosen.changed || !mounted) return;
    await onChanged(chosen.walletId);
    if (!mounted) return;
    final label = chosen.walletId == null
        ? 'No default wallet set for Credit & Debit.'
        : 'Default wallet set to ${balance?.nameFor(chosen.walletId!) ?? (isCashWalletId(chosen.walletId!) ? 'Cash' : 'Digital')}.';
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(label)));
  }

  Future<void> _openManageCategories(CategoryRepository repository) async {
    if (widget.hasUnconfirmedOperation) return;
    if (widget.onOpenCategories != null) {
      await widget.onOpenCategories!();
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ManageCategoriesPage(
          repository: repository,
          onChanged: widget.onCategoriesChanged,
        ),
      ),
    );
  }

  Future<void> _openExport(FinancialExport source) async {
    if (_openingExport || widget.hasUnconfirmedOperation) return;
    setState(() => _openingExport = true);
    try {
      final info = await _buildInfo;
      if (!mounted || widget.hasUnconfirmedOperation) return;
      final version = info.version;
      final build = info.build ?? 'unknown';
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => FeatureTutorialHost(
            onEnter: widget.onFeatureTutorial == null
                ? null
                : (ctx) => widget.onFeatureTutorial!(
                    ctx,
                    FeatureTutorialId.exportAndBackup,
                  ),
            child: FinancialExportPage(
              source: source,
              appVersion: version == null ? 'unknown' : '$version+$build',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _openingExport = false);
    }
  }

  Future<void> _openDeleteAccount() async {
    final deletion = widget.accountDeletion;
    final sessions = widget.sessions;
    final cleanup = widget.localCleanup;
    if (deletion == null ||
        sessions == null ||
        cleanup == null ||
        widget.hasUnconfirmedOperation) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DeleteAccountPage(
          email: widget.email,
          sessions: sessions,
          deletionRepository: deletion,
          localCleanup: cleanup,
          security: widget.security,
          onOpenBackup: widget.financialExport == null
              ? null
              : () => _openExport(widget.financialExport!),
          onCompleted: widget.onAccountDeleted,
          onSignOut: widget.signOut,
        ),
      ),
    );
  }

  Future<void> _showDiagnostics() async {
    final info = _cachedBuildInfo;
    final report = TrackXDiagnostics.instance.exportReport(
      environment: widget.environment?.name ?? 'unknown',
      version: info.version,
      build: info.build,
    );
    await showFinanceSheet<void>(
      context: context,
      builder: (context) => FinanceSheet(
        title: 'Sanitized diagnostics',
        body: SelectableText(
          report,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: report));
              Navigator.of(context).pop();
            },
            child: const Text('Copy report'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _editProfile(ProfileDraft profile) async {
    final save = widget.saveProfile;
    if (save == null) return;
    final saved = await showFinanceSheet<ProfileDraft>(
      context: context,
      protectInput: true,
      builder: (context) => _ProfileEditor(
        profile: profile,
        save: (draft) => save(profile, draft),
      ),
    );
    if (!mounted) return;
    final updated = saved == null
        ? widget.readProfile?.call()
        : Future.value(saved);
    setState(() {
      _profile = updated;
    });
    if (saved != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Profile saved.')));
    }
  }

  Widget _profileSummary(BuildContext context, ProfileDraft? profile) {
    final theme = Theme.of(context);
    final email = widget.email;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TrackXAvatar(name: profile?.nickname),
            const SizedBox(width: TrackXSpace.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    profile?.nickname ?? 'Account unavailable',
                    style: theme.textTheme.titleLarge,
                  ),
                  if (email != null) ...[
                    const SizedBox(height: TrackXSpace.xs),
                    Text(
                      email,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (profile != null) ...[
                    const SizedBox(height: TrackXSpace.xs),
                    Text(
                      profile.username,
                      semanticsLabel: 'Username: ${profile.username}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ] else if (email == null) ...[
                    const SizedBox(height: TrackXSpace.xs),
                    const Text('Sign in to view your profile.'),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (profile != null && widget.saveProfile != null) ...[
          const SizedBox(height: TrackXSpace.m),
          OutlinedButton.icon(
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Edit profile'),
            onPressed: () => _editProfile(profile),
          ),
        ],
      ],
    );
  }

  Future<void> _openE2eeSettings() async {
    final uid = widget.uid;
    final repo = widget.e2eeRepository;
    final session = widget.e2ee;
    if (uid == null || repo == null || session == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => E2eeSettingsPage(
          uid: uid,
          email: widget.email,
          e2eeRepository: repo,
          session: session,
          migrationCoordinator: widget.e2eeMigration,
          security: widget.security,
          authSessions: widget.sessions,
          onSignOut: widget.signOut,
          onEncryptionChanged: widget.onEncryptionChanged,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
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
        TrackXHeader(
          active: widget.active,
          title: 'Settings',
          subtitle: 'Make TrackX yours.',
          icon: Icons.settings_outlined,
          child: widget.readProfile == null
              ? _profileSummary(context, null)
              : FutureBuilder<ProfileDraft>(
                  future: _profile,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const FinanceSkeleton(label: 'Loading profile');
                    }
                    if (snapshot.data case final profile?) {
                      return _profileSummary(context, profile);
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (widget.email case final email?) Text(email),
                        Text(switch (snapshot.error) {
                          FirestoreFailure(:final message) => message,
                          _ => 'Profile unavailable',
                        }),
                        TextButton.icon(
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry profile'),
                          onPressed: () {
                            final profile = widget.readProfile?.call();
                            setState(() {
                              _profile = profile;
                            });
                          },
                        ),
                      ],
                    );
                  },
                ),
        ),
        const SizedBox(height: TrackXSpace.l),
        if (widget.onAppearance != null)
          KeyedSubtree(
            key: widget.tutorialPersonalizeKey,
            child: _SettingsSection(
              title: 'Personalization',
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const ListTile(
                      leading: Icon(Icons.palette_outlined),
                      title: Text('Appearance'),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        TrackXSpace.l,
                        0,
                        TrackXSpace.l,
                        TrackXSpace.s,
                      ),
                      child: Wrap(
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
                    ),
                  ],
                ),
              ],
            ),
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
        if ((widget.walletManager != null &&
                widget.readBalance != null &&
                widget.ledger != null) ||
            widget.onDefaultWalletChanged != null)
          _SettingsSection(
            title: 'Wallets',
            children: [
              if (widget.walletManager case final manager?
                  when widget.readBalance != null && widget.ledger != null)
                ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: const Text('Manage wallets'),
                  subtitle: const Text(
                    'Add, rename, reorder, adjust, or archive Digital wallets',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  enabled: !widget.hasUnconfirmedOperation,
                  onTap: widget.hasUnconfirmedOperation
                      ? null
                      : () => _openManageWallets(manager),
                ),
              if (widget.onDefaultWalletChanged != null)
                ListTile(
                  leading: const Icon(Icons.payments_outlined),
                  title: const Text('Default transaction wallet'),
                  subtitle: Text(_defaultWalletLabel()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _chooseDefaultWallet,
                ),
            ],
          ),
        if (widget.categories case final categoriesRepo?)
          _SettingsSection(
            title: 'Categories',
            children: [
              ListTile(
                leading: const Icon(Icons.category_outlined),
                title: const Text('Manage categories'),
                subtitle: const Text(
                  'Create, customize, reorder, or archive Credit and Debit categories',
                ),
                trailing: const Icon(Icons.chevron_right),
                enabled: !widget.hasUnconfirmedOperation,
                onTap: widget.hasUnconfirmedOperation
                    ? null
                    : () => _openManageCategories(categoriesRepo),
              ),
            ],
          ),
        if (widget.clearCache != null ||
            widget.signOut != null ||
            widget.financialExport != null)
          _SettingsSection(
            title: 'Data and storage',
            children: [
              if (widget.financialExport case final source?)
                ListTile(
                  leading: const Icon(Icons.file_download_outlined),
                  title: const Text('Export & backup'),
                  subtitle: const Text(
                    'Transaction reports and encrypted backups',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: widget.hasUnconfirmedOperation || _openingExport
                      ? null
                      : () => _openExport(source),
                ),
              if (widget.clearCache != null)
                ListTile(
                  leading: const Icon(Icons.cached),
                  title: const Text('Clear Cache'),
                  subtitle: const Text('Refresh temporary app data'),
                  enabled: !_clearing,
                  onTap: _clearing ? null : _clearCache,
                ),
              if (widget.signOut != null)
                ListTile(
                  leading: const Icon(Icons.phonelink_erase),
                  title: const Text('Clear Local Data'),
                  subtitle: const Text('Clear this device and sign out'),
                  enabled: _canSignOut,
                  onTap: _canSignOut ? _clearData : null,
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
        if (widget.security case final security?)
          AppSecuritySection(
            controller: security,
            sessions: widget.sessions,
            email: widget.email,
            onSignOut: widget.signOut,
            onFeatureTutorial: widget.onFeatureTutorial,
            onOpenE2ee: widget.e2eeRepository != null && widget.e2ee != null
                ? _openE2eeSettings
                : null,
            e2eeStatusLabel:
                widget.e2eeStatusOverride ??
                (widget.e2ee == null
                    ? null
                    : (widget.e2ee!.isUnlocked
                          ? (widget.e2ee!.hasPendingRecoveryBackup
                                ? 'Protected automatically · Backup recommended'
                                : 'Protected automatically')
                          : 'Encryption status, recovery options & authorized devices')),
          ),
        if (widget.security == null &&
            widget.e2eeRepository != null &&
            widget.e2ee != null)
          _SettingsSection(
            title: 'Data protection',
            children: [
              ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('Data protection'),
                subtitle: Text(
                  widget.e2eeStatusOverride ??
                      (widget.e2ee!.isUnlocked
                          ? (widget.e2ee!.hasPendingRecoveryBackup
                                ? 'Protected automatically · Backup recommended'
                                : 'Protected automatically')
                          : 'Encryption status, recovery options & authorized devices'),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openE2eeSettings,
              ),
            ],
          ),
        _SettingsSection(
          title: 'Security and privacy',
          children: [
            const ListTile(
              leading: Icon(Icons.shield_outlined),
              title: Text('Account and ledger'),
              subtitle: Text(
                'End-to-end encrypted accounts encrypt balances, transactions, and notes on-device before syncing to Firestore. TrackX cannot recover data if both authorized devices and your recovery key are lost.',
              ),
            ),
          ],
        ),
        if (widget.environment != AppEnvironment.mock ||
            widget.signOut != null ||
            (widget.accountDeletion != null &&
                widget.sessions != null &&
                widget.localCleanup != null))
          _SettingsSection(
            title: 'Account management',
            children: [
              if (widget.environment != AppEnvironment.mock)
                ListTile(
                  leading: const Icon(Icons.lock_reset),
                  title: const Text('Reset password'),
                  subtitle: widget.resetPassword == null
                      ? const Text(
                          'Available after signing in with an email address.',
                        )
                      : null,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: widget.resetPassword == null || _sendingReset
                      ? null
                      : _resetPassword,
                ),
              if (widget.signOut != null)
                ListTile(
                  leading: const Icon(Icons.logout_rounded),
                  title: Text(_signingOut ? 'Signing out…' : 'Sign out'),
                  trailing: const Icon(Icons.chevron_right),
                  enabled: _canSignOut,
                  onTap: _canSignOut ? _signOut : null,
                ),
              if (widget.accountDeletion != null &&
                  widget.sessions != null &&
                  widget.localCleanup != null)
                ListTile(
                  leading: const Icon(Icons.delete_forever_outlined),
                  title: const Text('Delete account'),
                  subtitle: const Text(
                    'Permanently delete your TrackX account and associated financial data.',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  iconColor: colors.error,
                  textColor: colors.error,
                  enabled: !widget.hasUnconfirmedOperation,
                  onTap: widget.hasUnconfirmedOperation
                      ? null
                      : _openDeleteAccount,
                ),
            ],
          ),
        if (widget.notifications != null || widget.onCustomReminders != null)
          _SettingsSection(
            title: 'Notifications',
            children: [
              if (widget.notifications case final notifications?)
                NotificationPreferencesTile(
                  service: notifications,
                  testing: kTrackXTestingStream,
                  reminders: widget.reminders,
                  onOpenCustomReminders: widget.onCustomReminders,
                ),
              if (widget.onCustomReminders case final openReminders?)
                ListTile(
                  leading: const Icon(Icons.event_repeat_outlined),
                  title: const Text('Custom & SIP reminders'),
                  subtitle: const Text(
                    'Recurring investments, SIPs, EMIs & scheduled debits',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  enabled: !widget.hasUnconfirmedOperation,
                  onTap: widget.hasUnconfirmedOperation ? null : openReminders,
                ),
            ],
          ),
        _SettingsSection(
          title: 'Help & tutorials',
          children: [
            if (widget.onReplayWalkthrough case final replay?)
              ListTile(
                leading: const Icon(Icons.explore_outlined),
                title: const Text('Application walkthrough'),
                subtitle: const Text(
                  'Replay the complete introductory tutorial',
                ),
                trailing: const Icon(Icons.chevron_right),
                enabled: !widget.hasUnconfirmedOperation,
                onTap: widget.hasUnconfirmedOperation ? null : replay,
              ),
            if (widget.onReplayCategoryTutorial case final replayCat?)
              ListTile(
                leading: const Icon(Icons.category_outlined),
                title: const Text('Category tutorial'),
                subtitle: const Text(
                  'Replay the 6-step guide for managing and analyzing categories',
                ),
                trailing: const Icon(Icons.chevron_right),
                enabled: !widget.hasUnconfirmedOperation,
                onTap: widget.hasUnconfirmedOperation ? null : replayCat,
              ),
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('Feature tutorials & quick start'),
              subtitle: const Text(
                'Wallets, categories, transactions, debts, reminders & export',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => HelpTutorialsPage(
                    onReplayWalkthrough: widget.onReplayWalkthrough ?? () {},
                    onReplayCategoryTutorial: widget.onReplayCategoryTutorial,
                    availableFeatures: widget.availableFeatureTutorials,
                  ),
                ),
              ),
            ),
          ],
        ),
        _SettingsSection(
          title: 'Support & legal',
          children: [
            ListTile(
              leading: const Icon(Icons.help_outline_rounded),
              title: const Text('Help, FAQ & support'),
              subtitle: const Text('FAQ, bug reports & support links'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final info = await _buildInfo;
                if (!context.mounted) return;
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => HelpSupportPage(
                      environment: widget.environment,
                      appVersion: info.version,
                      buildNumber: info.build,
                      onOpenAccountDeletion: widget.accountDeletion == null
                          ? null
                          : _openDeleteAccount,
                      onOpenExport:
                          widget.financialExport == null ||
                              widget.hasUnconfirmedOperation
                          ? null
                          : () => _openExport(widget.financialExport!),
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('About & legal'),
              subtitle: const Text('Version, privacy, terms & licenses'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final info = await _buildInfo;
                if (!context.mounted) return;
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => AboutTrackXPage(
                      environment: widget.environment,
                      appVersion: info.version,
                      buildNumber: info.build,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        if (widget.updates case final updates?) ...[
          const SizedBox(height: TrackXSpace.l),
          AppUpdatesSection(updates: updates),
        ],
        // Temporarily hidden per owner request.
        // SupportDevelopmentSection(
        //   config: widget.supportConfig,
        //   launch: widget.openSupportUpi,
        // ),
        if (kTrackXTestingStream)
          _SettingsSection(
            title: 'Testing diagnostics',
            children: [
              ListTile(
                leading: const Icon(Icons.health_and_safety_outlined),
                title: const Text('Diagnostics'),
                subtitle: const Text('Sanitized events and breadcrumbs'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _showDiagnostics,
              ),
            ],
          ),
        if (kTrackXTestingStream &&
            kDebugMode &&
            (widget.onSeedSampleData != null ||
                widget.onResetMockWorkspace != null))
          _TestingToolsSection(
            hasUnconfirmedOperation: widget.hasUnconfirmedOperation,
            onSeedSampleData: widget.onSeedSampleData,
            onResetMockWorkspace: widget.onResetMockWorkspace,
            onConfirmReset: () => _confirm(
              title: 'Reset mock database?',
              detail: 'TrackX Testing will erase all local mock accounts, balances, and transactions and restore only the default demo@example.test account.',
              action: 'Reset mock workspace',
            ),
          ),
        if (kTrackXTestingStream &&
            kDebugMode &&
            widget.mockFaults is MockFaultController)
          _MockFaultSection(
            controller: widget.mockFaults as MockFaultController,
          ),
      ],
    );
  }
}

class _TestingToolsSection extends StatefulWidget {
  const _TestingToolsSection({
    required this.hasUnconfirmedOperation,
    this.onSeedSampleData,
    this.onResetMockWorkspace,
    required this.onConfirmReset,
  });

  final bool hasUnconfirmedOperation;
  final Future<int> Function()? onSeedSampleData;
  final Future<void> Function()? onResetMockWorkspace;
  final Future<bool?> Function() onConfirmReset;

  @override
  State<_TestingToolsSection> createState() => _TestingToolsSectionState();
}

class _TestingToolsSectionState extends State<_TestingToolsSection> {
  bool _busy = false;

  Future<void> _seedData() async {
    final seed = widget.onSeedSampleData;
    if (_busy || seed == null) return;
    setState(() => _busy = true);
    try {
      final count = await seed();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? 'Added $count synthetic transactions.'
                : 'Sample data skipped to respect wallet bounds.',
          ),
        ),
      );
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Couldn’t generate synthetic test data right now.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetDatabase() async {
    final reset = widget.onResetMockWorkspace;
    if (_busy || widget.hasUnconfirmedOperation || reset == null) return;
    final approved = await widget.onConfirmReset();
    if (approved != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await reset();
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Couldn’t reset mock database. Try again.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _SettingsSection(
    title: 'Testing tools',
    children: [
      if (widget.onSeedSampleData != null)
        ListTile(
          leading: const Icon(Icons.dataset_outlined),
          title: const Text('Generate sample data'),
          subtitle: const Text(
            'Add synthetic Cash and Digital test transactions',
          ),
          enabled: !_busy,
          trailing: const Icon(Icons.chevron_right),
          onTap: _seedData,
        ),
      if (widget.onResetMockWorkspace != null)
        ListTile(
          leading: const Icon(Icons.restart_alt_outlined),
          title: const Text('Reset mock database'),
          subtitle: const Text(
            'Erase local mock data and restore demo@example.test',
          ),
          enabled: !_busy && !widget.hasUnconfirmedOperation,
          trailing: const Icon(Icons.chevron_right),
          onTap: widget.hasUnconfirmedOperation ? null : _resetDatabase,
        ),
    ],
  );
}

class _MockFaultSection extends StatelessWidget {
  const _MockFaultSection({required this.controller});

  final MockFaultController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _SettingsSection(
        title: 'Mock fault injection',
        children: [
          SwitchListTile(
            title: const Text('Simulate offline'),
            subtitle: const Text('Blocks reads and returns uncertain commits'),
            value: controller.networkOffline,
            onChanged: (value) => controller.networkOffline = value,
          ),
          SwitchListTile(
            title: const Text('Simulate slow network'),
            subtitle: const Text('Adds 1,500 ms latency per request'),
            value: controller.slowDelayMs > 0,
            onChanged: (value) => controller.slowDelayMs = value ? 1500 : 0,
          ),
          SwitchListTile(
            title: const Text('Fail next read'),
            subtitle: const Text('Triggers one transient read failure'),
            value: controller.failNextRead,
            onChanged: (value) => controller.failNextRead = value,
          ),
          SwitchListTile(
            title: const Text('Fail next authentication'),
            subtitle: const Text('Triggers one authentication failure'),
            value: controller.failNextAuth,
            onChanged: (value) => controller.failNextAuth = value,
          ),
          Padding(
            padding: const EdgeInsets.all(TrackXSpace.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Next transaction fault',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: TrackXSpace.s),
                Wrap(
                  spacing: TrackXSpace.s,
                  runSpacing: TrackXSpace.xs,
                  children: [
                    for (final fault in MockCommitFault.values)
                      ChoiceChip(
                        label: Text(fault.label),
                        selected: controller.nextCommitFault == fault,
                        onSelected: (_) => controller.nextCommitFault = fault,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({required this.profile, required this.save});

  final ProfileDraft profile;
  final Future<void> Function(ProfileDraft) save;

  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  final _form = GlobalKey<FormState>();
  late final _username = TextEditingController(text: widget.profile.username);
  late final _nickname = TextEditingController(text: widget.profile.nickname);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _nickname.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || _form.currentState?.validate() != true) return;
    final draft = ProfileDraft(_username.text, _nickname.text);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(draft);
      if (mounted) Navigator.of(context).pop(draft);
    } on OnboardingFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on FirestoreFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) {
        setState(() {
          _error = 'Couldn’t save your profile. Check your connection and try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: FinanceSheet(
      title: 'Edit profile',
      body: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ProfileFields(
              username: _username,
              nickname: _nickname,
              enabled: !_saving,
            ),
            if (_error case final error?) ...[
              const SizedBox(height: TrackXSpace.s),
              Semantics(liveRegion: true, child: Text(error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving…' : 'Save profile'),
        ),
      ],
    ),
  );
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
          child: Column(
            children: [
              for (final (index, row) in children.indexed) ...[
                if (index > 0)
                  const Divider(
                    height: 1,
                    indent: TrackXSpace.l,
                    endIndent: TrackXSpace.l,
                  ),
                row,
              ],
            ],
          ),
        ),
      ],
    ),
  );
}
