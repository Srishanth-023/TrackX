import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/firestore_requests.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/onboarding/auth_session.dart';
import 'package:trackx/features/onboarding/session_gate.dart';

class _SessionRepository implements AuthSessionRepository {
  final subscriptions = <StreamController<AuthSession>>[];

  @override
  Stream<AuthSession> watch() {
    final controller = StreamController<AuthSession>();
    subscriptions.add(controller);
    return controller.stream;
  }

  @override
  Future<String> createAccount(String email, String password) async =>
      throw UnimplementedError();

  @override
  Future<void> signIn(String email, String password) async =>
      throw UnimplementedError();

  @override
  Future<void> reauthenticate(String password) async =>
      throw UnimplementedError();

  @override
  Future<void> sendPasswordReset(String email) async =>
      throw UnimplementedError();

  @override
  Future<void> signOut() async => throw UnimplementedError();

  @override
  Future<void> deleteCurrentUser() async => throw UnimplementedError();
}

class _AccountRepository implements AccountSetupRepository {
  @override
  Future<ProfileDraft> readProfile(String uid) async =>
      ProfileDraft('user', 'Sam');

  @override
  Future<void> updateProfile(
    String uid,
    ProfileDraft previous,
    ProfileDraft draft,
  ) async => throw UnimplementedError();

  @override
  HomeViewModel homeFor(String uid) => const HomeViewModel(
    wallet: FakeWalletRepository(null),
    profile: FakeProfileRepository(null),
  );

  @override
  Future<void> initialize(String uid, ProfileDraft draft) async =>
      throw UnimplementedError();

  @override
  Future<bool> isInitialized(String uid) async => true;
}

class _TimeoutOnceAccountRepository extends _AccountRepository {
  var _calls = 0;

  @override
  Future<bool> isInitialized(String uid) async {
    _calls++;
    if (_calls == 1) {
      throw const FirestoreFailure(FirestoreIssue.deadline);
    }
    return true;
  }
}

void main() {
  late _SessionRepository repository;

  Widget app() => MaterialApp(
    home: SessionGate(
      repository: repository,
      accounts: _AccountRepository(),
      home: (uid, home) => const Text('Account ready'),
    ),
  );

  setUp(() => repository = _SessionRepository());
  tearDown(() async {
    for (final controller in repository.subscriptions) {
      await controller.close();
    }
  });

  testWidgets('waits for Auth before deciding whether a session exists', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    expect(find.text('Restoring your session'), findsOneWidget);

    repository.subscriptions.single.add(const AuthSession('test-uid'));
    await tester.pumpAndSettle();
    expect(find.text('Account ready'), findsOneWidget);
    expect(find.textContaining('test-uid'), findsNothing);

    repository.subscriptions.single.add(const AuthSession(null));
    await tester.pumpAndSettle();
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.text('Account ready'), findsNothing);
  });

  testWidgets('an Auth error keeps the session unknown and can be retried', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    repository.subscriptions.single.addError(StateError('Internal Auth error'));
    await tester.pumpAndSettle();

    expect(find.text('TrackX couldn’t check your session.'), findsOneWidget);
    expect(find.text('Forgot password?'), findsNothing);
    expect(find.textContaining('Internal Auth error'), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(repository.subscriptions, hasLength(2));
    expect(find.text('Restoring your session'), findsOneWidget);
    repository.subscriptions.last.add(const AuthSession('restored-uid'));
    await tester.pumpAndSettle();
    expect(find.text('Account ready'), findsOneWidget);
  });

  testWidgets(
    'profile check timeout stops loading, shows retryable error, and recovers on retry',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SessionGate(
            repository: repository,
            accounts: _TimeoutOnceAccountRepository(),
            home: (uid, home) => const Text('Account ready'),
          ),
        ),
      );
      repository.subscriptions.single.add(const AuthSession('existing-uid'));
      await tester.pumpAndSettle();

      expect(find.text('Checking your profile'), findsNothing);
      expect(find.text(FirestoreIssue.deadline.message), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Account ready'), findsOneWidget);
    },
  );
}
