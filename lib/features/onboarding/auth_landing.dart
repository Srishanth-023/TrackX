import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import 'account_setup.dart';
import 'startup_progress.dart';
import 'auth_session.dart';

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
  _AuthMode _mode = _AuthMode.signIn;
  bool _busy = false;
  bool _showPassword = false;
  String? _status;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _username.dispose();
    _nickname.dispose();
    super.dispose();
  }

  void _show(_AuthMode mode) {
    _password.clear();
    setState(() {
      _mode = mode;
      _showPassword = false;
      _status = null;
    });
  }

  Future<void> _submit() async {
    if (_busy || _form.currentState?.validate() != true) return;
    FocusScope.of(context).unfocus();
    final email = _email.text.trim();
    final password = _password.text;
    setState(() {
      _busy = true;
      _status = null;
    });
    String? status;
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
          status = 'If an account exists, look for a password reset email.';
      }
    } on OnboardingFailure catch (failure) {
      status = failure.message;
    } on Exception {
      status = 'TrackX couldn’t complete the request. Try again.';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = status;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_mode) {
      _AuthMode.signIn => 'Sign in',
      _AuthMode.register => 'Create account',
      _AuthMode.reset => 'Reset password',
    };
    return OnboardingScaffold(
      title: title,
      description: switch (_mode) {
        _AuthMode.signIn => 'Sign in to see your balances and activity.',
        _AuthMode.register =>
          'Set up your profile and start with two empty wallets.',
        _AuthMode.reset => 'Enter the email address you use for TrackX.',
      },
      child: AutofillGroup(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.connectionHelp case final help?) ...[
                Text(help),
                const SizedBox(height: 16),
              ],
              if (_mode == _AuthMode.register) ...[
                ProfileFields(
                  username: _username,
                  nickname: _nickname,
                  enabled: !_busy,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Use an email you can access to recover your account.',
                ),
                const SizedBox(height: 16),
              ],
              TextFormField(
                controller: _email,
                enabled: !_busy,
                autocorrect: false,
                keyboardType: TextInputType.emailAddress,
                textInputAction: _mode == _AuthMode.reset
                    ? TextInputAction.done
                    : TextInputAction.next,
                onFieldSubmitted: _mode == _AuthMode.reset
                    ? (_) => _submit()
                    : null,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(labelText: 'Email'),
                validator: (value) => (value?.trim().contains('@') ?? false)
                    ? null
                    : 'Enter a valid email address.',
              ),
              if (_mode != _AuthMode.reset) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: !_showPassword,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _submit(),
                  autocorrect: false,
                  enableSuggestions: false,
                  autofillHints: [
                    _mode == _AuthMode.register
                        ? AutofillHints.newPassword
                        : AutofillHints.password,
                  ],
                  decoration: InputDecoration(
                    labelText: 'Password',
                    suffixIcon: IconButton(
                      tooltip: _showPassword
                          ? 'Hide password'
                          : 'Show password',
                      icon: Icon(
                        _showPassword
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: _busy
                          ? null
                          : () =>
                                setState(() => _showPassword = !_showPassword),
                    ),
                  ),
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
              if (_status case final status?) ...[
                const SizedBox(height: 12),
                Semantics(liveRegion: true, child: Text(status)),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? 'Please wait…' : title),
              ),
              if (_mode == _AuthMode.signIn) ...[
                TextButton(
                  onPressed: _busy ? null : () => _show(_AuthMode.register),
                  child: const Text('Create account'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _show(_AuthMode.reset),
                  child: const Text('Forgot password?'),
                ),
              ] else
                TextButton(
                  onPressed: _busy ? null : () => _show(_AuthMode.signIn),
                  child: const Text('Back to sign in'),
                ),
            ],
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
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          TrackXSpace.gutter,
          TrackXSpace.xxl,
          TrackXSpace.gutter,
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
                const SizedBox(height: TrackXSpace.xl),
                FinanceHeading(title, screen: true, description: description),
                const SizedBox(height: TrackXSpace.l),
                FinancePanel(child: child),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class ProfileFields extends StatelessWidget {
  const ProfileFields({
    super.key,
    required this.username,
    required this.nickname,
    required this.enabled,
  });

  final TextEditingController username;
  final TextEditingController nickname;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextFormField(
        controller: username,
        enabled: enabled,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'Username'),
        validator: ProfileDraft.validateName,
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: nickname,
        enabled: enabled,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'Nickname'),
        validator: ProfileDraft.validateName,
      ),
    ],
  );
}
