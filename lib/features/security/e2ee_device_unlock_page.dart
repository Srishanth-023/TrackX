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
    this.onAuthorizePassphrase,
    this.allowPassphrase = false,
    this.email,
    this.isInterruptedMigration = false,
  });

  final Future<void> Function(String recoveryKey, String deviceLabel)
  onAuthorize;
  final Future<void> Function(String passphrase, String deviceLabel)?
  onAuthorizePassphrase;
  final bool allowPassphrase;
  final Future<void> Function() onSignOut;
  final String? email;
  final bool isInterruptedMigration;

  @override
  State<E2eeDeviceUnlockPage> createState() => _E2eeDeviceUnlockPageState();
}

class _E2eeDeviceUnlockPageState extends State<E2eeDeviceUnlockPage> {
  final _keyController = TextEditingController();
  final _passphraseController = TextEditingController();
  final _deviceController = TextEditingController(text: 'Android phone');
  bool _usePassphrase = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _keyController.dispose();
    _passphraseController.dispose();
    _deviceController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final usePassphrase =
        widget.allowPassphrase &&
        widget.onAuthorizePassphrase != null &&
        _usePassphrase;
    final rawPassphrase = _passphraseController.text;
    final rawKey = _keyController.text.trim();

    if (usePassphrase) {
      if (rawPassphrase.trim().isEmpty) {
        setState(() => _error = 'Enter your recovery passphrase.');
        return;
      }
    } else {
      try {
        final entropy = RecoveryKeyCodec.decode(rawKey);
        zeroBytes(entropy);
      } on E2eeFailure catch (failure) {
        setState(() => _error = failure.message);
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (usePassphrase) {
        await widget.onAuthorizePassphrase!(
          rawPassphrase,
          _deviceController.text.trim(),
        );
      } else {
        await widget.onAuthorize(rawKey, _deviceController.text.trim());
      }
    } on E2eeFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Exception {
      if (mounted) {
        setState(
          () => _error =
              'TrackX could not unlock your encrypted data. Check your recovery credentials and connection.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final showPassphraseOption =
        widget.allowPassphrase && widget.onAuthorizePassphrase != null;
    return OnboardingScaffold(
      title: widget.isInterruptedMigration
          ? 'Resume account encryption'
          : 'Authorize this device',
      description: widget.isInterruptedMigration
          ? 'Enter your recovery credentials to resume encrypting your account.'
          : 'Signing in with email and password alone cannot decrypt your financial records on a new device.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FinanceBanner(
            icon: Icons.key_outlined,
            color: colors.primary,
            child: Text(
              widget.email != null
                  ? 'Account: ${widget.email}\n${showPassphraseOption && _usePassphrase ? 'Enter the recovery passphrase configured for this account.' : 'Enter the 14-group recovery key from your offline Recovery Kit.'}'
                  : (showPassphraseOption && _usePassphrase
                        ? 'Enter the recovery passphrase configured for this account.'
                        : 'Enter the 14-group recovery key from your offline Recovery Kit.'),
            ),
          ),
          if (showPassphraseOption) ...[
            const SizedBox(height: TrackXSpace.m),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Recovery key')),
                ButtonSegment(value: true, label: Text('Passphrase')),
              ],
              selected: {_usePassphrase},
              onSelectionChanged: _busy
                  ? null
                  : (values) => setState(() {
                      _usePassphrase = values.first;
                      _error = null;
                    }),
            ),
          ],
          const SizedBox(height: TrackXSpace.l),
          if (showPassphraseOption && _usePassphrase)
            TextFormField(
              controller: _passphraseController,
              enabled: !_busy,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Recovery passphrase',
                hintText: 'Enter your recovery passphrase',
              ),
            )
          else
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
