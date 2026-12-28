import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../core/e2ee/e2ee_crypto.dart';
import '../../core/e2ee/e2ee_recovery_kit.dart';
import '../onboarding/auth_landing.dart';
import '../onboarding/auth_widgets.dart';

class E2eeOnboardingResult {
  const E2eeOnboardingResult({
    required this.recoveryEntropy,
    required this.formattedRecoveryKey,
  });

  final Uint8List recoveryEntropy;
  final String formattedRecoveryKey;
}

/// Interactive 2-step Recovery Key setup and segment verification flow used for
/// new encrypted accounts, opt-in legacy migration, and recovery key rotation.
class E2eeOnboardingPage extends StatefulWidget {
  const E2eeOnboardingPage({
    super.key,
    required this.uid,
    this.email,
    this.title = 'Secure your financial data',
    this.subtitle =
        'TrackX encrypts your balances, transactions, and notes on this device before syncing.',
    this.confirmButtonLabel = 'Activate encryption',
    required this.onComplete,
    this.onSignOut,
    this.onCancel,
    this.challengeIndicesOverride,
    this.entropyOverride,
  });

  final String uid;
  final String? email;
  final String title;
  final String subtitle;
  final String confirmButtonLabel;
  final Future<void> Function(E2eeOnboardingResult result) onComplete;
  final Future<void> Function()? onSignOut;
  final VoidCallback? onCancel;
  final List<int>? challengeIndicesOverride;
  final Uint8List? entropyOverride;

  @override
  State<E2eeOnboardingPage> createState() => _E2eeOnboardingPageState();
}

class _E2eeOnboardingPageState extends State<E2eeOnboardingPage> {
  static const _files = MethodChannel('trackx/financial-files');

  late final Uint8List _entropy = widget.entropyOverride != null
      ? Uint8List.fromList(widget.entropyOverride!)
      : RecoveryKeyCodec.generateEntropy();
  late final String _formattedKey = RecoveryKeyCodec.encode(_entropy);
  late final List<String> _groups = RecoveryKeyCodec.groups(_formattedKey);
  late final List<int> _challengeIndices = _pickChallenges();

  final List<TextEditingController> _controllers = List.generate(
    3,
    (_) => TextEditingController(),
  );
  int _step = 0;
  bool _acknowledged = false;
  bool _busy = false;
  bool _downloadingKit = false;
  bool _kitSaved = false;
  String? _error;

  List<int> _pickChallenges() {
    if (widget.challengeIndicesOverride != null &&
        widget.challengeIndicesOverride!.length == 3) {
      return List<int>.from(widget.challengeIndicesOverride!);
    }
    final rng = Random.secure();
    final picked = <int>{};
    while (picked.length < 3) {
      picked.add(rng.nextInt(RecoveryKeyCodec.groupCount));
    }
    final sorted = picked.toList()..sort();
    return sorted;
  }

