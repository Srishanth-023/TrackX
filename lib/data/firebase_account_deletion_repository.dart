import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/firestore_requests.dart';
import '../features/onboarding/account_deletion.dart';

class FirebaseAccountDeletionRepository implements AccountDeletionRepository {
  FirebaseAccountDeletionRepository(this._firestore);

  final FirebaseFirestore _firestore;
  FirestoreRequests get _requests => FirestoreRequests.forDatabase(_firestore);
  static const GetOptions _server = GetOptions(source: Source.server);
  static const int _batchLimit = 50;

  DocumentReference<Map<String, dynamic>> _profile(String uid) =>
      _firestore.collection('users').doc(uid);

  DocumentReference<Map<String, dynamic>> _deletionMarker(String uid) =>
      _profile(uid).collection('accountMeta').doc('deletion');

  @override
  Future<bool> isDeletionPending(String uid) => _requests.read(() async {
    final snapshot = await _deletionMarker(uid).get(_server);
    return snapshot.exists;
  });

  @override
  Future<void> markDeletionPending(String uid) => _requests.run(() async {
    final marker = _deletionMarker(uid);
    final existing = await marker.get(_server);
    if (existing.exists) return;
    await marker.set({
      'schemaVersion': 1,
      'status': 'pending',
      'requestedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  });

  @override
  Future<void> deleteAllCloudData(
    String uid, {
    void Function(String stage, int deletedCount)? onProgress,
  }) async {
    final user = _profile(uid);
    var deletedTotal = 0;

    final collections = <(String label, String path)>[
      ('Removing repayment records…', 'debtRepayments'),
      ('Removing debt records…', 'debts'),
      ('Removing reminder history…', 'reminderOccurrences'),
      ('Removing custom reminders…', 'reminders'),
      ('Removing transactions…', 'transactions'),
      ('Removing audit operations…', 'operations'),
      ('Removing wallet operations…', 'walletOps'),
      ('Removing archived wallets…', 'archivedWallets'),
    ];

    for (final (label, collectionName) in collections) {
      onProgress?.call(label, deletedTotal);
      final ref = user.collection(collectionName);
      while (true) {
        final page = await _requests.read(
          () => ref.limit(_batchLimit).get(_server),
        );
        if (page.docs.isEmpty) break;
        final batch = _firestore.batch();
        for (final doc in page.docs) {
          batch.delete(doc.reference);
        }
        await _requests.run(batch.commit);
        deletedTotal += page.docs.length;
        onProgress?.call(label, deletedTotal);
      }
    }

    onProgress?.call('Removing wallets…', deletedTotal);
    final walletRef = user.collection('wallets').doc('current');
    final walletSnap = await _requests.read(() => walletRef.get(_server));
    if (walletSnap.exists) {
      await _requests.run(() => walletRef.delete());
      deletedTotal += 1;
      onProgress?.call('Removing wallets…', deletedTotal);
    }

    onProgress?.call('Removing profile…', deletedTotal);
    final profileSnap = await _requests.read(() => user.get(_server));
    if (profileSnap.exists) {
      await _requests.run(() => user.delete());
      deletedTotal += 1;
      onProgress?.call('Removing profile…', deletedTotal);
    }

    // Verify all collections and root docs are completely empty before
    // removing the authoritative deletion freeze marker.
    onProgress?.call('Verifying cloud cleanup…', deletedTotal);
    for (final (_, collectionName) in collections) {
      final remaining = await _requests.read(
        () => user.collection(collectionName).limit(1).get(_server),
      );
      if (remaining.docs.isNotEmpty) {
        throw AccountDeletionFailure(
          'Remaining cloud records could not yet be verified as deleted ($collectionName). Retry deletion to finish.',
        );
      }
    }
    final remainingWallet = await _requests.read(() => walletRef.get(_server));
    final remainingProfile = await _requests.read(() => user.get(_server));
    if (remainingWallet.exists || remainingProfile.exists) {
      throw const AccountDeletionFailure(
        'Cloud profile or wallet document still exists. Retry deletion to finish.',
      );
    }

    final marker = _deletionMarker(uid);
    final markerSnap = await _requests.read(() => marker.get(_server));
    if (markerSnap.exists) {
      await _requests.run(() => marker.delete());
    }
  }
}
