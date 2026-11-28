import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';

/// Plays once while the app initializes and restores its session.
class TrackXLaunch extends StatefulWidget {
  const TrackXLaunch({super.key, required this.child, this.waitForHandoff});

  final Widget child;
  final Future<void> Function()? waitForHandoff;

  @override
  State<TrackXLaunch> createState() => _TrackXLaunchState();
}

class _TrackXLaunchState extends State<TrackXLaunch>
    with SingleTickerProviderStateMixin {
  late final _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _intro.isCompleted) return;
      final waitForHandoff = widget.waitForHandoff;
      if (waitForHandoff != null) await waitForHandoff();
      if (mounted && !_intro.isCompleted) _intro.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _intro.value = 1;
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _intro,
    child: widget.child,
    builder: (context, child) {
      final showing = !_intro.isCompleted;
      final opacity =
          1 -
          const Interval(
            .78,
            1,
            curve: Curves.easeInOut,
          ).transform(_intro.value);
      return Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: showing && opacity == 1,
            child: ExcludeFocus(
              excluding: showing,
              child: IgnorePointer(
                ignoring: showing,
                child: ExcludeSemantics(excluding: showing, child: child!),
              ),
            ),
          ),
          if (showing)
            Opacity(
              opacity: opacity,
              child: _TrackXReveal(progress: _intro.value),
            ),
        ],
      );
    },
  );
}

class _TrackXReveal extends StatelessWidget {
  const _TrackXReveal({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final mark = const Interval(
      0,
      .56,
      curve: Curves.easeOutCubic,
    ).transform(progress);
    final name = const Interval(
      .24,
      .7,
      curve: Curves.easeOutCubic,
    ).transform(progress);
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(TrackXSpace.gutter),
            child: Semantics(
              label: 'Launching TrackX',
              excludeSemantics: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 152,
                    child: CustomPaint(
                      painter: _LaunchArcs(
                        progress: mark,
                        color: colors.primary,
                      ),
                      child: Center(
                        child: Transform.scale(
                          scale: .72 + .28 * mark,
                          child: const TrackXLogo(size: 106),
                        ),
                      ),
                    ),
                  ),
                  Opacity(
                    opacity: name,
                    child: Transform.translate(
                      offset: Offset(0, 10 * (1 - name)),
                      child: Text(
                        'TrackX',
                        style: theme.textTheme.headlineLarge?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LaunchArcs extends CustomPainter {
  const _LaunchArcs({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final circle = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.shortestSide / 2 - 5,
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    stroke.color = color.withValues(alpha: .20);
    canvas.drawArc(
      circle,
      -math.pi * .86,
      math.pi * .95 * progress,
      false,
      stroke,
    );
    stroke.color = color.withValues(alpha: .42);
    canvas.drawArc(
      circle,
      math.pi * .20,
      math.pi * .48 * progress,
      false,
      stroke,
    );
  }

  @override
  bool shouldRepaint(_LaunchArcs oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
