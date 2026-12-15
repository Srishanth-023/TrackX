import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../onboarding/auth_session.dart';
import '../onboarding/auth_widgets.dart';
import 'app_security.dart';
import 'pin_widgets.dart';

/// Prompts the user to create and confirm a new 6-digit PIN, persisting it via [onSavePin].
Future<bool> showPinCreationFlow(
  BuildContext context, {
  required Future<void> Function(String pin) onSavePin,
  String title = 'Create PIN',
  String subtitle = 'Choose a 6-digit PIN to protect your financial data.',
  String confirmSubtitle = 'Re-enter your 6-digit PIN to confirm.',
}) async {
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => _PinCreationPage(
        onSavePin: onSavePin,
        title: title,
        subtitle: subtitle,
        confirmSubtitle: confirmSubtitle,
      ),
    ),
  );
  return saved == true;
}

/// Requires existing PIN or biometric verification before altering security preferences.
Future<bool> showVerifyExistingAuth(
  BuildContext context, {
  required AppSecurityController controller,
  AuthSessionRepository? sessions,
  String? email,
  Future<void> Function()? onSignOut,
  String title = 'Verify your identity',
  String subtitle = 'Enter your current TrackX PIN to continue.',
}) async {
  final verified = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => _VerifyExistingPinPage(
        controller: controller,
        sessions: sessions,
        email: email,
        onSignOut: onSignOut,
        title: title,
        subtitle: subtitle,
      ),
    ),
  );
  return verified == true;
}

/// Verifies the current PIN and lets the user define & confirm a replacement 6-digit PIN.
Future<bool> showChangePinFlow(
  BuildContext context, {
  required AppSecurityController controller,
  AuthSessionRepository? sessions,
  String? email,
  Future<void> Function()? onSignOut,
}) async {
  final verified = await showVerifyExistingAuth(
    context,
    controller: controller,
    sessions: sessions,
    email: email,
    onSignOut: onSignOut,
    title: 'Current PIN',
    subtitle: 'Confirm your existing PIN before setting a new one.',
  );
  if (!verified || !context.mounted) return false;
  return showPinCreationFlow(
    context,
    onSavePin: controller.setupPinAndUnlock,
    title: 'New PIN',
    subtitle: 'Choose a new 6-digit PIN for TrackX.',
    confirmSubtitle: 'Re-enter your new 6-digit PIN to confirm.',
  );
}

/// Verifies the user's Firebase/Mock password live (requires connectivity) and resets the PIN cleanly.
Future<bool> showForgotPinRecoverySheet(
  BuildContext context, {
  required AppSecurityController controller,
  required AuthSessionRepository sessions,
  String? email,
  Future<void> Function()? onSignOut,
}) async {
  final reauthenticated = await showFinanceSheet<bool>(
    context: context,
    builder: (context) => _PasswordReauthSheet(
      sessions: sessions,
      email: email,
      onSignOut: onSignOut,
    ),
  );
  if (reauthenticated != true || !context.mounted) return false;
  return showPinCreationFlow(
    context,
    onSavePin: controller.recoverPinAfterReauth,
    title: 'Reset PIN',
    subtitle:
        'Account verified. Set a new 6-digit PIN without losing any records.',
    confirmSubtitle: 'Re-enter your new 6-digit PIN to confirm.',
  );
}

class _PinCreationPage extends StatefulWidget {
  const _PinCreationPage({
    required this.onSavePin,
    required this.title,
    required this.subtitle,
    required this.confirmSubtitle,
  });

  final Future<void> Function(String pin) onSavePin;
  final String title;
  final String subtitle;
  final String confirmSubtitle;

  @override
  State<_PinCreationPage> createState() => _PinCreationPageState();
}

class _PinCreationPageState extends State<_PinCreationPage> {
  String? _firstPin;
  String _entry = '';
  bool _saving = false;
  String? _error;
  int _shakeTrigger = 0;

  void _onDigit(String digit) {
    if (_saving || _entry.length >= 6) return;
    final next = '$_entry$digit';
    setState(() {
      _entry = next;
      _error = null;
    });
    if (next.length == 6) {
      unawaited(_handleComplete(next));
    }
  }

  void _onBackspace() {
    if (_saving || _entry.isEmpty) return;
    setState(() {
      _entry = _entry.substring(0, _entry.length - 1);
      _error = null;
    });
  }

