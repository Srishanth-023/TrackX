import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/trackx_theme.dart';

class PinDotRow extends StatelessWidget {
  const PinDotRow({
    super.key,
    required this.length,
    this.total = 6,
    this.hasError = false,
  });

  final int length;
  final int total;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 140);

    return Semantics(
      label: '$length of $total PIN digits entered',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < total; index++) ...[
            if (index > 0) const SizedBox(width: 14),
            AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              width: index < length ? 16 : 14,
              height: index < length ? 16 : 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: hasError
                    ? scheme.error
                    : index < length
                    ? scheme.primary
                    : Colors.transparent,
                border: Border.all(
                  color: hasError
                      ? scheme.error
                      : index < length
                      ? scheme.primary
                      : scheme.outline,
                  width: 1.75,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class ShakeOnError extends StatefulWidget {
  const ShakeOnError({super.key, required this.trigger, required this.child});

  final int trigger;
  final Widget child;

  @override
  State<ShakeOnError> createState() => _ShakeOnErrorState();
}

class _ShakeOnErrorState extends State<ShakeOnError>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  @override
  void didUpdateWidget(covariant ShakeOnError oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger != oldWidget.trigger && widget.trigger > 0) {
      if (!MediaQuery.disableAnimationsOf(context)) {
        _controller.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        final offset = t == 0 || t == 1
            ? 0.0
            : math.sin(t * math.pi * 5) * (1 - t) * 10;
        return Transform.translate(offset: Offset(offset, 0), child: child);
      },
      child: widget.child,
    );
  }
}

class PinKeypad extends StatelessWidget {
  const PinKeypad({
    super.key,
    required this.onDigit,
    required this.onBackspace,
    this.onBiometric,
    this.showBiometric = false,
    this.enabled = true,
    this.canBackspace = true,
  });

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final VoidCallback? onBiometric;
  final bool showBiometric;
  final bool enabled;
  final bool canBackspace;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 312),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _row(context, ['1', '2', '3']),
          const SizedBox(height: TrackXSpace.m),
          _row(context, ['4', '5', '6']),
          const SizedBox(height: TrackXSpace.m),
          _row(context, ['7', '8', '9']),
          const SizedBox(height: TrackXSpace.m),
          Row(
            children: [
              Expanded(
                child: showBiometric && onBiometric != null
                    ? _ActionKey(
                        tooltip: 'Unlock with biometrics',
                        semanticLabel: 'Unlock with biometrics',
                        icon: Icons.fingerprint_rounded,
                        highlighted: true,
                        onPressed: enabled ? onBiometric : null,
                      )
                    : const SizedBox(height: 58),
              ),
              const SizedBox(width: TrackXSpace.m),
              Expanded(
                child: _DigitKey(
                  digit: '0',
                  onPressed: enabled ? () => onDigit('0') : null,
                ),
              ),
              const SizedBox(width: TrackXSpace.m),
              Expanded(
                child: _ActionKey(
                  tooltip: 'Backspace',
                  semanticLabel: 'Delete last digit',
                  icon: Icons.backspace_outlined,
                  onPressed: canBackspace && enabled ? onBackspace : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, List<String> digits) => Row(
    children: [
      for (var i = 0; i < digits.length; i++) ...[
        if (i > 0) const SizedBox(width: TrackXSpace.m),
        Expanded(
          child: _DigitKey(
            digit: digits[i],
            onPressed: enabled ? () => onDigit(digits[i]) : null,
          ),
        ),
      ],
    ],
  );
}

class _DigitKey extends StatelessWidget {
  const _DigitKey({required this.digit, required this.onPressed});

  final String digit;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: 'Digit $digit',
      excludeSemantics: true,
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.75),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed == null
              ? null
              : () {
                  HapticFeedback.lightImpact();
                  onPressed!();
                },
          child: SizedBox(
            height: 58,
            child: Center(
              child: Text(
                digit,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: onPressed == null
                      ? scheme.onSurface.withValues(alpha: 0.35)
                      : scheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionKey extends StatelessWidget {
  const _ActionKey({
    required this.tooltip,
    required this.semanticLabel,
    required this.icon,
    required this.onPressed,
    this.highlighted = false,
  });

  final String tooltip;
  final String semanticLabel;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = highlighted ? scheme.primary : scheme.onSurfaceVariant;
    final bg = highlighted ? scheme.primaryContainer : Colors.transparent;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: onPressed == null ? Colors.transparent : bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: highlighted
                ? BorderSide(color: scheme.primary.withValues(alpha: 0.25))
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed == null
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    onPressed!();
                  },
            child: SizedBox(
              height: 58,
              child: Center(
                child: Icon(
                  icon,
                  size: 26,
                  color: onPressed == null
                      ? scheme.onSurface.withValues(alpha: 0.3)
                      : fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
