import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../core/app_reliability.dart';
import '../../core/firestore_requests.dart';
import '../security/app_security.dart';
import '../security/pin_flow_page.dart';
import '../settings/financial_export.dart';
import '../settings/financial_export_page.dart';
import 'auth_session.dart';

/// Spark-compatible repository managing the authoritative deletion-pending
/// marker (`/users/{uid}/accountMeta/deletion`) and bounded batch cleanup of all
/// account-owned cloud data before Firebase Auth account removal.
abstract interface class AccountDeletionRepository {
  Future<bool> isDeletionPending(String uid);
  Future<void> markDeletionPending(String uid);
  Future<void> deleteAllCloudData(
    String uid, {
    void Function(String stage, int deletedCount)? onProgress,
  });
}

class AccountDeletionFailure implements Exception {
  const AccountDeletionFailure(this.message, {this.recoverable = true});

  final String message;
  final bool recoverable;
}

class AccountDeletionPage extends StatefulWidget {
  const AccountDeletionPage({
    super.key,
    required this.uid,
    required this.email,
    required this.appVersion,
    required this.sessions,
    required this.deletionRepository,
    required this.onLocalCleanup,
    this.security,
    this.financialExport,
    this.resumePending = false,
    this.onSignOut,
  });

  final String uid;
  final String? email;
  final String appVersion;
  final AuthSessionRepository sessions;
  final AccountDeletionRepository deletionRepository;
  final Future<void> Function() onLocalCleanup;
  final AppSecurityController? security;
  final FinancialExport? financialExport;
  final bool resumePending;
  final Future<void> Function()? onSignOut;

  @override
  State<AccountDeletionPage> createState() => _AccountDeletionPageState();
}

enum _DeletionStage {
  consequences,
  backup,
  appSecurity,
  reauth,
  confirmDelete,
  executing,
}

class _AccountDeletionPageState extends State<AccountDeletionPage> {
  late _DeletionStage _stage = widget.resumePending
      ? _DeletionStage.reauth
      : _DeletionStage.consequences;
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscurePassword = true;
  bool _busy = false;
  bool _completed = false;
  bool _appSecurityVerified = false;
  bool _reauthenticated = false;
  String? _error;
  String _progressText = 'Preparing permanent account deletion…';
  int _deletedCount = 0;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  bool get _hasAppLock =>
      widget.security != null && widget.security!.state.appLockEnabled;

  void _nextFromConsequences() {
    setState(() {
      _error = null;
      _stage = _DeletionStage.backup;
    });
  }

  void _nextFromBackup() {
    setState(() {
      _error = null;
      _stage = _hasAppLock ? _DeletionStage.appSecurity : _DeletionStage.reauth;
    });
  }

