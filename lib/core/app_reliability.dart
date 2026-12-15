import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app/app_environment.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/auth_session.dart';

enum AppErrorCategory {
  recoverable('Recoverable'),
  network('Network'),
  authentication('Authentication'),
  database('Database'),
  financialOperation('Financial operation'),
  configuration('Configuration'),
  unexpectedRuntime('Unexpected runtime'),
  fatal('Fatal');

  const AppErrorCategory(this.label);
  final String label;
}

class ClassifiedError {
  const ClassifiedError({
    required this.category,
    required this.fatal,
    required this.userMessage,
    required this.sanitizedType,
  });

  final AppErrorCategory category;
  final bool fatal;
  final String userMessage;
  final String sanitizedType;
}

class DiagnosticEvent {
  const DiagnosticEvent({
    required this.timestampUtc,
    required this.category,
    required this.fatal,
    required this.type,
    required this.operation,
    this.frames = const [],
  });

  final DateTime timestampUtc;
  final AppErrorCategory category;
  final bool fatal;
  final String type;
  final String operation;
  final List<String> frames;
}

class DiagnosticBreadcrumb {
  const DiagnosticBreadcrumb(this.timestampUtc, this.tag);

  final DateTime timestampUtc;
  final String tag;
}

ClassifiedError classifyError(Object error) {
  final rawType = error.runtimeType.toString();
  if (error is BuildConfigurationFailure) {
    return ClassifiedError(
      category: AppErrorCategory.configuration,
      fatal: true,
      userMessage: 'This build configuration is unavailable.',
      sanitizedType: rawType,
    );
  }
  if (error is LedgerFailure) {
    final category = error.uncertain
        ? AppErrorCategory.network
        : AppErrorCategory.financialOperation;
    return ClassifiedError(
      category: category,
      fatal: false,
      userMessage: error.message,
      sanitizedType: error.uncertain ? '$rawType(uncertain)' : rawType,
    );
  }
  if (error is OnboardingFailure) {
    final lower = error.message.toLowerCase();
    final network = lower.contains('connection') || lower.contains('internet');
    return ClassifiedError(
      category: network
          ? AppErrorCategory.network
          : AppErrorCategory.authentication,
      fatal: false,
      userMessage: error.message,
      sanitizedType: rawType,
    );
  }
  if (error is TimeoutException) {
    return ClassifiedError(
      category: AppErrorCategory.network,
      fatal: false,
      userMessage:
          'The request timed out. Check your connection and try again.',
      sanitizedType: rawType,
    );
  }
  if (error is FirebaseException) {
    final code = error.code;
    final category = switch (code) {
      'network-request-failed' ||
      'unavailable' ||
      'deadline-exceeded' => AppErrorCategory.network,
      'unauthenticated' ||
      'user-token-expired' ||
      'invalid-credential' => AppErrorCategory.authentication,
      _ when error.plugin == 'firebase_auth' => AppErrorCategory.authentication,
      _ => AppErrorCategory.database,
    };
    final message = switch (category) {
      AppErrorCategory.network =>
        'No internet connection or service unavailable. Please try again.',
      AppErrorCategory.authentication =>
        'Your session could not be verified. Sign in again to continue.',
      _ => 'TrackX couldn’t complete the database request. Try again.',
    };
    return ClassifiedError(
      category: category,
      fatal: false,
      userMessage: message,
      sanitizedType: '$rawType(${error.plugin}:$code)',
    );
  }
  if (error is FormatException ||
      error is StateError ||
      error is ArgumentError) {
    return ClassifiedError(
      category: AppErrorCategory.recoverable,
      fatal: false,
      userMessage:
          'TrackX encountered unexpected local data and recovered safely.',
      sanitizedType: rawType,
    );
  }
  if (error is Error) {
    return ClassifiedError(
      category: AppErrorCategory.fatal,
      fatal: true,
      userMessage: 'TrackX ran into an unexpected error and needs to recover.',
      sanitizedType: rawType,
    );
  }
  return ClassifiedError(
    category: AppErrorCategory.unexpectedRuntime,
    fatal: false,
    userMessage: 'Something went wrong. Please try again.',
    sanitizedType: rawType,
  );
}

class TrackXDiagnostics {
  TrackXDiagnostics._();

  static final instance = TrackXDiagnostics._();
  static const int maxBreadcrumbs = 80;
  static const int maxEvents = 60;

  final ListQueue<DiagnosticBreadcrumb> _breadcrumbs = ListQueue();
  final ListQueue<DiagnosticEvent> _events = ListQueue();
  String? _nativeCrashSummary;

  List<DiagnosticBreadcrumb> get breadcrumbs =>
      List.unmodifiable(_breadcrumbs.toList(growable: false));
  List<DiagnosticEvent> get events =>
      List.unmodifiable(_events.toList(growable: false));
  String? get nativeCrashSummary => _nativeCrashSummary;

  void setNativeCrashSummary(String? value) {
    _nativeCrashSummary = value;
  }

  void breadcrumb(String tag) {
    if (_breadcrumbs.length >= maxBreadcrumbs) _breadcrumbs.removeFirst();
    _breadcrumbs.addLast(DiagnosticBreadcrumb(DateTime.now().toUtc(), tag));
  }

