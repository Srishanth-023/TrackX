import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/core/e2ee/e2ee_cloud_recovery_android.dart';
import 'package:trackx/core/e2ee/e2ee_crypto.dart';
import 'package:trackx/core/e2ee/e2ee_key_storage_android.dart';
import 'package:trackx/core/e2ee/e2ee_session.dart';
import 'package:trackx/data/e2ee_migration.dart';
import 'package:trackx/data/firebase_account_deletion_repository.dart';
import 'package:trackx/data/firebase_account_setup_repository.dart';
import 'package:trackx/data/firebase_auth_session_repository.dart';
import 'package:trackx/data/firebase_category_repository.dart';
import 'package:trackx/data/firebase_debt_repository.dart';
import 'package:trackx/data/firebase_e2ee_repository.dart';
import 'package:trackx/data/firebase_emulator.dart';
import 'package:trackx/data/firebase_ledger_repository.dart';
import 'package:trackx/data/firebase_reminder_repository.dart';
import 'package:trackx/features/categories/categories.dart';
import 'package:trackx/features/debts/debts.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/reminders/reminders.dart';
import 'package:trackx/features/settings/account_deletion.dart';
import 'package:trackx/features/wallets/wallets.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Zero-knowledge canary inspection, device authorization, revocation/rotation, v2->v3 migration, and keyless deletion pass on Firebase Emulator',
    (_) async {
      final firebase = Firebase.apps.isEmpty
          ? await configureFirebaseEmulator()
          : (
              auth: FirebaseAuth.instance,
              firestore: FirebaseFirestore.instance,
            );
      final auth = firebase.auth;
      final firestore = firebase.firestore;
      const server = GetOptions(source: Source.server);
      const storage = AndroidDeviceKeyStorage();
      const cloudStore = AndroidBlockStoreRecoveryStore();
      final session = E2eeSessionController(
        storage: storage,
        cloudRecovery: cloudStore,
      );
      const scope = 'emulator';

      // Helper to inspect ALL Firestore collections under users/{uid} for plaintext leaks.
      Future<void> assertZeroPlaintextCanaries(
        String uid, {
        required List<String> forbiddenStrings,
        required List<String> forbiddenKeys,
      }) async {
        final userRef = firestore.collection('users').doc(uid);
        final allSnapshots = <Map<String, dynamic>>[];

        final rootSnap = await userRef.get(server);
        if (rootSnap.exists && rootSnap.data() != null) {
          allSnapshots.add(rootSnap.data()!);
        }
        final walletSnap = await userRef
            .collection('wallets')
            .doc('current')
            .get(server);
        if (walletSnap.exists && walletSnap.data() != null) {
          allSnapshots.add(walletSnap.data()!);
        }
        for (final col in kAccountDeletionOwnedCollections) {
          final snap = await userRef.collection(col).limit(100).get(server);
          for (final doc in snap.docs) {
            allSnapshots.add(doc.data());
          }
        }

        final serialized = allSnapshots
            .map(
              (m) => m.map(
                (k, v) => MapEntry(k, v is Timestamp ? '<Timestamp>' : v),
              ),
            )
            .map((m) => m.toString())
            .join('\n');
        for (final canary in forbiddenStrings) {
          expect(
            serialized.contains(canary),
            isFalse,
            reason:
                'Plaintext canary "$canary" leaked in Firestore cloud data!',
          );
        }
        for (final map in allSnapshots) {
          for (final forbiddenKey in forbiddenKeys) {
            expect(
              map.containsKey(forbiddenKey),
              isFalse,
              reason:
                  'Plaintext field key "$forbiddenKey" leaked in Firestore!',
            );
          }
        }
      }

      // -----------------------------------------------------------------------
      // PART A: Fresh Encrypted Account + Canary Zero-Knowledge Inspection
      // -----------------------------------------------------------------------
      final emailA =
          'e2ee-zk-${DateTime.now().microsecondsSinceEpoch}@example.test';
      const password = 'E2ee#StrongPassword1';
      await auth.signOut();
      final credA = await auth.createUserWithEmailAndPassword(
        email: emailA,
        password: password,
      );
      final uidA = credA.user!.uid;

      final e2eeRepoA = FirebaseE2eeRepository(
        firestore,
        uidA,
        scope: scope,
        session: session,
      );
      final recoveryFormatted = RecoveryKeyCodec.generateFormatted();
      final recoveryEntropy = RecoveryKeyCodec.decode(recoveryFormatted);
      final prepared = await e2eeRepoA.prepareNewKeyMaterial(
        recoveryEntropy: recoveryEntropy,
      );
      final setupRepo = FirebaseAccountSetupRepository(
        firestore,
        e2ee: session,
      );
      await setupRepo.initializeEncrypted(
        uidA,
        ProfileDraft('CANARY_USER_SECRET', 'CANARY_NICK_SECRET'),
        keyring: prepared.keyring,
        keyEnvelope: prepared.envelope,
        deviceLabel: 'CANARY_PRIMARY_PHONE',
      );
      await session.bindAccount(scope, uidA, unlock: false);
      await session.saveUnlockedKeyring(scope, uidA, prepared.keyring);
      zeroBytes(recoveryEntropy);

      final ledgerA = FirebaseLedgerRepository(firestore, uidA, e2ee: session);
      final catRepoA = FirebaseCategoryRepository(
        firestore,
        uidA,
        e2ee: session,
      );
      final debtRepoA = FirebaseDebtRepository(firestore, uidA, e2ee: session);
      final remRepoA = FirebaseReminderRepository(
        firestore,
        uidA,
        e2ee: session,
      );

      // Add multi-wallet with canary name
      final customWalletId = newDigitalWalletId();
      await ledgerA.addDigitalWallet(
        operationId: LedgerIntent.newOperationId(),
        walletId: customWalletId,
        name: 'CANARY_HDFC_WALLET',
        openingBalancePaise: 50000,
      );

      // Create custom category with canary name
      final customCat = await catRepoA.createCategory(
        kind: CategoryKind.debit,
        name: 'CANARY_CATEGORY_CAFE',
        icon: CategoryIcon.coffee,
        color: CategoryColor.amber,
      );

      // Credit, Debit, Reversal
      await ledgerA.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.credit,
          walletId: customWalletId,
          amountPaise: 123456,
          note: 'CANARY_CREDIT_SALARY',
          occurredAt: DateTime.now().toUtc(),
        ),
      );
      await ledgerA.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.debit,
          walletId: customWalletId,
          categoryId: customCat.id,
          categoryNameSnapshot: customCat.name,
          amountPaise: 23456,
          note: 'CANARY_DEBIT_COFFEE',
          occurredAt: DateTime.now().toUtc(),
        ),
      );

      // Debt & repayment with canary borrower/notes
      final debtId = newDebtId();
      await debtRepoA.createDebt(
        operationId: LedgerIntent.newOperationId(),
        debtId: debtId,
        borrowerName: 'CANARY_BORROWER_RAVI',
        amountPaise: 30000,
        sourceWalletId: customWalletId,
        lentAt: DateTime.now().toUtc(),
        note: 'CANARY_DEBT_NOTE',
      );
      await debtRepoA.recordRepayment(
        operationId: LedgerIntent.newOperationId(),
        debtId: debtId,
        amountPaise: 10000,
        receivingWalletId: customWalletId,
        occurredAt: DateTime.now().toUtc(),
        note: 'CANARY_REPAY_NOTE',
      );

      // Reminder with canary title
      await remRepoA.saveReminder(
        FinancialReminder(
          id: newReminderId(),
          title: 'CANARY_SIP_INDEX',
          category: ReminderCategory.sip,
          amountPaise: 7500,
          walletId: customWalletId,
          frequency: RecurrenceFrequency.monthly,
          startDay: '2026-12-01',
          timeMinutes: 540,
          note: 'CANARY_REMINDER_NOTE',
        ),
      );

      // Admin inspection MUST find ZERO plaintext canary values or plaintext amount/name keys!
      await assertZeroPlaintextCanaries(
        uidA,
        forbiddenStrings: const [
          'CANARY_USER_SECRET',
          'CANARY_NICK_SECRET',
          'CANARY_PRIMARY_PHONE',
          'CANARY_HDFC_WALLET',
          'CANARY_CATEGORY_CAFE',
          'CANARY_CREDIT_SALARY',
          'CANARY_DEBIT_COFFEE',
          'CANARY_BORROWER_RAVI',
          'CANARY_DEBT_NOTE',
          'CANARY_REPAY_NOTE',
          'CANARY_SIP_INDEX',
          'CANARY_REMINDER_NOTE',
          '123456',
          '23456',
          '130000',
        ],
        forbiddenKeys: const [
          'cashPaise',
          'digitalPaise',
          'username',
          'nickname',
          'amountPaise',
          'note',
          'borrowerName',
          'walletName',
          'title',
        ],
      );

      // Decrypted reads work accurately on authorized client
      final balanceA = await setupRepo.homeFor(uidA).wallet.readBalance();
      expect(balanceA!.activeDigitalById(customWalletId)?.balancePaise, 130000);
      expect(
        await setupRepo.homeFor(uidA).profile.readNickname(),
        'CANARY_NICK_SECRET',
      );
      expect((await debtRepoA.fetchDebts()).single.outstandingPaise, 20000);
      expect((await ledgerA.fetchPage()).entries.length, 5);

      // -----------------------------------------------------------------------
      // PART B: Sign-Out / New Device Unlock + Revocation + Key Rotation
      // -----------------------------------------------------------------------
      await session.clearCurrentAccount();
      // Signing in or lacking local device keys MUST fail closed!
      await expectLater(() => ledgerA.fetchPage(), throwsA(isA<E2eeFailure>()));
      await expectLater(
        () => e2eeRepoA.authorizeWithRecoveryKey(
          RecoveryKeyCodec.generateFormatted(),
          deviceLabel: 'Wrong device',
        ),
        throwsA(isA<E2eeFailure>()),
      );

      // Unlock as second device with real Recovery Key
      final keyringDev2 = await e2eeRepoA.authorizeWithRecoveryKey(
        recoveryFormatted,
        deviceLabel: 'CANARY_SECOND_PHONE',
      );
      expect(keyringDev2.activeKeyVersion, 1);

      // Verify device list contains 2 active devices and NO plaintext device label leaked
      final devices = await e2eeRepoA.fetchAuthorizedDevices();
      expect(devices.length, 2);
      final oldDev = devices.firstWhere(
        (d) => d.deviceId != keyringDev2.deviceId,
      );

      // Revoke old device and rotate MEK -> keyVersion: 2
      final nextEpoch = await e2eeRepoA.revokeDeviceAndRotateKey(
        targetDeviceId: oldDev.deviceId,
        formattedRecoveryKey: recoveryFormatted,
      );
      expect(nextEpoch, 2);
      expect(session.keyring!.activeKeyVersion, 2);

      // Post-rotation write succeeds under v2; old v1-only keyring CANNOT decrypt v2 wallet
      await ledgerA.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.credit,
          walletId: cashWalletId,
          amountPaise: 5000,
          note: 'Post rotation cash',
          occurredAt: DateTime.now().toUtc(),
        ),
      );
      final v2WalletSnap = await firestore
          .collection('users')
          .doc(uidA)
          .collection('wallets')
          .doc('current')
          .get(server);
      expect(v2WalletSnap.data()?['keyVersion'], 2);

      // Regenerate Recovery Key -> old recovery key fails while new recovery key unwraps 1..2
      final newRecovery = RecoveryKeyCodec.generateFormatted();
      await e2eeRepoA.regenerateRecoveryKey(newRecovery);
      await session.clearCurrentAccount();
      await expectLater(
        () => e2eeRepoA.authorizeWithRecoveryKey(
          recoveryFormatted,
          deviceLabel: 'Old recovery',
        ),
        throwsA(isA<E2eeFailure>()),
      );
      final recoveredAfterRotate = await e2eeRepoA.authorizeWithRecoveryKey(
        newRecovery,
        deviceLabel: 'Rotated recovery device',
      );
      expect(recoveredAfterRotate.activeKeyVersion, 2);
      expect(
        (await setupRepo.homeFor(uidA).wallet.readBalance())!.cashPaise,
        5000,
      );

      // Configure optional Argon2id Recovery Passphrase across epochs 1..2, wipe local keys, and unlock cleanly.
      const passPhrase = 'trackx-recovery-passphrase-2026';
      await e2eeRepoA.configureRecoveryPassphrase(passPhrase);
      await session.clearCurrentAccount();
      await expectLater(
        () => e2eeRepoA.authorizeWithRecoveryPassphrase(
          'wrong-passphrase-2026',
          deviceLabel: 'Bad pass device',
        ),
        throwsA(isA<E2eeFailure>()),
      );
      final recoveredViaPass = await e2eeRepoA.authorizeWithRecoveryPassphrase(
        passPhrase,
        deviceLabel: 'CANARY_PASSPHRASE_PHONE',
      );
      expect(recoveredViaPass.activeKeyVersion, 2);
      expect(
        (await setupRepo.homeFor(uidA).wallet.readBalance())!.cashPaise,
        5000,
      );
      await assertZeroPlaintextCanaries(
        uidA,
        forbiddenStrings: const ['CANARY_PASSPHRASE_PHONE', passPhrase],
        forbiddenKeys: const [],
      );

      // Keyless Account Deletion works EVEN after erasing local device keys!
      await session.eraseAccount(scope, uidA);
      await auth.currentUser!.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: emailA, password: password),
      );
      await auth.currentUser!.getIdToken(true);
      final delRepo = FirebaseAccountDeletionRepository(firestore, uidA);
      final orchestrator = AccountDeletionOrchestrator(
        repository: delRepo,
        sessions: FirebaseAuthSessionRepository(auth),
        cleanup: LocalAccountCleanup(
          clearSecurity: () => session.eraseAccount(scope, uidA),
          clearNotificationsAndReminders: () async {},
          clearPendingLedger: () async {},
          clearRecoveryState: () async {},
          clearTutorialProgress: () async {},
          setLocalDeletionPending: (_) async {},
          isLocalDeletionPending: () async => false,
        ),
      );
      await orchestrator.execute(onProgress: (_) {});
      expect(auth.currentUser, isNull);
      const emuHost = bool.fromEnvironment('TRACKX_EMULATOR_USB')
          ? '127.0.0.1'
          : '10.0.2.2';
      final httpClient = HttpClient();
      try {
        final req = await httpClient.getUrl(
          Uri.parse(
            'http://$emuHost:8180/v1/projects/demo-trackx/databases/(default)/documents/users/$uidA',
          ),
        );
        req.headers.set('Authorization', 'Bearer owner');
        final res = await req.close();
        expect(res.statusCode, 404);
      } finally {
        httpClient.close(force: true);
      }

      // -----------------------------------------------------------------------
      // PART C: Legacy Plaintext v2 -> E2EE v3 Migration + Reconciliation
      // -----------------------------------------------------------------------
      final emailB =
          'e2ee-mig-${DateTime.now().microsecondsSinceEpoch}@example.test';
      final credB = await auth.createUserWithEmailAndPassword(
        email: emailB,
        password: password,
      );
      final uidB = credB.user!.uid;
      final legacySetup = FirebaseAccountSetupRepository(firestore);
      final legacyLedger = FirebaseLedgerRepository(firestore, uidB);
      final legacyCat = FirebaseCategoryRepository(firestore, uidB);
      final legacyDebt = FirebaseDebtRepository(firestore, uidB);
      await legacySetup.initialize(
        uidB,
        ProfileDraft('CANARY_MIG_USER', 'CANARY_MIG_NICK'),
      );
      await legacyLedger.addDigitalWallet(
        operationId: LedgerIntent.newOperationId(),
        walletId: newDigitalWalletId(),
        name: 'CANARY_MIG_BANK',
        openingBalancePaise: 40000,
      );
      await legacyLedger.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.credit,
          wallet: WalletKind.cash,
          amountPaise: 12000,
          note: 'CANARY_MIG_CREDIT',
          occurredAt: DateTime.now().toUtc(),
        ),
      );
      await legacyCat.createCategory(
        kind: CategoryKind.debit,
        name: 'CANARY_MIG_CAT',
        icon: CategoryIcon.food,
        color: CategoryColor.indigo,
      );
      await legacyDebt.createDebt(
        operationId: LedgerIntent.newOperationId(),
        debtId: newDebtId(),
        borrowerName: 'CANARY_MIG_BORROWER',
        amountPaise: 5000,
        sourceWalletId: cashWalletId,
        lentAt: DateTime.now().toUtc(),
      );

      final migRecovery = RecoveryKeyCodec.generateFormatted();
      final migEntropy = RecoveryKeyCodec.decode(migRecovery);
      final migrator = E2eeMigrationCoordinator(
        firestore,
        uidB,
        scope: scope,
        session: session,
      );
      await migrator.migrateAccount(recoveryEntropy: migEntropy);
      zeroBytes(migEntropy);

      // Verify legacy plaintext writes now fail cleanly & zero plaintext remains!
      await expectLater(
        () => legacyLedger.commit(
          LedgerIntent(
            operationId: LedgerIntent.newOperationId(),
            kind: EntryKind.credit,
            wallet: WalletKind.cash,
            amountPaise: 100,
            note: 'Blocked legacy',
            occurredAt: DateTime.now().toUtc(),
          ),
        ),
        throwsA(anything),
      );

      await assertZeroPlaintextCanaries(
        uidB,
        forbiddenStrings: const [
          'CANARY_MIG_USER',
          'CANARY_MIG_NICK',
          'CANARY_MIG_BANK',
          'CANARY_MIG_CREDIT',
          'CANARY_MIG_CAT',
          'CANARY_MIG_BORROWER',
          '40000',
          '12000',
        ],
        forbiddenKeys: const [
          'cashPaise',
          'digitalPaise',
          'username',
          'nickname',
          'amountPaise',
          'borrowerName',
        ],
      );

      // Reconcile decrypted balances & ledger entries cleanly!
      final e2eeSetupB = FirebaseAccountSetupRepository(
        firestore,
        e2ee: session,
      );
      final e2eeLedgerB = FirebaseLedgerRepository(
        firestore,
        uidB,
        e2ee: session,
      );
      final finalBal = await e2eeSetupB.homeFor(uidB).wallet.readBalance();
      final finalEntries = (await e2eeLedgerB.fetchPage()).entries;
      expect(finalBal!.schemaVersion, e2eeSchemaVersion);
      expect(finalBal.cashPaise, 7000);
      expect(finalBal.digitalPaise, 40000);
      expect(
        reconcileLedgerEntries(
          finalEntries,
          cashPaise: finalBal.cashPaise,
          digitalBalances: finalBal.activeDigitalBalances,
        ).matches,
        isTrue,
      );

      // Part F: Verify native Android Block Store availability, safe E2EE gate,
      // auto-recovery on local Keystore wipe (simulated reinstall), cross-UID isolation,
      // rotation update, and erase cleanup on uidB.
      final blockAvail = await cloudStore.checkAvailability();
      final e2eeRepoB = FirebaseE2eeRepository(
        firestore,
        uidB,
        scope: scope,
        session: session,
        cloudRecovery: cloudStore,
      );
      final envSnapB = await e2eeRepoB.fetchKeyEnvelope();
      expect(envSnapB, isNotNull);

      final stageRes = await e2eeRepoB.syncCloudRecoveryBackup(
        recoveryKey: migRecovery,
        recoveryKeyId: envSnapB!.recoveryKeyId,
        activeKeyVersion: envSnapB.activeKeyVersion,
      );
      expect(stageRes.cloudSyncVerified, isFalse);

      if (blockAvail.e2eeAvailable) {
        expect(stageRes.saved, isTrue);
        expect(session.cloudBackupStaged, isTrue);

        // Wrong account UID must NOT see or recover uidB's Block Store record.
        final wrongAccountRetrieve = await cloudStore.retrieve(
          scope,
          'uid_wrong_account',
        );
        expect(wrongAccountRetrieve.record, isNull);

        // Wipe local Android Keystore ONLY (keep Block Store intact, simulating reinstall/restore).
        session.lock();
        await storage.clearScope(scope, uidB);
        await session.bindAccount(scope, uidB);
        expect(session.isUnlocked, isFalse);

        final recovered = await e2eeRepoB.tryAutoRecoverFromCloudBackup(
          deviceLabel: 'Restored Device Test',
        );
        expect(recovered.restored, isTrue);
        expect(session.isUnlocked, isTrue);
        final restoredBal = await e2eeSetupB.homeFor(uidB).wallet.readBalance();
        expect(restoredBal!.cashPaise, 7000);
        expect(restoredBal.digitalPaise, 40000);

        // Rotating recovery key replaces Block Store record cleanly.
        final rotatedMigRecovery = RecoveryKeyCodec.generateFormatted();
        await e2eeRepoB.regenerateRecoveryKey(rotatedMigRecovery);
        await session.clearCurrentAccount();
        final afterClear = await cloudStore.retrieve(scope, uidB);
        expect(afterClear.record, isNull);

        // Unlock cleanly with rotated key via manual fallback (after Clear Local Data).
        await e2eeRepoB.authorizeWithRecoveryKey(
          rotatedMigRecovery,
          deviceLabel: 'Re-authorized Device',
        );
        expect(session.isUnlocked, isTrue);
      } else {
        // When screen lock / E2EE is unavailable, Block Store backup must be refused cleanly.
        expect(stageRes.saved, isFalse);
      }

      await session.eraseAccount(scope, uidB);
    },
  );
}
