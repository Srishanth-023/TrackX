import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';
import 'app_security.dart';
import 'pin_flow_page.dart';

class SecuritySetupPage extends StatefulWidget {
  const SecuritySetupPage({super.key, required this.controller});

  final AppSecurityController controller;

  @override
  State<SecuritySetupPage> createState() => _SecuritySetupPageState();
}

class _SecuritySetupPageState extends State<SecuritySetupPage> {
  bool _busy = false;
  String? _message;

  Future<void> _setupPin() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await showPinCreationFlow(
        context,
        onSavePin: widget.controller.setupPinAndUnlock,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enableBiometrics() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      var hasPin = widget.controller.state.hasPin;
      if (!hasPin) {
        hasPin = await showPinCreationFlow(
          context,
          onSavePin: widget.controller.setupPinAndUnlock,
          title: 'Create fallback PIN',
          subtitle:
              'Step 1 of 2 · Create a 6-digit PIN as a fallback before enabling biometrics.',
          confirmSubtitle: 'Re-enter your fallback 6-digit PIN.',
        );
      }
      if (!hasPin || !mounted) return;
      final outcome = await widget.controller.authenticateBiometrics(
        enabling: true,
        title: 'Enable biometric unlock',
        subtitle: 'Verify fingerprint or face unlock for TrackX',
      );
      if (!mounted) return;
      if (outcome == BiometricPromptOutcome.succeeded) return;
      setState(() {
        _message = switch (outcome) {
          BiometricPromptOutcome.cancelled =>
            'Biometric setup was skipped. Your 6-digit PIN lock is active, and you can enable biometrics later in Settings.',
          BiometricPromptOutcome.noneEnrolled =>
            'No fingerprint or face unlock is enrolled in device Settings. Your 6-digit PIN lock is active.',
          BiometricPromptOutcome.lockedOut =>
            'Biometrics are temporarily locked by the device. Your 6-digit PIN lock is active.',
          _ =>
            'Biometrics couldn’t be enabled right now. Your 6-digit PIN lock is active.',
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _skip() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.controller.skipFirstTimeSetup();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = TrackXColors.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final state = widget.controller.state;
        final showBiometricsOption = state.supported;

        return Scaffold(
          backgroundColor: colors.background,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: const EdgeInsets.all(TrackXSpace.gutter),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight - 40,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                shape: BoxShape.circle,
                              ),
                              child: const Center(child: TrackXLogo(size: 40)),
                            ),
                          ),
                          const SizedBox(height: TrackXSpace.l),
                          Text(
                            'Secure your finances',
                            style: theme.textTheme.headlineMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: TrackXSpace.s),
                          Text(
                            'Add an extra layer of protection to keep your financial information private.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: TrackXSpace.xl),
                          FinancePanel(
                            padding: EdgeInsets.zero,
                            child: Column(
                              children: [
                                ListTile(
                                  leading: Icon(
                                    Icons.pin_outlined,
                                    color: theme.colorScheme.primary,
                                  ),
                                  title: const Text('Set up PIN'),
                                  subtitle: const Text(
                                    'Create a six-digit application PIN.',
                                  ),
                                  trailing: const Icon(Icons.chevron_right),
                                  enabled: !_busy,
                                  onTap: _setupPin,
                                ),
                                if (showBiometricsOption) ...[
                                  const Divider(height: 1),
                                  ListTile(
                                    leading: Icon(
                                      Icons.fingerprint_rounded,
                                      color: state.enrolled
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme.onSurfaceVariant,
                                    ),
                                    title: const Text('Enable biometrics'),
                                    subtitle: Text(
                                      state.enrolled
                                          ? 'Unlock TrackX using supported fingerprint or secure facial authentication.'
                                          : 'Requires enrolled fingerprint or face unlock in device Settings.',
                                    ),
                                    trailing: const Icon(Icons.chevron_right),
                                    enabled: !_busy && state.enrolled,
                                    onTap: state.enrolled
                                        ? _enableBiometrics
                                        : null,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (_message case final message?) ...[
                            const SizedBox(height: TrackXSpace.m),
                            FinancePanel(
                              child: Text(
                                message,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: TrackXSpace.l),
                          TextButton(
                            onPressed: _busy ? null : _skip,
                            child: const Text('Skip for now'),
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
