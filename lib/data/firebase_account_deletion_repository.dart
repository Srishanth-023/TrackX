import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/firestore_requests.dart';
import '../features/settings/account_deletion.dart';

class FirebaseAccountDeletionRepository implements AccountDeletionRepository {
  FirebaseAccountDeletionRepository(FirebaseFirestore firestore, String uid)
    : _firestore = firestore,
      _user = firestore.collection('users').doc(uid),
      _requests = FirestoreRequests.forDatabase(firestore);

  final FirebaseFirestore _firestore;
  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;

  static const GetOptions _server = GetOptions(source: Source.server);

  DocumentReference<Map<String, dynamic>> get _wallet =>
      _user.collection('wallets').doc('current');

  DocumentReference<Map<String, dynamic>> get _deletionLock =>
      _user.collection('accountMeta').doc('deletion');

  @override
  Future<bool> hasPendingDeletion() async {
    final snap = await _requests.read(() => _deletionLock.get(_server));
    return snap.exists;
  }

  @override
  Future<bool> hasCloudAccountData() async {
    final profileSnap = await _requests.read(() => _user.get(_server));
    if (profileSnap.exists) return true;
    final walletSnap = await _requests.read(() => _wallet.get(_server));
    if (walletSnap.exists) return true;
    final lockSnap = await _requests.read(() => _deletionLock.get(_server));
    if (lockSnap.exists) return true;
    return !await verifySubcollectionsEmpty();
  }

  @override
  Future<void> activateDeletionLock() async {
    try {
      final existing = await _requests.read(() => _deletionLock.get(_server));
      if (existing.exists) {
        if (existing.data()?['status'] == 'deleting' ||
            existing.data()?['status'] == 'pending') {
          return;
        }
        throw const AccountDeletionFailure(
          'Unable to verify the account deletion lock.',
          retryable: true,
        );
      }
      await _requests.run(
        () => _deletionLock.set({
          'schemaVersion': 1,
          'status': 'deleting',
          'requestedAt': FieldValue.serverTimestamp(),
        }),
      );
    } on FirestoreFailure catch (error) {
      throw _translateFailure(
        error,
        lockActive: false,
        permissionIsReauth: true,
      );
    }
  }

  @override
  Future<int> deleteNextBatch({
    required String collection,
    int limit = accountDeletionBatchLimit,
  }) async {
    final clamped = limit.clamp(1, accountDeletionBatchLimit);
    try {
      final snap = await _requests.read(
        () => _user.collection(collection).limit(clamped).get(_server),
      );
      if (snap.docs.isEmpty) return 0;
      final batch = _firestore.batch();
      for (final doc in snap.docs) {
        batch.delete(doc.reference);
      }
      await _requests.run(() => batch.commit());
      return snap.docs.length;
    } on FirestoreFailure catch (error) {
      throw _translateFailure(error, lockActive: true);
    }
  }

  @override
  Future<bool> verifySubcollectionsEmpty() async {
    try {
      for (final collection in kAccountDeletionOwnedCollections) {
        final snap = await _requests.read(
          () => _user.collection(collection).limit(1).get(_server),
        );
        if (snap.docs.isNotEmpty) return false;
      }
      return true;
    } on FirestoreFailure catch (error) {
      throw _translateFailure(error, lockActive: true);
    }
  }

  @override
  Future<void> deleteRootDocuments() async {
    try {
      final batch = _firestore.batch();
      batch.delete(_wallet);
      batch.delete(_user);
      await _requests.run(() => batch.commit());
    } on FirestoreFailure catch (error) {
      throw _translateFailure(error, lockActive: true);
    }
  }

  @override
  Future<void> clearDeletionLock() async {
    try {
      final snap = await _requests.read(() => _deletionLock.get(_server));
      if (!snap.exists) return;
      await _requests.run(() => _deletionLock.delete());
    } on FirestoreFailure catch (error) {
      throw _translateFailure(
        error,
        lockActive: true,
        permissionIsReauth: true,
      );
    }
  }

  AccountDeletionFailure _translateFailure(
    FirestoreFailure error, {
    required bool lockActive,
    bool permissionIsReauth = false,
  }) {
    if (error.issue == FirestoreIssue.permission && permissionIsReauth) {
      return AccountDeletionFailure(
        'Your recent password verification expired or was denied. Re-enter your password to continue account deletion.',
        needsReauth: true,
        retryable: false,
        lockActive: lockActive,
      );
    }
    if (error.issue == FirestoreIssue.limited ||
        error.issue == FirestoreIssue.throttled) {
      return AccountDeletionFailure(
        'Cloud usage limits paused deletion safely. Wait a moment and retry to finish removing your account.',
        retryable: true,
        lockActive: lockActive,
      );
    }
    if (error.issue == FirestoreIssue.session) {
      return AccountDeletionFailure(
        'Your sign-in session could not be verified. Sign in again and resume deletion.',
        needsReauth: true,
        retryable: false,
        lockActive: lockActive,
      );
    }
    return AccountDeletionFailure(
      error.message,
      retryable: true,
      lockActive: lockActive,
    );
  }
}
