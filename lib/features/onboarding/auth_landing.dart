import 'package:flutter/material.dart';

import 'account_setup.dart';
import 'auth_session.dart';

enum _AuthMode { signIn, register, reset }

class AuthLanding extends StatefulWidget {
  const AuthLanding({
    super.key,
    required this.signIn,
    required this.register,
    required this.resetPassword,
  });

  final Future<void> Function(String, String) signIn;
  final Future<void> Function(String, String, ProfileDraft) register;
  final Future<void> Function(String) resetPassword;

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
      _status = null;
    });
  }

  Future<void> _submit() async {
    if (_busy || _form.currentState?.validate() != true) return;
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
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: [
                  _mode == _AuthMode.register
                      ? AutofillHints.newPassword
                      : AutofillHints.password,
                ],
                decoration: const InputDecoration(labelText: 'Password'),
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
    );
  }
}

class OnboardingScaffold extends StatelessWidget {
  const OnboardingScaffold({
    super.key,
    required this.title,
    required this.child,
  });

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('TrackX')),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 18),
                child,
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
