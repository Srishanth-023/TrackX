import 'package:flutter/material.dart';

import '../../core/firestore_requests.dart';

import '../../app/trackx_theme.dart';
import '../home/home_view_model.dart';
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

  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  late Stream<AuthSession> _session = widget.repository.watch();
  String? _lastUid;
  bool _reportedUid = false;
  bool _creatingAccount = false;
  ({String uid, ProfileDraft draft})? _unfinishedProfile;

  Future<void> _register(
    String email,
    String password,
    ProfileDraft draft,
  ) async {
    setState(() => _creatingAccount = true);
    try {
      final uid = await widget.repository.createAccount(email, password);
      _unfinishedProfile = (uid: uid, draft: draft);
      await widget.accounts.initialize(uid, draft);
      _unfinishedProfile = null;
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
        return const StartupProgress(message: 'Setting up your wallets');
      }
      final unfinished = _unfinishedProfile;
      return _AccountGate(
        key: ValueKey(uid),
        uid: uid,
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
      );
    },
  );
}

class _AccountGate extends StatefulWidget {
  const _AccountGate({
    super.key,
    required this.uid,
    required this.accounts,
    required this.signOut,
    required this.home,
    this.hasPendingDeletion,
    this.deletionRecoveryBuilder,
    this.initialDraft,
    this.onDeviceSettings,
  });

  final String uid;
  final AccountSetupRepository accounts;
  final Future<void> Function() signOut;
  final Widget Function(HomeViewModel home) home;
  final Future<bool> Function(String uid)? hasPendingDeletion;
  final Widget Function()? deletionRecoveryBuilder;
  final ProfileDraft? initialDraft;
  final VoidCallback? onDeviceSettings;

  @override
  State<_AccountGate> createState() => _AccountGateState();
}

class _AccountGateState extends State<_AccountGate> {
  late Future<({bool initialized, bool deleting})> _ready = _loadGate();
  late final HomeViewModel _home = widget.accounts.homeFor(widget.uid);

  Future<({bool initialized, bool deleting})> _loadGate() async {
    final pending = await widget.hasPendingDeletion?.call(widget.uid) ?? false;
    if (pending) return (initialized: false, deleting: true);
    final initialized = await widget.accounts.isInitialized(widget.uid);
    return (initialized: initialized, deleting: false);
  }

  Future<void> _finish(ProfileDraft draft) async {
    await widget.accounts.initialize(widget.uid, draft);
    if (mounted) {
      setState(() {
        _ready = Future.value((initialized: true, deleting: false));
      });
    }
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<({bool initialized, bool deleting})>(
        future: _ready,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const StartupProgress(message: 'Checking your profile');
          }
          if (snapshot.hasError) {
            final error = snapshot.error;
            return _SessionScreen(
              message: switch (error) {
                OnboardingFailure(:final message) ||
                FirestoreFailure(:final message) => message,
                _ =>
                  'TrackX couldn’t load your profile. Check your connection and try again.',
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
          if (status?.deleting == true &&
              widget.deletionRecoveryBuilder != null) {
            return widget.deletionRecoveryBuilder!();
          }
          if (status?.initialized == true) return widget.home(_home);
          return _ProfileSetup(
            initialDraft: widget.initialDraft,
            finish: _finish,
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
