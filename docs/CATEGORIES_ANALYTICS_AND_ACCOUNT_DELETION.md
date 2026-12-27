# TrackX — Categories, Adaptive Analytics, and Secure Account Deletion Architecture

This document summarizes the schema, security rules, and architectural decisions implemented on `feature/categories-analytics-account-deletion`.

## 1. Custom Transaction Categories (Part 1)

- **Catalog & Data Model** ([categories.dart](../lib/features/categories/categories.dart), [firebase_category_repository.dart](../lib/data/firebase_category_repository.dart)):
  - Suggested immutable defaults live in `DefaultCategoryCatalog`:
    - **7 Credit categories (`cat_cr_*`)**: Salary, Allowance, Freelance, Business, Gifts, Investment returns, Other income.
    - **13 Debit categories (`cat_db_*`)**: Food, Groceries, Petrol / Fuel, Transportation, Shopping, Medical bills, Education, Entertainment, Bills & utilities, Rent, Subscriptions, Investments, Other expenses.
  - Custom categories use immutable IDs (`cat_u_<24hex>`) stored under `users/{uid}/categories/{categoryId}`.
  - Selection is optional (`categoryId == null` classifies historical or uncategorized Credit/Debit entries as **Uncategorized**).
  - Case-insensitive duplicate validation applies per `CategoryKind` across both active and archived categories and rejects the reserved `Uncategorized` name.
  - Categories are archived (`archived: true, archivedAt: serverTimestamp()`) rather than permanently deleted during normal account usage so historical reporting retains snapshots.
- **Database & Older APK Compatibility** ([firestore.rules](../firestore.rules), [ledger.dart](../lib/features/ledger/ledger.dart)):
  - Backward-compatible optional `categoryId` and `categoryNameSnapshot` fields on `transactions` and `operations` (plus `defaultDebitCategoryId` / `defaultDebitCategoryNameSnapshot` on `reminders`). No schema bump or bulk migration is required.
  - Reversals enforce exact `categoryId` / `categoryNameSnapshot` preservation.
  - On `edit` operations, Firestore Security Rules require retaining an existing `categoryId` unless the client explicitly supplies `categoryCleared: true` on the edit operation receipt, preventing older APKs from accidentally stripping categories during unrelated note/amount edits.

## 2. Adaptive Credit, Debit & Accounts Analytics (Part 2)

- **Views & Time Boundaries** ([cash_flow.dart](../lib/features/analytics/cash_flow.dart), [analytics_page.dart](../lib/features/analytics/analytics_page.dart)):
  - Four segmented views share the persistent reporting period (`General`, `Daily`, `Weekly`, `Monthly`, `Yearly`) and strict `Asia/Kolkata` boundaries: `Overview`, `Credit`, `Debit`, and `Accounts`.
  - All totals, averages, and category breakdowns compute exact integer-paise sums so category totals always reconcile with Credit and Debit totals.
  - Previous-period comparison (`PeriodComparison`) lazy-loads prior window data only in `Credit` and `Debit` views and displays percentage change only when prior entries exist.
  - Internal transfers remain excluded from external Credit/Debit totals while surfaced in `Accounts` alongside individual wallet balances, archived historical wallet slices, and transfer routes.
  - Chart elements and breakdown rows link directly into `LogsPage` via `LogsFilterRequest`.

## 3. Secure Self-Service Account Deletion (Part 3 & Owner Decision)

- **Multi-Step Flow & UI** ([delete_account_page.dart](../lib/features/settings/delete_account_page.dart), [settings_page.dart](../lib/features/settings/settings_page.dart)):
  - Separated into a dedicated **Account management** section (`Reset password`, `Sign out`, semantic-red `Delete account`).
  - Five-step verification: (1) Consequences disclosure -> (2) Optional Export / Encrypted backup -> (3) App PIN or Biometric unlock (only when Application Lock is enabled, honoring cooldown/lockout) -> (4) Fresh Firebase email/password reauthentication -> (5) Exact `DELETE` confirmation.
- **Resumable Spark-Compatible Server Deletion Lock** ([account_deletion.dart](../lib/features/settings/account_deletion.dart), [firebase_account_deletion_repository.dart](../lib/data/firebase_account_deletion_repository.dart), [firestore.rules](../firestore.rules)):
  - Client creates an irreversible sentinel document at `users/{uid}/accountMeta/deletion` (`schemaVersion: 1, status: 'deleting', requestedAt: request.time`) requiring recent Firebase `auth_time` (`<= 300s`).
  - Security Rules deny `update` on `accountMeta/deletion` and reject ALL financial, profile, wallet, category, reminder, and debt writes while `isDeleting(uid)` is active, blocking older APKs and concurrent devices.
  - Client deletes every owned subcollection (`transactions`, `operations`, `walletOps`, `archivedWallets`, `categories`, `reminders`, `reminderOccurrences`, `debts`, `debtRepayments`) in bounded `<= 100` batches, verifies emptiness from the server, atomically deletes `wallets/current` + `users/{uid}`, erases device-local state while the lock is active, releases `accountMeta/deletion` (requiring `!exists(profilePath) && !exists(walletPath) && recentAuth()`), and calls `user.delete()` last. Existing `pending` markers remain resumable.
- **Interruption Recovery & Local Cleanup** ([session_gate.dart](../lib/features/onboarding/session_gate.dart), [PendingLedgerStorage.kt](../android/app/src/main/kotlin/com/srishanth/trackx/PendingLedgerStorage.kt), [TrackXNotifications.kt](../android/app/src/main/kotlin/com/srishanth/trackx/TrackXNotifications.kt), [TrackXCustomReminders.kt](../android/app/src/main/kotlin/com/srishanth/trackx/TrackXCustomReminders.kt)):
  - A device-local checkpoint (`trackx/recovery` -> `isDeletionPending` / `setDeletionPending`) combined with server `accountMeta/deletion` routes interrupted sessions directly to **Resume account deletion** (blocking Home and profile re-setup) until cleanup completes.
  - Local cleanup erases PIN verifier, Keystore biometrics (`clearScope`), pending ledger retry files (`clearAccount`), native reminder alarms/notifications/preferences (`eraseAccount`), recovery UI cache, and tutorial progress without touching external user-saved exports/backups.
  - Account-scoped `scripts/flush_database.py --user-email / --uid` remains available only for admin recovery if Firebase Auth deletion or manual cleanup is ever required outside the app.
