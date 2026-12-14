import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/firestore_requests.dart';
import 'package:trackx/core/retry.dart';

FirebaseException _error(String code) =>
    FirebaseException(plugin: 'cloud_firestore', code: code);

void main() {
  test(
    'quota stops retry and gates reads and writes until the cooldown expires',
    () async {
      var now = DateTime.utc(2026, 11, 30);
      final requests = FirestoreRequests(now: () => now);
      var networkCalls = 0;
      Future<int> request() async {
        networkCalls++;
        throw _error('resource-exhausted');
      }

      final limited = throwsA(
        isA<FirestoreFailure>().having(
          (failure) => failure.issue,
          'issue',
          FirestoreIssue.limited,
        ),
      );
      await expectLater(requests.read(request), limited);
      await expectLater(requests.run(request), limited);
      await expectLater(requests.read(request), limited);
      expect(networkCalls, 1);
      now = now.add(const Duration(seconds: 80));
      expect(await requests.read(() async => ++networkCalls), 2);
    },
  );

  test(
    'transient reads recover but authorization and writes do not retry',
    () async {
      final requests = FirestoreRequests();
      var calls = 0;
      expect(
        await requests.read(() async {
          if (++calls < 3) throw _error('unavailable');
          return calls;
        }),
        3,
      );
      for (final code in [
        'permission-denied',
        'unauthenticated',
        'failed-precondition',
      ]) {
        var attempts = 0;
        await expectLater(
          requests.read(() async {
            attempts++;
            throw _error(code);
          }),
          throwsA(isA<FirestoreFailure>()),
        );
        expect(attempts, 1);
      }
      await expectLater(
        requests.run(() async {
          calls++;
          throw _error('deadline-exceeded');
        }),
        throwsA(
          isA<FirestoreFailure>().having(
            (failure) => failure.issue,
            'issue',
            FirestoreIssue.deadline,
          ),
        ),
      );
      expect(calls, 4);
      expect(isTransientReadError(_error('too-many-requests')), isFalse);
      expect(
        FirestoreIssue.fromCode('too-many-requests'),
        FirestoreIssue.throttled,
      );
      expect(
        FirestoreIssue.fromCode('network-request-failed'),
        FirestoreIssue.offline,
      );
      expect(FirestoreIssue.fromCode('aborted'), FirestoreIssue.contention);

      var throttleNow = DateTime.utc(2026, 11, 30, 1);
      final throttledRequests = FirestoreRequests(now: () => throttleNow);
      var throttleCalls = 0;
      Future<void> failThrottle() async {
        throttleCalls++;
        throw _error('too-many-requests');
      }

      await expectLater(
        throttledRequests.read(failThrottle),
        throwsA(
          isA<FirestoreFailure>().having(
            (f) => f.issue,
            'issue',
            FirestoreIssue.throttled,
          ),
        ),
      );
      await expectLater(
        throttledRequests.read(failThrottle),
        throwsA(isA<FirestoreFailure>()),
      );
      expect(throttleCalls, 1);
      throttleNow = throttleNow.add(const Duration(seconds: 80));
      expect(await throttledRequests.read(() async => 'ok'), 'ok');
    },
  );

  test(
    'stalled reads retry bounded attempts and fail with FirestoreIssue.deadline',
    () async {
      final requests = FirestoreRequests(
        readAttemptTimeout: const Duration(milliseconds: 25),
      );
      var readAttempts = 0;
      await expectLater(
        requests.read(() async {
          readAttempts++;
          await Completer<void>().future;
          return 1;
        }),
        throwsA(
          isA<FirestoreFailure>().having(
            (failure) => failure.issue,
            'issue',
            FirestoreIssue.deadline,
          ),
        ),
      );
      expect(readAttempts, 3);

      var recoveredAttempts = 0;
      final recovered = await requests.read(() async {
        recoveredAttempts++;
        if (recoveredAttempts == 1) {
          await Completer<void>().future;
        }
        return 'ok';
      });
      expect(recovered, 'ok');
      expect(recoveredAttempts, 2);

      var runAttempts = 0;
      final writeRequests = FirestoreRequests(
        runTimeout: const Duration(milliseconds: 25),
      );
      await expectLater(
        writeRequests.run(() async {
          runAttempts++;
          await Completer<void>().future;
        }),
        throwsA(
          isA<FirestoreFailure>().having(
            (failure) => failure.issue,
            'issue',
            FirestoreIssue.deadline,
          ),
        ),
      );
      expect(runAttempts, 1);
    },
  );
}
