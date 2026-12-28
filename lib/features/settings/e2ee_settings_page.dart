import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../core/e2ee/e2ee_crypto.dart';
import '../../core/e2ee/e2ee_session.dart';
import '../../core/reporting_time.dart';
import '../../data/e2ee_migration.dart';
import '../../data/firebase_e2ee_repository.dart';
import '../onboarding/auth_session.dart';
import '../security/app_security.dart';
import '../security/e2ee_onboarding_page.dart';
import '../security/pin_flow_page.dart';

class E2eeSettingsPage extends StatefulWidget {
  const E2eeSettingsPage({
    super.key,
    required this.uid,
    required this.email,
    required this.e2eeRepository,
    required this.session,
    this.migrationCoordinator,
    this.security,
    this.authSessions,
    this.onSignOut,
    this.onEncryptionChanged,
  });

  final String uid;
  final String? email;
  final FirebaseE2eeRepository e2eeRepository;
  final E2eeSessionController session;
  final E2eeMigrationCoordinator? migrationCoordinator;
  final AppSecurityController? security;
  final AuthSessionRepository? authSessions;
  final Future<void> Function()? onSignOut;
  final VoidCallback? onEncryptionChanged;

  @override
  State<E2eeSettingsPage> createState() => _E2eeSettingsPageState();
}

