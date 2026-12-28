import 'package:flutter/services.dart';

import '../onboarding/auth_session.dart';

abstract interface class DeletionCheckpointStore {
  Future<bool> isDeletionPending(String scope, String uid);
  Future<void> setDeletionPending(String scope, String uid, bool pending);
}

class AndroidDeletionCheckpointStore implements DeletionCheckpointStore {
  const AndroidDeletionCheckpointStore();

  static const _channel = MethodChannel('trackx/recovery');

  @override
  Future<bool> isDeletionPending(String scope, String uid) async {
    try {
      final result = await _channel.invokeMethod<bool>('isDeletionPending', {
        'scope': scope,
        'uid': uid,
      });
      return result == true;
    } on PlatformException {
      throw const OnboardingFailure(
        'TrackX could not verify local account-deletion recovery. Retry.',
      );
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> setDeletionPending(
    String scope,
    String uid,
    bool pending,
  ) async {
    try {
      await _channel.invokeMethod<void>('setDeletionPending', {
        'scope': scope,
        'uid': uid,
        'pending': pending,
      });
    } on PlatformException {
      throw const AccountDeletionFailure(
        'TrackX could not persist the deletion checkpoint. Retry.',
      );
    } on MissingPluginException {
      // Host widget tests do not provide the Android channel.
    }
  }
}

class InMemoryDeletionCheckpointStore implements DeletionCheckpointStore {
  final Set<String> _pending = {};

  String _key(String scope, String uid) => '$scope::$uid';

  @override
  Future<bool> isDeletionPending(String scope, String uid) async =>
      _pending.contains(_key(scope, uid));

  @override
  Future<void> setDeletionPending(
    String scope,
    String uid,
    bool pending,
  ) async {
    final key = _key(scope, uid);
    if (pending) {
      _pending.add(key);
    } else {
      _pending.remove(key);
    }
  }
}

const int accountDeletionBatchLimit = 100;

/// Ordered list of every account-owned subcollection under `users/{uid}` whose
/// documents must be deleted and verified empty before root cleanup.
const List<String> kAccountDeletionOwnedCollections = <String>[
  'transactions',
  'operations',
  'walletOps',
  'archivedWallets',
  'categories',
  'reminders',
  'reminderOccurrences',
  'debts',
  'debtRepayments',
  'devices',
  'encryption',
];

const Map<String, String> kAccountDeletionCollectionLabels = <String, String>{
  'transactions': 'transaction records',
  'operations': 'receipt records',
  'walletOps': 'wallet logs',
  'archivedWallets': 'archived wallets',
  'categories': 'transaction categories',
  'reminders': 'recurring reminders',
  'reminderOccurrences': 'reminder schedules',
  'debts': 'debt records',
  'debtRepayments': 'repayment records',
  'devices': 'authorized devices',
  'encryption': 'encryption envelopes',
};

enum AccountDeletionStage {
  initializingLock('Securing account deletion'),
  deletingData('Removing cloud financial data'),
  verifyingCleanup('Verifying complete cloud cleanup'),
  deletingRootDocuments('Removing profile and wallets'),
  clearingDeletionLock('Completing cloud cleanup'),
  cleaningLocalState('Clearing local security and reminders'),
  deletingAuthAccount('Deleting authentication account'),
  completed('Account permanently deleted');

  const AccountDeletionStage(this.label);
  final String label;
}

class AccountDeletionProgress {
  const AccountDeletionProgress({
    required this.stage,
    required this.detail,
    this.deletedCount = 0,
    this.currentCollection,
  });

  final AccountDeletionStage stage;
  final String detail;
  final int deletedCount;
  final String? currentCollection;
}

class AccountDeletionFailure implements Exception {
  const AccountDeletionFailure(
    this.message, {
    this.needsReauth = false,
    this.retryable = true,
    this.lockActive = false,
  });

  final String message;
  final bool needsReauth;
  final bool retryable;
  final bool lockActive;

  @override
  String toString() => message;
}

abstract interface class AccountDeletionRepository {
  Future<bool> hasPendingDeletion();
  Future<bool> hasCloudAccountData();
  Future<void> activateDeletionLock();
  Future<int> deleteNextBatch({
    required String collection,
    int limit = accountDeletionBatchLimit,
  });
  Future<bool> verifySubcollectionsEmpty();
  Future<void> deleteRootDocuments();
  Future<void> clearDeletionLock();
}

class LocalAccountCleanup {
  const LocalAccountCleanup({
    required this.clearSecurity,
    required this.clearNotificationsAndReminders,
    required this.clearPendingLedger,
    required this.clearRecoveryState,
    required this.clearTutorialProgress,
    required this.setLocalDeletionPending,
    required this.isLocalDeletionPending,
  });

  final Future<void> Function() clearSecurity;
  final Future<void> Function() clearNotificationsAndReminders;
  final Future<void> Function() clearPendingLedger;
  final Future<void> Function() clearRecoveryState;
  final Future<void> Function() clearTutorialProgress;
  final Future<void> Function(bool pending) setLocalDeletionPending;
  final Future<bool> Function() isLocalDeletionPending;

  Future<void> eraseAll() async {
    await clearNotificationsAndReminders();
    await clearPendingLedger();
    await clearTutorialProgress();
    await clearRecoveryState();
    await clearSecurity();
  }
}

/// Resumable Spark-compatible account deletion coordinator.
///
/// Order of operations:
/// 1. Persist local deletion sentinel & irreversible server `deleting` lock
///    so concurrent devices and older APKs can no longer mutate data.
/// 2. Delete every owned Firestore subcollection in bounded `<= 100` batches.
/// 3. Verify all subcollections are empty on the server.
/// 4. Atomically batch-delete `wallets/current` and `users/{uid}`.
/// 5. Erase local PIN, biometrics, notifications, reminders, pending-ledger,
///    UI state, and tutorial state while the server lock remains active.
/// 6. Clear the server deletion lock once root and local cleanup are complete.
/// 7. Delete the Firebase Authentication user only after all cloud & local
///    cleanup is confirmed.
class AccountDeletionOrchestrator {
  const AccountDeletionOrchestrator({
    required this.repository,
    required this.sessions,
    required this.cleanup,
  });

  final AccountDeletionRepository repository;
  final AuthSessionRepository sessions;
  final LocalAccountCleanup cleanup;

  Future<void> execute({
    required ValueChanged<AccountDeletionProgress> onProgress,
  }) async {
    await cleanup.setLocalDeletionPending(true);

    onProgress(
      const AccountDeletionProgress(
        stage: AccountDeletionStage.initializingLock,
        detail: 'Locking account against any new changes…',
      ),
    );

    final pendingAlready = await repository.hasPendingDeletion();
    final hasCloudData = await repository.hasCloudAccountData();

    if (pendingAlready || hasCloudData) {
      await repository.activateDeletionLock();

      var totalDeleted = 0;
      for (final collection in kAccountDeletionOwnedCollections) {
        final friendly =
            kAccountDeletionCollectionLabels[collection] ?? collection;
        onProgress(
          AccountDeletionProgress(
            stage: AccountDeletionStage.deletingData,
            detail: 'Removing $friendly…',
            deletedCount: totalDeleted,
            currentCollection: collection,
          ),
        );
        while (true) {
          final removed = await repository.deleteNextBatch(
            collection: collection,
            limit: accountDeletionBatchLimit,
          );
          if (removed <= 0) break;
          totalDeleted += removed;
          onProgress(
            AccountDeletionProgress(
              stage: AccountDeletionStage.deletingData,
              detail: 'Removing $friendly ($totalDeleted items cleared)…',
              deletedCount: totalDeleted,
              currentCollection: collection,
            ),
          );
        }
      }

      var verifiedClean = false;
      for (var pass = 0; pass < 3; pass++) {
        onProgress(
          AccountDeletionProgress(
            stage: AccountDeletionStage.verifyingCleanup,
            detail: 'Verifying all cloud financial records are removed…',
            deletedCount: totalDeleted,
          ),
        );
        if (await repository.verifySubcollectionsEmpty()) {
          verifiedClean = true;
          break;
        }
        for (final collection in kAccountDeletionOwnedCollections) {
          while (true) {
            final removed = await repository.deleteNextBatch(
              collection: collection,
              limit: accountDeletionBatchLimit,
            );
            if (removed <= 0) break;
            totalDeleted += removed;
          }
        }
      }

      if (!verifiedClean) {
        throw const AccountDeletionFailure(
          'Some cloud financial records are still present. Your account remains locked for deletion—tap Retry to complete cleanup.',
          retryable: true,
          lockActive: true,
        );
      }

      onProgress(
        AccountDeletionProgress(
          stage: AccountDeletionStage.deletingRootDocuments,
          detail: 'Removing your profile and wallet balances…',
          deletedCount: totalDeleted,
        ),
      );
      await repository.deleteRootDocuments();
    }

    onProgress(
      const AccountDeletionProgress(
        stage: AccountDeletionStage.cleaningLocalState,
        detail: 'Clearing local security lock, notifications, and cache?',
      ),
    );
    await cleanup.eraseAll();

    if (pendingAlready || hasCloudData) {
      onProgress(
        const AccountDeletionProgress(
          stage: AccountDeletionStage.clearingDeletionLock,
          detail: 'Finalizing cloud cleanup?',
        ),
      );
      await repository.clearDeletionLock();
    }

    onProgress(
      const AccountDeletionProgress(
        stage: AccountDeletionStage.deletingAuthAccount,
        detail: 'Closing your TrackX sign-in account…',
      ),
    );
    try {
      await sessions.deleteCurrentUser();
    } on OnboardingFailure catch (error) {
      final needsReauth = error.message.toLowerCase().contains('expired');
      throw AccountDeletionFailure(
        error.message,
        needsReauth: needsReauth,
        retryable: !needsReauth,
        lockActive: false,
      );
    }

    await cleanup.setLocalDeletionPending(false);
    onProgress(
      const AccountDeletionProgress(
        stage: AccountDeletionStage.completed,
        detail: 'Your TrackX account and data have been permanently deleted.',
      ),
    );
  }
}
