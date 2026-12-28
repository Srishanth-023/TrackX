import 'package:flutter/material.dart';

import 'trackx_theme.dart';

class TrackXHeader extends StatelessWidget {
  const TrackXHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.eyebrow,
    this.icon,
    this.leading,
    this.actions = const [],
    this.child,
    this.active = true,
  });

  final String title;
  final String subtitle;
  final Widget? eyebrow;
  final IconData? icon;
  final Widget? leading;
  final List<Widget> actions;
  final Widget? child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final surface = Color.alphaBlend(
      colors.primary.withValues(alpha: .055),
      colors.surface,
    );
    final heading = Semantics(
      header: true,
      child: Text(title, style: theme.textTheme.headlineMedium),
    );
    final supporting = Text(
      subtitle,
      textAlign: eyebrow == null ? TextAlign.start : TextAlign.end,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    final trailing = Wrap(spacing: TrackXSpace.s, children: actions);
    final radius = BorderRadius.circular(20);

    return AnimatedOpacity(
      opacity: active ? 1 : .9,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: surface,
          borderRadius: radius,
          border: Border.all(color: colors.outlineVariant),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            children: [
              PositionedDirectional(
                end: -36,
                top: -66,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: colors.primary.withValues(alpha: .075),
                        width: 16,
                      ),
                    ),
                    child: const SizedBox.square(dimension: 154),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(TrackXSpace.l),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final stackActions =
                        constraints.maxWidth < 310 &&
                        MediaQuery.textScalerOf(context).scale(16) > 22;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (eyebrow case final brand?) ...[
                          Row(
                            children: [
                              Expanded(child: brand),
                              if (!stackActions) ...[
                                const SizedBox(width: TrackXSpace.s),
                                Expanded(child: supporting),
                              ],
                              if (actions.isNotEmpty) ...[
                                const SizedBox(width: TrackXSpace.s),
                                trailing,
                              ],
                            ],
                          ),
                          const SizedBox(height: TrackXSpace.s),
                          heading,
                          if (stackActions) ...[
                            const SizedBox(height: TrackXSpace.xs),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: supporting,
                            ),
                          ],
                        ] else ...[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (leading != null || icon != null) ...[
                                leading ?? _HeaderGlyph(icon: icon!),
                                const SizedBox(width: TrackXSpace.s),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    heading,
                                    const SizedBox(height: TrackXSpace.xs),
                                    supporting,
                                  ],
                                ),
                              ),
                              if (actions.isNotEmpty && !stackActions) ...[
                                const SizedBox(width: TrackXSpace.s),
                                trailing,
                              ],
                            ],
                          ),
                          if (actions.isNotEmpty && stackActions) ...[
                            const SizedBox(height: TrackXSpace.s),
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: trailing,
                            ),
                          ],
                        ],
                        if (child case final content?) ...[
                          const SizedBox(height: TrackXSpace.m),
                          Divider(height: 1, color: colors.outlineVariant),
                          const SizedBox(height: TrackXSpace.m),
                          content,
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderGlyph extends StatelessWidget {
  const _HeaderGlyph({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: SizedBox.square(
          dimension: 36,
          child: Icon(icon, size: 19, color: colors.onPrimaryContainer),
        ),
      ),
    );
  }
}

class TrackXHeaderAction extends StatelessWidget {
  const TrackXHeaderAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      constraints: const BoxConstraints.tightFor(
        width: TrackXSpace.tap,
        height: TrackXSpace.tap,
      ),
      style: IconButton.styleFrom(
        backgroundColor: colors.surface,
        foregroundColor: colors.primary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
    );
  }
}

class TrackXAvatar extends StatelessWidget {
  const TrackXAvatar({super.key, required this.name, this.onPressed});

  final String? name;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final words = name?.trim().split(RegExp(r'\s+')) ?? const <String>[];
    final initials = words.isEmpty || words.first.isEmpty
        ? null
        : (words.first.characters.first +
                  (words.length > 1 ? words.last.characters.first : ''))
              .toUpperCase();
    final face = ExcludeSemantics(
      child: initials == null
          ? const Icon(Icons.person_outline, size: 20)
          : Padding(
              padding: const EdgeInsets.all(2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  initials,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
            ),
    );
    if (onPressed != null) {
      return IconButton(
        tooltip: 'Profile and settings',
        onPressed: onPressed,
        style: IconButton.styleFrom(
          fixedSize: const Size.square(TrackXSpace.tap),
          backgroundColor: colors.primaryContainer,
          foregroundColor: colors.onPrimaryContainer,
          shape: const CircleBorder(),
        ),
        icon: face,
      );
    }
    return CircleAvatar(
      radius: TrackXSpace.tap / 2,
      backgroundColor: colors.primaryContainer,
      foregroundColor: colors.onPrimaryContainer,
      child: Padding(padding: const EdgeInsets.all(8), child: face),
    );
  }
}
