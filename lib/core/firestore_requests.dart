import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'app_reliability.dart';
import 'retry.dart';

enum FirestoreIssue {
  limited(
    'Database usage limits may have been reached. Your saved records remain intact. Try again later.',
  ),
  throttled('The database is limiting requests. Try again later.'),
  offline('Check your internet connection and try again.'),
  unavailable('Firestore is temporarily unavailable. Try again shortly.'),
  deadline('The database request timed out. Try again shortly.'),
  contention('The database is busy with another change. Try again shortly.'),
  permission(
    'Firestore denied this request. Check access before trying again.',
  ),
  session(
    'Firestore couldn’t verify this session. Check your connection and sign in again if needed.',
  ),
  configuration(
    'This database request isn’t available in the current configuration.',
  ),
  other('TrackX couldn’t complete the database request. Try again.');

  const FirestoreIssue(this.message);
  final String message;

  static FirestoreIssue fromCode(String code) => switch (code) {
    'resource-exhausted' => limited,
    'too-many-requests' => throttled,
    'network-request-failed' => offline,
    'unavailable' => unavailable,
    'deadline-exceeded' => deadline,
    'aborted' => contention,
    'permission-denied' => permission,
    'unauthenticated' => session,
    'failed-precondition' || 'unimplemented' => configuration,
    _ => other,
  };

  bool get coolsDown => this == limited || this == throttled;
}

class FirestoreFailure implements Exception {
  const FirestoreFailure(this.issue);
  final FirestoreIssue issue;
  String get message => issue.message;
}

/// Process-local request cooldown shared by repositories using one database.
class FirestoreRequests {
  FirestoreRequests({
    DateTime Function()? now,
    this.readAttemptTimeout = const Duration(seconds: 8),
    this.runTimeout = const Duration(seconds: 25),
  }) : _now = now ?? DateTime.now;

  static final _instances = Expando<FirestoreRequests>();
  static FirestoreRequests forDatabase(FirebaseFirestore firestore) =>
      _instances[firestore] ??= FirestoreRequests();

  final DateTime Function() _now;
  final Duration readAttemptTimeout;
  final Duration runTimeout;
  DateTime? _retryAt;
  FirestoreIssue? _limitedBy;

  Future<T> read<T>(Future<T> Function() operation) => run(
    () => retryTransient(() async {
      if (_isCoolingDown) throw FirestoreFailure(_limitedBy!);
      return operation().timeout(readAttemptTimeout);
    }),
    timeout: readAttemptTimeout * 3 + const Duration(seconds: 2),
  );

  bool get _isCoolingDown => _retryAt?.isAfter(_now()) ?? false;

  /// Runs one write attempt at the application layer. The Firestore SDK can
  /// still repeat a transaction when its atomic preconditions require it.
  Future<T> run<T>(Future<T> Function() operation, {Duration? timeout}) async {
    if (_isCoolingDown) throw FirestoreFailure(_limitedBy!);
    try {
      return await operation().timeout(timeout ?? runTimeout);
    } on FirebaseException catch (error) {
      final issue = FirestoreIssue.fromCode(error.code);
      if (issue.coolsDown) {
        final jitter = _now().microsecondsSinceEpoch.remainder(16);
        _retryAt = _now().add(Duration(seconds: 60 + jitter));
        _limitedBy = issue;
      }
      if (kDebugMode) {
        TrackXDiagnostics.instance.breadcrumb('firestore.${issue.name}');
      }
      throw FirestoreFailure(issue);
    } on TimeoutException {
      throw const FirestoreFailure(FirestoreIssue.deadline);
    }
  }
}