  ClassifiedError recordError(
    Object error,
    StackTrace? stack, {
    String operation = 'runtime',
    bool? fatalOverride,
  }) {
    final classified = classifyError(error);
    final fatal = fatalOverride ?? classified.fatal;
    if (_events.length >= maxEvents) _events.removeFirst();
    _events.addLast(
      DiagnosticEvent(
        timestampUtc: DateTime.now().toUtc(),
        category: classified.category,
        fatal: fatal,
        type: classified.sanitizedType,
        operation: operation,
        frames: _sanitizeStack(stack),
      ),
    );
    if (kDebugMode) {
      debugPrint(
        'TrackXDiagnostic [${classified.category.label}] '
        'op=$operation fatal=$fatal type=${classified.sanitizedType}',
      );
    }
    return classified;
  }

  void clearTemporary() {
    _breadcrumbs.clear();
    _events.clear();
  }

  static List<String> _sanitizeStack(StackTrace? stack) {
    if (stack == null) return const [];
    final frames = <String>[];
    for (final line in stack.toString().split('\n')) {
      final match = RegExp(
        r'(package:trackx/[^\s)]+|dart:[^\s)]+)',
      ).firstMatch(line);
      if (match != null) {
        frames.add(match.group(1)!);
        if (frames.length == 6) break;
      }
    }
    return List.unmodifiable(frames);
  }

  String exportReport({
    required String environment,
    String? version,
    String? build,
  }) {
    final buffer = StringBuffer()
      ..writeln('TrackX Sanitized Diagnostics')
      ..writeln('Generated: ${DateTime.now().toUtc().toIso8601String()}')
      ..writeln('Environment: $environment')
      ..writeln('Version: ${version ?? 'unknown'} (${build ?? 'unknown'})');
    if (_nativeCrashSummary case final native?) {
      buffer.writeln('Previous Native Crash: $native');
    }
    buffer.writeln('Recent Events (${_events.length}):');
    if (_events.isEmpty) {
      buffer.writeln('  none');
    } else {
      for (final event in _events.toList().reversed.take(15)) {
        buffer.writeln(
          '  ${event.timestampUtc.toIso8601String()} | ${event.category.label} '
          '| fatal=${event.fatal} | ${event.operation} | ${event.type}',
        );
        if (event.frames.isNotEmpty) {
          buffer.writeln('    at ${event.frames.join(' <- ')}');
        }
      }
    }
    buffer.writeln('Breadcrumbs (${_breadcrumbs.length}):');
    if (_breadcrumbs.isEmpty) {
      buffer.writeln('  none');
    } else {
      for (final crumb in _breadcrumbs.toList().reversed.take(20)) {
        buffer.writeln(
          '  ${crumb.timestampUtc.toIso8601String()} | ${crumb.tag}',
        );
      }
    }
    return buffer.toString().trimRight();
  }
}

void runTrackXGuarded(void Function() runner) {
  // Automated widget/integration tests initialize a test binding and child Zone
  // before invoking app.main(); overriding FlutterError.onError inside that Zone
  // violates TestWidgetsFlutterBinding invariants.
  if (BindingBase.debugBindingType() != null ||
      !identical(Zone.current, Zone.root)) {
    runner();
    return;
  }
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      FlutterError.onError = (details) {
        TrackXDiagnostics.instance.recordError(
          details.exception,
          details.stack,
          operation: details.context?.toDescription() ?? 'flutter.framework',
        );
        if (kDebugMode) {
          FlutterError.presentError(details);
        }
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        final classified = TrackXDiagnostics.instance.recordError(
          error,
          stack,
          operation: 'platform.dispatcher',
        );
        return !classified.fatal;
      };
      if (!kIsWeb) {
        final port = RawReceivePort((dynamic pair) {
          if (pair is List && pair.length == 2) {
            final err = pair[0] ?? StateError('Isolate error');
            final stack = pair[1] is String
                ? StackTrace.fromString(pair[1] as String)
                : null;
            TrackXDiagnostics.instance.recordError(
              err,
              stack,
              operation: 'isolate.error',
            );
          }
        });
        Isolate.current.addErrorListener(port.sendPort);
      }
      ErrorWidget.builder = (details) {
        final classified = TrackXDiagnostics.instance.recordError(
          details.exception,
          details.stack,
          operation: 'widget.build',
        );
        return TrackXErrorFallback(message: classified.userMessage);
      };
      runner();
    },
    (error, stack) {
      TrackXDiagnostics.instance.recordError(
        error,
        stack,
        operation: 'zone.uncaught',
      );
    },
  );
}

/// Minimal-dependency fallback widget rendered when a subtree fails to build.
class TrackXErrorFallback extends StatelessWidget {
  const TrackXErrorFallback({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFFF5F5F7),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFF4338CA),
                        size: 28,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'This view couldn’t load',
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF171923),
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        message,
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          color: Color(0xFF636B79),
                          decoration: TextDecoration.none,
                        ),
                      ),
                      if (onRetry != null) ...[
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: onRetry,
                          child: const Text('Try again'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
