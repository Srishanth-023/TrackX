import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';
import '../settings/legal_support_pages.dart';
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
    this.resetMockPassword,
  });

  final Future<void> Function(String, String) signIn;
  final Future<void> Function(String, String, ProfileDraft) register;
  final Future<void> Function(String) resetPassword;
  final String? connectionHelp;
  final Future<void> Function(String, String)? resetMockPassword;

  @override
  State<AuthLanding> createState() => _AuthLandingState();
}

class _AuthLandingState extends State<AuthLanding> {
  final _form = GlobalKey<FormState>();
  final _scroll = ScrollController();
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
  bool get _mock => widget.resetMockPassword != null;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _scroll.dispose();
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
    FocusScope.of(context).unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _password.clear();
    setState(() {
      _mode = mode;
      _showPassword = false;
      _submittedOnce = false;
      _resetSent = false;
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
          final resetMockPassword = widget.resetMockPassword;
          if (resetMockPassword == null) {
            await widget.resetPassword(email);
            status =
                'If an account exists for that email, a password reset link has been sent.';
          } else {
            await resetMockPassword(email, password);
            if (mounted) _password.clear();
            status =
                'Mock password updated. Go back to sign in with the new password.';
          }
          isSuccess = true;
      }
    } on OnboardingFailure catch (failure) {
      status = failure.message;
    } on Exception {
      status = _mock
          ? 'TrackX couldn’t access the mock account. Try again.'
          : 'Unable to connect to the authentication service.';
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
        if (isSuccess && _mode == _AuthMode.reset && !_mock) {
          _startResetCooldown();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final mockReset = _mock && _mode == _AuthMode.reset;
    final showsPassword = _mode != _AuthMode.reset || mockReset;
    final newPassword = _mode == _AuthMode.register || mockReset;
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
        mockReset
            ? 'Set a new password for a mock account on this device.'
            : 'Enter the email address you use for TrackX.',
      ),
    };
    final (buttonLabel, loadingLabel) = switch (_mode) {
      _AuthMode.signIn => ('Sign in', 'Signing in…'),
      _AuthMode.register => ('Create account', 'Creating account…'),
      _AuthMode.reset => (
        mockReset
            ? 'Set mock password'
            : _resetCooldown > 0
            ? 'Resend in ${_resetCooldown}s'
            : _resetSent
            ? 'Resend reset link'
            : 'Reset password',
        mockReset ? 'Saving…' : 'Sending link…',
      ),
    };

