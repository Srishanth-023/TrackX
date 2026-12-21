import 'package:flutter/material.dart';

import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';

class StartupProgress extends StatelessWidget {
  const StartupProgress({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(TrackXSpace.gutter),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const TrackXWordmark(),
                      const SizedBox(height: TrackXSpace.m),
                      Semantics(
                        liveRegion: true,
                        child: Text(message, textAlign: TextAlign.center),
                      ),
                      if (!reduceMotion) ...[
                        const SizedBox(height: TrackXSpace.m),
                        const SizedBox(
                          width: 72,
                          child: LinearProgressIndicator(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(bottom: TrackXSpace.l),
              child: ShimmerBrandLabel(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Minimal "MECXN UTILITIES" label with a light sweep while loading.
class ShimmerBrandLabel extends StatefulWidget {
  const ShimmerBrandLabel({super.key});

  @override
  State<ShimmerBrandLabel> createState() => _ShimmerBrandLabelState();
}

class _ShimmerBrandLabelState extends State<ShimmerBrandLabel>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce != _reduceMotion || !_controller.isAnimating) {
      _reduceMotion = reduce;
      reduce ? _controller.stop() : _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.onSurfaceVariant;
    final highlight = Theme.of(context).colorScheme.onSurface;
    final text = Text(
      'MECXN UTILITIES',
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        letterSpacing: 3,
        fontWeight: FontWeight.w600,
        color: base,
      ),
    );
    return Semantics(
      label: 'MECXN UTILITIES',
      excludeSemantics: true,
      child: _reduceMotion
          ? text
          : AnimatedBuilder(
              animation: _controller,
              child: text,
              builder: (context, child) => ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (rect) {
                  final t = _controller.value * 2 - 0.5;
                  return LinearGradient(
                    colors: [base, highlight, base],
                    stops: const [0.0, 0.5, 1.0],
                    begin: Alignment(-1 + t * 2, 0),
                    end: Alignment(1 + t * 2, 0),
                  ).createShader(rect);
                },
                child: child,
              ),
            ),
    );
  }
}
