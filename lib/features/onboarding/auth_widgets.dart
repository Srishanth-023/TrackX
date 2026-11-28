import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/trackx_theme.dart';

enum AuthBannerKind { info, error, success }

String? validateAuthEmail(String? value) {
  final trimmed = value?.trim() ?? '';
  if (trimmed.isEmpty) return 'Enter your email address.';
  final valid = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(trimmed);
  return valid ? null : 'Enter a valid email address.';
}

class AuthField extends StatelessWidget {
  const AuthField({
    super.key,
    required this.controller,
    required this.label,
    this.focusNode,
    this.nextFocusNode,
    this.hint,
    this.prefixIcon,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.autocorrect = false,
    this.enableSuggestions = false,
    this.autofillHints,
    this.textInputAction = TextInputAction.next,
    this.obscureText = false,
    this.suffixIcon,
    this.helperText,
    this.validator,
    this.onFieldSubmitted,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String label;
  final FocusNode? focusNode;
  final FocusNode? nextFocusNode;
  final String? hint;
  final IconData? prefixIcon;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final bool autocorrect;
  final bool enableSuggestions;
  final Iterable<String>? autofillHints;
  final TextInputAction textInputAction;
  final bool obscureText;
  final Widget? suffixIcon;
  final String? helperText;
  final String? Function(String?)? validator;
  final VoidCallback? onFieldSubmitted;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = BorderRadius.circular(TrackXSpace.fieldRadius);
    final border = OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    return TextFormField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      obscureText: obscureText,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      autocorrect: autocorrect,
      enableSuggestions: enableSuggestions,
      autofillHints: autofillHints,
      textInputAction: textInputAction,
      scrollPadding: const EdgeInsets.only(bottom: 120),
      style: theme.textTheme.bodyLarge,
      onFieldSubmitted: (_) {
        if (nextFocusNode != null) {
          nextFocusNode!.requestFocus();
        } else {
          onFieldSubmitted?.call();
        }
      },
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helperText,
        helperMaxLines: 2,
        errorMaxLines: 2,
        filled: true,
        fillColor: scheme.surface,
        prefixIcon: prefixIcon == null
            ? null
            : Icon(prefixIcon, size: 20, color: scheme.onSurfaceVariant),
        suffixIcon: suffixIcon,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: TrackXSpace.l,
          vertical: 16,
        ),
        border: border,
        enabledBorder: border,
        disabledBorder: border.copyWith(
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        errorBorder: border.copyWith(
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: border.copyWith(
          borderSide: BorderSide(color: scheme.error, width: 2),
        ),
      ),
      validator: validator,
    );
  }
}

class AuthPasswordField extends StatelessWidget {
  const AuthPasswordField({
    super.key,
    required this.controller,
    required this.visible,
    required this.onToggleVisibility,
    this.focusNode,
    this.enabled = true,
    this.isNewPassword = false,
    this.helperText,
    this.validator,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final bool visible;
  final VoidCallback onToggleVisibility;
  final FocusNode? focusNode;
  final bool enabled;
  final bool isNewPassword;
  final String? helperText;
  final String? Function(String?)? validator;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return AuthField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      label: 'Password',
      prefixIcon: Icons.lock_outline_rounded,
      obscureText: !visible,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.done,
      autofillHints: [
        isNewPassword ? AutofillHints.newPassword : AutofillHints.password,
      ],
      helperText: helperText,
      onFieldSubmitted: onSubmitted,
      validator: validator,
      suffixIcon: IconButton(
        tooltip: visible ? 'Hide password' : 'Show password',
        constraints: const BoxConstraints(
          minWidth: TrackXSpace.tap,
          minHeight: TrackXSpace.tap,
        ),
        icon: Icon(
          visible ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          size: 20,
        ),
        onPressed: enabled
            ? () {
                HapticFeedback.selectionClick();
                onToggleVisibility();
              }
            : null,
      ),
    );
  }
}

class AuthPrimaryButton extends StatelessWidget {
  const AuthPrimaryButton({
    super.key,
    required this.label,
    required this.loadingLabel,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final String loadingLabel;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      enabled: !busy && onPressed != null,
      label: busy ? loadingLabel : label,
      child: SizedBox(
        height: 54,
        child: FilledButton(
          onPressed: busy ? null : onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
            disabledBackgroundColor: scheme.primary.withValues(alpha: 0.72),
            disabledForegroundColor: scheme.onPrimary,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
            ),
            textStyle: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              fontSize: 15.5,
            ),
          ),
          child: AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 160),
            child: busy
                ? Row(
                    key: const ValueKey('loading'),
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: scheme.onPrimary,
                        ),
                      ),
                      const SizedBox(width: TrackXSpace.m),
                      Text(loadingLabel),
                    ],
                  )
                : Text(label, key: ValueKey(label)),
          ),
        ),
      ),
    );
  }
}

class AuthStatusBanner extends StatelessWidget {
  const AuthStatusBanner({
    super.key,
    required this.kind,
    required this.message,
  });

  final AuthBannerKind kind;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = TrackXColors.of(context);
    final (background, foreground, borderColor, icon) = switch (kind) {
      AuthBannerKind.error => (
        palette.debitContainer,
        palette.debit,
        palette.debit.withValues(alpha: 0.28),
        Icons.error_outline_rounded,
      ),
      AuthBannerKind.success => (
        palette.creditContainer,
        palette.credit,
        palette.credit.withValues(alpha: 0.28),
        Icons.check_circle_outline_rounded,
      ),
      AuthBannerKind.info => (
        scheme.surface,
        scheme.onSurfaceVariant,
        scheme.outlineVariant,
        Icons.info_outline_rounded,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: TrackXSpace.l,
          vertical: TrackXSpace.m,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: foreground),
            const SizedBox(width: TrackXSpace.m),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