    final statusBanner = _status == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: TrackXSpace.m),
            child: AuthStatusBanner(
              kind: _statusIsSuccess
                  ? AuthBannerKind.success
                  : AuthBannerKind.error,
              message: _status!,
            ),
          );

    return PopScope(
      canPop: _mode == _AuthMode.signIn,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _show(_AuthMode.signIn);
      },
      child: OnboardingScaffold(
        title: title,
        description: description,
        scrollController: _scroll,
        child: AutofillGroup(
          onDisposeAction: _mock
              ? AutofillContextAction.cancel
              : AutofillContextAction.commit,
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
                  const SizedBox(height: TrackXSpace.m),
                ],
                AuthField(
                  controller: _email,
                  focusNode: _emailFocus,
                  nextFocusNode: showsPassword ? _passwordFocus : null,
                  enabled: !_busy,
                  label: 'Email',
                  prefixIcon: Icons.mail_outline_rounded,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: showsPassword
                      ? TextInputAction.next
                      : TextInputAction.done,
                  autofillHints: _mock ? null : const [AutofillHints.email],
                  helperText: _mode == _AuthMode.register
                      ? (_mock
                            ? 'Use a disposable @example.test address.'
                            : 'Use an email you can access to recover your account.')
                      : null,
                  onFieldSubmitted: showsPassword ? null : _submit,
                  validator: (value) =>
                      validateAuthEmail(value) ??
                      (_mock &&
                              !value!.trim().toLowerCase().endsWith(
                                '@example.test',
                              )
                          ? 'Use a disposable @example.test email.'
                          : null),
                ),
                if (showsPassword) ...[
                  const SizedBox(height: TrackXSpace.m),
                  AuthPasswordField(
                    controller: _password,
                    focusNode: _passwordFocus,
                    enabled: !_busy,
                    visible: _showPassword,
                    isNewPassword: newPassword,
                    allowAutofill: !_mock,
                    helperText: newPassword ? 'At least 6 characters.' : null,
                    onToggleVisibility: () =>
                        setState(() => _showPassword = !_showPassword),
                    onSubmitted: _submit,
                    validator: (value) {
                      if (value == null || value.isEmpty) {
                        return 'Enter your password.';
                      }
                      if (newPassword && value.length < 6) {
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
                if (reduceMotion)
                  statusBanner
                else
                  AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: statusBanner,
                  ),
                const SizedBox(height: TrackXSpace.l),
                AuthPrimaryButton(
                  label: buttonLabel,
                  loadingLabel: loadingLabel,
                  busy: _busy,
                  onPressed: _mode == _AuthMode.reset && _resetCooldown > 0
                      ? null
                      : _submit,
                ),
                const SizedBox(height: TrackXSpace.s),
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
                if (_mode == _AuthMode.signIn)
                  Center(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 4,
                      runSpacing: 0,
                      children: [
                        TextButton(
                          key: const ValueKey('auth-privacy'),
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.onSurfaceVariant,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: Size.zero,
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _busy
                              ? null
                              : () => Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => const LegalDocumentPage(
                                      document:
                                          TrackXLegalDocument.privacyPolicy,
                                    ),
                                  ),
                                ),
                          child: Text(
                            'Privacy',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('auth-terms'),
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.onSurfaceVariant,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: Size.zero,
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _busy
                              ? null
                              : () => Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => const LegalDocumentPage(
                                      document:
                                          TrackXLegalDocument.termsConditions,
                                    ),
                                  ),
                                ),
                          child: Text(
                            'Terms',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('auth-disclaimer'),
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.onSurfaceVariant,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: Size.zero,
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _busy
                              ? null
                              : () => Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => const LegalDocumentPage(
                                      document: TrackXLegalDocument
                                          .financialDisclaimer,
                                    ),
                                  ),
                                ),
                          child: Text(
                            'Disclaimer',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('auth-licenses'),
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.onSurfaceVariant,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: Size.zero,
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _busy
                              ? null
                              : () => showLicensePage(
                                  context: context,
                                  applicationName: 'TrackX',
                                  applicationIcon: const TrackXLogo(size: 48),
                                  applicationLegalese: '© 2026 MECXN UTILITIES',
                                ),
                          child: Text(
                            'Open-source licenses',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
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
    this.scrollController,
  });

  final String title;
  final Widget child;
  final String? description;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) => SingleChildScrollView(
            controller: scrollController,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: viewport.maxHeight),
              child: Align(
                alignment: keyboardVisible
                    ? Alignment.topCenter
                    : const Alignment(0, -0.12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: TrackXSpace.xl,
                    vertical: TrackXSpace.l,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const TrackXWordmark(),
                              const SizedBox(height: 2),
                              Text(
                                'by MECXN UTILITIES',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                  letterSpacing: 2,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: TrackXSpace.xl),
                        AnimatedSwitcher(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 150),
                          layoutBuilder: (current, previous) => Stack(
                            alignment: AlignmentDirectional.topStart,
                            children: [
                              for (final old in previous)
                                ExcludeSemantics(child: old),
                              ?current,
                            ],
                          ),
                          child: Column(
                            key: ValueKey(title),
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  style: theme.textTheme.headlineMedium,
                                ),
                              ),
                              if (description != null) ...[
                                const SizedBox(height: TrackXSpace.s),
                                Text(
                                  description!,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: TrackXSpace.xl),
                        child,
                      ],
                    ),
                  ),
                ),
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
      const SizedBox(height: TrackXSpace.m),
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
