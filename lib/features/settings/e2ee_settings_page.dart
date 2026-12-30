import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../core/e2ee/e2ee_cloud_recovery.dart';
import '../../core/e2ee/e2ee_crypto.dart';
import '../../core/e2ee/e2ee_recovery_kit.dart';
import '../../core/e2ee/e2ee_session.dart';
import '../../core/reporting_time.dart';
import '../../data/e2ee_migration.dart';
import '../../data/firebase_e2ee_repository.dart';
import '../onboarding/auth_session.dart';
import '../security/app_security.dart';
import '../security/e2ee_onboarding_page.dart';
import '../security/pin_flow_page.dart';

/// Settings screen for TrackX Data Protection (encryption status, recovery
/// key & optional Argon2id passphrase options, and authorized device control).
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
  CloudRecoveryAvailability? _cloudAvailability;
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
      final availability = await widget.e2eeRepository
          .checkCloudBackupAvailability();
      final devices = status.isEncrypted && widget.session.isUnlocked
          ? await widget.e2eeRepository.fetchAuthorizedDevices()
          : const <AuthorizedDeviceInfo>[];
      if (!mounted) return;
      setState(() {
        _status = status;
        _cloudAvailability = availability;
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

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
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

  Future<void> _stageBlockStoreBackup() async {
    final key = widget.session.pendingRecoveryKey;
    final keyId = _status?.recoveryKeyId;
    final activeVersion =
        _status?.activeKeyVersion ?? widget.session.keyring?.activeKeyVersion;
    if (_busy || key == null || keyId == null || activeVersion == null) return;
    setState(() => _busy = true);
    try {
      final res = await widget.e2eeRepository.syncCloudRecoveryBackup(
        recoveryKey: key,
        recoveryKeyId: keyId,
        activeKeyVersion: activeVersion,
      );
      if (res.saved) {
        _showSnack(
          'Block Store backup staged on this device. Cloud sync is managed asynchronously by Play Services; keep an offline backup too.',
        );
      } else {
        _showSnack(
          res.capability == CloudRecoveryCapability.e2eeUnavailable
              ? 'Set a device screen lock (PIN, pattern, or password) to enable Block Store E2EE backup.'
              : 'Google Play Services Block Store backup is unavailable on this device.',
        );
      }
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
            title: 'Protect your existing history',
            subtitle: 'Verify your recovery key before TrackX encrypts your existing balances, transactions, debts, categories, and reminders.',
            confirmButtonLabel: 'Save & encrypt account',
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

  Future<void> _executeMigration(Uint8List? entropy) async {
    final migrator = widget.migrationCoordinator;
    if (migrator == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _migrationProgress = const E2eeMigrationProgress(
        stage: MigrationStage.locking,
        migratedDocs: 0,
        detail: 'Preparing automatic account encryption…',
      );
    });
    try {
      await migrator.migrateAccount(
        recoveryEntropy: entropy,
        onProgress: (progress) {
          if (mounted) setState(() => _migrationProgress = progress);
        },
      );
      await widget.session.markRecoveryBackedUp(clearLocalRecoveryCopy: true);
      widget.onEncryptionChanged?.call();
      _showSnack('Automatic data protection is now active.');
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

  Future<void> _viewOrSavePendingRecoveryKey() async {
    final key = widget.session.pendingRecoveryKey;
    if (_busy || key == null) return;
    final verified = await _verifyLocalSecurity(
      'Confirm identity before viewing your recovery key.',
    );
    if (!verified || !mounted) return;

    final groups = RecoveryKeyCodec.groups(key);
    final action = await showFinanceSheet<String>(
      context: context,
      builder: (sheetCtx) => FinanceSheet(
        title: 'Your 256-bit recovery key',
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Store this key safely offline. TrackX cannot recover your encrypted financial data without an authorized device or recovery backup.',
            ),
            const SizedBox(height: TrackXSpace.m),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < groups.length; i++)
                  Chip(
                    label: Text(
                      '${(i + 1).toString().padLeft(2, '0')}. ${groups[i]}',
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: key));
              _showSnack('Recovery key copied to clipboard.');
            },
            icon: const Icon(Icons.copy_outlined, size: 18),
            label: const Text('Copy'),
          ),
          TextButton.icon(
            onPressed: () => Navigator.of(sheetCtx).pop('pdf'),
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
            label: const Text('Save PDF'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(sheetCtx).pop('saved'),
            child: const Text('I saved it offline'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'pdf') {
      await _savePendingRecoveryKitPdf(key);
    } else if (action == 'saved') {
      await widget.session.markRecoveryBackedUp(clearLocalRecoveryCopy: true);
      widget.onEncryptionChanged?.call();
      _showSnack('Recovery backup confirmed.');
      setState(() {});
    }
  }

  Future<void> _savePendingRecoveryKitPdf(String key) async {
    setState(() => _busy = true);
    try {
      final written = await saveRecoveryKitPdfToDevice(
        uid: widget.uid,
        email: widget.email,
        formattedKey: key,
      );
      if (!mounted) return;
      if (written) {
        await widget.session.markRecoveryBackedUp(clearLocalRecoveryCopy: true);
        widget.onEncryptionChanged?.call();
        _showSnack('Recovery Kit PDF saved offline.');
        setState(() {});
      }
    } on PlatformException catch (error) {
      _showSnack(error.message ?? 'Could not save Recovery Kit PDF.');
    } on Exception {
      _showSnack('Could not generate Recovery Kit PDF.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _regenerateRecoveryKey() async {
    if (_busy) return;
    final verified = await _verifyLocalSecurity(
      'Confirm identity before creating a new recovery key.',
    );
    if (!verified || !mounted) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeCtx) => E2eeOnboardingPage(
          uid: widget.uid,
          email: widget.email,
          title: 'Replace recovery key',
          subtitle: 'Your previous recovery key will permanently stop working once this new key is confirmed.',
          confirmButtonLabel: 'Replace recovery key',
          onCancel: () => Navigator.of(routeCtx).pop(),
          onComplete: (result) async {
            await widget.e2eeRepository.regenerateRecoveryKey(
              result.formattedRecoveryKey,
            );
            widget.onEncryptionChanged?.call();
            if (routeCtx.mounted) Navigator.of(routeCtx).pop();
            _showSnack(
              'Recovery key updated. Old recovery keys can no longer unlock this account.',
            );
            await _load();
          },
        ),
      ),
    );
  }

  Future<void> _configurePassphrase() async {
    if (_busy) return;
    final verified = await _verifyLocalSecurity(
      'Confirm identity before configuring your recovery passphrase.',
    );
    if (!verified || !mounted) return;

    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? sheetError;

    final chosen = await showFinanceSheet<String>(
      context: context,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) => FinanceSheet(
          title: _status?.hasPassphraseRecovery == true
              ? 'Update recovery passphrase'
              : 'Set recovery passphrase',
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Add an optional passphrase (at least ${PassphraseKdfParams.minPassphraseLength} characters) to authorize new devices alongside your 256-bit recovery key.\n\nImportant: Choose a strong, unique passphrase. Weak passphrases can be guessed offline if encrypted key metadata is exposed.',
              ),
              const SizedBox(height: TrackXSpace.m),
              TextField(
                controller: passCtrl,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Recovery passphrase',
                  hintText: 'At least 12 characters',
                ),
              ),
              const SizedBox(height: TrackXSpace.m),
              TextField(
                controller: confirmCtrl,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Confirm passphrase',
                ),
              ),
              if (sheetError != null) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  sheetError!,
                  style: TextStyle(
                    color: Theme.of(sheetCtx).colorScheme.error,
                    fontSize: 13,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(sheetCtx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final first = passCtrl.text;
                final second = confirmCtrl.text;
                if (first.trim().length <
                    PassphraseKdfParams.minPassphraseLength) {
                  setSheetState(
                    () => sheetError =
                        'Use at least ${PassphraseKdfParams.minPassphraseLength} characters.',
                  );
                  return;
                }
                if (first != second) {
                  setSheetState(() => sheetError = 'Passphrases do not match.');
                  return;
                }
                Navigator.of(sheetCtx).pop(first);
              },
              child: const Text('Save passphrase'),
            ),
          ],
        ),
      ),
    );
    passCtrl.dispose();
    confirmCtrl.dispose();
    if (chosen == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.e2eeRepository.configureRecoveryPassphrase(chosen);
      widget.onEncryptionChanged?.call();
      _showSnack('Recovery passphrase saved.');
      await _load();
    } on E2eeFailure catch (failure) {
      _showSnack(failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removePassphrase() async {
    if (_busy) return;
    final verified = await _verifyLocalSecurity(
      'Confirm identity before removing your recovery passphrase.',
    );
    if (!verified || !mounted) return;

    final confirmed = await showFinanceSheet<bool>(
      context: context,
      builder: (sheetCtx) => FinanceSheet(
        title: 'Remove recovery passphrase?',
        body: const Text(
          'Your 256-bit recovery key will still work for new-device recovery. Ensure you have saved your recovery key offline before removing your passphrase.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(sheetCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(sheetCtx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.e2eeRepository.removeRecoveryPassphrase();
      widget.onEncryptionChanged?.call();
      _showSnack('Recovery passphrase removed.');
      await _load();
    } on E2eeFailure catch (failure) {
      _showSnack(failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revokeDevice(AuthorizedDeviceInfo device) async {
    if (_busy) return;
    final verified = await _verifyLocalSecurity(
      'Confirm identity to revoke "${device.label}" and rotate encryption keys.',
    );
    if (!verified || !mounted) return;

    final keyCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final hasPass = _status?.hasPassphraseRecovery == true;
    final result = await showFinanceSheet<({String key, String pass})>(
      context: context,
      builder: (sheetCtx) => FinanceSheet(
        title: 'Revoke ${device.label}?',
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'TrackX will mark this device revoked and rotate your encryption key so future records cannot be decrypted by it.\n\nImportant: Revoking a device cannot erase keys or decrypted copies that device already obtained while authorized.',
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
            if (hasPass) ...[
              const SizedBox(height: TrackXSpace.m),
              TextFormField(
                controller: passCtrl,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Recovery passphrase (optional to keep)',
                  hintText: 'Leave blank to remove passphrase after rotation',
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(sheetCtx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(sheetCtx)
                    .pop((key: keyCtrl.text.trim(), pass: passCtrl.text)),
            child: const Text('Revoke & rotate key'),
          ),
        ],
      ),
    );
    keyCtrl.dispose();
    passCtrl.dispose();
    if (result == null || result.key.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.e2eeRepository.revokeDeviceAndRotateKey(
        targetDeviceId: device.deviceId,
        formattedRecoveryKey: result.key,
        recoveryPassphrase: result.pass.trim().isEmpty ? null : result.pass,
      );
      widget.onEncryptionChanged?.call();
      _showSnack('${device.label} revoked and encryption keys rotated.');
      await _load();
    } on E2eeFailure catch (failure) {
      _showSnack(failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final status = _status;
    final currentDeviceId = widget.session.keyring?.deviceId;
    final pendingKey = widget.session.pendingRecoveryKey;
    final hasPassphrase = status?.hasPassphraseRecovery == true;

    return Scaffold(
      appBar: AppBar(title: const Text('Data protection')),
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
                  const FinanceHeading('Encryption status'),
                  const SizedBox(height: TrackXSpace.s),
                  FinancePanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              status?.mode ==
                                      AccountEncryptionMode.encryptedActive
                                  ? Icons.verified_user_outlined
                                  : Icons.shield_outlined,
                              color:
                                  status?.mode ==
                                      AccountEncryptionMode.encryptedActive
                                  ? colors.primary
                                  : colors.tertiary,
                            ),
                            const SizedBox(width: TrackXSpace.s),
                            Expanded(
                              child: Text(
                                switch (status?.mode) {
                                  AccountEncryptionMode.encryptedActive =>
                                    'Protected automatically',
                                  AccountEncryptionMode.migrating =>
                                    'Automatic encryption paused',
                                  _ => 'Upgrade available for existing history',
                                },
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: TrackXSpace.s),
                        Text(
                          status?.mode == AccountEncryptionMode.encryptedActive
                              ? 'Your balances, wallets, transaction amounts, notes, categories, debts, reminders, and profile names are encrypted on your device before syncing to the cloud.'
                              : 'Set up and verify a recovery backup before TrackX automatically encrypts your existing financial records.',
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
                                  ? 'Resume encryption'
                                  : 'Set up recovery & encrypt',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: TrackXSpace.l),
                  if (status?.mode ==
                      AccountEncryptionMode.encryptedActive) ...[
                    const FinanceHeading('Recovery options'),
                    const SizedBox(height: TrackXSpace.s),
                    if (pendingKey != null) ...[
                      FinanceBanner(
                        icon: Icons.warning_amber_rounded,
                        color: colors.tertiary,
                        child: const Text(
                          'Save your recovery key or set a passphrase below. Losing this phone without a backup may permanently lock your encrypted financial data.',
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.s),
                    ],
                    FinancePanel(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          ListTile(
                            leading: Icon(
                              widget.session.cloudBackupStaged
                                  ? Icons.cloud_done_outlined
                                  : Icons.cloud_off_outlined,
                            ),
                            title: Text(
                              widget.session.cloudBackupStaged
                                  ? 'Block Store backup staged (cloud sync unverified)'
                                  : switch (_cloudAvailability?.capability) {
                                      CloudRecoveryCapability.supported =>
                                        'Automatic Block Store backup',
                                      CloudRecoveryCapability.e2eeUnavailable => 'Automatic backup requires a screen lock',
                                      _ => 'Automatic Block Store backup unavailable',
                                    },
                            ),
                            subtitle: Text(
                              widget.session.cloudBackupStaged
                                  ? 'Recovery key encrypted with screen-lock E2EE via Google Block Store. Play Services handles cloud sync asynchronously without an upload confirmation, so an offline backup is still recommended.'
                                  : switch (_cloudAvailability?.capability) {
                                      CloudRecoveryCapability.supported =>
                                        pendingKey != null
                                            ? 'Available on this device. Tap to stage an encrypted Block Store recovery copy.'
                                            : 'Available on this device when creating or replacing a recovery key.',
                                      CloudRecoveryCapability.e2eeUnavailable => 'Set an Android screen lock (PIN, pattern, or password) on Android 9+ to allow E2EE Block Store backup. Unencrypted cloud backup is never used.',
                                      _ => 'Google Play Services Block Store is unavailable on this device. Save an offline Recovery Kit or passphrase below.',
                                    },
                            ),
                            trailing:
                                !widget.session.cloudBackupStaged &&
                                    _cloudAvailability?.e2eeAvailable == true &&
                                    pendingKey != null
                                ? const Icon(Icons.chevron_right)
                                : null,
                            enabled:
                                !_busy &&
                                !widget.session.cloudBackupStaged &&
                                _cloudAvailability?.e2eeAvailable == true &&
                                pendingKey != null,
                            onTap:
                                _busy ||
                                    widget.session.cloudBackupStaged ||
                                    _cloudAvailability?.e2eeAvailable != true ||
                                    pendingKey == null
                                ? null
                                : _stageBlockStoreBackup,
                          ),
                          const Divider(height: 1),
                          if (pendingKey != null) ...[
                            ListTile(
                              leading: const Icon(Icons.vpn_key_outlined),
                              title: const Text('Back up 256-bit recovery key'),
                              subtitle: const Text(
                                'View key, save offline Recovery Kit PDF, or confirm saved',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              enabled: !_busy,
                              onTap: _busy
                                  ? null
                                  : _viewOrSavePendingRecoveryKey,
                            ),
                            const Divider(height: 1),
                          ] else ...[
                            ListTile(
                              leading: const Icon(Icons.vpn_key_outlined),
                              title: const Text('Primary recovery key'),
                              subtitle: const Text(
                                'Verified offline · Required when signing in on a new device without a passphrase',
                              ),
                            ),
                            const Divider(height: 1),
                          ],
                          ListTile(
                            leading: const Icon(Icons.autorenew_outlined),
                            title: const Text('Replace recovery key'),
                            subtitle: const Text(
                              'Generate a new 256-bit recovery key and invalidate previous keys',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            enabled: !_busy && widget.session.isUnlocked,
                            onTap: _busy ? null : _regenerateRecoveryKey,
                          ),
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.password_outlined),
                            title: Text(
                              hasPassphrase
                                  ? 'Recovery passphrase active'
                                  : 'Set recovery passphrase (optional)',
                            ),
                            subtitle: Text(
                              hasPassphrase
                                  ? 'Works on new devices alongside your 256-bit recovery key'
                                  : 'Create a strong 12+ character passphrase for new-device recovery',
                            ),
                            trailing: hasPassphrase
                                ? TextButton(
                                    onPressed: _busy ? null : _removePassphrase,
                                    child: const Text('Remove'),
                                  )
                                : const Icon(Icons.chevron_right),
                            enabled: !_busy && widget.session.isUnlocked,
                            onTap: _busy ? null : _configurePassphrase,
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
                                          ? 'Revoked${dev.revokedAt != null ? ' · ${reportingDateLabel(dev.revokedAt!)}' : ''}'
                                          : 'Authorized device',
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
                  const FinanceHeading('Privacy & recovery guarantees'),
                  const SizedBox(height: TrackXSpace.s),
                  FinancePanel(
                    child: const Text(
                      '• Zero-knowledge storage: TrackX cannot recover your encrypted financial data if you lose access to all authorized devices and your recovery credentials.\n'
                      '• Password reset: Resetting your Firebase login password only updates sign-in access and never resets or unlocks encryption keys.\n'
                      '• Sync metadata: Your account UID/email, document counts, and coarse YYYYMM month buckets used for Spark-bounded paging remain readable to the server.\n'
                      '• Device revocation: Revoking a device rotates future keys, but cannot remotely erase keys or copies that device already obtained.\n'
                      '• Exports: Ordinary PDF, CSV, and JSON report exports are readable without your recovery key once saved outside TrackX.',
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
