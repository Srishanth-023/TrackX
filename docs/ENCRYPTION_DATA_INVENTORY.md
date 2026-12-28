# TrackX — Sensitive Data Inventory & Encryption Coverage Matrix

**Status:** Phase 01 Audit Complete (Verified against `dev` commit `d034656`, branched to `feature/end-to-end-encryption`)  
**Scope:** Cloud Firestore, Firebase Auth, Local Android Storage, SharedPreferences, Notifications/Alarms, Backups, Exports, PDF Processing, and Diagnostics.

---

## 1. Executive Summary of Audit Findings

An end-to-end inspection of `lib/`, `android/app/src/main/kotlin/`, `firestore.rules`, and `AndroidManifest.xml` establishes the following baseline:

1. **Cloud Firestore stores financial data in plaintext.** Profile names, wallet names/balances, transactions, operation receipts, wallet lifecycle receipts, custom categories, recurring reminders, reminder occurrences, debt borrower names, and repayments are all currently readable by Firebase project administrators and any party with database read access.
2. **Firestore offline SQLite cache is already disabled.** `lib/data/firebase_cloud.dart` explicitly sets `Settings(persistenceEnabled: false)`, preventing plaintext Cloud Firestore caching on disk.
3. **Several local security mechanisms already use Android Keystore AES-256-GCM:**
   - `TrackXAppSecurity.kt` seals `noBackupFilesDir/trackx-sec-v1-<sha256>` with `AndroidKeyStore` (`trackx-app-security-seal-v1`).
   - `PendingLedgerStorage.kt` seals `noBackupFilesDir/pending-ledger-<sha256>` with `AndroidKeyStore` (`trackx-pending-ledger-v1`) using AAD bound to the file name.
   - `AndroidManifest.xml` sets `android:allowBackup="false"` and excludes all domains in `backup_rules.xml` and `data_extraction_rules.xml`.
4. **Local plaintext exposure gap identified in Custom Reminders (`TrackXCustomReminders.kt`):**
   - `trackx_custom_reminders_v1` `SharedPreferences` currently stores `title`, `amountPaise`, `walletName`, `note`, `scheduledAtMillis`, and `triggerAtMillis` in plaintext JSON (`items_<owner>`), and embeds them directly into `AlarmManager` `PendingIntent` extras even when `details == false`.
   - `TrackXCustomReminders` and `TrackXNotifications` also compute low-balance alert notifications from thresholds stored in `trackx_notice_v1_<sha256>`.
5. **PDF Import / Export & Backup (`FinancialFiles.kt`):**
   - PDF/CSV/JSON exports stream directly to Storage Access Framework (SAF) `content://` URIs without creating plaintext files in app cache.
   - Statement PDF import reads user-selected PDFs into memory and streams over a pipe to an `android:isolatedProcess="true"` service (`StatementPdfService.kt`) without retaining persistent files.
   - `.txbk` backups are encrypted locally with user passphrase + PBKDF2-HMAC-SHA256 (600,000 iterations) + AES-256-GCM with AAD.

---

## 2. Cloud Firestore Inventory (`users/{uid}/...`)

