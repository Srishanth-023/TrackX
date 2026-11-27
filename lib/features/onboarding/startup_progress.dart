import 'package:flutter/material.dart';

class StartupProgress extends StatelessWidget {
  const StartupProgress({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final wordmark = Text(
      'TrackX',
      style: theme.textTheme.displaySmall?.copyWith(
        fontWeight: FontWeight.w700,
        color: theme.colorScheme.primary,
      ),
    );
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (reduceMotion)
              wordmark
            else
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.88, end: 1),
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOut,
                child: wordmark,
                builder: (context, scale, child) =>
                    Transform.scale(scale: scale, child: child),
              ),
            const SizedBox(height: 24),
            if (reduceMotion)
              Semantics(liveRegion: true, child: Text(message))
            else
              CircularProgressIndicator(semanticsLabel: message),
          ],
        ),
      ),
    );
  }
}