class _E2eeSettingsPageState extends State<E2eeSettingsPage> {
  E2eeAccountStatus? _status;
  List<AuthorizedDeviceInfo> _devices = const [];
  bool _loading = true;
  bool _busy = false;
  E2eeMigrationProgress? _migrationProgress;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final status = await widget.e2eeRepository.inspectStatus();
      final devices = status.isEncrypted && widget.session.isUnlocked
          ? await widget.e2eeRepository.fetchAuthorizedDevices()
          : const <AuthorizedDeviceInfo>[];
      if (!mounted) return;
      setState(() {
        _status = status;
        _devices = devices;
        _loading = false;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
        _loading = false;
      });
    }
  }

  Future<bool> _verifyLocalSecurity(String subtitle) async {
    final security = widget.security;
    if (security == null || !security.state.appLockEnabled) return true;
    return showVerifyExistingAuth(
      context,
      controller: security,
      sessions: widget.authSessions,
      email: widget.email,
      onSignOut: widget.onSignOut,
      title: 'Confirm identity',
      subtitle: subtitle,
    );
  }

  Future<void> _startOrResumeMigration() async {
    final migrator = widget.migrationCoordinator;
    if (migrator == null || _busy) return;
    final verified = await _verifyLocalSecurity(
      'Confirm identity before encrypting this account.',
    );
    if (!verified || !mounted) return;

    if (_status?.mode == AccountEncryptionMode.legacyPlaintext) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (routeCtx) => E2eeOnboardingPage(
            uid: widget.uid,
            email: widget.email,
            title: 'Enable End-to-End Encryption',
            subtitle:
                'Generate your recovery key and encrypt all existing balances, transactions, debts, categories, and reminders.',
            confirmButtonLabel: 'Encrypt account now',
            onCancel: () => Navigator.of(routeCtx).pop(),
            onComplete: (result) async {
              Navigator.of(routeCtx).pop();
              await _executeMigration(result.recoveryEntropy);
            },
          ),
        ),
      );
      return;
    }

    await _executeMigration(null);
  }

  Future<void> _executeMigration(dynamic entropy) async {
    final migrator = widget.migrationCoordinator;
    if (migrator == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _migrationProgress = const E2eeMigrationProgress(
        stage: MigrationStage.locking,
        migratedDocs: 0,
        detail: 'Preparing encrypted migration…',
      );
    });
    try {
      await migrator.migrateAccount(
        recoveryEntropy: entropy,
        onProgress: (progress) {
          if (mounted) setState(() => _migrationProgress = progress);
        },
      );
      widget.onEncryptionChanged?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'End-to-End Encryption is now active for this account.',
            ),
          ),
        );
      }
      await _load();
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _migrationProgress = null;
        });
      }
    }
  }

  Future<void> _regenerateRecoveryKey() async {
    if (_busy) return;
    final verified = await _verifyLocalSecurity(
      'Confirm identity before generating a new recovery key.',
    );
    if (!verified || !mounted) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeCtx) => E2eeOnboardingPage(
          uid: widget.uid,
          email: widget.email,
          title: 'Rotate recovery key',
          subtitle:
              'Your previous recovery key will permanently stop working once this new key is confirmed.',
          confirmButtonLabel: 'Replace recovery key',
          onCancel: () => Navigator.of(routeCtx).pop(),
          onComplete: (result) async {
            await widget.e2eeRepository.regenerateRecoveryKey(
              result.formattedRecoveryKey,
            );
            if (routeCtx.mounted) Navigator.of(routeCtx).pop();
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Recovery key updated. Old recovery keys can no longer unlock this account.',
                  ),
                ),
              );
              await _load();
            }
          },
        ),
      ),
    );
  }

  Future<void> _revokeDevice(AuthorizedDeviceInfo device) async {
    if (_busy) return;
    final verified = await _verifyLocalSecurity(
      'Confirm identity to revoke "${device.label}" and rotate encryption keys.',
    );
    if (!verified || !mounted) return;

    final keyCtrl = TextEditingController();
    final confirmedKey = await showFinanceSheet<String>(
      context: context,
      builder: (sheetCtx) => FinanceSheet(
        title: 'Revoke ${device.label}?',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'TrackX will mark this device revoked and rotate your Master Encryption Key (MEK) so future records and rotated envelopes cannot be decrypted by it.\n\nImportant: Revoking a device cannot erase encryption keys or plaintext copies that the device already obtained while trusted.',
            ),
            const SizedBox(height: TrackXSpace.m),
            TextFormField(
              controller: keyCtrl,
              maxLines: 2,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Confirm with your recovery key',
                hintText: '14-group recovery key',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(sheetCtx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(sheetCtx).pop(keyCtrl.text.trim()),
            child: const Text('Revoke & rotate key'),
          ),
        ],
      ),
    );
    keyCtrl.dispose();
    if (confirmedKey == null || confirmedKey.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      final newEpoch = await widget.e2eeRepository.revokeDeviceAndRotateKey(
        targetDeviceId: device.deviceId,
        formattedRecoveryKey: confirmedKey,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${device.label} revoked. Active encryption rotated to key v$newEpoch.',
          ),
        ),
      );
      await _load();
    } on E2eeFailure catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(failure.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final status = _status;
    final currentDeviceId = widget.session.keyring?.deviceId;

    return Scaffold(
      appBar: AppBar(title: const Text('End-to-End Encryption')),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(TrackXSpace.gutter),
                children: [
                  if (_error != null) ...[
                    FinanceBanner(
                      icon: Icons.error_outline,
                      color: colors.error,
                      child: Text(_error!),
                    ),
                    const SizedBox(height: TrackXSpace.l),
                  ],
                  if (_migrationProgress case final progress?) ...[
                    FinancePanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            progress.stage.label,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: TrackXSpace.s),
                          const LinearProgressIndicator(),
                          const SizedBox(height: TrackXSpace.s),
                          Text(progress.detail),
                        ],
                      ),
                    ),
                    const SizedBox(height: TrackXSpace.l),
                  ],
                  FinancePanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              status?.mode ==
                                      AccountEncryptionMode.encryptedActive
                                  ? Icons.enhanced_encryption_outlined
                                  : Icons.lock_open_outlined,
                              color:
                                  status?.mode ==
                                      AccountEncryptionMode.encryptedActive
                                  ? colors.primary
                                  : colors.tertiary,
                            ),
                            const SizedBox(width: TrackXSpace.s),
                            Expanded(
                              child: Text(switch (status?.mode) {
                                AccountEncryptionMode.encryptedActive =>
                                  'Active · AES-256-GCM (Key v${status?.activeKeyVersion ?? 1})',
                                AccountEncryptionMode.migrating =>
                                  'Encryption migration paused (${status?.migrationState ?? "in progress"})',
                                _ =>
                                  'Standard cloud storage (Not yet encrypted)',
                              }, style: Theme.of(context).textTheme.titleMedium),
                            ),
                          ],
                        ),
                        const SizedBox(height: TrackXSpace.s),
                        Text(
                          status?.mode == AccountEncryptionMode.encryptedActive
                              ? 'Your balances, wallets, transaction amounts, notes, categories, debts, reminders, and profile names are encrypted on your device before syncing to Firestore. TrackX administrators cannot decrypt them.'
                              : 'Upgrade this account to encrypt all existing and future financial data with a 256-bit key controlled only by you.',
                        ),
                        if (status?.mode !=
                                AccountEncryptionMode.encryptedActive &&
                            widget.migrationCoordinator != null) ...[
                          const SizedBox(height: TrackXSpace.m),
                          FilledButton.icon(
                            onPressed: _busy ? null : _startOrResumeMigration,
                            icon: const Icon(Icons.lock_outline),
                            label: Text(
                              status?.mode == AccountEncryptionMode.migrating
                                  ? 'Resume encryption migration'
                                  : 'Encrypt account data',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: TrackXSpace.l),
                  if (status?.mode ==
                      AccountEncryptionMode.encryptedActive) ...[
                    const FinanceHeading('Recovery key'),
                    const SizedBox(height: TrackXSpace.s),
                    FinancePanel(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          ListTile(
                            leading: const Icon(Icons.vpn_key_outlined),
                            title: const Text('Recovery key identifier'),
                            subtitle: Text(
                              status?.recoveryKeyId ?? 'Verified offline key',
                            ),
                          ),
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.autorenew_outlined),
                            title: const Text('Regenerate recovery key'),
                            subtitle: const Text(
                              'Re-wrap master keys under a new 256-bit recovery key and invalidate the previous one',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            enabled: !_busy && widget.session.isUnlocked,
                            onTap: _busy ? null : _regenerateRecoveryKey,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: TrackXSpace.l),
                    const FinanceHeading('Authorized devices'),
                    const SizedBox(height: TrackXSpace.s),
                    FinancePanel(
                      padding: EdgeInsets.zero,
                      child: _devices.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.all(TrackXSpace.l),
                              child: Text(
                                'No registered device entries found.',
                              ),
                            )
                          : Column(
                              children: [
                                for (final (idx, dev) in _devices.indexed) ...[
                                  if (idx > 0) const Divider(height: 1),
                                  ListTile(
                                    leading: Icon(
                                      dev.revoked
                                          ? Icons.phonelink_erase_outlined
                                          : Icons.smartphone_outlined,
                                      color: dev.revoked ? colors.error : null,
                                    ),
                                    title: Text(
                                      dev.deviceId == currentDeviceId
                                          ? '${dev.label} (This device)'
                                          : dev.label,
                                    ),
                                    subtitle: Text(
                                      dev.revoked
                                          ? 'Revoked · ${dev.revokedAt != null ? reportingDateLabel(dev.revokedAt!) : ""}'
                                          : 'Active · Key epoch v${dev.keyVersion}',
                                    ),
                                    trailing:
                                        !dev.revoked &&
                                            dev.deviceId != currentDeviceId
                                        ? TextButton(
                                            onPressed: _busy
                                                ? null
                                                : () => _revokeDevice(dev),
                                            child: const Text('Revoke'),
                                          )
                                        : null,
                                  ),
                                ],
                              ],
                            ),
                    ),
                    const SizedBox(height: TrackXSpace.l),
                  ],
                  const FinanceHeading('Key recovery & privacy disclosures'),
                  const SizedBox(height: TrackXSpace.s),
                  FinancePanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Text(
                          '• Zero-knowledge guarantee: TrackX cannot recover your encrypted financial data if you lose access to all authorized devices and your recovery information.\n'
                          '• What stays visible: Your Firebase Authentication email/UID, document counts, and coarse YYYYMM month buckets used for Spark-bounded paging remain readable by the server.\n'
                          '• Device revocation: Revoking a device rotates your active key for future records, but cannot remotely erase key material or plaintext copies that device already obtained.\n'
                          '• Exported files: Ordinary PDF, CSV, and JSON report exports are readable without your encryption key once saved outside TrackX.',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
