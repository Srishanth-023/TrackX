import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/trackx_theme.dart';
import '../../core/e2ee/e2ee_crypto.dart';
import '../../core/e2ee/e2ee_session.dart';
import '../../core/firestore_requests.dart';
import '../../data/e2ee_migration.dart';
import '../../data/firebase_e2ee_repository.dart';
import '../home/home_view_model.dart';
import '../security/e2ee_device_unlock_page.dart';
import 'account_setup.dart';
import 'auth_landing.dart';
import 'auth_session.dart';
import 'auth_widgets.dart';
import 'startup_progress.dart';

class SessionGate extends StatefulWidget {
  const SessionGate({
    super.key,
    required this.repository,
    required this.accounts,
    required this.home,
    this.signInHelp,
    this.onDeviceSettings,
    this.resetMockPassword,
    this.onSessionChanged,
    this.hasPendingDeletion,
    this.deletionRecoveryBuilder,
    this.e2ee,
    this.e2eeScope,
    this.e2eeFor,
    this.e2eeMigrationFor,
    this.initializeEncryptedAccount,
  });

  final AuthSessionRepository repository;
  final AccountSetupRepository accounts;
  final Widget Function(AuthSession session, HomeViewModel home) home;
  final String? signInHelp;
  final Future<void> Function(String, String)? resetMockPassword;
  final VoidCallback? onDeviceSettings;
  final ValueChanged<String?>? onSessionChanged;
  final Future<bool> Function(String uid)? hasPendingDeletion;
  final Widget Function(AuthSession session, Future<void> Function() signOut)?
  deletionRecoveryBuilder;
  final E2eeSessionController? e2ee;
  final String? e2eeScope;
  final FirebaseE2eeRepository Function(String uid)? e2eeFor;
  final E2eeMigrationCoordinator Function(String uid)? e2eeMigrationFor;
  final EncryptedAccountInitializer? initializeEncryptedAccount;

  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  late Stream<AuthSession> _session = widget.repository.watch();
  String? _lastUid;
  bool _reportedUid = false;
  bool _creatingAccount = false;
  ({String uid, ProfileDraft draft})? _unfinishedProfile;

  bool get _e2eeOnboardingActive =>
      widget.e2ee != null &&
      widget.e2eeFor != null &&
      widget.initializeEncryptedAccount != null;

  Future<void> _register(
    String email,
    String password,
    ProfileDraft draft,
  ) async {
    setState(() => _creatingAccount = true);
    try {
      final uid = await widget.repository.createAccount(email, password);
      _unfinishedProfile = (uid: uid, draft: draft);
      if (!_e2eeOnboardingActive) {
        await widget.accounts.initialize(uid, draft);
        _unfinishedProfile = null;
      }
    } finally {
      if (mounted) setState(() => _creatingAccount = false);
    }
  }

  @override
  void didUpdateWidget(covariant SessionGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _session = widget.repository.watch();
      _unfinishedProfile = null;
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<AuthSession>(
    stream: _session,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const StartupProgress(message: 'Restoring your session');
      }

      final session = snapshot.data;
      if (session == null || snapshot.connectionState == ConnectionState.done) {
        return _SessionScreen(
          message: 'TrackX couldn’t check your session.',
          onDeviceSettings: widget.onDeviceSettings,
          onRetry: () {
            final session = widget.repository.watch();
            setState(() {
              _session = session;
            });
          },
        );
      }

      final uid = session.uid;
      if (!_reportedUid || _lastUid != uid) {
        _reportedUid = true;
        _lastUid = uid;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _lastUid == uid) widget.onSessionChanged?.call(uid);
        });
      }
      if (uid == null) {
        return AuthLanding(
          signIn: widget.repository.signIn,
          register: _register,
          resetPassword: widget.repository.sendPasswordReset,
          resetMockPassword: widget.resetMockPassword,
          connectionHelp: widget.signInHelp,
        );
      }
      if (_creatingAccount) {
        return const StartupProgress(message: 'Setting up your account');
      }
      final unfinished = _unfinishedProfile;
      return _AccountGate(
        key: ValueKey(uid),
        uid: uid,
        email: session.email,
        accounts: widget.accounts,
        signOut: widget.repository.signOut,
        home: (home) => widget.home(session, home),
        hasPendingDeletion: widget.hasPendingDeletion,
        deletionRecoveryBuilder: widget.deletionRecoveryBuilder == null
            ? null
            : () => widget.deletionRecoveryBuilder!(
                session,
                widget.repository.signOut,
              ),
        onDeviceSettings: widget.onDeviceSettings,
        initialDraft: unfinished?.uid == uid ? unfinished?.draft : null,
        e2ee: widget.e2ee,
        e2eeScope: widget.e2eeScope ?? 'app',
        e2eeRepository: widget.e2eeFor?.call(uid),
        migrationCoordinator: widget.e2eeMigrationFor?.call(uid),
        initializeEncryptedAccount: widget.initializeEncryptedAccount,
      );
    },
  );
}