| Collection / Document | Current Plaintext Fields (Verified in `firestore.rules` & Repos) | Sensitivity | Current Encryption | Target E2EE State (Schema v3) |
|---|---|---|---|---|
| `users/{uid}` | `username`, `nickname`, `currency`, `schemaVersion`, `createdAt`, `updatedAt` | High (PII: names) | None | Encrypt `username`, `nickname`, `currency`; keep structural/sync metadata (`schemaVersion`, `encryptionState`, `keyVersion`, `activeKeyId`, `createdAt`, `updatedAt`) subject to owner approval |
| `users/{uid}/wallets/current` | `cashPaise`, `digitalPaise`, `activeDigitalIds`, `digitalWallets.{id}.{name, balancePaise, icon, color, createdAt, updatedAt}`, `revision`, `lastOperationId`, `schemaVersion`, `updatedAt` | Critical (Balances, Wallet names, Attributes) | None | Encrypt all balances, wallet names, active/inactive financial wallet map (`cashPaise`, `digitalPaise`, `digitalWallets`, `activeDigitalIds`); keep `schemaVersion`, `encryptionVersion`, `keyVersion`, `revision`, `lastOperationId`, `updatedAt` for atomic concurrency/rules |
| `users/{uid}/archivedWallets/{walletId}` | `name`, `icon`, `color`, `createdAt`, `archivedAt`, `lastOperationId` | High (Wallet names, history) | None | Encrypt `name`, `icon`, `color`, `createdAt`; keep `schemaVersion`, `encryptionVersion`, `keyVersion`, `archivedAt`, `lastOperationId` |
| `users/{uid}/transactions/{id}` | `kind`, `wallet`, `destination`, `walletNameSnapshot`, `destinationNameSnapshot`, `categoryId`, `categoryNameSnapshot`, `reminderId`, `reminderOccurrenceKey`, `debtId`, `amountPaise`, `adjustmentDirection`, `note`, `occurredAt`, `createdAt`, `updatedAt`, `revision`, `schemaVersion`, `lastOperationId`, `reversesEntryId`, `reversedByEntryId` | Critical (All financial amounts, notes, counterparties, links) | None | Encrypt `kind`, `wallet`, `destination`, snapshots, `categoryId`/`Name`, `reminderId`/`OccurrenceKey`, `debtId`, `amountPaise`, `adjustmentDirection`, `note`, exact `occurredAt`; keep structural IDs/locks (`schemaVersion`, `encryptionVersion`, `keyVersion`, `revision`, `lastOperationId`, `reversesEntryId`/`reversedByEntryId`, `createdAt`, `updatedAt`, plus approved query index `occurredAt` or bucket) |
| `users/{uid}/operations/{id}` | Immutable ledger operation receipt (`action`, `entryId`, `kind`, `wallet`, `destination`, snapshots, category, reminder, debt, `amountPaise`, `note`, `occurredAt`, `expectedRevision`, `resultRevision`, `createdAt`, `reversesEntryId`) | Critical (Full financial payload) | None | Encrypt all financial receipt fields; keep `action`, `entryId`, `expectedRevision`, `resultRevision`, `reversesEntryId` (for replay/reversal rule checks), `schemaVersion`, `encryptionVersion`, `keyVersion`, `createdAt` |
| `users/{uid}/walletOps/{id}` | `action`, `wallet`, `walletName`, `amountPaise`, `expectedRevision`, `resultRevision`, `createdAt` | Critical (Wallet name, opening balance) | None | Encrypt `wallet`, `walletName`, `amountPaise`; keep `action`, `expectedRevision`, `resultRevision`, `schemaVersion`, `encryptionVersion`, `keyVersion`, `createdAt` |
| `users/{uid}/categories/{categoryId}` | `schemaVersion`, `kind`, `name`, `icon`, `color`, `sortOrder`, `isDefault`, `archived`, `archivedAt`, `createdAt`, `updatedAt` | High (Spending habits, custom names) | None | Encrypt `kind`, `name`, `icon`, `color`, `sortOrder`, `isDefault`, `archived`, `archivedAt`; keep `schemaVersion`, `encryptionVersion`, `keyVersion`, `createdAt`, `updatedAt` |
| `users/{uid}/reminders/{id}` | `title`, `category`, `amountPaise`, `walletId`, `frequency`, `interval`, `startDay`, `endDay`, `timeMinutes`, `monthEndPolicy`, `advanceDays`, `snoozeMinutes`, `note`, `status`, `defaultDebitCategoryId`, `defaultDebitCategoryNameSnapshot`, `snoozedOccurrenceKey`, `snoozedUntil`, `createdAt`, `updatedAt` | Critical (SIP/EMI/Rent/Insurance details & amounts) | None | Encrypt all financial/schedule details inside AEAD payload; keep `schemaVersion`, `encryptionVersion`, `keyVersion`, `createdAt`, `updatedAt` |
| `users/{uid}/reminderOccurrences/{id}` | `reminderId`, `occurrenceKey`, `scheduledAt`, `state`, `walletId`, `snoozedUntil`, `entryId`, `operationId`, `recordedAmountPaise`, `reversedByEntryId`, `createdAt`, `updatedAt` | High (Recorded amounts, state, schedule) | None | Encrypt `reminderId`, `occurrenceKey`, `scheduledAt`, `walletId`, `snoozedUntil`, `recordedAmountPaise`, `state`; keep structural/claim lock metadata (`entryId`, `operationId`, `reversedByEntryId`, `schemaVersion`, `createdAt`, `updatedAt`) |
| `users/{uid}/debts/{id}` | `borrowerName`, `amountLentPaise`, `repaidPaise`, `sourceWalletId`, `sourceWalletNameSnapshot`, `lentAt`, `expectedRepaymentDay`, `note`, `reminderEnabled`, `reminderTimeMinutes`, `entryId`, `cancelled`, `createdAt`, `updatedAt` | Critical (Borrower PII, debt amounts, due dates) | None | Encrypt all fields (`borrowerName`, amounts, wallet, dates, note, flags); keep `schemaVersion`, `encryptionVersion`, `keyVersion`, `entryId`, structural sort index if approved (`lentAt`), `createdAt`, `updatedAt` |
| `users/{uid}/debtRepayments/{id}` | `debtId`, `amountPaise`, `walletId`, `walletNameSnapshot`, `note`, `occurredAt`, `reversed`, `createdAt`, `updatedAt` | Critical (Repayment amounts, notes, dates) | None | Encrypt `debtId`, `amountPaise`, `walletId`, snapshots, `note`, `occurredAt`, `reversed`; keep structural/query index if approved + `schemaVersion`, `createdAt`, `updatedAt` |
| `users/{uid}/accountMeta/deletion` | `schemaVersion`, `status`, `requestedAt`, `updatedAt` | Low (Deletion lock control state) | None | Remains unencrypted (server-enforced deletion lock must be readable by Rules) |
| **NEW** `users/{uid}/encryption/keyEnvelope` (proposed) | Wrapped MEK envelopes (recovery-wrapped & optional passphrase-wrapped), public KDF parameters, `keyVersion`, `activeKeyVersion` | Sensitive Key Envelope (Zero-knowledge: ciphertext only) | Wrapped by Recovery KEK / Passphrase KEK | Authenticated AES-256-GCM ciphertext (`wrappedMek`, `kdfSalt`, `kdfParams`, `keyVersion`, `recoveryKeyId`); **never stores plaintext recovery key or plaintext MEK** |
| **NEW** `users/{uid}/devices/{deviceId}` (proposed) | Registered device metadata (`deviceLabel`, `publicKey`, `keyVersion`, `status`, `lastSeenAt`, `revokedAt`) | Medium (Device list & public ephemeral/key exchange params) | Public key + optionally encrypted device label | Public device authorization/revocation metadata; private device keys never leave Android Keystore |

