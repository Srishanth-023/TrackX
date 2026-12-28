import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../onboarding/auth_session.dart';
import '../security/app_security.dart';
import '../security/pin_flow_page.dart';
import '../tutorial/tutorial_models.dart';

class AppSecuritySection extends StatefulWidget {
  const AppSecuritySection({
    super.key,
    required this.controller,
    this.sessions,
    this.email,
    this.onSignOut,
    this.onFeatureTutorial,
    this.onOpenE2ee,
    this.e2eeStatusLabel,
  });

  final AppSecurityController controller;
  final AuthSessionRepository? sessions;
  final String? email;
  final Future<void> Function()? onSignOut;
  final Future<void> Function(BuildContext, FeatureTutorialId)?
  onFeatureTutorial;
  final VoidCallback? onOpenE2ee;
  final String? e2eeStatusLabel;

  @override
  State<AppSecuritySection> createState() => _AppSecuritySectionState();
}

class _AppSecuritySectionState extends State<AppSecuritySection> {
  bool _busy = false;

  Future<bool> _verifyExisting(String subtitle) async {
    if (!widget.controller.state.appLockEnabled) return true;
    return showVerifyExistingAuth(
      context,
      controller: widget.controller,
      sessions: widget.sessions,
      email: widget.email,
      onSignOut: widget.onSignOut,
      title: 'Confirm identity',
      subtitle: subtitle,
    );
  }

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _toggleAppLock(bool enable) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (enable) {
        await widget.onFeatureTutorial?.call(
          context,
          FeatureTutorialId.security,
        );
        if (!mounted) return;
        final created = await showPinCreationFlow(
          context,
          onSavePin: widget.controller.setupPinAndUnlock,
        );
        if (created) {
          _showSnack('Application lock enabled.');
        }
      } else {
        final verified = await _verifyExisting(
          'Confirm your current PIN or biometric before turning off Application lock.',
        );
        if (!verified) return;
        await widget.controller.setAppLockEnabled(false);
        _showSnack('Application lock turned off.');
      }
    } on AppSecurityFailure catch (failure) {
      _showSnack(failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _configurePin() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final state = widget.controller.state;
      if (!state.appLockEnabled || !state.hasPin) {
        await widget.onFeatureTutorial?.call(
          context,
          FeatureTutorialId.security,
        );
        if (!mounted) return;
      }
      final saved = state.appLockEnabled && state.hasPin
          ? await showChangePinFlow(
              context,
              controller: widget.controller,
              sessions: widget.sessions,
              email: widget.email,
              onSignOut: widget.onSignOut,
            )
          : await showPinCreationFlow(
              context,
              onSavePin: widget.controller.setupPinAndUnlock,
            );
      if (saved) {
        _showSnack(
          state.hasPin && state.appLockEnabled
              ? 'Application PIN updated.'
              : '6-digit PIN enabled.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleBiometrics(bool enable) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final state = widget.controller.state;
      if (!enable) {
        final verified = await _verifyExisting(
          'Confirm your current PIN or biometric before disabling biometric unlock.',
        );
        if (!verified) return;
        await widget.controller.disableBiometrics();
        _showSnack('Biometric unlock turned off.');
        return;
      }

      if (!state.supported || !state.enrolled) {
        _showSnack(
          !state.supported
              ? 'This device does not support biometric authentication.'
              : 'Enroll fingerprint or face unlock in Android Settings first.',
        );
        return;
      }

      if (!state.appLockEnabled || !state.hasPin) {
        final createdPin = await showPinCreationFlow(
          context,
          onSavePin: widget.controller.setupPinAndUnlock,
          title: 'Create fallback PIN',
          subtitle:
              'Set up a 6-digit PIN as a fallback before enabling biometric unlock.',
          confirmSubtitle: 'Re-enter your fallback 6-digit PIN to confirm.',
        );
        if (!createdPin || !mounted) return;
      } else {
        final verified = await _verifyExisting(
          'Verify your current PIN before enabling biometric unlock.',
        );
        if (!verified || !mounted) return;
      }

      final outcome = await widget.controller.authenticateBiometrics(
        enabling: true,
        title: 'Enable biometric unlock',
        subtitle: 'Confirm fingerprint or face unlock for TrackX',
      );
      if (!mounted) return;
      _showSnack(switch (outcome) {
        BiometricPromptOutcome.succeeded => 'Biometric unlock enabled.',
        BiometricPromptOutcome.cancelled => 'Biometric setup cancelled.',
        BiometricPromptOutcome.noneEnrolled =>
          'Enroll a fingerprint or face credential in Android Settings first.',
        BiometricPromptOutcome.lockedOut =>
          'Biometrics are temporarily locked by Android. Try again shortly.',
        _ => 'Couldn’t enable biometrics right now.',
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAutoLock() async {
    if (_busy || !widget.controller.state.appLockEnabled) return;
    setState(() => _busy = true);
    try {
      final verified = await _verifyExisting(
        'Confirm your identity before changing auto-lock timing.',
      );
      if (!verified || !mounted) return;

      final current = widget.controller.state.autoLock;
      final selected = await showFinanceSheet<AutoLockDuration>(
        context: context,
        builder: (context) => FinanceSheet(
          title: 'Auto-lock duration',
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in AutoLockDuration.values)
                ListTile(
                  title: Text(option.label),
                  trailing: option == current
                      ? Icon(
                          Icons.check,
                          color: Theme.of(context).colorScheme.primary,
                        )
                      : null,
                  selected: option == current,
                  onTap: () => Navigator.of(context).pop(option),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
      if (selected != null && selected != current) {
        await widget.controller.setAutoLock(selected);
        _showSnack('Auto-lock set to ${selected.label.toLowerCase()}.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleHideAppPreview(bool hide) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final state = widget.controller.state;
      if (state.appLockEnabled) {
        final verified = await _verifyExisting(
          hide
              ? 'Confirm your identity to hide app previews.'
              : 'Confirm your identity before showing app previews in recent apps.',
        );
        if (!verified) return;
      }
      await widget.controller.setHideAppPreview(hide);
      _showSnack(
        hide
            ? 'App preview hidden in recent applications.'
            : 'App preview visibility restored.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final state = widget.controller.state;
        final canBiometrics = state.supported && state.enrolled;
        final rows = <Widget>[
          SwitchListTile(
            secondary: const Icon(Icons.lock_outline),
            title: const Text('Application lock'),
            subtitle: Text(
              state.appLockEnabled
                  ? 'Require PIN or biometrics to open TrackX'
                  : 'Off · Protect TrackX with a 6-digit PIN',
            ),
            value: state.appLockEnabled,
            onChanged: _busy ? null : _toggleAppLock,
          ),
          ListTile(
            leading: const Icon(Icons.pin_outlined),
            title: const Text('PIN protection'),
            subtitle: Text(
              state.appLockEnabled && state.hasPin
                  ? '6-digit PIN active · Tap to change PIN'
                  : 'Set up a 6-digit application PIN',
            ),
            trailing: const Icon(Icons.chevron_right),
            enabled: !_busy,
            onTap: _busy ? null : _configurePin,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.fingerprint_rounded),
            title: const Text('Biometric unlock'),
            subtitle: Text(
              !state.supported
                  ? 'Not supported on this device'
                  : !state.enrolled
                  ? 'No fingerprint or face enrolled in Android Settings'
                  : state.biometricInvalidated
                  ? 'Biometrics changed on device · Re-enable to resume'
                  : state.biometricsEnabled
                  ? 'Fingerprint or face unlock active'
                  : 'Use supported biometrics with PIN fallback',
            ),
            value: state.biometricsEnabled,
            onChanged: !_busy && canBiometrics ? _toggleBiometrics : null,
          ),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: const Text('Auto-lock duration'),
            subtitle: Text(
              state.appLockEnabled
                  ? state.autoLock.label
                  : 'Enable Application lock to configure timing',
            ),
            trailing: const Icon(Icons.chevron_right),
            enabled: !_busy && state.appLockEnabled,
            onTap: !_busy && state.appLockEnabled ? _pickAutoLock : null,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.visibility_off_outlined),
            title: const Text('Hide app preview'),
            subtitle: const Text(
              'Hide balances and ledger in recent apps and block screenshots',
            ),
            value: state.hideAppPreview,
            onChanged: _busy ? null : _toggleHideAppPreview,
          ),
          if (widget.onOpenE2ee case final openE2ee?)
            ListTile(
              leading: const Icon(Icons.enhanced_encryption_outlined),
              title: const Text('End-to-End Encryption'),
              subtitle: Text(
                widget.e2eeStatusLabel ??
                    'Encryption status, recovery key & authorized devices',
              ),
              trailing: const Icon(Icons.chevron_right),
              enabled: !_busy,
              onTap: _busy ? null : openE2ee,
            ),
          if (state.appLockEnabled)
            ListTile(
              leading: const Icon(Icons.phonelink_lock_outlined),
              title: const Text('Lock TrackX now'),
              subtitle: const Text('Return to the lock screen immediately'),
              trailing: const Icon(Icons.chevron_right),
              enabled: !_busy,
              onTap: _busy ? null : widget.controller.lockNow,
            ),
        ];

        return Padding(
          padding: const EdgeInsets.only(bottom: TrackXSpace.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const FinanceHeading('App security'),
              const SizedBox(height: TrackXSpace.s),
              FinancePanel(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final (index, row) in rows.indexed) ...[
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
      },
    );
  }
}
