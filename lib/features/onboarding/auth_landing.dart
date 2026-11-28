import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';
import 'account_setup.dart';
import 'auth_session.dart';
import 'auth_widgets.dart';

enum _AuthMode { signIn, register, reset }

class AuthLanding extends StatefulWidget {
  const AuthLanding({
    super.key,
    required this.signIn,
    required this.register,
    required this.resetPassword,
    this.connectionHelp,
  });

  final Future<void> Function(String, String) signIn;
  final Future<void> Function(String, String, ProfileDraft) register;
  final Future<void> Function(String) resetPassword;
  final String? connectionHelp;

  @override
  State<AuthLanding> createState() => _AuthLandingState();
}

class _AuthLandingState extends State<AuthLanding> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _username = TextEditingController();
  final _nickname = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _usernameFocus = FocusNode();
  final _nicknameFocus = FocusNode();

  _AuthMode _mode = _AuthMode.signIn;
  bool _busy = false;
  bool _showPassword = false;
  bool _submittedOnce = false;
  bool _resetSent = false;
  int _resetCooldown = 0;
  Timer? _cooldownTimer;
  String? _status;
  bool _statusIsSuccess = false;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _email.dispose();
    _password.dispose();
    _username.dispose();
    _nickname.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _usernameFocus.dispose();
    _nicknameFocus.dispose();
    super.dispose();
  }

  void _show(_AuthMode mode) {
    _password.clear();
    _cooldownTimer?.cancel();
    setState(() {
      _mode = mode;
      _showPassword = false;
      _submittedOnce = false;
      _resetSent = false;
      _resetCooldown = 0;
      _status = null;
      _statusIsSuccess = false;
    });
  }

  void _startResetCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _resetCooldown = 30);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resetCooldown <= 1) {
        timer.cancel();
        setState(() => _resetCooldown = 0);
      } else {
        setState(() => _resetCooldown -= 1);
      }
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!_submittedOnce) {
      setState(() => _submittedOnce = true);
    }
    if (_form.currentState?.validate() != true) return;
    if (_mode == _AuthMode.reset && _resetCooldown > 0) return;

    FocusScope.of(context).unfocus();
    HapticFeedback.lightImpact();
    final email = _email.text.trim();
    final password = _password.text;
    setState(() {
      _busy = true;
      _status = null;
      _statusIsSuccess = false;
    });
    String? status;
    var isSuccess = false;
    try {
      switch (_mode) {
        case _AuthMode.signIn:
          await widget.signIn(email, password);
        case _AuthMode.register:
          await widget.register(
            email,
            password,
            ProfileDraft(_username.text, _nickname.text),
          );
        case _AuthMode.reset:
          await widget.resetPassword(email);
          status = 'If an account exists for that email, a password reset link has been sent.';
          isSuccess = true;
      }
    } on OnboardingFailure catch (failure) {
      status = failure.message;
    } on Exception {
      status = 'Unable to connect to the authentication service.';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = status;
          _statusIsSuccess = isSuccess;
          if (isSuccess && _mode == _AuthMode.reset) {
            _resetSent = true;
          }
        });
        if (isSuccess && _mode == _AuthMode.reset) {
          _startResetCooldown();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final (title, description) = switch (_mode) {
      _AuthMode.signIn => (
        'Welcome back.',
        'Sign in to take control of your finances.',
      ),
      _AuthMode.register => (
        'Create your account.',
        'Start managing your money with TrackX.',
      ),
      _AuthMode.reset => (
        'Reset password',
        'Enter the email address you use for TrackX.',
      ),
    };
    final (buttonLabel, loadingLabel) = switch (_mode) {
      _AuthMode.signIn => ('Sign in', 'Signing in…'),
      _AuthMode.register => ('Create account', 'Creating account…'),
      _AuthMode.reset => (
        _resetSent
            ? (_resetCooldown > 0
                  ? 'Resend in ${_resetCooldown}s'
                  : 'Resend reset link')
            : 'Reset password',
        'Sending link…',
      ),
    };

    return PopScope(
      canPop: _mode == _AuthMode.signIn,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _show(_AuthMode.signIn);
      },
      child: OnboardingScaffold(
        title: title,
        description: description,
        child: AutofillGroup(
          child: Form(
            key: _form,
            autovalidateMode: _submittedOnce
                ? AutovalidateMode.onUserInteraction
                : AutovalidateMode.disabled,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.connectionHelp case final help?) ...[
                  AuthStatusBanner(kind: AuthBannerKind.info, message: help),
                  const SizedBox(height: TrackXSpace.l),
                ],
                if (_mode == _AuthMode.register) ...[
                  ProfileFields(
                    username: _username,
                    nickname: _nickname,
                    usernameFocus: _usernameFocus,
                    nicknameFocus: _nicknameFocus,
                    nextFocus: _emailFocus,
                    enabled: !_busy,
                  ),
                  const SizedBox(height: TrackXSpace.l),
                ],
                AuthField(
                  controller: _email,
                  focusNode: _emailFocus,
                  nextFocusNode: _mode == _AuthMode.reset
                      ? null
                      : _passwordFocus,
                  enabled: !_busy,
                  label: 'Email',
                  prefixIcon: Icons.mail_outline_rounded,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: _mode == _AuthMode.reset
                      ? TextInputAction.done
                      : TextInputAction.next,
                  autofillHints: const [AutofillHints.email],
                  helperText: _mode == _AuthMode.register
                      ? 'Use an email you can access to recover your account.'
                      : null,
                  onFieldSubmitted: _mode == _AuthMode.reset ? _submit : null,
                  validator: validateAuthEmail,
                ),
                if (_mode != _AuthMode.reset) ...[
                  const SizedBox(height: TrackXSpace.l),
                  AuthPasswordField(
                    controller: _password,
                    focusNode: _passwordFocus,
                    enabled: !_busy,
                    visible: _showPassword,
                    isNewPassword: _mode == _AuthMode.register,
                    helperText: _mode == _AuthMode.register
                        ? 'At least 6 characters.'
                        : null,
                    onToggleVisibility: () =>
                        setState(() => _showPassword = !_showPassword),
                    onSubmitted: _submit,
                    validator: (value) {
                      if (value == null || value.isEmpty) {
                        return 'Enter your password.';
                      }
                      if (_mode == _AuthMode.register && value.length < 6) {
                        return 'Use at least 6 characters.';
                      }
                      return null;
                    },
                  ),
                ],
                if (_mode == _AuthMode.signIn)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      onPressed: _busy ? null : () => _show(_AuthMode.reset),
                      child: const Text('Forgot password?'),
                    ),
                  ),
                AnimatedSize(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: _status == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: TrackXSpace.m),
                          child: AuthStatusBanner(
                            kind: _statusIsSuccess
                                ? AuthBannerKind.success
                                : AuthBannerKind.error,
                            message: _status!,
                          ),
                        ),
                ),
                const SizedBox(height: TrackXSpace.xl),
                AuthPrimaryButton(
                  label: buttonLabel,
                  loadingLabel: loadingLabel,
                  busy: _busy,
                  onPressed: _mode == _AuthMode.reset && _resetCooldown > 0
                      ? null
                      : _submit,
                ),
                const SizedBox(height: TrackXSpace.l),
                if (_mode == _AuthMode.signIn)
                  Center(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Don’t have an account?',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _show(_AuthMode.register),
                          child: const Text('Create account'),
                        ),
                      ],
                    ),
                  )
                else
                  Center(
                    child: TextButton(
                      onPressed: _busy ? null : () => _show(_AuthMode.signIn),
                      child: const Text('Back to sign in'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class OnboardingScaffold extends StatelessWidget {
  const OnboardingScaffold({
    super.key,
    required this.title,
    required this.child,
    this.description,
  });

  final String title;
  final Widget child;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(
            TrackXSpace.xl,
            TrackXSpace.xxl,
            TrackXSpace.xl,
            TrackXSpace.xl,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TrackXWordmark(),
                  ),
                  const SizedBox(height: TrackXSpace.xxl),
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontSize: 29,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.6,
                      ),
                    ),
                  ),
                  if (description != null) ...[
                    const SizedBox(height: TrackXSpace.s),
                    Text(
                      description!,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: 15,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: TrackXSpace.xl),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ProfileFields extends StatelessWidget {
  const ProfileFields({
    super.key,
    required this.username,
    required this.nickname,
    required this.enabled,
    this.usernameFocus,
    this.nicknameFocus,
    this.nextFocus,
  });

  final TextEditingController username;
  final TextEditingController nickname;
  final bool enabled;
  final FocusNode? usernameFocus;
  final FocusNode? nicknameFocus;
  final FocusNode? nextFocus;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      AuthField(
        controller: username,
        focusNode: usernameFocus,
        nextFocusNode: nicknameFocus,
        enabled: enabled,
        label: 'Username',
        prefixIcon: Icons.person_outline_rounded,
        textInputAction: TextInputAction.next,
        validator: ProfileDraft.validateName,
      ),
      const SizedBox(height: TrackXSpace.l),
      AuthField(
        controller: nickname,
        focusNode: nicknameFocus,
        nextFocusNode: nextFocus,
        enabled: enabled,
        label: 'Nickname',
        prefixIcon: Icons.badge_outlined,
        textCapitalization: TextCapitalization.words,
        textInputAction: nextFocus == null
            ? TextInputAction.done
            : TextInputAction.next,
        validator: ProfileDraft.validateName,
      ),
    ],
  );
}