---

## 3. On-Device & Platform Storage Inventory

| Storage Location | Implementation File | Contents | Current Protection | E2EE Remediation / Status |
|---|---|---|---|---|
| Firestore SDK Cache | `lib/data/firebase_cloud.dart` | None (`persistenceEnabled: false`) | Disabled | Preserve disabled state; add optional Keystore-encrypted local read cache only if needed for offline analytics performance without plaintext leakage |
| App Security Store | `TrackXAppSecurity.kt` (`noBackupFilesDir/trackx-sec-v1-*`) | 6-digit PIN PBKDF2 hash, salt, biometric state, lockout timers | Android Keystore AES-GCM + AAD (`$scope:$uid`), `noBackupFilesDir` | Compliant; extend with E2EE biometric/device wrap gating if needed; never derive MEK from PIN |
| Pending Ledger Store | `PendingLedgerStorage.kt` (`noBackupFilesDir/pending-ledger-*`) | Unconfirmed/in-flight `LedgerIntent` recovery JSON | Android Keystore AES-GCM + AAD (`fileName`) | Compliant for crash recovery; clear on E2EE lock/sign-out as appropriate, or keep strictly Keystore-sealed for unconfirmed retry safety |
| **Custom Reminders Store & Alarms** | `TrackXCustomReminders.kt` (`trackx_custom_reminders_v1` + `AlarmManager` `PendingIntent` extras) | Reminder `title`, `amountPaise`, `walletName`, `note`, timestamps | **Plaintext SharedPreferences + Intent extras** | **Remediation required (Phase 08):** Seal reminder cache with Android Keystore AES-GCM, pass only opaque IDs (`reminderId`, `occurrenceKey`) in alarm `PendingIntent`s, and show generic notification text when details are hidden or E2EE keys are unavailable |
| Standard Notifications | `TrackXNotifications.kt` (`trackx_notice_v1_*`) | Toggles, schedules, `cashThreshold`, `digitalThreshold` | Private `SharedPreferences` | Keep generic lockscreen/notification text by default; do not cache ledger balances or transaction details |
| UI / App Preferences | `MainActivity.kt` (`trackx_appearance`, `trackx_ui_state`, `trackx_tutorial`, `trackx_transaction_prefs`, `trackx_recovery_guard`) | Theme mode, tab index, report period, tutorial flags, default wallet ID, `balance_visible_*` flag, crash count, deletion flag | Private `SharedPreferences`, no financial amounts/notes | Compliant; clear account-scoped prefs on account deletion |
| Local `.txbk` Backup Files | `FinancialFiles.kt` (`seal` / `unseal`) | Full account snapshot (`transactions`, `receipts`, `wallets`, `profile`, `categories`, `reminders`, `debts`) | Passphrase PBKDF2-HMAC-SHA256 (600k) + AES-256-GCM + AAD | Compliant as portable passphrase-encrypted export; clearly document vs cloud E2EE recovery key |
| Exported Reports (PDF/CSV/JSON) | `FinancialFiles.kt`, `transaction_pdf.dart`, `financial_export.dart` | Filtered decrypted transactions & totals | Streamed via SAF directly to user-selected destination; no internal temp file | Compliant; add explicit UI disclosure before exporting unencrypted files |
| Imported PDF Statements | `StatementPdfService.kt`, `FinancialFiles.kt`, `statement_import.dart` | Temporary in-memory PDF bytes/extracted lines | Processed in-memory & isolated service (`android:isolatedProcess="true"`), cleared after import | Compliant; encrypt imported entries on-device before Firestore commit |
| Diagnostics & Error Logs | `app_reliability.dart`, `legal_support_pages.dart` | Error class names, generic breadcrumbs (`nav.home`, `ledger.commit.debit`) | Sanitized (no amounts, notes, names, UIDs, or secrets) | Audit all new crypto paths to guarantee zero key/plaintext logging |
| Testing Mock Workspace | `MockWorkspace.kt` (`noBackupFilesDir/mock_workspace_v1`) | Local test accounts/transactions in `com.srishanth.trackx.testing` debug builds only | Not compiled/accessible in Production flavor (`com.srishanth.trackx`) | Keep isolated to `testing` debug builds; support simulated E2EE flows in mock workspace for automated E2E tests |
| Clipboard | `legal_support_pages.dart`, `support_development.dart`, `trackx_app.dart` | Diagnostic bundle, support email, developer UPI ID | User-initiated copy only | For E2EE Recovery Key copy, provide explicit clipboard warning / auto-expiry notice on Android 13+ sensitive flag |

---

## 4. Firebase Authentication & Unencryptable Provider Metadata

In accordance with zero-knowledge honesty requirements:
- **Firebase Authentication metadata** (`uid`, user email address, password verifier, auth timestamps, sign-in provider) is managed by Firebase Auth and **remains visible** to Firebase project administrators.
- **Firebase App Check tokens** attest app integrity to Google/Firebase backend services and are non-financial.
- **Firestore structural counts/timing:** Administrators can still observe document counts per collection, ciphertext byte lengths (within bucketed/padded bounds if desired), document IDs (32-hex random IDs, random `dw_`/`cat_u_`/`rm_`/`db_` IDs), and server timestamps (`createdAt`, `updatedAt`).