  Future<void> _handleComplete(String pin) async {
    final first = _firstPin;
    if (first == null) {
      await Future<void>.delayed(const Duration(milliseconds: 110));
      if (!mounted) return;
      setState(() {
        _firstPin = pin;
        _entry = '';
        _error = null;
      });
      return;
    }
    if (pin != first) {
      setState(() {
        _firstPin = null;
        _entry = '';
        _error = 'PINs didn’t match. Enter your 6-digit PIN again.';
        _shakeTrigger++;
      });
      return;
    }

    setState(() => _saving = true);
    try {
      await widget.onSavePin(pin);
      if (mounted) Navigator.of(context).pop(true);
    } on AppSecurityFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _entry = '';
        _firstPin = null;
        _error = failure.message;
        _shakeTrigger++;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _entry = '';
        _firstPin = null;
        _error = 'Couldn’t save your PIN right now. Please try again.';
        _shakeTrigger++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = TrackXColors.of(context);
    final confirming = _firstPin != null;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: TrackXSpace.gutter,
                vertical: TrackXSpace.l,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 32,
                ),
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          confirming
                              ? Icons.verified_user_outlined
                              : Icons.pin_outlined,
                          color: theme.colorScheme.primary,
                          size: 28,
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.l),
                      Text(
                        confirming ? 'Confirm your 6-digit PIN' : widget.title,
                        style: theme.textTheme.headlineMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: TrackXSpace.s),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: Text(
                          confirming ? widget.confirmSubtitle : widget.subtitle,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.xl),
                      ShakeOnError(
                        trigger: _shakeTrigger,
                        child: PinDotRow(
                          length: _entry.length,
                          hasError: _error != null,
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.m),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 24),
                        child: _saving
                            ? const Text('Securing PIN…')
                            : _error != null
                            ? Semantics(
                                liveRegion: true,
                                child: Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      const SizedBox(height: TrackXSpace.l),
                      PinKeypad(
                        enabled: !_saving,
                        canBackspace: _entry.isNotEmpty,
                        onDigit: _onDigit,
                        onBackspace: _onBackspace,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VerifyExistingPinPage extends StatefulWidget {
  const _VerifyExistingPinPage({
    required this.controller,
    required this.title,
    required this.subtitle,
    this.sessions,
    this.email,
    this.onSignOut,
  });

  final AppSecurityController controller;
  final AuthSessionRepository? sessions;
  final String? email;
  final Future<void> Function()? onSignOut;
  final String title;
  final String subtitle;

  @override
  State<_VerifyExistingPinPage> createState() => _VerifyExistingPinPageState();
}

class _VerifyExistingPinPageState extends State<_VerifyExistingPinPage> {
  String _entry = '';
  bool _checking = false;
  String? _error;
  int _shakeTrigger = 0;
  Timer? _cooldownTimer;
  int _lockoutRemaining = 0;

  @override
  void initState() {
    super.initState();
    _syncCooldown(widget.controller.state.lockoutRemainingSeconds);
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  void _syncCooldown(int seconds) {
    _cooldownTimer?.cancel();
    _lockoutRemaining = seconds;
    if (seconds <= 0) return;
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_lockoutRemaining <= 1) {
        timer.cancel();
        setState(() {
          _lockoutRemaining = 0;
          _error = null;
        });
      } else {
        setState(() => _lockoutRemaining -= 1);
      }
    });
  }

  void _onDigit(String digit) {
    if (_checking || _lockoutRemaining > 0 || _entry.length >= 6) return;
    final next = '$_entry$digit';
    setState(() {
      _entry = next;
      _error = null;
    });
    if (next.length == 6) {
      unawaited(_verify(next));
    }
  }

  void _onBackspace() {
    if (_checking || _entry.isEmpty) return;
    setState(() {
      _entry = _entry.substring(0, _entry.length - 1);
      _error = null;
    });
  }

  Future<void> _verify(String pin) async {
    setState(() => _checking = true);
    try {
      final res = await widget.controller.verifyExistingPin(pin);
      if (!mounted) return;
      if (res.verified) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _checking = false;
        _entry = '';
        _shakeTrigger++;
        _syncCooldown(res.lockoutRemainingSeconds);
        _error = res.lockoutRemainingSeconds > 0
            ? 'Too many attempts. Try again in ${formatCooldownLabel(res.lockoutRemainingSeconds)}.'
            : 'Incorrect PIN. Please try again.';
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _entry = '';
        _error = 'Couldn’t verify your PIN right now.';
      });
    }
  }

  Future<void> _verifyBiometric() async {
    if (_checking || !widget.controller.state.canUseBiometricsForUnlock) return;
    setState(() => _checking = true);
    final outcome = await widget.controller.authenticateBiometrics(
      enabling: false,
      title: 'Confirm your identity',
      subtitle: 'Verify fingerprint or face unlock to update security settings',
    );
    if (!mounted) return;
    if (outcome == BiometricPromptOutcome.succeeded) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _checking = false;
      _error = switch (outcome) {
        BiometricPromptOutcome.enrollmentChanged =>
          'Biometrics changed on this device. Enter your PIN instead.',
        BiometricPromptOutcome.lockedOut =>
          'Biometric unlock is temporarily locked. Enter your PIN instead.',
        BiometricPromptOutcome.cancelled => null,
        _ => 'Use your 6-digit PIN to continue.',
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = TrackXColors.of(context);
    final lockedOut = _lockoutRemaining > 0;
    final state = widget.controller.state;

    return PopScope(
      canPop: !_checking,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: TrackXSpace.gutter,
                vertical: TrackXSpace.l,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 32,
                ),
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        widget.title,
                        style: theme.textTheme.headlineMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: TrackXSpace.s),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: Text(
                          widget.subtitle,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.xl),
                      ShakeOnError(
                        trigger: _shakeTrigger,
                        child: PinDotRow(
                          length: _entry.length,
                          hasError: _error != null || lockedOut,
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.m),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 24),
                        child: lockedOut
                            ? Text(
                                'Try again in ${formatCooldownLabel(_lockoutRemaining)}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.error,
                                  fontWeight: FontWeight.w600,
                                ),
                              )
                            : _error != null
                            ? Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.error,
                                  fontWeight: FontWeight.w600,
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      const SizedBox(height: TrackXSpace.l),
                      PinKeypad(
                        enabled: !_checking && !lockedOut,
                        canBackspace: _entry.isNotEmpty,
                        showBiometric: state.canUseBiometricsForUnlock,
                        onBiometric: _verifyBiometric,
                        onDigit: _onDigit,
                        onBackspace: _onBackspace,
                      ),
                      if (widget.sessions case final sessions?) ...[
                        const SizedBox(height: TrackXSpace.l),
                        TextButton(
                          onPressed: _checking
                              ? null
                              : () async {
                                  final recovered =
                                      await showForgotPinRecoverySheet(
                                        context,
                                        controller: widget.controller,
                                        sessions: sessions,
                                        email: widget.email,
                                        onSignOut: widget.onSignOut,
                                      );
                                  if (recovered && context.mounted) {
                                    Navigator.of(context).pop(true);
                                  }
                                },
                          child: const Text('Forgot PIN?'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PasswordReauthSheet extends StatefulWidget {
  const _PasswordReauthSheet({
    required this.sessions,
    this.email,
    this.onSignOut,
  });

  final AuthSessionRepository sessions;
  final String? email;
  final Future<void> Function()? onSignOut;

  @override
  State<_PasswordReauthSheet> createState() => _PasswordReauthSheetState();
}

class _PasswordReauthSheetState extends State<_PasswordReauthSheet> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  bool _verifying = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_verifying || _form.currentState?.validate() != true) return;
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      await widget.sessions.reauthenticate(_password.text);
      if (mounted) Navigator.of(context).pop(true);
    } on OnboardingFailure catch (failure) {
      if (mounted) {
        setState(() {
          _verifying = false;
          _error = failure.message;
        });
      }
    } on Exception {
      if (mounted) {
        setState(() {
          _verifying = false;
          _error =
              'Connect to the internet to verify your account and reset your PIN.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_verifying,
      child: FinanceSheet(
        title: 'Reset application PIN',
        body: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Confirm your TrackX account password to set a new 6-digit PIN. All wallets, transactions, debts, and reminders remain untouched.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (widget.email case final email?) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  email,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
              const SizedBox(height: TrackXSpace.m),
              AuthPasswordField(
                controller: _password,
                visible: _showPassword,
                enabled: !_verifying,
                allowAutofill: false,
                onToggleVisibility: () =>
                    setState(() => _showPassword = !_showPassword),
                onSubmitted: _submit,
                validator: (value) => (value == null || value.isEmpty)
                    ? 'Enter your account password.'
                    : null,
              ),
              if (_error case final error?) ...[
                const SizedBox(height: TrackXSpace.s),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              if (widget.onSignOut case final signOut?) ...[
                const SizedBox(height: TrackXSpace.s),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _verifying
                        ? null
                        : () async {
                            Navigator.of(context).pop(false);
                            await signOut();
                          },
                    child: const Text('Sign out and reset account password'),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _verifying
                ? null
                : () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _verifying ? null : _submit,
            child: Text(_verifying ? 'Verifying…' : 'Verify & continue'),
          ),
        ],
      ),
    );
  }
}
