import 'package:flutter/material.dart';

import 'trackx_theme.dart';
import 'trackx_assets.dart';

class TrackXLogo extends StatelessWidget {
  const TrackXLogo({super.key, required this.size});

  static const asset = 'assets/branding/trackx-mark.png';

  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFFF2F2F5) : Colors.transparent,
        borderRadius: BorderRadius.circular(size * .2),
      ),
      child: Image.asset(
        TrackXAssets.key(asset),
        width: size,
        height: size,
        excludeFromSemantics: true,
      ),
    );
  }
}

class TrackXWordmark extends StatelessWidget {
  const TrackXWordmark({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = compact
        ? theme.textTheme.labelLarge
        : theme.textTheme.headlineLarge;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: compact ? TrackXSpace.xs : TrackXSpace.s,
      children: [
        TrackXLogo(size: compact ? 24 : 52),
        Text(
          'TrackX',
          style: text?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
