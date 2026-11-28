import 'package:flutter/material.dart';

import '../../app/trackx_theme.dart';

class TrackXWordmark extends StatelessWidget {
  const TrackXWordmark({super.key});

  @override
  Widget build(BuildContext context) => Text(
    'TrackX',
    style: Theme.of(context).textTheme.headlineLarge?.copyWith(
      color: Theme.of(context).colorScheme.primary,
      fontWeight: FontWeight.w800,
    ),
  );
}

class StartupProgress extends StatelessWidget {
  const StartupProgress({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(TrackXSpace.gutter),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (reduceMotion)
                const TrackXWordmark()
              else
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  child: const TrackXWordmark(),
                  builder: (context, value, child) => Opacity(
                    opacity: .5 + .5 * value,
                    child: Transform.scale(
                      scale: .94 + .06 * value,
                      child: child,
                    ),
                  ),
                ),
              const SizedBox(height: TrackXSpace.l),
              Semantics(
                liveRegion: true,
                child: Text(message, textAlign: TextAlign.center),
              ),
              if (!reduceMotion) ...[
                const SizedBox(height: TrackXSpace.m),
                const SizedBox(width: 72, child: LinearProgressIndicator()),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