enum _GateStage { ready, needsProfile, needsDeviceUnlock, deleting }

class _GateStatus {
  const _GateStatus({
    required this.stage,
    this.interruptedMigration = false,
    this.allowPassphrase = false,
  });

  final _GateStage stage;
  final bool interruptedMigration;
  final bool allowPassphrase;
}

class _AccountGate extends StatefulWidget {
  const _AccountGate({
    super.key,
    required this.uid,
    this.email,
    required this.accounts,
    required this.signOut,
    required this.home,
    this.hasPendingDeletion,
    this.deletionRecoveryBuilder,
    this.initialDraft,
    this.onDeviceSettings,
    this.e2ee,
    required this.e2eeScope,
    this.e2eeRepository,
    this.migrationCoordinator,
    this.initializeEncryptedAccount,
  });

  final String uid;
  final String? email;
  final AccountSetupRepository accounts;
  final Future<void> Function() signOut;
  final Widget Function(HomeViewModel home) home;
  final Future<bool> Function(String uid)? hasPendingDeletion;
  final Widget Function()? deletionRecoveryBuilder;
  final ProfileDraft? initialDraft;
  final VoidCallback? onDeviceSettings;
  final E2eeSessionController? e2ee;
  final String e2eeScope;
  final FirebaseE2eeRepository? e2eeRepository;
  final E2eeMigrationCoordinator? migrationCoordinator;
  final EncryptedAccountInitializer? initializeEncryptedAccount;

  @override
  State<_AccountGate> createState() => _AccountGateState();
}

class _AccountGateState extends State<_AccountGate> {
  late Future<_GateStatus> _ready = _loadGate();
  late final HomeViewModel _home = widget.accounts.homeFor(widget.uid);
  ProfileDraft? _stagedDraft;

  Future<_GateStatus> _loadGate() async {
    final pending = await widget.hasPendingDeletion?.call(widget.uid) ?? false;
    if (pending) return const _GateStatus(stage: _GateStage.deleting);

    final e2ee = widget.e2ee;
    final repo = widget.e2eeRepository;
    final initialized = await widget.accounts.isInitialized(widget.uid);
    if (!initialized) {
      final draft = _stagedDraft ?? widget.initialDraft;
      if (e2ee != null &&
          repo != null &&
          widget.initializeEncryptedAccount != null) {
        if (draft == null) {
          return const _GateStatus(stage: _GateStage.needsProfile);
        }
        await _initializeTransparentEncryptedAccount(draft);
        return const _GateStatus(stage: _GateStage.ready);
      }
      return const _GateStatus(stage: _GateStage.needsProfile);
    }

    if (e2ee != null && repo != null) {
      final encStatus = await repo.inspectStatus();
      if (encStatus.isEncrypted) {
        await e2ee.bindAccount(widget.e2eeScope, widget.uid);
        if (!e2ee.isUnlocked) {
          await repo.tryAutoRecoverFromCloudBackup(
            deviceLabel: 'Restored Android device',
          );
        }
        if (e2ee.isUnlocked) {
          final deviceActive = await repo.verifyCurrentDeviceActive();
          if (!deviceActive) {
            await e2ee.eraseAccount(widget.e2eeScope, widget.uid);
            return _GateStatus(
              stage: _GateStage.needsDeviceUnlock,
              interruptedMigration:
                  encStatus.mode == AccountEncryptionMode.migrating,
              allowPassphrase: encStatus.hasPassphraseRecovery,
            );
          }
          if (encStatus.hasPassphraseRecovery != e2ee.passphraseConfigured) {
            await e2ee.setPassphraseConfigured(encStatus.hasPassphraseRecovery);
          }
          if (e2ee.pendingRecoveryKey != null &&
              !e2ee.cloudBackupStaged &&
              encStatus.recoveryKeyId != null) {
            await repo.syncCloudRecoveryBackup(
              recoveryKey: e2ee.pendingRecoveryKey!,
              recoveryKeyId: encStatus.recoveryKeyId!,
              activeKeyVersion:
                  encStatus.activeKeyVersion ?? e2ee.keyring!.activeKeyVersion,
            );
          } else {
            await repo.checkCloudBackupAvailability();
          }
          if (encStatus.mode == AccountEncryptionMode.migrating &&
              widget.migrationCoordinator != null) {
            await widget.migrationCoordinator!.migrateAccount();
          }
          return const _GateStatus(stage: _GateStage.ready);
        }
        await repo.checkCloudBackupAvailability();
        return _GateStatus(
          stage: _GateStage.needsDeviceUnlock,
          interruptedMigration:
              encStatus.mode == AccountEncryptionMode.migrating,
          allowPassphrase: encStatus.hasPassphraseRecovery,
        );
      }
    }

    return const _GateStatus(stage: _GateStage.ready);
  }