  @override
  void dispose() {
    zeroBytes(_entropy);
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _copyKey() async {
    await Clipboard.setData(ClipboardData(text: _formattedKey));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(
            'Recovery key copied. Store it offline and clear your clipboard.',
          ),
        ),
      );
  }

  Future<void> _saveRecoveryKit() async {
    if (_downloadingKit || _busy) return;
    setState(() {
      _downloadingKit = true;
      _error = null;
    });
    try {
      final keyId = await E2eeCryptoEngine().deriveRecoveryKeyId(
        recoveryEntropy: _entropy,
        uid: widget.uid,
      );
      final assets = await loadRecoveryKitAssets(
        recoveryKeyFormatted: _formattedKey,
        recoveryKeyId: keyId,
        accountEmail: widget.email,
        uid: widget.uid,
      );
      final pdfBytes = await generateRecoveryKitPdf(assets);
      final chosen = await _files.invokeMethod<bool>('chooseDestination', {
        'format': 'pdf',
        'basename': 'recovery-kit',
      });
      if (chosen != true) return;
      final written = await _files.invokeMethod<bool>('writeSelected', {
        'bytes': pdfBytes,
      });
      if (written == true && mounted) {
        setState(() => _kitSaved = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Offline Recovery Kit PDF saved.')),
        );
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _error = error.message ?? 'Could not save Recovery Kit.',
        );
      }
    } on Exception {
      if (mounted) {
        setState(() => _error = 'Could not generate Recovery Kit PDF.');
      }
    } finally {
      if (mounted) setState(() => _downloadingKit = false);
    }
  }

  Future<void> _verifyAndComplete() async {
    if (_busy) return;
    for (var i = 0; i < 3; i++) {
      final expected = _groups[_challengeIndices[i]];
      String normalized;
      try {
        normalized = RecoveryKeyCodec.normalizeCompact(_controllers[i].text);
      } on E2eeFailure {
        setState(() {
          _error =
              'Group #${_challengeIndices[i] + 1} contains invalid characters.';
        });
        return;
      }
      if (normalized != expected) {
        setState(() {
          _error =
              'Group #${_challengeIndices[i] + 1} does not match your recovery key. Check and try again.';
        });
        return;
      }
    }
    if (!_acknowledged) {
      setState(() {
        _error = 'Confirm that you have safely saved your recovery key.';
      });
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    final copyEntropy = Uint8List.fromList(_entropy);
    try {
      await widget.onComplete(
        E2eeOnboardingResult(
          recoveryEntropy: copyEntropy,
          formattedRecoveryKey: _formattedKey,
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
        });
      }
    } finally {
      zeroBytes(copyEntropy);
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: !_busy && widget.onCancel != null,
      child: OnboardingScaffold(
        title: widget.title,
        description: widget.subtitle,
        child: _step == 0
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FinanceBanner(
                    icon: Icons.verified_user_outlined,
                    color: colors.primary,
                    child: const Text(
                      'Administrators and Firebase backups cannot decrypt your financial records. Password resets will not unlock encrypted data.',
                    ),
                  ),
                  const SizedBox(height: TrackXSpace.m),
                  FinanceBanner(
                    icon: Icons.warning_amber_rounded,
                    color: colors.error,
                    child: const Text(
                      'TrackX cannot recover your encrypted financial data if you lose access to all authorized devices and your recovery information.',
                    ),
                  ),
                  const SizedBox(height: TrackXSpace.l),
                  Text(
                    'Your 256-bit recovery key (14 groups)',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: TrackXSpace.s),
                  FinancePanel(
                    child: Wrap(
                      spacing: TrackXSpace.s,
                      runSpacing: TrackXSpace.s,
                      children: [
                        for (var i = 0; i < _groups.length; i++)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${(i + 1).toString().padLeft(2, '0')}. ${_groups[i]}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: TrackXSpace.m),
                  Wrap(
                    spacing: TrackXSpace.s,
                    runSpacing: TrackXSpace.s,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _copyKey,
                        icon: const Icon(Icons.copy_outlined, size: 18),
                        label: const Text('Copy key'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _downloadingKit ? null : _saveRecoveryKit,
                        icon: const Icon(
                          Icons.picture_as_pdf_outlined,
                          size: 18,
                        ),
                        label: Text(
                          _kitSaved
                              ? 'Recovery Kit saved'
                              : _downloadingKit
                              ? 'Saving PDF…'
                              : 'Save Recovery Kit PDF',
                        ),
                      ),
                    ],
                  ),
                  if (_error case final error?) ...[
                    const SizedBox(height: TrackXSpace.m),
                    AuthStatusBanner(
                      kind: AuthBannerKind.error,
                      message: error,
                    ),
                  ],
                  const SizedBox(height: TrackXSpace.xl),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _error = null;
                            _step = 1;
                          }),
                    child: const Text('I saved my recovery key'),
                  ),
                  if (widget.onCancel != null) ...[
                    const SizedBox(height: TrackXSpace.s),
                    TextButton(
                      onPressed: _busy ? null : widget.onCancel,
                      child: const Text('Cancel'),
                    ),
                  ],
                  if (widget.onSignOut != null) ...[
                    const SizedBox(height: TrackXSpace.xs),
                    Center(
                      child: TextButton(
                        onPressed: _busy ? null : widget.onSignOut,
                        child: const Text('Sign out'),
                      ),
                    ),
                  ],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Verify your backup',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: TrackXSpace.xs),
                  Text(
                    'Enter the three requested 4-character groups from your recovery key to confirm it is saved accurately.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: TrackXSpace.l),
                  for (var i = 0; i < 3; i++) ...[
                    TextFormField(
                      controller: _controllers[i],
                      enabled: !_busy,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: 'Group #${_challengeIndices[i] + 1}',
                        hintText: '4 characters',
                      ),
                    ),
                    const SizedBox(height: TrackXSpace.m),
                  ],
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _acknowledged,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _acknowledged = v == true),
                    title: const Text(
                      'I stored my recovery key offline and understand TrackX cannot recover my financial data without it.',
                    ),
                  ),
                  if (_error case final error?) ...[
                    const SizedBox(height: TrackXSpace.m),
                    AuthStatusBanner(
                      kind: AuthBannerKind.error,
                      message: error,
                    ),
                  ],
                  const SizedBox(height: TrackXSpace.xl),
                  AuthPrimaryButton(
                    label: widget.confirmButtonLabel,
                    loadingLabel: 'Encrypting…',
                    busy: _busy,
                    onPressed: _verifyAndComplete,
                  ),
                  const SizedBox(height: TrackXSpace.s),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _error = null;
                            _step = 0;
                          }),
                    child: const Text('View recovery key again'),
                  ),
                ],
              ),
      ),
    );
  }
}
