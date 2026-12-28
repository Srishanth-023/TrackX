import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../core/e2ee/e2ee_crypto.dart';
import '../onboarding/auth_landing.dart';
import '../onboarding/auth_widgets.dart';

/// Gate presented on a newly signed-in device when the account uses E2EE and
/// this device does not yet hold the user's unwrapped master keys in Keystore.
class E2eeDeviceUnlockPage extends StatefulWidget {
  const E2eeDeviceUnlockPage({
    super.key,
    required this.onAuthorize,
    required this.onSignOut,
    this.email,
    this.isInterruptedMigration = false,
  });

  final Future<void> Function(String recoveryKey, String deviceLabel)
  onAuthorize;
  final Future<void> Function() onSignOut;
  final String? email;
  final bool isInterruptedMigration;

  @override
  State<E2eeDeviceUnlockPage> createState() => _E2eeDeviceUnlockPageState();
}

class _E2eeDeviceUnlockPageState extends State<E2eeDeviceUnlockPage> {
  final _keyController = TextEditingController();
  final _deviceController = TextEditingController(text: 'Android phone');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _keyController.dispose();
    _deviceController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final rawKey = _keyController.text.trim();
    try {
      final entropy = RecoveryKeyCodec.decode(rawKey);
      zeroBytes(entropy);
    } on E2eeFailure catch (failure) {
      setState(() => _error = failure.message);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onAuthorize(rawKey, _deviceController.text.trim());
    } on E2eeFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Exception {
      if (mounted) {
        setState(
          () => _error =
              'TrackX could not unlock your encrypted data. Check your recovery key and connection.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return OnboardingScaffold(
      title: widget.isInterruptedMigration
          ? 'Resume account encryption'
          : 'Authorize this device',
      description: widget.isInterruptedMigration
          ? 'Enter your recovery key to resume encrypting your account.'
          : 'Signing in with email and password alone cannot decrypt your financial records on a new device.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FinanceBanner(
            icon: Icons.key_outlined,
            color: colors.primary,
            child: Text(
              widget.email != null
                  ? 'Account: ${widget.email}\nEnter the 14-group recovery key from your offline Recovery Kit.'
                  : 'Enter the 14-group recovery key from your offline Recovery Kit.',
            ),
          ),
          const SizedBox(height: TrackXSpace.l),
          TextFormField(
            controller: _keyController,
            enabled: !_busy,
            maxLines: 3,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: '256-bit recovery key',
              hintText: 'XXXX-XXXX-XXXX-… (14 groups)',
            ),
          ),
          const SizedBox(height: TrackXSpace.m),
          TextFormField(
            controller: _deviceController,
            enabled: !_busy,
            textCapitalization: TextCapitalization.words,
            maxLength: 40,
            decoration: const InputDecoration(
              labelText: 'Device name',
              hintText: 'e.g., Pixel Phone',
            ),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: TrackXSpace.m),
            AuthStatusBanner(kind: AuthBannerKind.error, message: error),
          ],
          const SizedBox(height: TrackXSpace.l),
          AuthPrimaryButton(
            label: widget.isInterruptedMigration
                ? 'Resume encryption'
                : 'Unlock encrypted data',
            loadingLabel: 'Unlocking…',
            busy: _busy,
            onPressed: _submit,
          ),
          const SizedBox(height: TrackXSpace.s),
          Center(
            child: TextButton(
              onPressed: _busy ? null : widget.onSignOut,
              child: const Text('Sign out'),
            ),
          ),
        ],
      ),
    );
  }
}
