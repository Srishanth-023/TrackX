# TrackX — Schema v1 to v2 Migration & Compatibility

## 1. Lazy Migration Model

To keep upgrading seamless for single-wallet users and avoid multi-user batch scripts or server billing (Spark Plan):

1. Existing and newly registered accounts initialize at `schemaVersion: 1` (`cashPaise`, `digitalPaise`, `revision`, `lastOperationId`, without `digitalWallets`).
2. Single-wallet users continue recording credits, debits, transfers, adjustments, and reversals under `v1` rules identically to prior releases.
3. On the first multi-wallet action (`addDigitalWallet`, `updateDigitalWallet`, `reorderDigitalWallets`, `archiveDigitalWallet`, or `restoreDigitalWallet`) handled by [`FirebaseLedgerRepository`](../lib/data/firebase_ledger_repository.dart) or [`MockWorkspace`](../lib/data/mock_workspace.dart):
   - An atomic transaction creates `walletOps/{operationId}` (`action: 'migrate_v2'` or inline on `wallet_add`/`wallet_update`), sets `schemaVersion: 2`, materializes `digitalWallets['digital']` preserving the exact `digitalPaise` integer balance, and sets `digitalOrder: ['digital']`.
   - `revision` increments atomically so concurrent multi-wallet operations serialize cleanly without double-application.

## 2. Backward & Cross-Version Security Guarantees

Enforced in [`firestore.rules`](../firestore.rules):

- Once `users/{uid}/wallets/current.schemaVersion == 2`:
  - Legacy `v1` clients omitting `schemaVersion: 2` or attempting flat `digitalPaise` writes without updating `digitalWallets` are **rejected** by Security Rules (`PERMISSION_DENIED`).
  - Every `v2` write validates `digitalWallets.size() >= 1 && digitalWallets.size() <= 5`, order/key parity, non-negative paise invariants, and immutable receipt uniqueness in `operations/{id}` and `walletOps/{id}`.
- Existing `v1` transactions missing `walletNameSnapshot` / `destinationNameSnapshot` or using `'digital'` decode transparently via [`LedgerEntry.fromFirestore`](../lib/features/ledger/ledger.dart) and [`FirebaseWalletCodec`](../lib/data/firebase_wallet_codec.dart).

## 3. Encrypted Backups & Exports

Implemented in [`FinancialExport`](../lib/features/settings/financial_export.dart):

- Exported JSON/CSV reports always honor active wallet names (and archived snapshot labels) and support filtering by Cash, active Digital wallet, or historical archived wallet.
- Encrypted `trackx-backup` exports write `version: 2` whenever `schemaVersion == 2`, archived wallets, or custom reminders exist (`digitalWallets`, `archivedWallets`, `reminders`, `reminderOccurrences`), and retain full `version: 1` inspection compatibility for prior backups while rejecting tampered or mismatched payloads (`ledgerSchema` / `digitalWallets` parity checks).
