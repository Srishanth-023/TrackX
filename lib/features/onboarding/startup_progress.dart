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
      body: Center(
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
                const SizedBox(width: 72, child: LinearProgressIndicator()),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
