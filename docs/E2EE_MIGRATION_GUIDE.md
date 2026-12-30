# TrackX — E2EE Plaintext-to-Encrypted Migration Guide

**Branch:** `feature/end-to-end-encryption`  
**Coordinator:** `E2eeMigrationCoordinator` (`lib/data/e2ee_migration.dart`)

---

## 1. Overview & Safety Guarantees

Existing TrackX accounts use plaintext Firestore schema `1` (single cash/digital wallet) or schema `2` (multi-wallet). `E2eeMigrationCoordinator.migrateAccount` upgrades a legacy account to End-to-End Encrypted schema `3` without losing transactions, historical timestamps, categories, debts, reminders, or wallet balances.

Key invariants enforced in code and `firestore.rules`:

- **Zero plaintext removal prior to verification:** Plaintext subcollection records are converted via atomic document replacement (`WriteBatch.set`) in bounded chunks **after** encrypting and performing a local AEAD decrypt round-trip verification check.
- **No `v3` activation until all collections verify:** `users/{uid}` and `wallets/current` remain at their legacy `schemaVersion` until every subcollection succeeds **and** decrypted balance/ledger reconciliation succeeds.
- **Server-enforced legacy lock (`isMigrationLocked`):** Once `users/{uid}/encryption/migration` is created in an atomic Firestore transaction (`state: 'locking' -> 'migrating'`), `firestore.rules` rejects all legacy plaintext creates/updates across `wallets`, `transactions`, `operations`, `walletOps`, `categories`, `debts`, `debtRepayments`, `reminders`, `reminderOccurrences`, and `archivedWallets`.
- **Independent Recoverability Gate (`A1` / `A3` — Zero Data-Loss Policy):** Irreversible migration of an existing plaintext `v1`/`v2` account NEVER begins automatically based solely on Block Store `storeBytes()`, because Google Play Services Block Store does not confirm whether off-device cloud backup has uploaded or whether device cloud backup is enabled. Legacy `v1`/`v2` accounts defer migration safely until independent recovery (`E2eeOnboardingPage` Recovery Key / Kit PDF confirmation or Recovery Passphrase setup) succeeds, after which `E2eeMigrationCoordinator` also syncs the verified recovery key to Block Store if `isEndToEndEncryptionAvailable() == true`. Until verified, legacy accounts continue operating normally and surface a non-blocking **Protect existing history** prompt on Home and **Settings → Security → Data protection**.
- **Resumable & idempotent:** Already-migrated documents (`schemaVersion == 3`) are skipped (`pending` filter in `_migrateCollection`), and `SessionGate` automatically resumes an already-locked interrupted migration when the device unlocks cleanly.
- **Zero plaintext downgrade:** Once `wallets/current.schemaVersion == 3` (`encryptionState: 'active'`), legacy `v1`/`v2` writes and silent plaintext rollbacks are permanently rejected by Firestore Rules.

---

## 2. Migration State Machine (`MigrationStage`)

| Stage | Firestore State / Actions | Interruption Recovery |
|---|---|---|
| `1. locking` | Atomic transaction asserts `profile.schemaVersion == 1` & `wallet.schemaVersion in [1, 2]`, writes `encryption/keyEnvelope`, `encryption/migration` (`state: 'locking'`), and `devices/{deviceId}`, then persists sealed MEK locally via `E2eeSessionController.saveUnlockedKeyring` and updates `migration.state` -> `'migrating'`. | If crashed before transaction commit, account stays clean `v1`/`v2`. If crashed after commit, next sign-in sees `AccountEncryptionMode.migrating` and resumes via local key or Recovery Key on `E2eeDeviceUnlockPage` (`Resume encryption`). |
| `2. migratingTransactions` | Paginates `transactions` (`<= 100` docs/page, `<= 20` per `WriteBatch`), encrypts payloads under `E2eeDomain.ledger`, round-trip verifies `amountPaise` via `_codec.decryptDocument`, keeps structural index fields (`revision`, `lastOperationId`, `occurredYm`, optional `reversesEntryId`/`reversedByEntryId`), and replaces documents via `batch.set`. | Already-encrypted (`schemaVersion == 3`) docs are skipped on resume. |
| `3. migratingReceipts` | Encrypts `operations` (`act|entry|exp|res` binding) and `walletOps` (`act|w|exp|res` binding), preserving structural audit keys (`action`, `entryId`/`walletId`, `expectedRevision`, `resultRevision`, `createdAt`). | Idempotent per document (`schemaVersion != 3`). |
| `4. migratingSecondaryData` | Encrypts `archivedWallets`, `categories`, `debts` (retains `lentYm`, `entryId`, `createdAt`), `debtRepayments` (retains `debtId`, `occurredYm`, `createdAt`), `reminders`, and `reminderOccurrences` (retains `reminderId`, `dayKey`, `state`, `entryId`, timestamps). | Idempotent per document (`schemaVersion != 3`). |
| `5. verifying` | Reads `wallets/current`, `archivedWallets`, and encrypted `transactions`; runs `reconcileLedgerEntries` locally to confirm decrypted cash/digital wallet balances match decrypted transaction totals before activating `v3`. | Fails closed if tampered/mismatched without switching schema version to `v3`. |
| `6. activating` -> `completed` | Single atomic Firestore transaction reads `profile` and `wallets/current`, encrypts `username`/`nickname`/`currency` into `users/{uid}` (`encryptionState: 'active'`) and encrypts `WalletBalance` (`schemaVersion: 3`) into `wallets/current`, and updates `encryption/migration.state` -> `'complete'`. | Atomic transaction: either both root/wallet activate `v3` together or remain resumable. |

---

## 3. Quota & Batching Budget

- Collection migration processes `<= 100` documents per paginated query and commits `<= 20` encrypted documents per `WriteBatch` (`E2eeMigrationCoordinator.batchSize = 20`) to remain well below Firestore transaction/batch payload limits and Spark burst rates.
- If a transient `FirestoreFailure` / quota exhaustion error interrupts migration, partial progress stays safely encrypted (`schemaVersion: 3`), legacy writes remain locked, and tapping **Resume encryption** continues only from remaining non-`v3` documents.

---

## 4. Legacy APK Compatibility Protection

When a migrated user accidentally opens an older TrackX APK (`schemaVersion 1` or `2`):
- **During migration (`migration.state in ['locking', 'migrating']`):** Legacy writes hit `isMigrationLocked(uid)` and receive `PERMISSION_DENIED`.
- **After completion (`wallet.schemaVersion == 3`):** Legacy writes require `resource.data.schemaVersion in [1, 2]` and receive `PERMISSION_DENIED`.
- Plaintext balances cannot be resurrected or overwritten by stale offline clients.