  Future<void> _initializeTransparentEncryptedAccount(
    ProfileDraft draft,
  ) async {
    final repo = widget.e2eeRepository!;
    final e2ee = widget.e2ee!;
    final prepared = await repo.prepareNewKeyMaterial();
    try {
      await widget.initializeEncryptedAccount!(
        widget.uid,
        draft,
        keyring: prepared.keyring,
        keyEnvelope: prepared.envelope,
        deviceLabel: 'Primary Android device',
      );
    } on Exception {
      prepared.keyring.dispose();
      rethrow;
    }
    await e2ee.bindAccount(widget.e2eeScope, widget.uid, unlock: false);
    await e2ee.saveUnlockedKeyring(
      widget.e2eeScope,
      widget.uid,
      prepared.keyring,
      recoveryBackedUp: false,
      pendingRecoveryKey: prepared.formattedRecoveryKey,
      passphraseConfigured: false,
      cloudBackupStaged: false,
    );
    await repo.syncCloudRecoveryBackup(
      recoveryKey: prepared.formattedRecoveryKey,
      recoveryKeyId: prepared.envelope.recoveryKeyId,
      activeKeyVersion: 1,
    );
  }

  Future<void> _finishLegacyOrTransparentProfile(ProfileDraft draft) async {
    if (widget.e2ee != null &&
        widget.e2eeRepository != null &&
        widget.initializeEncryptedAccount != null) {
      _stagedDraft = draft;
      await _initializeTransparentEncryptedAccount(draft);
      if (mounted) {
        setState(() {
          _ready = Future.value(const _GateStatus(stage: _GateStage.ready));
        });
      }
      return;
    }
    await widget.accounts.initialize(widget.uid, draft);
    if (mounted) {
      setState(() {
        _ready = Future.value(const _GateStatus(stage: _GateStage.ready));
      });
    }
  }

  Future<void> _authorizeDeviceWithKey(
    String recoveryKey,
    String deviceLabel,
    bool interruptedMigration,
  ) async {
    final repo = widget.e2eeRepository!;
    final e2ee = widget.e2ee!;
    await e2ee.bindAccount(widget.e2eeScope, widget.uid, unlock: false);
    await repo.authorizeWithRecoveryKey(recoveryKey, deviceLabel: deviceLabel);
    if (interruptedMigration && widget.migrationCoordinator != null) {
      await widget.migrationCoordinator!.migrateAccount();
    }
    if (mounted) {
      setState(() {
        _ready = Future.value(const _GateStatus(stage: _GateStage.ready));
      });
    }
  }

  Future<void> _authorizeDeviceWithPassphrase(
    String passphrase,
    String deviceLabel,
    bool interruptedMigration,
  ) async {
    final repo = widget.e2eeRepository!;
    final e2ee = widget.e2ee!;
    await e2ee.bindAccount(widget.e2eeScope, widget.uid, unlock: false);
    await repo.authorizeWithRecoveryPassphrase(
      passphrase,
      deviceLabel: deviceLabel,
    );
    if (interruptedMigration && widget.migrationCoordinator != null) {
      await widget.migrationCoordinator!.migrateAccount();
    }
    if (mounted) {
      setState(() {
        _ready = Future.value(const _GateStatus(stage: _GateStage.ready));
      });
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_GateStatus>(
    future: _ready,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const StartupProgress(
          message: 'Setting up your protected account',
        );
      }
      if (snapshot.hasError) {
        final error = snapshot.error;
        return _SessionScreen(
          message: switch (error) {
            OnboardingFailure(:final message) ||
            FirestoreFailure(:final message) ||
            E2eeFailure(:final message) => message,
            _ => 'TrackX couldn’t load your profile. Check your connection and try again.',
          },
          onRetry: () {
            final ready = _loadGate();
            setState(() {
              _ready = ready;
            });
          },
          signOut: widget.signOut,
          onDeviceSettings: widget.onDeviceSettings,
        );
      }
      final status = snapshot.data;
      if (status?.stage == _GateStage.deleting &&
          widget.deletionRecoveryBuilder != null) {
        return widget.deletionRecoveryBuilder!();
      }
      if (status?.stage == _GateStage.ready) {
        return widget.home(_home);
      }
      if (status?.stage == _GateStage.needsDeviceUnlock) {
        return E2eeDeviceUnlockPage(
          email: widget.email,
          isInterruptedMigration: status?.interruptedMigration == true,
          allowPassphrase: status?.allowPassphrase == true,
          onSignOut: widget.signOut,
          onAuthorize: (key, label) => _authorizeDeviceWithKey(
            key,
            label,
            status?.interruptedMigration == true,
          ),
          onAuthorizePassphrase: (passphrase, label) =>
              _authorizeDeviceWithPassphrase(
                passphrase,
                label,
                status?.interruptedMigration == true,
              ),
        );
      }
      return _ProfileSetup(
        initialDraft: widget.initialDraft,
        finish: _finishLegacyOrTransparentProfile,
        signOut: widget.signOut,
      );
    },
  );
}

