import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';
import 'startup_progress.dart';

/// Plays once while the app initializes and restores its session.
class TrackXLaunch extends StatefulWidget {
  const TrackXLaunch({
    super.key,
    required this.child,
    this.waitForHandoff,
    this.onCompleted,
  });

  final Widget child;
  final Future<void> Function()? waitForHandoff;
  final VoidCallback? onCompleted;

  @override
  State<TrackXLaunch> createState() => _TrackXLaunchState();
}

class _TrackXLaunchState extends State<TrackXLaunch>
    with SingleTickerProviderStateMixin {
  static final _launchTheme = trackxTheme(Brightness.light);
  late final _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 820),
  );

  bool _notifiedCompleted = false;

  void _notifyCompleted() {
    if (_notifiedCompleted) return;
    _notifiedCompleted = true;
    Future<void>.microtask(() {
      if (mounted) widget.onCompleted?.call();
    });
  }

  @override
  void initState() {
    super.initState();
    _intro.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _notifyCompleted();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _intro.isCompleted) {
        if (_intro.isCompleted) _notifyCompleted();
        return;
      }
      final waitForHandoff = widget.waitForHandoff;
      if (waitForHandoff != null) await waitForHandoff();
      if (mounted && !_intro.isCompleted) {
        _intro.forward();
      } else if (mounted && _intro.isCompleted) {
        _notifyCompleted();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
      _notifyCompleted();
    }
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
            .82,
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
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: trackxSystemBars(_launchTheme).copyWith(
                  systemNavigationBarColor:
                      _launchTheme.scaffoldBackgroundColor,
                ),
                child: Theme(
                  data: _launchTheme,
                  child: _TrackXReveal(progress: _intro.value),
                ),
              ),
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
      .43,
      .70,
      curve: Curves.easeInOut,
    ).transform(progress);
    final name = const Interval(
      .59,
      .81,
      curve: Curves.easeOut,
    ).transform(progress);
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: Stack(
          children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(TrackXSpace.gutter),
                child: Semantics(
                  label: 'Launching TrackX',
                  excludeSemantics: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 226,
                        height: 136,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Center(
                              child: Opacity(
                                opacity: mark,
                                child: const TrackXLogo(size: 100),
                              ),
                            ),
                            if (mark < 1)
                              RepaintBoundary(
                                child: CustomPaint(
                                  painter: _MoneyTrails(
                                    progress: progress,
                                    opacity: 1 - mark,
                                    indigo: colors.primary,
                                    lilac: colors.primaryContainer,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Opacity(
                        opacity: name,
                        child: Text(
                          'TrackX',
                          style: theme.textTheme.headlineLarge?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: TrackXSpace.l),
                child: Opacity(opacity: name, child: const ShimmerBrandLabel()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoneyTrails extends CustomPainter {
  const _MoneyTrails({
    required this.progress,
    required this.opacity,
    required this.indigo,
    required this.lilac,
  });

  static final _incoming = Path()
    ..moveTo(-55, 56)
    ..cubicTo(-29, 56, -28, 18, 9, 18)
    ..lineTo(84, 18);
  static final _outgoing = Path()
    ..moveTo(150, 66)
    ..cubicTo(92, 65, 71, 107, 35, 87)
    ..lineTo(84, 18);
  static final _incomingMetric = _incoming.computeMetrics().single;
  static final _outgoingMetric = _outgoing.computeMetrics().single;

  final double progress;
  final double opacity;
  final Color indigo;
  final Color lilac;

  @override
  void paint(Canvas canvas, Size size) {
    // The final horizontal and rising strokes land on the supplied mark.
    final scale = size.width < 226 ? size.width / 226 : 1.0;
    canvas.translate(size.width / 2 - 50 * scale, size.height / 2 - 50 * scale);
    canvas.scale(scale);
    _drawTrail(canvas, _incomingMetric, color: indigo, start: .01, end: .58);
    _drawTrail(
      canvas,
      _outgoingMetric,
      color: Color.lerp(indigo, lilac, .43)!,
      start: .08,
      end: .60,
    );
  }

  void _drawTrail(
    Canvas canvas,
    PathMetric metric, {
    required Color color,
    required double start,
    required double end,
  }) {
    final travel = Interval(
      start,
      end,
      curve: Curves.easeInOutCubic,
    ).transform(progress);
    if (travel == 0) return;
    final tail = (travel - .35).clamp(0.0, 1.0);
    final stroke = Paint()
      ..color = color.withValues(alpha: opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      metric.extractPath(tail * metric.length, travel * metric.length),
      stroke,
    );
  }

  @override
  bool shouldRepaint(_MoneyTrails oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.opacity != opacity ||
      oldDelegate.indigo != indigo ||
      oldDelegate.lilac != lilac;
}