  Future<void> _openExport() async {
    final source = widget.financialExport;
    if (source == null || _busy) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            FinancialExportPage(source: source, appVersion: widget.appVersion),
      ),
    );
  }

  Future<void> _verifyAppSecurity() async {
    final security = widget.security;
    if (security == null || !_hasAppLock) {
      setState(() {
        _appSecurityVerified = true;
        _stage = _DeletionStage.reauth;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await showVerifyExistingAuth(
        context,
        controller: security,
        sessions: widget.sessions,
        email: widget.email,
        onSignOut: widget.onSignOut,
        title: 'Confirm TrackX security',
        subtitle:
            'Verify your current PIN or biometric lock before continuing with account deletion.',
      );
      if (!mounted) return;
      if (ok) {
        setState(() {
          _appSecurityVerified = true;
          _stage = _DeletionStage.reauth;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyPassword() async {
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
      _passwordController.clear();
      if (!mounted) return;
      setState(() {
        _reauthenticated = true;
        _stage = _DeletionStage.confirmDelete;
      });
    } on OnboardingFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on FirestoreFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Exception catch (error, stack) {
      TrackXDiagnostics.instance.recordError(
        error,
        stack,
        operation: 'accountDeletion.reauth',
        fatalOverride: false,
      );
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

  Future<void> _executeDeletion() async {
    if (_busy) return;
    if (_hasAppLock && !_appSecurityVerified) {
      setState(() {
        _stage = _DeletionStage.appSecurity;
        _error = 'Verify your application lock first.';
      });
      return;
    }
    if (!_reauthenticated) {
      setState(() {
        _stage = _DeletionStage.reauth;
        _error = 'Confirm your account password before deleting your account.';
      });
      return;
    }
    if (_confirmController.text.trim() != 'DELETE') {
      setState(() => _error = 'Type DELETE in uppercase to confirm.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _stage = _DeletionStage.executing;
      _progressText = 'Locking account against new changes…';
      _deletedCount = 0;
    });

    try {
      TrackXDiagnostics.instance.breadcrumb('accountDeletion.markPending');
      await widget.deletionRepository.markDeletionPending(widget.uid);

      if (!mounted) return;
      setState(() => _progressText = 'Removing cloud financial records…');
      await widget.deletionRepository.deleteAllCloudData(
        widget.uid,
        onProgress: (stage, count) {
          if (!mounted) return;
          setState(() {
            _progressText = stage;
            _deletedCount = count;
          });
        },
      );

      if (!mounted) return;
      setState(() => _progressText = 'Clearing local device data…');
      await widget.onLocalCleanup();

      if (!mounted) return;
      setState(() => _progressText = 'Deleting authentication account…');
      await widget.sessions.deleteAuthUser();

      if (!mounted) return;
      TrackXDiagnostics.instance.breadcrumb('accountDeletion.complete');
      setState(() {
        _busy = false;
        _completed = true;
        _progressText =
            'Your TrackX account and associated data have been permanently deleted.';
      });
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).popUntil((route) => route.isFirst);
      messenger?.showSnackBar(
        const SnackBar(
          content: Text(
            'Your TrackX account and associated data have been permanently deleted.',
          ),
        ),
      );
    } on OnboardingFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = failure.message;
        _reauthenticated = false;
      });
    } on AccountDeletionFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = failure.message;
      });
    } on FirestoreFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = failure.message;
      });
    } on Exception catch (error, stack) {
      TrackXDiagnostics.instance.recordError(
        error,
        stack,
        operation: 'accountDeletion.execute',
        fatalOverride: false,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error =
            'Account deletion was interrupted. You can retry safely from this screen without losing cleanup progress.';
      });
    }
  }

  void _stepBack() {
    if (_busy || _stage == _DeletionStage.executing) return;
    setState(() {
      _error = null;
      switch (_stage) {
        case _DeletionStage.consequences:
          Navigator.of(context).maybePop();
        case _DeletionStage.backup:
          _stage = _DeletionStage.consequences;
        case _DeletionStage.appSecurity:
          _stage = _DeletionStage.backup;
        case _DeletionStage.reauth:
          if (widget.resumePending) {
            Navigator.of(context).maybePop();
          } else {
            _stage = _hasAppLock
                ? _DeletionStage.appSecurity
                : _DeletionStage.backup;
          }
        case _DeletionStage.confirmDelete:
          _stage = _DeletionStage.reauth;
        case _DeletionStage.executing:
          break;
      }
    });
  }

  int get _stepIndex => switch (_stage) {
    _DeletionStage.consequences => 1,
    _DeletionStage.backup => 2,
    _DeletionStage.appSecurity => 3,
    _DeletionStage.reauth => _hasAppLock ? 4 : 3,
    _DeletionStage.confirmDelete ||
    _DeletionStage.executing => _hasAppLock ? 5 : 4,
  };

  int get _totalSteps => _hasAppLock ? 5 : 4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final executing = _stage == _DeletionStage.executing;

    return PopScope(
      canPop: !executing && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !executing && !_busy) _stepBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Delete account'),
          automaticallyImplyLeading: !executing,
          leading: executing
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_back),
                  tooltip: 'Back',
                  onPressed: _stepBack,
                ),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(TrackXSpace.gutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.resumePending) ...[
                  LinearProgressIndicator(
                    value: _stepIndex / _totalSteps,
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  const SizedBox(height: TrackXSpace.s),
                  Text(
                    'Step $_stepIndex of $_totalSteps',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: TrackXSpace.l),
                ],
                if (widget.resumePending) ...[
                  FinanceBanner(
                    icon: Icons.warning_amber_rounded,
                    color: colors.error,
                    child: const Text(
                      'A previous account deletion is still in progress. New financial edits are disabled until cleanup finishes.',
                    ),
                  ),
                  const SizedBox(height: TrackXSpace.l),
                ],
                if (_error case final error?) ...[
                  FinanceBanner(
                    icon: Icons.error_outline_rounded,
                    color: colors.error,
                    child: Text(error),
                  ),
                  const SizedBox(height: TrackXSpace.l),
                ],
                switch (_stage) {
                  _DeletionStage.consequences => _buildConsequences(
                    theme,
                    colors,
                  ),
                  _DeletionStage.backup => _buildBackup(theme),
                  _DeletionStage.appSecurity => _buildAppSecurity(theme),
                  _DeletionStage.reauth => _buildReauth(theme),
                  _DeletionStage.confirmDelete => _buildFinalConfirm(
                    theme,
                    colors,
                  ),
                  _DeletionStage.executing => _buildExecuting(theme, colors),
                },
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildConsequences(ThemeData theme, ColorScheme colors) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FinancePanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.delete_forever_outlined, color: colors.error),
                const SizedBox(width: TrackXSpace.s),
                Expanded(
                  child: Text(
                    'Permanent data removal',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: TrackXSpace.m),
            const Text(
              'Deleting your TrackX account permanently removes your account-owned data from TrackX servers and clears local app data on this device:',
            ),
            const SizedBox(height: TrackXSpace.m),
            const _Bullet('User profile (username and nickname)'),
            const _Bullet(
              'Cash wallet and all active or archived Digital wallets',
            ),
            const _Bullet(
              'Credits, Debits, transfers, adjustments, and reversals',
            ),
            const _Bullet(
              'Money lent, repayments, and scheduled debt reminders',
            ),
            const _Bullet('Custom & SIP reminders and scheduled notifications'),
            const _Bullet('App lock PIN configuration and local cache'),
          ],
        ),
      ),
      const SizedBox(height: TrackXSpace.l),
      FinancePanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('What stays unchanged', style: theme.textTheme.titleMedium),
            const SizedBox(height: TrackXSpace.s),
            const Text(
              'TrackX tracks balances manually. Deleting your TrackX account does not modify real bank accounts, cancel SIPs or investments, or delete CSV, JSON, or encrypted .txbk backup files you saved elsewhere.',
            ),
          ],
        ),
      ),
      const SizedBox(height: TrackXSpace.xl),
      FilledButton(
        onPressed: _nextFromConsequences,
        child: const Text('Continue'),
      ),
      const SizedBox(height: TrackXSpace.s),
      TextButton(
        onPressed: () => Navigator.of(context).maybePop(),
        child: const Text('Cancel'),
      ),
    ],
  );

  Widget _buildBackup(ThemeData theme) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FinancePanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Save a copy of your records?',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: TrackXSpace.s),
            const Text(
              'Optional: export a CSV/JSON report or an encrypted .txbk backup before deleting your account. Once deleted, cloud history cannot be restored.',
            ),
          ],
        ),
      ),
      const SizedBox(height: TrackXSpace.xl),
      if (widget.financialExport != null) ...[
        OutlinedButton.icon(
          onPressed: _openExport,
          icon: const Icon(Icons.file_download_outlined),
          label: const Text('Export or create encrypted backup'),
        ),
        const SizedBox(height: TrackXSpace.m),
      ],
      FilledButton(
        onPressed: _nextFromBackup,
        child: const Text('Continue without backup'),
      ),
    ],
  );

  Widget _buildAppSecurity(ThemeData theme) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FinancePanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Verify application lock', style: theme.textTheme.titleLarge),
            const SizedBox(height: TrackXSpace.s),
            const Text(
              'Because Application lock is enabled on this device, verify your 6-digit PIN or biometric unlock before proceeding.',
            ),
          ],
        ),
      ),
      const SizedBox(height: TrackXSpace.xl),
      FilledButton.icon(
        onPressed: _busy ? null : _verifyAppSecurity,
        icon: const Icon(Icons.lock_outline_rounded),
        label: Text(_busy ? 'Verifying…' : 'Verify PIN or biometric'),
      ),
    ],
  );

  Widget _buildReauth(ThemeData theme) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FinancePanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Confirm account password', style: theme.textTheme.titleLarge),
            const SizedBox(height: TrackXSpace.s),
            Text(
              widget.email == null
                  ? 'Re-enter your account password to authorize permanent deletion.'
                  : 'Re-enter the password for ${widget.email} to authorize permanent deletion.',
            ),
            const SizedBox(height: TrackXSpace.l),
            TextField(
              controller: _passwordController,
              enabled: !_busy,
              obscureText: _obscurePassword,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _verifyPassword(),
              decoration: InputDecoration(
                labelText: 'Account password',
                prefixIcon: const Icon(Icons.password_rounded),
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? 'Show password' : 'Hide password',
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
          ],
        ),
      ),
      const SizedBox(height: TrackXSpace.xl),
      FilledButton(
        onPressed: _busy ? null : _verifyPassword,
        child: Text(_busy ? 'Verifying…' : 'Verify password'),
      ),
    ],
  );

  Widget _buildFinalConfirm(ThemeData theme, ColorScheme colors) {
    final matchesDelete = _confirmController.text.trim() == 'DELETE';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.report_gmailerrorred_rounded, color: colors.error),
                  const SizedBox(width: TrackXSpace.s),
                  Expanded(
                    child: Text(
                      'Final confirmation',
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: TrackXSpace.m),
              const Text(
                'This action is irreversible. Your cloud ledger, wallets, debts, reminders, and TrackX sign-in account will be permanently deleted.',
              ),
              const SizedBox(height: TrackXSpace.l),
              TextField(
                controller: _confirmController,
                enabled: !_busy,
                textCapitalization: TextCapitalization.characters,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Type DELETE to confirm',
                  hintText: 'DELETE',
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
          onPressed: matchesDelete && !_busy ? _executeDeletion : null,
          child: const Text('Permanently delete account'),
        ),
        const SizedBox(height: TrackXSpace.s),
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _buildExecuting(ThemeData theme, ColorScheme colors) => FinancePanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (_busy)
              const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            else if (_completed)
              Icon(Icons.check_circle_outline_rounded, color: colors.primary)
            else
              Icon(Icons.sync_problem_outlined, color: colors.error),
            const SizedBox(width: TrackXSpace.m),
            Expanded(
              child: Text(
                _busy
                    ? 'Deleting account…'
                    : _completed
                    ? 'Account deleted'
                    : 'Deletion paused',
                style: theme.textTheme.titleLarge,
              ),
            ),
          ],
        ),
        const SizedBox(height: TrackXSpace.m),
        Text(_progressText, style: theme.textTheme.bodyLarge),
        if (_deletedCount > 0) ...[
          const SizedBox(height: TrackXSpace.xs),
          Text(
            '$_deletedCount cloud records removed so far.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: TrackXSpace.m),
        Text(
          _completed
              ? 'Returning to sign in…'
              : 'Deletion has started and cannot be undone. Keep TrackX open until completion.',
        ),
        if (!_busy && !_completed) ...[
          const SizedBox(height: TrackXSpace.l),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.error,
              foregroundColor: colors.onError,
            ),
            onPressed: _reauthenticated
                ? _executeDeletion
                : () => setState(() => _stage = _DeletionStage.reauth),
            child: Text(
              _reauthenticated ? 'Retry deletion' : 'Re-verify password',
            ),
          ),
          if (widget.onSignOut != null) ...[
            const SizedBox(height: TrackXSpace.s),
            TextButton(
              onPressed: widget.onSignOut,
              child: const Text('Sign out and resume later'),
            ),
          ],
        ],
      ],
    ),
  );
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('•  '),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