class _ProfileSetup extends StatefulWidget {
  const _ProfileSetup({
    required this.finish,
    required this.signOut,
    this.initialDraft,
  });

  final ProfileDraft? initialDraft;
  final Future<void> Function(ProfileDraft) finish;
  final Future<void> Function() signOut;

  @override
  State<_ProfileSetup> createState() => _ProfileSetupState();
}

class _ProfileSetupState extends State<_ProfileSetup> {
  final _form = GlobalKey<FormState>();
  late final _username = TextEditingController(
    text: widget.initialDraft?.username,
  );
  late final _nickname = TextEditingController(
    text: widget.initialDraft?.nickname,
  );
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _nickname.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _form.currentState?.validate() != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await widget.finish(ProfileDraft(_username.text, _nickname.text));
    } on OnboardingFailure catch (failure) {
      error = failure.message;
    } on FirestoreFailure catch (failure) {
      error = failure.message;
    } on Exception {
      error = 'TrackX couldn’t save your profile. Check your connection and try again.';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => OnboardingScaffold(
    title: 'Finish setting up your profile',
    description: 'Set your names to initialize your Cash and Digital wallets.',
    child: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProfileFields(
            username: _username,
            nickname: _nickname,
            enabled: !_busy,
          ),
          if (_error case final error?) ...[
            const SizedBox(height: TrackXSpace.m),
            AuthStatusBanner(kind: AuthBannerKind.error, message: error),
          ],
          const SizedBox(height: TrackXSpace.xl),
          AuthPrimaryButton(
            label: 'Save profile',
            loadingLabel: 'Saving…',
            busy: _busy,
            onPressed: _save,
          ),
          const SizedBox(height: TrackXSpace.s),
          SignOutButton(signOut: _busy ? null : widget.signOut),
        ],
      ),
    ),
  );
}

class _SessionScreen extends StatelessWidget {
  const _SessionScreen({
    required this.message,
    this.onRetry,
    this.signOut,
    this.onDeviceSettings,
  });

  final String message;
  final VoidCallback? onRetry;
  final Future<void> Function()? signOut;
  final VoidCallback? onDeviceSettings;

  @override
  Widget build(BuildContext context) => OnboardingScaffold(
    title: 'Session unavailable',
    description: 'We could not verify your account status.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuthStatusBanner(kind: AuthBannerKind.error, message: message),
        if (onRetry != null) ...[
          const SizedBox(height: TrackXSpace.l),
          FilledButton.tonal(
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
        ],
        if (signOut != null) ...[
          const SizedBox(height: TrackXSpace.s),
          Center(child: SignOutButton(signOut: signOut)),
        ],
        if (onDeviceSettings != null) ...[
          const SizedBox(height: TrackXSpace.xs),
          Center(
            child: TextButton(
              onPressed: onDeviceSettings,
              child: const Text('Device settings'),
            ),
          ),
        ],
      ],
    ),
  );
}

class SignOutButton extends StatefulWidget {
  const SignOutButton({super.key, required this.signOut});

  final Future<void> Function()? signOut;

  @override
  State<SignOutButton> createState() => _SignOutButtonState();
}

class _SignOutButtonState extends State<SignOutButton> {
  bool _busy = false;

  Future<void> _signOut() async {
    final signOut = widget.signOut;
    if (_busy || signOut == null) return;
    setState(() => _busy = true);
    try {
      await signOut();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('TrackX couldn’t sign you out. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: _busy || widget.signOut == null ? null : _signOut,
    child: const Text('Sign out'),
  );
}
