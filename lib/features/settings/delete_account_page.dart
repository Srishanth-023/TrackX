import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../onboarding/auth_session.dart';
import '../security/app_security.dart';
import 'account_deletion.dart';

enum _DeleteStep {
  consequences,
  backup,
  appSecurity,
  firebaseReauth,
  finalConfirm,
  executing,
}

class DeleteAccountPage extends StatefulWidget {
  const DeleteAccountPage({
    super.key,
    required this.email,
    required this.sessions,
    required this.deletionRepository,
    required this.localCleanup,
    this.security,
    this.onOpenBackup,
    this.onCompleted,
    this.onSignOut,
    this.initialRecoveryMode = false,
  });

  final String? email;
  final AuthSessionRepository sessions;
  final AccountDeletionRepository deletionRepository;
  final LocalAccountCleanup localCleanup;
  final AppSecurityController? security;
  final Future<void> Function()? onOpenBackup;
  final VoidCallback? onCompleted;
  final Future<void> Function()? onSignOut;
  final bool initialRecoveryMode;

  @override
  State<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends State<DeleteAccountPage> {
  late _DeleteStep _step = widget.initialRecoveryMode
      ? _DeleteStep.firebaseReauth
      : _DeleteStep.consequences;

  bool _securityVerified = false;
  bool _reauthenticated = false;
  bool _busy = false;
  bool _obscurePassword = true;
  bool _biometricBusy = false;
  bool _pinVerifiedSuccess = false;
  bool _backupOpened = false;
  bool _deletionStarted = false;

  String? _error;
  AccountDeletionFailure? _deletionFailure;
  AccountDeletionProgress? _progress;

  final _pinController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  Timer? _lockoutTimer;

  bool get _appSecurityRequired =>
      !widget.initialRecoveryMode &&
      (widget.security?.state.appLockEnabled ?? false);

  List<_DeleteStep> get _flowSteps => <_DeleteStep>[
    if (!widget.initialRecoveryMode) _DeleteStep.consequences,
    if (!widget.initialRecoveryMode) _DeleteStep.backup,
    if (_appSecurityRequired) _DeleteStep.appSecurity,
    _DeleteStep.firebaseReauth,
    if (!widget.initialRecoveryMode) _DeleteStep.finalConfirm,
  ];

  int get _currentStepNumber {
    final idx = _flowSteps.indexOf(_step);
    return idx < 0 ? _flowSteps.length : idx + 1;
  }

  @override
  void initState() {
    super.initState();
    _syncLockoutTimer();
    _confirmController.addListener(() {
      if (mounted && _step == _DeleteStep.finalConfirm) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    _pinController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _syncLockoutTimer() {
    _lockoutTimer?.cancel();
    final remaining = widget.security?.state.lockoutRemainingSeconds ?? 0;
    if (remaining <= 0) return;
    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final sec = widget.security;
      if (!mounted || sec == null) return;
      await sec.refreshStatus();
      if (!mounted) return;
      if (sec.state.lockoutRemainingSeconds <= 0) {
        _lockoutTimer?.cancel();
      }
      setState(() {});
    });
  }

  void _goTo(_DeleteStep next) {
    setState(() {
      _error = null;
      _step = next;
    });
  }

  void _goBack() {
    if (_deletionStarted || _busy) return;
    final steps = _flowSteps;
    final currentIndex = steps.indexOf(_step);
    if (currentIndex <= 0) {
      Navigator.of(context).maybePop();
      return;
    }
    _goTo(steps[currentIndex - 1]);
  }

  Future<void> _verifyPin() async {
    final sec = widget.security;
    if (sec == null || _busy) return;
    if (sec.state.lockoutRemainingSeconds > 0) {
      _syncLockoutTimer();
      return;
    }
    final pin = _pinController.text.trim();
    if (pin.length != 6) {
      setState(() => _error = 'Enter your 6-digit application PIN.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await sec.verifyExistingPin(pin);
      if (!mounted) return;
      if (result.verified) {
        _pinVerifiedSuccess = true;
        _securityVerified = true;
        _pinController.clear();
        _goTo(_DeleteStep.firebaseReauth);
      } else if (result.lockoutRemainingSeconds > 0) {
        _syncLockoutTimer();
        setState(
          () => _error =
              'Too many incorrect PIN attempts. Try again in ${result.lockoutRemainingSeconds}s.',
        );
      } else {
        setState(() => _error = 'Incorrect application PIN.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyBiometrics() async {
    final sec = widget.security;
    if (sec == null || _busy || _biometricBusy) return;
    if (sec.state.lockoutRemainingSeconds > 0) {
      _syncLockoutTimer();
      return;
    }
    setState(() {
      _biometricBusy = true;
      _error = null;
    });
    try {
      final outcome = await sec.authenticateBiometrics(
        enabling: false,
        title: 'Verify identity',
        subtitle: 'Confirm your biometrics to continue account deletion',
      );
      if (!mounted) return;
      if (outcome == BiometricPromptOutcome.succeeded) {
        _pinVerifiedSuccess = true;
        _securityVerified = true;
        _pinController.clear();
        _goTo(_DeleteStep.firebaseReauth);
      } else if (outcome == BiometricPromptOutcome.lockedOut) {
        setState(
          () => _error =
              'Biometric verification is temporarily locked. Use your PIN instead.',
        );
      } else if (outcome == BiometricPromptOutcome.unavailable) {
        setState(
          () => _error = 'Biometric unlock is unavailable. Enter your PIN.',
        );
      } else if (outcome != BiometricPromptOutcome.cancelled) {
        setState(
          () => _error = 'Biometric verification did not succeed. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _biometricBusy = false);
    }
  }

  Future<void> _reauthenticateAndContinue() async {
    if (_busy) return;
    final password = _passwordController.text;
    if (password.isEmpty) {
      setState(() => _error = 'Enter your account password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.sessions.reauthenticate(password);
      if (!mounted) return;
      _reauthenticated = true;
      _passwordController.clear();
      if (widget.initialRecoveryMode || _deletionFailure != null) {
        _busy = false;
        await _executeDeletion();
      } else {
        _goTo(_DeleteStep.finalConfirm);
      }
    } on OnboardingFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Exception {
      if (mounted) {
        setState(
          () => _error =
              'Could not verify your account password. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _canTriggerFinalDelete =>
      !_busy &&
      !_deletionStarted &&
      (!_appSecurityRequired || (_securityVerified && _pinVerifiedSuccess)) &&
      _reauthenticated &&
      _confirmController.text == 'DELETE';

  Future<void> _executeDeletion() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _deletionStarted = true;
      _deletionFailure = null;
      _error = null;
      _step = _DeleteStep.executing;
      _progress ??= const AccountDeletionProgress(
        stage: AccountDeletionStage.initializingLock,
        detail: 'Preparing permanent account deletion…',
      );
    });

    final orchestrator = AccountDeletionOrchestrator(
      repository: widget.deletionRepository,
      sessions: widget.sessions,
      cleanup: widget.localCleanup,
    );

    try {
      await orchestrator.execute(
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _progress = progress);
        },
      );
      if (mounted) {
        widget.onCompleted?.call();
      } else {
        widget.onCompleted?.call();
      }
    } on AccountDeletionFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _deletionFailure = failure;
        if (failure.needsReauth) {
          _reauthenticated = false;
        }
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _deletionFailure = const AccountDeletionFailure(
          'Deletion was interrupted before completion. Check your connection and tap Retry deletion.',
          retryable: true,
          lockActive: true,
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openBackup() async {
    final openBackup = widget.onOpenBackup;
    if (openBackup == null || _busy) return;
    await openBackup();
    if (mounted) setState(() => _backupOpened = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canLeave = !_deletionStarted && !_busy;

    return PopScope(
      canPop: canLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !canLeave) return;
        _goBack();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: canLeave
              ? IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _goBack,
                )
              : null,
          title: Text(
            widget.initialRecoveryMode
                ? 'Resume account deletion'
                : 'Delete account',
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(TrackXSpace.gutter),
            children: [
              if (_step != _DeleteStep.executing) ...[
                _StepProgressHeader(
                  current: _currentStepNumber,
                  total: _flowSteps.length,
                ),
                const SizedBox(height: TrackXSpace.l),
              ],
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: switch (_step) {
                  _DeleteStep.consequences => _buildConsequencesStep(
                    theme,
                    colors,
                  ),
                  _DeleteStep.backup => _buildBackupStep(theme, colors),
                  _DeleteStep.appSecurity => _buildSecurityStep(theme, colors),
                  _DeleteStep.firebaseReauth => _buildReauthStep(theme, colors),
                  _DeleteStep.finalConfirm => _buildFinalConfirmStep(
                    theme,
                    colors,
                  ),
                  _DeleteStep.executing => _buildExecutingStep(theme, colors),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConsequencesStep(ThemeData theme, ColorScheme colors) {
    const removedItems = <String>[
      'Your TrackX user profile and preferences',
      'Cash and Digital wallet balances and settings',
      'Complete transaction, transfer, and adjustment history',
      'Debt and repayment tracking records',
      'Custom transaction categories',
      'Custom and SIP recurring reminders and notifications',
    ];
    return Column(
      key: const ValueKey('step-consequences'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: colors.errorContainer,
                    foregroundColor: colors.onErrorContainer,
                    child: const Icon(Icons.delete_forever_outlined),
                  ),
                  const SizedBox(width: TrackXSpace.m),
                  Expanded(
                    child: Text(
                      'This permanently deletes your TrackX account',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: TrackXSpace.m),
              Text(
                'Deleting your account permanently removes your TrackX cloud records and clears this device’s local security and reminders, including:',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: TrackXSpace.m),
              for (final item in removedItems) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: TrackXSpace.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.remove_circle_outline,
                        size: 18,
                        color: colors.error,
                      ),
                      const SizedBox(width: TrackXSpace.s),
                      Expanded(
                        child: Text(item, style: theme.textTheme.bodyMedium),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.m),
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('What is not affected', style: theme.textTheme.titleSmall),
              const SizedBox(height: TrackXSpace.s),
              Text(
                '• Real-world bank accounts, UPI apps, cards, and investments are never modified or cancelled by deleting TrackX.\n'
                '• Exported CSV/JSON files and encrypted backups already saved outside TrackX remain intact on your storage.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.xl),
        FilledButton(
          onPressed: () => _goTo(_DeleteStep.backup),
          child: const Text('Continue'),
        ),
        const SizedBox(height: TrackXSpace.s),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _buildBackupStep(ThemeData theme, ColorScheme colors) {
    final canExport = widget.onOpenBackup != null;
    return Column(
      key: const ValueKey('step-backup'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Save a copy of your data first?',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: TrackXSpace.s),
              Text(
                'Before deleting your account, you can export your transaction history or save an encrypted TrackX backup file. Creating a backup is optional.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (_backupOpened) ...[
                const SizedBox(height: TrackXSpace.m),
                Container(
                  padding: const EdgeInsets.all(TrackXSpace.s),
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        color: colors.onSecondaryContainer,
                        size: 18,
                      ),
                      const SizedBox(width: TrackXSpace.s),
                      Expanded(
                        child: Text(
                          'Export & backup screen opened.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (canExport) ...[
                const SizedBox(height: TrackXSpace.l),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: _openBackup,
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Export or create encrypted backup'),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.xl),
        FilledButton(
          onPressed: () => _goTo(
            _appSecurityRequired
                ? _DeleteStep.appSecurity
                : _DeleteStep.firebaseReauth,
          ),
          child: Text(
            _backupOpened ? 'Continue' : 'Continue without creating a backup',
          ),
        ),
        const SizedBox(height: TrackXSpace.s),
        OutlinedButton(onPressed: _goBack, child: const Text('Back')),
      ],
    );
  }

  Widget _buildSecurityStep(ThemeData theme, ColorScheme colors) {
    final sec = widget.security;
    final lockout = sec?.state.lockoutRemainingSeconds ?? 0;
    final canBiometrics =
        (sec?.state.biometricsEnabled ?? false) && lockout == 0;

    return Column(
      key: const ValueKey('step-security'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Verify your application lock',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: TrackXSpace.s),
              Text(
                'Confirm your 6-digit TrackX PIN or biometric unlock to authorize continuing.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: TrackXSpace.l),
              TextField(
                controller: _pinController,
                enabled: !_busy && lockout == 0,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _verifyPin(),
                decoration: const InputDecoration(
                  labelText: '6-digit application PIN',
                  counterText: '',
                  prefixIcon: Icon(Icons.pin_outlined),
                ),
              ),
              if (lockout > 0) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  'PIN entry locked for ${lockout}s after repeated failed attempts.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                  ),
                ),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  error,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                  ),
                ),
              ],
              if (canBiometrics) ...[
                const SizedBox(height: TrackXSpace.m),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy || _biometricBusy
                        ? null
                        : _verifyBiometrics,
                    icon: const Icon(Icons.fingerprint),
                    label: Text(
                      _biometricBusy
                          ? 'Waiting for biometrics…'
                          : 'Verify with biometrics',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.xl),
        FilledButton(
          onPressed: _busy || lockout > 0 ? null : _verifyPin,
          child: Text(_busy ? 'Verifying…' : 'Verify PIN & continue'),
        ),
        const SizedBox(height: TrackXSpace.s),
        OutlinedButton(
          onPressed: _busy ? null : _goBack,
          child: const Text('Back'),
        ),
      ],
    );
  }

  Widget _buildReauthStep(ThemeData theme, ColorScheme colors) {
    final accountLabel = widget.email?.isNotEmpty == true
        ? widget.email!
        : 'Signed-in account';
    return Column(
      key: const ValueKey('step-reauth'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.initialRecoveryMode
                    ? 'Verify your account password to finish deletion'
                    : 'Verify your account password',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: TrackXSpace.s),
              Text(
                widget.initialRecoveryMode
                    ? 'A previous account deletion was interrupted before finishing. Confirm the password for $accountLabel to complete permanent deletion.'
                    : 'Re-enter the password for $accountLabel to confirm permanent account deletion.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: TrackXSpace.l),
              TextField(
                controller: _passwordController,
                enabled: !_busy,
                obscureText: _obscurePassword,
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _reauthenticateAndContinue(),
                decoration: InputDecoration(
                  labelText: 'Account password',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    tooltip: _obscurePassword
                        ? 'Show password'
                        : 'Hide password',
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              if (_error case final error?) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  error,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.xl),
        FilledButton(
          onPressed: _busy ? null : _reauthenticateAndContinue,
          child: Text(
            _busy
                ? 'Verifying password…'
                : widget.initialRecoveryMode
                ? 'Verify & resume deletion'
                : 'Verify & continue',
          ),
        ),
        const SizedBox(height: TrackXSpace.s),
        if (widget.initialRecoveryMode && widget.onSignOut != null)
          OutlinedButton(
            onPressed: _busy ? null : widget.onSignOut,
            child: const Text('Sign out'),
          )
        else
          OutlinedButton(
            onPressed: _busy ? null : _goBack,
            child: const Text('Back'),
          ),
      ],
    );
  }

  Widget _buildFinalConfirmStep(ThemeData theme, ColorScheme colors) {
    return Column(
      key: const ValueKey('step-final-confirm'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: colors.error),
                  const SizedBox(width: TrackXSpace.s),
                  Expanded(
                    child: Text(
                      'Final confirmation',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: TrackXSpace.m),
              Text(
                'This action cannot be undone. Once deletion begins, cancelling may no longer be possible and your TrackX account and data will be permanently erased.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: TrackXSpace.l),
              Text(
                'Type DELETE to confirm:',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: TrackXSpace.s),
              TextField(
                controller: _confirmController,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  hintText: 'DELETE',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.xl),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: _canTriggerFinalDelete ? _executeDeletion : null,
          child: const Text('Permanently delete account'),
        ),
        const SizedBox(height: TrackXSpace.s),
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _buildExecutingStep(ThemeData theme, ColorScheme colors) {
    final progress = _progress;
    final failure = _deletionFailure;

    return Column(
      key: const ValueKey('step-executing'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (failure == null &&
                  progress?.stage == AccountDeletionStage.completed) ...[
                Row(
                  children: [
                    Icon(Icons.check_circle_outline, color: colors.primary),
                    const SizedBox(width: TrackXSpace.m),
                    Expanded(
                      child: Text(
                        progress!.stage.label,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: TrackXSpace.m),
                Text(
                  progress.detail,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ] else if (failure == null) ...[
                Row(
                  children: [
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                    const SizedBox(width: TrackXSpace.m),
                    Expanded(
                      child: Text(
                        progress?.stage.label ?? 'Deleting account…',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: TrackXSpace.m),
                Text(
                  progress?.detail ?? 'Removing your TrackX data…',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: TrackXSpace.m),
                const LinearProgressIndicator(),
                const SizedBox(height: TrackXSpace.s),
                Text(
                  'Deletion is underway and cannot be reversed. Keep TrackX open until cleanup finishes.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ] else ...[
                Row(
                  children: [
                    Icon(Icons.error_outline, color: colors.error),
                    const SizedBox(width: TrackXSpace.s),
                    Expanded(
                      child: Text(
                        'Account deletion incomplete',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: colors.error,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: TrackXSpace.m),
                Text(
                  failure.message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: TrackXSpace.m),
                Text(
                  failure.lockActive
                      ? 'Status: Your account remains locked against new changes until deletion finishes.'
                      : 'Status: Cloud financial data was cleared, and your sign-in account still needs final removal.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (failure != null) ...[
          const SizedBox(height: TrackXSpace.l),
          if (failure.needsReauth)
            FilledButton(
              onPressed: _busy ? null : () => _goTo(_DeleteStep.firebaseReauth),
              child: const Text('Verify password & retry deletion'),
            )
          else
            FilledButton(
              onPressed: _busy ? null : _executeDeletion,
              child: const Text('Retry deletion'),
            ),
          if (widget.onSignOut != null) ...[
            const SizedBox(height: TrackXSpace.s),
            OutlinedButton(
              onPressed: _busy ? null : widget.onSignOut,
              child: const Text('Sign out for now'),
            ),
          ],
        ],
      ],
    );
  }
}

class _StepProgressHeader extends StatelessWidget {
  const _StepProgressHeader({required this.current, required this.total});

  final int current;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fraction = total <= 0 ? 1.0 : (current / total).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Step $current of $total',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: TrackXSpace.xs),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(value: fraction, minHeight: 6),
        ),
      ],
    );
  }
}
