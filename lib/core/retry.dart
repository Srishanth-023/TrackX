import 'dart:async';
import 'dart:math';

import 'package:firebase_core/firebase_core.dart';

import 'app_reliability.dart';

bool isTransientReadError(Object error) {
  if (error is TimeoutException) return true;
  if (error is FirebaseException) {
    return switch (error.code) {
      'unavailable' ||
      'deadline-exceeded' ||
      'aborted' ||
      'network-request-failed' => true,
      _ => false,
    };
  }
  return false;
}

/// Executes a retry-safe read operation with bounded exponential backoff and
/// jitter. Financial mutations must NEVER be wrapped by this helper because
/// retries after uncertain writes require an idempotent operation ID.
Future<T> retryTransient<T>(
  Future<T> Function() operation, {
  int maxAttempts = 3,
  Duration baseDelay = const Duration(milliseconds: 200),
  bool Function(Object error)? shouldRetry,
  bool Function()? isCancelled,
  Random? random,
}) async {
  assert(maxAttempts >= 1);
  final check = shouldRetry ?? isTransientReadError;
  final rng = random ?? Random();

  for (var attempt = 0; ; attempt++) {
    if (isCancelled?.call() == true) {
      throw StateError('Operation cancelled.');
    }
    try {
      return await operation();
    } on Exception catch (error) {
      if (attempt >= maxAttempts - 1 || !check(error)) rethrow;
      TrackXDiagnostics.instance.breadcrumb('network.retry');
      final factor = 1 << attempt;
      final baseMs = baseDelay.inMilliseconds * factor;
      final jitterRatio = 0.75 + rng.nextDouble() * 0.5;
      final delay = Duration(
        milliseconds: max(1, (baseMs * jitterRatio).round()),
      );
      await Future<void>.delayed(delay);
    }
  }
}
