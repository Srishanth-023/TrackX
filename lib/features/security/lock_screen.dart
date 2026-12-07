import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';
import '../onboarding/auth_session.dart';
import 'app_security.dart';
import 'pin_flow_page.dart';
import 'pin_widgets.dart';

class TrackXLockScreen extends StatefulWidget {
  const TrackXLockScreen({
    super.key,
    required this.controller,
    this.sessions,
    this.email,
    this.onSignOut,
    this.autoTriggerBiometrics = true,
  });

  final AppSecurityController controller;
  final AuthSessionRepository? sessions;
  final String? email;
  final Future<void> Function()? onSignOut;
  final bool autoTriggerBiometrics;

  @override
  State<TrackXLockScreen> createState() => _TrackXLockScreenState();
}

class _TrackXLockScreenState extends State<TrackXLockScreen> {
  String _entry = '';
  bool _verifying = false;
  String? _error;
  int _shakeTrigger = 0;
  int _lockoutRemaining = 0;
  Timer? _cooldownTimer;
  bool _autoBiometricAttempted = false;

  @override
  void initState() {
    super.initState();
    _syncCooldown(widget.controller.state.lockoutRemainingSeconds);
    _maybeAutoTriggerBiometrics();
  }

  @override
  void didUpdateWidget(covariant TrackXLockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.autoTriggerBiometrics && widget.autoTriggerBiometrics) {
      _maybeAutoTriggerBiometrics();
    }
  }

  void _maybeAutoTriggerBiometrics() {
    if (!widget.autoTriggerBiometrics || _autoBiometricAttempted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !widget.autoTriggerBiometrics ||
          _autoBiometricAttempted) {
        return;
      }
      _autoBiometricAttempted = true;
      if (widget.controller.state.canUseBiometricsForUnlock &&
          _lockoutRemaining == 0) {
        unawaited(_triggerBiometrics());
      }
    });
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
    if (_verifying || _lockoutRemaining > 0 || _entry.length >= 6) return;
    final next = '$_entry$digit';
    setState(() {
      _entry = next;
      _error = null;
    });
    if (next.length == 6) {
      unawaited(_submitPin(next));
    }
  }

  void _onBackspace() {
    if (_verifying || _entry.isEmpty) return;
    setState(() {
      _entry = _entry.substring(0, _entry.length - 1);
      _error = null;
    });
  }

  Future<void> _submitPin(String pin) async {
    setState(() => _verifying = true);
    try {
      final result = await widget.controller.unlockWithPin(pin);
      if (!mounted || result.verified) return;
      _syncCooldown(result.lockoutRemainingSeconds);
      setState(() {
        _verifying = false;
        _entry = '';
        _shakeTrigger++;
        _error = result.lockoutRemainingSeconds > 0
            ? 'Too many incorrect attempts. Try again in ${formatCooldownLabel(result.lockoutRemainingSeconds)}.'
            : 'Incorrect PIN. ${result.failedAttempts < 5 ? '${5 - result.failedAttempts} attempt${5 - result.failedAttempts == 1 ? '' : 's'} remaining before cooldown.' : ''}';
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _verifying = false;
        _entry = '';
        _error = 'Couldn’t verify your PIN right now.';
      });
    }
  }

  Future<void> _triggerBiometrics() async {
    if (_verifying || !widget.controller.state.canUseBiometricsForUnlock) {
      return;
    }
    setState(() {
      _verifying = true;
      _error = null;
    });
    final outcome = await widget.controller.authenticateBiometrics(
      enabling: false,
      title: 'Unlock TrackX',
      subtitle: 'Use fingerprint or face unlock to access your ledger',
    );
    if (!mounted) return;
    if (outcome == BiometricPromptOutcome.succeeded) return;
    setState(() {
      _verifying = false;
      _error = switch (outcome) {
        BiometricPromptOutcome.enrollmentChanged =>
          'Device biometrics changed. Enter your 6-digit PIN to unlock.',
        BiometricPromptOutcome.lockedOut =>
          'Biometric unlock is temporarily locked. Enter your 6-digit PIN.',
        BiometricPromptOutcome.noneEnrolled =>
          'No device biometrics enrolled. Enter your 6-digit PIN.',
        BiometricPromptOutcome.cancelled => null,
        BiometricPromptOutcome.unavailable =>
          'Biometrics unavailable right now. Enter your 6-digit PIN.',
        _ => 'Couldn’t verify biometrics. Enter your 6-digit PIN.',
      };
    });
  }

  Future<void> _forgotPin() async {
    final sessions = widget.sessions;
    if (_verifying || sessions == null) return;
    await showForgotPinRecoverySheet(
      context,
      controller: widget.controller,
      sessions: sessions,
      email: widget.email,
      onSignOut: widget.onSignOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = TrackXColors.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final secState = widget.controller.state;
        final cooldown = _lockoutRemaining > 0
            ? _lockoutRemaining
            : secState.lockoutRemainingSeconds;
        final lockedOut = cooldown > 0;
        final biometricReady = secState.canUseBiometricsForUnlock;
        final statusText = lockedOut
            ? 'Too many incorrect attempts. Try again in ${formatCooldownLabel(cooldown)}.'
            : _error ??
                  (secState.biometricInvalidated
                      ? 'Biometrics changed on this device. Unlock with your PIN.'
                      : null);

        return PopScope(
          canPop: false,
          child: Scaffold(
            backgroundColor: colors.background,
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
                          TrackXLogo(
                            size: constraints.maxHeight < 640 ? 44 : 52,
                          ),
                          SizedBox(
                            height: constraints.maxHeight < 640
                                ? TrackXSpace.s
                                : TrackXSpace.m,
                          ),
                          Text(
                            'Unlock TrackX',
                            style: theme.textTheme.headlineMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: TrackXSpace.xs),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 320),
                            child: Text(
                              'Enter your 6-digit PIN to keep your balances and ledger private.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          if (widget.email case final email?) ...[
                            const SizedBox(height: TrackXSpace.s),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: TrackXSpace.m,
                                vertical: TrackXSpace.xs,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainer,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                email,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                          SizedBox(
                            height: constraints.maxHeight < 640
                                ? TrackXSpace.m
                                : TrackXSpace.l,
                          ),
                          ShakeOnError(
                            trigger: _shakeTrigger,
                            child: PinDotRow(
                              length: _entry.length,
                              hasError: statusText != null || lockedOut,
                            ),
                          ),
                          const SizedBox(height: TrackXSpace.s),
                          ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 28),
                            child: Center(
                              child: _verifying && !lockedOut
                                  ? Text(
                                      'Unlocking…',
                                      style: theme.textTheme.bodySmall,
                                    )
                                  : statusText != null
                                  ? Semantics(
                                      liveRegion: true,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: TrackXSpace.m,
                                        ),
                                        child: Text(
                                          statusText,
                                          textAlign: TextAlign.center,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: theme.colorScheme.error,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ),
                          SizedBox(
                            height: constraints.maxHeight < 640
                                ? TrackXSpace.s
                                : TrackXSpace.m,
                          ),
                          PinKeypad(
                            enabled: !_verifying && !lockedOut,
                            canBackspace: _entry.isNotEmpty,
                            showBiometric: biometricReady,
                            onBiometric: _triggerBiometrics,
                            onDigit: _onDigit,
                            onBackspace: _onBackspace,
                          ),
                          const SizedBox(height: TrackXSpace.s),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.sessions != null)
                                TextButton(
                                  onPressed: _verifying ? null : _forgotPin,
                                  child: const Text('Forgot PIN'),
                                ),
                              if (biometricReady) ...[
                                if (widget.sessions != null)
                                  const SizedBox(width: TrackXSpace.s),
                                TextButton.icon(
                                  onPressed: _verifying
                                      ? null
                                      : _triggerBiometrics,
                                  icon: const Icon(
                                    Icons.fingerprint_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Use biometrics'),
                                ),
                              ],
                            ],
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
      },
    );
  }
}
