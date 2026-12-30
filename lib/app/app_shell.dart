import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_reliability.dart';
import '../core/e2ee/e2ee_cloud_recovery.dart';
import '../data/app_recovery_store.dart';
import '../data/firebase_e2ee_repository.dart';
import '../features/analytics/analytics_page.dart';
import '../features/analytics/cash_flow.dart';
import '../features/categories/manage_categories_page.dart';
import '../features/debts/debt_management_page.dart';
import '../features/home/home_page.dart';
import '../features/ledger/ledger.dart';
import '../features/logs/logs_page.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';
import '../features/reminders/custom_reminders_page.dart';
import '../features/reminders/reminder_scheduler.dart';
import '../features/security/app_security.dart';
import '../features/settings/account_deletion.dart';
import '../features/settings/app_updates.dart';
import '../features/settings/app_updates_section.dart';
import '../features/settings/e2ee_settings_page.dart';
import '../features/settings/notification_settings.dart';
import '../features/home/home_view_model.dart';
import '../core/reporting_time.dart';
import 'finance_widgets.dart';
import '../features/settings/settings_page.dart';
import '../features/tutorial/tutorial_controller.dart';
import '../features/tutorial/tutorial_feature_sheet.dart';
import '../features/tutorial/tutorial_models.dart';
import '../features/tutorial/tutorial_overlay.dart';
import '../features/tutorial/tutorial_storage.dart';
import '../features/wallets/default_wallet_preference.dart';
import '../features/wallets/manage_wallets_page.dart';
import 'app_dependencies.dart';
import 'app_environment.dart';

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
    this.clearLocalKeys,
    this.readProfile,
    this.saveProfile,
    this.email,
    this.resetPassword,
    this.ledger,
    this.initialPending,
    this.appearance = ThemeMode.light,
    this.onAppearance,
    this.uid,
    this.recoveryStore,
    this.initialTabIndex,
    this.initialReportPeriod,
    this.updates,
    this.security,
    this.sessions,
    this.tutorialStorage,
    this.tutorialScope,
    this.defaultWalletStorage,
    this.localCleanup,
    this.onAccountDeleted,
  });

  final AppDependencies dependencies;
  final Future<void> Function()? signOut;
  final Future<void> Function()? clearLocalKeys;
  final Future<ProfileDraft> Function()? readProfile;
  final Future<void> Function(ProfileDraft, ProfileDraft)? saveProfile;
  final String? email;
  final Future<void> Function()? resetPassword;
  final LedgerRepository? ledger;
  final LedgerIntent? initialPending;
  final ThemeMode appearance;
  final ValueChanged<ThemeMode>? onAppearance;
  final String? uid;
  final RecoveryStore? recoveryStore;
  final int? initialTabIndex;
  final String? initialReportPeriod;
  final AppUpdates? updates;
  final AppSecurityController? security;
  final AuthSessionRepository? sessions;
  final TutorialStorage? tutorialStorage;
  final String? tutorialScope;
  final DefaultWalletStorage? defaultWalletStorage;
  final LocalAccountCleanup? localCleanup;
  final VoidCallback? onAccountDeleted;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  late final AccountNotifications? _notices =
      widget.uid == null || defaultTargetPlatform != TargetPlatform.android
      ? null
      : AccountNotifications(
          widget.uid!,
          widget.dependencies.environment?.name ?? 'unknown',
        );
  static const _transactionPrefs = MethodChannel(
    'trackx/transaction-preferences',
  );
  int _debitRequest = 0;
  DebitPrefill? _debitPrefill;
  int _prefillSeq = 1;
  LogsFilterRequest? _logsFilter;
  int _logsFilterSeq = 1;
  AnalyticsViewRequest? _analyticsViewRequest;
  int _analyticsViewSeq = 1;
  ({ReportPeriod period, DateTime date})? _notificationReport;
  String? _defaultWalletId;
  bool _amountsVisible = false;
  bool _amountsVisibilityChanged = false;
  Map<String, int>? _cachedCategoryCounts;
  String? _cachedCategoryCountsLabel;
  E2eeAccountStatus? _e2eeStatus;
  late bool _wasLocked = widget.security?.isLocked ?? false;
  late final TutorialController _tutorial = TutorialController(
    storage: widget.tutorialStorage,
    onNavigateToTab: (index) {
      if (mounted && index >= 0 && index < _Destination.values.length) {
        _select(_Destination.values[index]);
      }
    },
    onNavigateToAnalyticsCategories: () {
      if (!mounted) return;
      _select(_Destination.analytics);
      setState(() {
        _analyticsViewRequest = (
          token: _analyticsViewSeq++,
          view: AnalyticsView.categories,
        );
      });
    },
    onCategoryTutorialCompleted: () {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Category tutorial completed.')),
        );
    },
    onSandboxChanged: () {
      if (mounted) _invalidate();
    },
  );

  String get _preferenceScope =>
      widget.tutorialScope ?? widget.dependencies.environment?.name ?? 'app';

  Future<void> _loadAmountsVisibility() async {
    final uid = widget.uid;
    if (uid == null) return;
    final scope = _preferenceScope;
    try {
      final visible = await _transactionPrefs.invokeMethod<bool>(
        'readBalanceVisibility',
        {'scope': scope, 'uid': uid},
      );
      if (!mounted || widget.uid != uid || _amountsVisibilityChanged) return;
      setState(() => _amountsVisible = visible ?? false);
    } on PlatformException {
      // Keep amounts hidden if preferences fail to read.
    } on MissingPluginException {
      // Host widget tests may not register native channel handlers.
    }
  }

  Future<void> _toggleAmountsVisible() async {
    _amountsVisibilityChanged = true;
    final next = !_amountsVisible;
    setState(() => _amountsVisible = next);
    final uid = widget.uid;
    if (uid == null) return;
    try {
      await _transactionPrefs.invokeMethod<void>('writeBalanceVisibility', {
        'scope': _preferenceScope,
        'uid': uid,
        'visible': next,
      });
    } on PlatformException {
      // Session visibility remains updated.
    } on MissingPluginException {
      // Host widget tests may not register native channel handlers.
    }
  }

  Future<void> _loadDefaultWallet() async {
    final uid = widget.uid;
    final storage = widget.defaultWalletStorage;
    if (uid == null || storage == null) return;
    final saved = await storage.read(_preferenceScope, uid);
    if (!mounted || widget.uid != uid) return;
    setState(() => _defaultWalletId = saved);
  }

  void _invalidateAllWithE2ee() {
    _invalidate();
    unawaited(_loadE2eeStatus());
  }

  Future<void> _loadE2eeStatus() async {
    final uid = widget.uid;
    final repo = uid == null ? null : widget.dependencies.e2eeFor?.call(uid);
    if (uid == null || repo == null) return;
    try {
      final status = await repo.inspectStatus();
      if (!mounted || widget.uid != uid) return;
      setState(() => _e2eeStatus = status);
    } on Exception {
      // Status stays cached cleanly on transient network errors.
    }
  }

  Future<void> _openDataProtection() async {
    final uid = widget.uid;
    final session = widget.dependencies.e2ee;
    final repo = uid == null ? null : widget.dependencies.e2eeFor?.call(uid);
    if (uid == null || session == null || repo == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => E2eeSettingsPage(
          uid: uid,
          email: widget.email,
          e2eeRepository: repo,
          session: session,
          migrationCoordinator: widget.dependencies.e2eeMigrationFor?.call(uid),
          security: widget.security,
          authSessions: widget.sessions,
          onSignOut: widget.signOut,
          onEncryptionChanged: _invalidateAllWithE2ee,
        ),
      ),
    );
    if (mounted) {
      unawaited(_loadE2eeStatus());
    }
  }

  Widget? _buildProtectionBanner(BuildContext context) {
    final uid = widget.uid;
    if (uid == null) return null;
    final e2ee = widget.dependencies.e2ee;
    final hasRepo = widget.dependencies.e2eeFor != null;
    if (!hasRepo || e2ee == null) return null;

    final pendingBackup = e2ee.hasPendingRecoveryBackup;
    final deferredLegacy =
        _e2eeStatus?.mode == AccountEncryptionMode.legacyPlaintext &&
        widget.dependencies.e2eeMigrationFor != null;
    if (!pendingBackup && !deferredLegacy) return null;

    final colors = Theme.of(context).colorScheme;
    final title = pendingBackup
        ? 'Save a recovery backup'
        : 'Protect existing history';
    final detail = pendingBackup
        ? (e2ee.cloudBackupStaged
              ? 'Device backup is staged via Block Store (cloud sync not verified). Save your key or passphrase so losing this phone never locks your data.'
              : e2ee.cloudCapability == CloudRecoveryCapability.e2eeUnavailable
              ? 'Automatic Block Store backup needs a screen lock. Back up your recovery key or set a passphrase below.'
              : 'Back up your recovery key or set a passphrase so losing this device never locks your encrypted data.')
        : 'Set up a recovery backup to upgrade your existing account to automatic encryption.';
    return FinancePanel(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            pendingBackup
                ? Icons.shield_outlined
                : Icons.enhanced_encryption_outlined,
            color: colors.primary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(detail, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: _openDataProtection,
            child: Text(pendingBackup ? 'Back up' : 'Set up'),
          ),
        ],
      ),
    );
  }

  Future<void> _setDefaultWallet(String? walletId) async {
    setState(() => _defaultWalletId = walletId);
    final uid = widget.uid;
    final storage = widget.defaultWalletStorage;
    if (uid == null || storage == null) return;
    await storage.write(_preferenceScope, uid, walletId);
  }

  void _onSecurityChanged() {
    final nowLocked = widget.security?.isLocked ?? false;
    final unlockedNow = _wasLocked && !nowLocked;
    _wasLocked = nowLocked;
    if (unlockedNow && mounted) {
      unawaited(_readNoticeRoute());
    }
  }

  @override
  void initState() {
    super.initState();
    widget.security?.addListener(_onSecurityChanged);
    _tutorial.configureCapabilities(
      multiWallet:
          widget.uid != null && widget.dependencies.walletManagerFor != null,
      hasDebts: widget.uid != null && widget.dependencies.debtsFor != null,
      hasCustomReminders:
          widget.uid != null && widget.dependencies.remindersFor != null,
      hasSecurity: widget.security != null,
      hasExport: widget.uid != null && widget.dependencies.exportFor != null,
      hasCategories:
          widget.uid != null && widget.dependencies.categoriesFor != null,
    );
    if (widget.uid != null && widget.tutorialStorage != null) {
      unawaited(
        _tutorial.bindAccount(
          widget.tutorialScope ??
              widget.dependencies.environment?.name ??
              'app',
          widget.uid!,
        ),
      );
    }
    unawaited(_loadDefaultWallet());
    unawaited(_loadAmountsVisibility());
    unawaited(_loadE2eeStatus());
    final notices = _notices;
    if (notices == null) return;
    WidgetsBinding.instance.addObserver(this);
    widget.updates?.addListener(_notifyUpdate);
    AccountNotifications.channel.setMethodCallHandler((call) async {
      if (call.method == 'opened') _readNoticeRoute();
      if (call.method == 'permission') {
        _notifyUpdate();
        _notifyRecovery(_pending);
      }
    });
    _bindNotices(notices);
  }

  LedgerIntent? _pending;

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.security != widget.security) {
      oldWidget.security?.removeListener(_onSecurityChanged);
      widget.security?.addListener(_onSecurityChanged);
      _wasLocked = widget.security?.isLocked ?? false;
    }
    if (oldWidget.uid != widget.uid ||
        oldWidget.tutorialScope != widget.tutorialScope) {
      _amountsVisible = false;
      _amountsVisibilityChanged = false;
      _defaultWalletId = null;
      _cachedCategoryCounts = null;
      _cachedCategoryCountsLabel = null;
      _analyticsViewRequest = null;
      _monthly.value = null;
      if (widget.uid != null && widget.tutorialStorage != null) {
        unawaited(_tutorial.bindAccount(_preferenceScope, widget.uid!));
      } else {
        _tutorial.unbindAccount();
      }
      unawaited(_loadDefaultWallet());
      unawaited(_loadAmountsVisibility());
      unawaited(_loadE2eeStatus());
    }
  }

  Future<void> _bindNotices(AccountNotifications notices) async {
    await notices.call<void>('bind');
    if (!mounted) return;
    _notifyRecovery(_pending ?? widget.initialPending);
    _notifyUpdate();
    if (widget.security?.isLocked != true) {
      _readNoticeRoute();
    }
    unawaited(_syncAndConsumeReminders());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_notices?.call<void>('refresh'));
    if (widget.security?.isLocked != true) {
      _readNoticeRoute();
    }
    _notifyUpdate();
    unawaited(_syncAndConsumeReminders());
  }

  Future<void> _syncAndConsumeReminders() async {
    final uid = widget.uid;
    final repo = uid == null
        ? null
        : widget.dependencies.remindersFor?.call(uid);
    if (repo == null) return;
    await consumeOfflineReminderActions(
      repository: repo,
      notifications: _notices,
    );
    await syncCustomRemindersToPlatform(
      repository: repo,
      debtRepository: widget.dependencies.debtsFor?.call(uid!),
      readBalance: widget.dependencies.home.wallet.readBalance,
      notifications: _notices,
    );
  }

  void _notifyBalances(WalletBalance balance) {
    if (_tutorial.isWalkthroughActive) return;
    if (!balance.confirmed || _unconfirmedHome || _unconfirmedLog) return;
    unawaited(
      _notices?.call<void>('wallets', {
        'cash': balance.cashPaise,
        'digital': balance.digitalPaise,
      }),
    );
  }

  void _notifyRecovery(LedgerIntent? intent) {
    if (_tutorial.isWalkthroughActive) return;
    _pending = intent;
    unawaited(
      _notices?.call<void>('recovery', {'operation': intent?.operationId}),
    );
  }

  void _notifyUpdate() {
    final updates = widget.updates;
    final release = updates?.release;
    if (release == null || updates?.failure != null) return;
    unawaited(
      _notices?.call<void>('update', {
        'version': release.version,
        'build': release.build,
        'bytes': release.bytes,
      }),
    );
  }

  Future<void> _readNoticeRoute() async {
    if (widget.security?.isLocked == true) return;
    final payload = await _notices?.call<Map<Object?, Object?>>('route');
    final route = payload?['route'];
    if (!mounted ||
        route == null ||
        widget.security?.isLocked == true ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    switch (route) {
      case 'debit':
        _select(_Destination.home);
        if (!_unconfirmedHome && !_unconfirmedLog) {
          setState(() => _debitRequest++);
        }
      case 'reminder_debit':
        final reminderId = payload?['reminderId'] as String?;
        final occurrenceKey = payload?['occurrenceKey'] as String?;
        final amountRaw = payload?['amountPaise'];
        final amountPaise = amountRaw is int
            ? amountRaw
            : amountRaw is num
            ? amountRaw.toInt()
            : null;
        final walletId = payload?['walletId'] as String?;
        final note = payload?['note'] as String?;
        final title = payload?['title'] as String?;
        _select(_Destination.home);
        if (!_unconfirmedHome && !_unconfirmedLog && reminderId != null) {
          setState(() {
            _debitPrefill = DebitPrefill(
              token: _prefillSeq++,
              amountPaise: amountPaise,
              walletId: walletId,
              note: note,
              reminderId: reminderId,
              reminderOccurrenceKey: occurrenceKey,
              reminderTitle: title,
            );
          });
        }
      case 'wallet':
        _select(_Destination.home);
      case 'weekly' || 'monthly':
        final at = payload?['at'];
        final now = reportingTime(
          at is int && at > 0
              ? DateTime.fromMillisecondsSinceEpoch(at)
              : DateTime.now(),
        );
        final date = route == 'weekly'
            ? reportingDate(now.year, now.month, now.day - now.weekday)
            : reportingDate(now.year, now.month, 0);
        final period = route == 'weekly'
            ? ReportPeriod.weekly
            : ReportPeriod.monthly;
        _select(_Destination.analytics);
        setState(() {
          _reportPeriod = period.name;
          _notificationReport = (period: period, date: date);
        });
        _persistUiState();
      case 'recovery':
        if (_unconfirmedHome || _unconfirmedLog) {
          _select(_unconfirmedLog ? _Destination.logs : _Destination.home);
        }
      case 'update' || 'notes':
        _select(_Destination.settings);
        final updates = widget.updates;
        if (updates == null) return;
        await updates.check();
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        final section = AppUpdatesSection(updates: updates);
        final release = updates.failure == null ? updates.release : null;
        if (route == 'notes' && release != null) {
          await section.showNotes(context, release);
        } else {
          await showFinanceSheet<void>(
            context: context,
            builder: (_) => FinanceSheet(
              title: 'TrackX updates',
              body: section,
              actions: const [],
            ),
          );
        }
    }
  }

  late _Destination _selected = _unconfirmedLog
      ? _Destination.logs
      : _unconfirmedHome
      ? _Destination.home
      : _Destination.values[(widget.initialTabIndex ?? 0).clamp(0, 3)];
  late String? _reportPeriod = widget.initialReportPeriod;
  int _homeRevision = 0;
  int _analyticsRevision = 0;
  int _logsRevision = 0;
  int _profileRevision = 0;
  late bool _unconfirmedHome = widget.initialPending?.isEdit == false;
  late bool _unconfirmedLog = widget.initialPending?.isEdit == true;
  final _monthly = ValueNotifier<CashFlowReport?>(null);

  @override
  void dispose() {
    _tutorial.dispose();
    widget.security?.removeListener(_onSecurityChanged);
    if (_notices != null) {
      WidgetsBinding.instance.removeObserver(this);
      widget.updates?.removeListener(_notifyUpdate);
      AccountNotifications.channel.setMethodCallHandler(null);
    }
    _monthly.dispose();
    super.dispose();
  }

  void _persistUiState() {
    final uid = widget.uid;
    final store = widget.recoveryStore;
    if (uid == null || store == null) return;
    store.writeUiState(
      RestorableShellState(
        uid: uid,
        tabIndex: _selected.index,
        reportPeriod: _reportPeriod,
      ),
    );
  }

  void _select(_Destination selected, {bool profile = false}) {
    if (_selected == selected && !profile) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_selected != selected) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..removeCurrentSnackBar();
    }
    TrackXDiagnostics.instance.breadcrumb('nav.${selected.name}');
    setState(() {
      _selected = selected;
      if (profile) _profileRevision++;
    });
    _persistUiState();
  }

  void _invalidate({bool home = true, bool logs = true}) {
    _monthly.value = null;
    _cachedCategoryCounts = null;
    _cachedCategoryCountsLabel = null;
    setState(() {
      if (home) _homeRevision++;
      if (logs) _logsRevision++;
      _analyticsRevision++;
    });
    unawaited(_syncAndConsumeReminders());
  }

  Future<void> _openCategories() async {
    if (_tutorial.isCategoryTutorialActive &&
        _tutorial.currentStep?.id == TutorialStepId.catShortcut) {
      _tutorial.nextStep();
      return;
    }
    final uid = widget.uid;
    final repo = _tutorial.isWalkthroughActive && _tutorial.sandbox != null
        ? _tutorial.sandbox!
        : (uid == null ? null : widget.dependencies.categoriesFor?.call(uid));
    if (repo == null || _unconfirmedHome || _unconfirmedLog) return;
    if (!_tutorial.isWalkthroughActive &&
        _tutorial.shouldAutoLaunchCategoryTutorial) {
      _select(_Destination.home);
      _tutorial.startCategoryTutorial();
      return;
    }
    if (_tutorial.isWalkthroughActive) {
      _tutorial.setInteractiveModalOpen(true);
    }
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ManageCategoriesPage(
            repository: repo,
            cachedCounts: _cachedCategoryCounts,
            cachedCountsLabel: _cachedCategoryCountsLabel,
            onChanged: _invalidate,
          ),
        ),
      );
    } finally {
      if (_tutorial.isWalkthroughActive) {
        _tutorial.setInteractiveModalOpen(false);
      }
    }
  }

  Future<void> _openDebts() async {
    if (_tutorial.isWalkthroughActive && _tutorial.sandbox != null) {
      _tutorial.setInteractiveModalOpen(true);
      try {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => DebtManagementPage(
              debts: _tutorial.sandbox!,
              readBalance: _tutorial.sandbox!.readBalance,
              onChanged: _invalidate,
            ),
          ),
        );
      } finally {
        _tutorial.setInteractiveModalOpen(false);
      }
      return;
    }
    final uid = widget.uid;
    final debts = uid == null ? null : widget.dependencies.debtsFor?.call(uid);
    if (debts == null || _unconfirmedHome || _unconfirmedLog) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FeatureTutorialHost(
          onEnter: widget.tutorialStorage == null
              ? null
              : (ctx) => _tutorial.maybeShowFeatureTutorial(
                  ctx,
                  FeatureTutorialId.debtAndRepayments,
                ),
          child: DebtManagementPage(
            debts: debts,
            readBalance: widget.dependencies.home.wallet.readBalance,
            onChanged: _invalidate,
          ),
        ),
      ),
    );
  }

  Future<void> _openCustomReminders() async {
    final uid = widget.uid;
    final repo = uid == null
        ? null
        : widget.dependencies.remindersFor?.call(uid);
    if (uid == null || repo == null || _unconfirmedHome || _unconfirmedLog) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FeatureTutorialHost(
          onEnter: widget.tutorialStorage == null
              ? null
              : (ctx) => _tutorial.maybeShowFeatureTutorial(
                  ctx,
                  FeatureTutorialId.notificationsAndSip,
                ),
          child: CustomRemindersPage(
            reminders: repo,
            readBalance: widget.dependencies.home.wallet.readBalance,
            categories: widget.dependencies.categoriesFor?.call(uid),
            notifications: _notices,
            pendingIntent: _pending,
            onChanged: _invalidate,
            onRecordDebit: widget.ledger == null
                ? null
                : (prefill) async {
                    _select(_Destination.home);
                    if (!_unconfirmedHome && !_unconfirmedLog && mounted) {
                      setState(() {
                        _debitPrefill = DebitPrefill(
                          token: _prefillSeq++,
                          amountPaise: prefill.amountPaise,
                          walletId: prefill.walletId,
                          note: prefill.note,
                          categoryId: prefill.categoryId,
                          categoryNameSnapshot: prefill.categoryNameSnapshot,
                          reminderId: prefill.reminderId,
                          reminderOccurrenceKey: prefill.reminderOccurrenceKey,
                          reminderTitle: prefill.reminderTitle,
                        );
                      });
                    }
                  },
          ),
        ),
      ),
    );
  }

  Future<void> _openManageWallets() async {
    final uid = widget.uid;
    final ledger = widget.ledger;
    final manager = uid == null
        ? null
        : widget.dependencies.walletManagerFor?.call(uid);
    if (ledger == null ||
        manager == null ||
        _unconfirmedHome ||
        _unconfirmedLog) {
      return;
    }
    final reminders = uid == null
        ? null
        : widget.dependencies.remindersFor?.call(uid);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FeatureTutorialHost(
          onEnter: widget.tutorialStorage == null
              ? null
              : (ctx) => _tutorial.maybeShowFeatureTutorial(
                  ctx,
                  FeatureTutorialId.walletsAndBalances,
                ),
          child: ManageWalletsPage(
            readBalance: widget.dependencies.home.wallet.readBalance,
            ledger: ledger,
            walletManager: manager,
            reminders: reminders,
            onChanged: _invalidate,
          ),
        ),
      ),
    );
  }

  Widget _destinationIcon(_Destination destination, {required bool selected}) {
    final icon = Icon(
      selected ? destination.selectedIcon : destination.icon,
      size: 23,
    );
    final updates = widget.updates;
    if (destination != _Destination.settings || updates == null) return icon;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, child) {
        final hasUpdate = updates.failure == null && updates.release != null;
        return Badge(
          isLabelVisible: hasUpdate,
          child: hasUpdate
              ? Semantics(label: 'Update available', child: child)
              : child,
        );
      },
      child: icon,
    );
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _tutorial,
      builder: (context, _) {
        final inTutorial =
            _tutorial.isWalkthroughActive && _tutorial.sandbox != null;
        final sandbox = _tutorial.sandbox;
        final activeHome = inTutorial
            ? sandbox!.homeViewModel
            : widget.dependencies.home;
        final activeLedger = inTutorial
            ? sandbox!
            : (widget.ledger ?? const _EmptyLedger());
        final activeDebts = inTutorial
            ? sandbox!
            : (widget.uid == null
                  ? null
                  : widget.dependencies.debtsFor?.call(widget.uid!));
        final activeCategories = inTutorial
            ? sandbox!
            : (widget.uid == null
                  ? null
                  : widget.dependencies.categoriesFor?.call(widget.uid!));
        final availableFeatures = <FeatureTutorialId>{
          FeatureTutorialId.walletsAndBalances,
          if (widget.uid != null && widget.dependencies.categoriesFor != null)
            FeatureTutorialId.categories,
          FeatureTutorialId.creditsAndDebits,
          FeatureTutorialId.transfers,
          if (widget.uid != null && widget.dependencies.debtsFor != null)
            FeatureTutorialId.debtAndRepayments,
          FeatureTutorialId.analyticsAndLogs,
          if (widget.uid != null && widget.dependencies.remindersFor != null)
            FeatureTutorialId.notificationsAndSip,
          if (widget.security != null) FeatureTutorialId.security,
          if (widget.uid != null && widget.dependencies.exportFor != null)
            FeatureTutorialId.exportAndBackup,
        };

        return Stack(
          fit: StackFit.expand,
          children: [
            Scaffold(
              body: SafeArea(
                bottom: false,
                child: IndexedStack(
                  index: _selected.index,
                  sizing: StackFit.expand,
                  children: [
                    HomePage(
                      viewModel: activeHome,
                      onVerifiedBalance: _notifyBalances,
                      debitRequest: inTutorial ? 0 : _debitRequest,
                      debitPrefill: inTutorial ? null : _debitPrefill,
                      onPendingOperation: _notifyRecovery,
                      hasSampleData:
                          !inTutorial && widget.dependencies.hasSampleData,
                      ledger: inTutorial ? sandbox! : widget.ledger,
                      defaultWalletId: inTutorial ? null : _defaultWalletId,
                      amountsVisible: inTutorial ? true : _amountsVisible,
                      onToggleAmountsVisible: inTutorial
                          ? null
                          : _toggleAmountsVisible,
                      visibilityScope: widget.uid == null
                          ? null
                          : (scope: _preferenceScope, uid: widget.uid!),
                      protectionBanner:
                          inTutorial || widget.dependencies.e2ee == null
                          ? null
                          : ListenableBuilder(
                              listenable: widget.dependencies.e2ee!,
                              builder: (ctx, _) =>
                                  _buildProtectionBanner(ctx) ??
                                  const SizedBox.shrink(),
                            ),
                      refreshRevision: _homeRevision,
                      active: _selected == _Destination.home,
                      initialPending: inTutorial
                          ? null
                          : (widget.initialPending?.isEdit == false
                                ? widget.initialPending
                                : null),
                      blockedByOtherOperation: !inTutorial && _unconfirmedLog,
                      onUnconfirmed: (pending) {
                        if (!inTutorial) {
                          setState(() => _unconfirmedHome = pending);
                        }
                      },
                      onProfile: () =>
                          _select(_Destination.settings, profile: true),
                      onManageWallets:
                          inTutorial ||
                              widget.uid == null ||
                              widget.ledger == null ||
                              widget.dependencies.walletManagerFor == null
                          ? null
                          : _openManageWallets,
                      debts: activeDebts,
                      categories: activeCategories,
                      onOpenCategories: activeCategories == null
                          ? null
                          : _openCategories,
                      onOpenDebts: activeDebts == null ? null : _openDebts,
                      onViewLogs: () => _select(_Destination.logs),
                      onLedgerChanged: () => _invalidate(home: false),
                      monthlySnapshot: inTutorial ? null : _monthly,
                      tutorialKeyFor: inTutorial ? _tutorial.keyFor : null,
                      onTutorialModalChanged: inTutorial
                          ? _tutorial.setInteractiveModalOpen
                          : null,
                      onTutorialSnackBarChanged: inTutorial
                          ? _tutorial.setActiveSnackBar
                          : null,
                    ),
                    AnalyticsPage(
                      ledger: activeLedger,
                      home: activeHome,
                      categories: activeCategories,
                      active: _selected == _Destination.analytics,
                      cacheRevision: _analyticsRevision,
                      preview: !inTutorial && widget.ledger == null,
                      initialPeriod: _reportPeriod,
                      notificationReport: inTutorial
                          ? null
                          : _notificationReport,
                      requestedView: _analyticsViewRequest,
                      amountsVisible: inTutorial ? true : _amountsVisible,
                      onToggleAmountsVisible: inTutorial
                          ? null
                          : _toggleAmountsVisible,
                      onCategoryCountsLoaded: inTutorial
                          ? null
                          : (counts, label) {
                              _cachedCategoryCounts = counts;
                              _cachedCategoryCountsLabel = label;
                            },
                      onPeriodChanged: (period) {
                        if (inTutorial) return;
                        _reportPeriod = period.name;
                        _persistUiState();
                      },
                      onRecordTransaction: widget.ledger == null
                          ? null
                          : () => _select(_Destination.home),
                      onOpenLogs: ({kind, walletId, categoryId, range}) {
                        setState(() {
                          _logsFilter = LogsFilterRequest(
                            token: _logsFilterSeq++,
                            kind: kind,
                            walletId: walletId,
                            categoryId: categoryId,
                            range: range,
                          );
                        });
                        _select(_Destination.logs);
                      },
                      onMonthlySnapshot: inTutorial || widget.ledger == null
                          ? null
                          : (report) => _monthly.value = report,
                      tutorialSummaryKey: inTutorial
                          ? _tutorial.keyFor(
                              TutorialTargetId.analyticsSummaryAndChart,
                            )
                          : null,
                      tutorialPeriodKey: inTutorial
                          ? _tutorial.keyFor(
                              TutorialTargetId.analyticsPeriodSelector,
                            )
                          : null,
                      tutorialCategoriesKey: inTutorial
                          ? _tutorial.keyFor(
                              TutorialTargetId.analyticsCategoriesView,
                            )
                          : null,
                    ),
                    LogsPage(
                      onPendingOperation: _notifyRecovery,
                      ledger: activeLedger,
                      readBalance: activeHome.wallet.readBalance,
                      categories: activeCategories,
                      externalFilter: _logsFilter,
                      active: _selected == _Destination.logs,
                      onLedgerChanged: () => _invalidate(logs: false),
                      cacheRevision: _logsRevision,
                      initialPending: inTutorial
                          ? null
                          : (widget.initialPending?.isEdit == true
                                ? widget.initialPending
                                : null),
                      blockedByOtherOperation: !inTutorial && _unconfirmedHome,
                      onUnconfirmed: (pending) {
                        if (!inTutorial) {
                          setState(() => _unconfirmedLog = pending);
                        }
                      },
                      preview: !inTutorial && widget.dependencies.hasSampleData,
                      onRecordTransaction: widget.ledger == null
                          ? null
                          : () => _select(_Destination.home),
                      tutorialHistoryKey: inTutorial
                          ? _tutorial.keyFor(TutorialTargetId.logsHistory)
                          : null,
                      onTutorialModalChanged: inTutorial
                          ? _tutorial.setInteractiveModalOpen
                          : null,
                    ),
                    SettingsPage(
                      updates: widget.updates,
                      notifications: inTutorial ? null : _notices,
                      financialExport: widget.uid == null
                          ? null
                          : widget.dependencies.exportFor?.call(widget.uid!),
                      readBalance: widget.dependencies.home.wallet.readBalance,
                      ledger: widget.ledger,
                      walletManager: widget.uid == null
                          ? null
                          : widget.dependencies.walletManagerFor?.call(
                              widget.uid!,
                            ),
                      reminders: widget.uid == null
                          ? null
                          : widget.dependencies.remindersFor?.call(widget.uid!),
                      categories: widget.uid == null
                          ? null
                          : widget.dependencies.categoriesFor?.call(
                              widget.uid!,
                            ),
                      onWalletsChanged: _invalidate,
                      onCategoriesChanged: _invalidate,
                      onOpenCategories:
                          widget.uid == null ||
                              widget.dependencies.categoriesFor == null
                          ? null
                          : _openCategories,
                      onCustomReminders:
                          widget.uid == null ||
                              widget.dependencies.remindersFor == null
                          ? null
                          : _openCustomReminders,
                      active: _selected == _Destination.settings,
                      readProfile: widget.readProfile,
                      saveProfile: widget.saveProfile == null
                          ? null
                          : (previous, draft) async {
                              await widget.saveProfile!(previous, draft);
                              if (mounted) setState(() => _homeRevision++);
                            },
                      email: widget.email,
                      resetPassword: widget.resetPassword,
                      environment: widget.dependencies.environment,
                      clearCache: _invalidate,
                      signOut: widget.signOut == null
                          ? null
                          : () async {
                              await widget.signOut!();
                              await AccountNotifications.clearAccount();
                            },
                      clearLocalKeys: widget.clearLocalKeys,
                      hasUnconfirmedOperation:
                          _unconfirmedHome || _unconfirmedLog,
                      appearance: widget.appearance,
                      onAppearance: widget.onAppearance,
                      profileRevision: _profileRevision,
                      security: widget.security,
                      sessions: widget.sessions,
                      mockFaults: widget.dependencies.mockFaults,
                      tutorialPersonalizeKey: inTutorial
                          ? _tutorial.keyFor(
                              TutorialTargetId.settingsPersonalize,
                            )
                          : null,
                      onReplayWalkthrough: () =>
                          _tutorial.startWalkthrough(skipWelcome: false),
                      onReplayCategoryTutorial:
                          widget.uid == null ||
                              widget.dependencies.categoriesFor == null
                          ? null
                          : () => _tutorial.startCategoryTutorial(),
                      availableFeatureTutorials: availableFeatures,
                      onFeatureTutorial: widget.tutorialStorage == null
                          ? null
                          : _tutorial.maybeShowFeatureTutorial,
                      defaultWalletId: _defaultWalletId,
                      onDefaultWalletChanged:
                          widget.uid == null ||
                              widget.defaultWalletStorage == null
                          ? null
                          : _setDefaultWallet,
                      accountDeletion: widget.uid == null
                          ? null
                          : widget.dependencies.accountDeletionFor?.call(
                              widget.uid!,
                            ),
                      localCleanup: widget.localCleanup,
                      onAccountDeleted: widget.onAccountDeleted,
                      uid: widget.uid,
                      e2ee: widget.dependencies.e2ee,
                      e2eeRepository: widget.uid == null
                          ? null
                          : widget.dependencies.e2eeFor?.call(widget.uid!),
                      e2eeMigration: widget.uid == null
                          ? null
                          : widget.dependencies.e2eeMigrationFor?.call(
                              widget.uid!,
                            ),
                      onEncryptionChanged: _invalidateAllWithE2ee,
                      e2eeStatusOverride: _e2eeStatus == null
                          ? null
                          : switch (_e2eeStatus!.mode) {
                              AccountEncryptionMode.encryptedActive =>
                                (widget
                                            .dependencies
                                            .e2ee
                                            ?.hasPendingRecoveryBackup ==
                                        true)
                                    ? 'Protected automatically · Backup recommended'
                                    : 'Protected automatically',
                              AccountEncryptionMode.migrating =>
                                'Automatic encryption paused',
                              AccountEncryptionMode.legacyPlaintext =>
                                'Upgrade available for existing history',
                              AccountEncryptionMode.uninitialized => null,
                            },
                      onSeedSampleData:
                          !kTrackXTestingStream ||
                              widget.dependencies.seedSampleData == null
                          ? null
                          : () async {
                              final added =
                                  await widget.dependencies.seedSampleData!();
                              if (mounted) _invalidate();
                              return added;
                            },
                      onResetMockWorkspace:
                          !kTrackXTestingStream ||
                              widget.dependencies.resetMockWorkspace == null
                          ? null
                          : () async {
                              await widget.recoveryStore?.clearUiState();
                              await widget.security?.repository
                                  .clearAllMockForTestingReset();
                              await widget.tutorialStorage
                                  ?.clearAllMockForTestingReset();
                              await widget.defaultWalletStorage
                                  ?.clearAllMockForTestingReset();
                              if (mounted) {
                                setState(() => _defaultWalletId = null);
                              }
                              await widget.dependencies.resetMockWorkspace!();
                            },
                    ),
                  ],
                ),
              ),
              bottomNavigationBar: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.outlineVariant)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.dependencies.environment == AppEnvironment.mock)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'Mock workspace',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: colors.primary),
                        ),
                      ),
                    NavigationBar(
                      animationDuration: disableAnimations
                          ? Duration.zero
                          : const Duration(milliseconds: 175),
                      selectedIndex: _selected.index,
                      onDestinationSelected: (index) =>
                          _select(_Destination.values[index]),
                      destinations: [
                        for (final destination in _Destination.values)
                          NavigationDestination(
                            icon: _destinationIcon(
                              destination,
                              selected: false,
                            ),
                            selectedIcon: _destinationIcon(
                              destination,
                              selected: true,
                            ),
                            label: destination.label,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (inTutorial &&
                (_tutorial.currentStep?.showsCategoriesOverlay ?? false))
              Positioned.fill(
                child: PopScope(
                  canPop: false,
                  onPopInvokedWithResult: (didPop, _) {
                    if (didPop) return;
                    if (_tutorial.canGoBack) {
                      _tutorial.previousStep();
                    } else {
                      _tutorial.skipWalkthrough();
                    }
                  },
                  child: Material(
                    color: Theme.of(context).colorScheme.surface,
                    child: ManageCategoriesPage(
                      repository: sandbox!,
                      onBackPressed: () {
                        if (_tutorial.canGoBack) {
                          _tutorial.previousStep();
                        } else {
                          _tutorial.skipWalkthrough();
                        }
                      },
                      onModalChanged: _tutorial.setInteractiveModalOpen,
                      tutorialKindKey: _tutorial.keyFor(
                        TutorialTargetId.categoriesKindTabs,
                      ),
                      tutorialAddKey: _tutorial.keyFor(
                        TutorialTargetId.categoriesAddButton,
                      ),
                      tutorialFirstItemKey: _tutorial.keyFor(
                        TutorialTargetId.categoriesManageList,
                      ),
                    ),
                  ),
                ),
              ),
            if (_tutorial.isWalkthroughActive)
              TutorialOverlay(controller: _tutorial),
          ],
        );
      },
    );
  }
}

class _EmptyLedger implements LedgerRepository {
  const _EmptyLedger();

  @override
  Future<void> commit(LedgerIntent intent) async => throw const LedgerFailure(
    'Recording transactions requires a signed-in wallet.',
  );

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 25,
  }) async => const LedgerPage([], null);
}
