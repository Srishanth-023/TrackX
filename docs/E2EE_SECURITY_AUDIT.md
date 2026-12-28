# TrackX — E2EE Security Audit

**Branch:** `feature/end-to-end-encryption`  
**Audit Scope:** Client cryptography, Android Keystore integration, native reminder storage, Firestore Security Rules, financial integrity, and test/emulator verification

> [!IMPORTANT]
> An independent external cryptographic and Security Rules review is recommended before promoting `feature/end-to-end-encryption` or enabling E2EE for production `trackx-23` users.

---

## 1. Cryptographic & Key Management Controls Verified

| Control | Implementation | Verification Evidence |
|---|---|---|
| **Authenticated encryption** | AES-256-GCM (`cryptography: ^2.9.0`), fresh 12-byte CSPRNG nonce per write, 16-byte authentication tag (`E2eeCryptoEngine` in `lib/core/e2ee/e2ee_crypto.dart`) | `e2ee_crypto_test.dart` validates NIST SP 800-38D Test Case 16, fail-closed tag tamper, cross-UID / cross-docId / cross-revision AAD swap rejection |
| **Domain & epoch key separation** | HKDF-SHA-256 from 256-bit random per-user MEK (`E2eeKeyring.domainKey`) across 7 isolated `E2eeDomain` contexts and monotonic `keyVersion` | `e2ee_crypto_test.dart` validates RFC 5869 Test Case 1 and post-rotation key isolation (`v1` keyring cannot decrypt `v2` records) |
| **Recovery key generation & integrity** | 256-bit CSPRNG entropy + 24-bit SHA-256 checksum encoded as 14×4 Crockford Base32 (`RecoveryKeyCodec`) + offline A4 PDF/QR Recovery Kit | Single-character typos rejected offline; never sent to Firebase; `regenerateRecoveryKey` invalidates prior Recovery Key |
| **On-device Android key sealing** | `TrackXE2eeKeyStore.kt` (`trackx/e2ee-keys`) wraps device keyring bytes via `AndroidKeyStore` AES-256-GCM (`AES/GCM/NoPadding`, 12B IV, AAD `e2ee:<scope>:<uid>`) inside `noBackupFilesDir/trackx-e2ee-v1-*` | Excluded from Android Auto Backup; wiped on sign-out, Clear Local Data, and account deletion; no fallback to plain `SharedPreferences` |
| **Keyless identity separation** | Firebase UID, PIN, biometrics, email, and login password never directly derive MEK or KEK | Separate PIN verification (`TrackXAppSecurity.kt`) gates local unlock only |

---

## 2. Remediated Local Plaintext Exposure (`TrackXCustomReminders.kt`)

During Phase 01 audit (`ENCRYPTION_DATA_INVENTORY.md`), native Android scheduled reminders (`android/app/src/main/kotlin/com/srishanth/trackx/TrackXCustomReminders.kt`) stored custom reminder titles, INR paise amounts, wallet labels, and notes in plain `SharedPreferences` and `AlarmManager` `PendingIntent` extras.

- **Remediation applied:** `TrackXCustomReminders` now seals reminder schedules (`items` and `actions`) using `AndroidKeyStore` AES-256-GCM (`trackx-custom-reminders-seal-v1`) inside `noBackupFilesDir`, migrates/deletes legacy plain `SharedPreferences` entries automatically, and strips sensitive financial extras from `AlarmManager` `PendingIntent`s.

---

## 3. Cloud Zero-Knowledge Canary Verification

Executed on live local Firebase Auth + Cloud Firestore emulators (`integration_test/e2ee_emulator_e2e_test.dart`):

- Inspected raw Firestore `users/{uid}`, `wallets/current`, and all owned subcollections (`operations`, `ledger`, `receipts`, `walletOps`, `archivedWallets`, `categories`, `debts`, `debtRepayments`, `reminders`, `reminderOccurrences`, `devices`, `encryption`) with synthetic canary values (`CANARY_USER_SECRET`, `CANARY_HDFC_WALLET`, `CANARY_CATEGORY_CAFE`, `CANARY_CREDIT_SALARY`, `CANARY_DEBIT_COFFEE`, `CANARY_BORROWER_RAVI`, `CANARY_SIP_INDEX`, numeric amounts, and forbidden plaintext keys `cashPaise`, `digitalPaise`, `username`, `nickname`, `amountPaise`, `note`, `borrowerName`, `walletName`, `title`).
- Verified **0 canary strings** and **0 plaintext payload keys** existed in either:
  - Freshly created `v3` E2EE accounts (`Part A`), or
  - Legacy `v2` accounts upgraded via `E2eeMigrationCoordinator.migrateAccount` (`Part C`).
- Verified sign-out/unbound device queries fail closed with `E2eeFailure`, invalid Recovery Keys fail closed cleanly, revoked/rotated `v1 -> v2` records update `wallets/current.keyVersion = 2`, old Recovery Keys fail after `regenerateRecoveryKey`, and keyless `AccountDeletionOrchestrator` leaves `users/{uid}` absent (`HTTP 404` from owner REST inspection).

---

## 4. Firestore Security Rules Verification

Executed 33 automated tests via `npm --prefix rules-tests run test:emulator`:

- **Anti-downgrade:** `v3` profiles, `wallets/current`, and migrated subcollection documents permanently block legacy `v1`/`v2` overwrites.
- **Migration lock:** `users/{uid}/encryption/migration` blocks legacy plaintext creates/updates while permitting bounded idempotent `schemaVersion: 3` batch conversions (including historical `operations` receipts via `validEncryptedReceiptSelf(..., isNew: false)`).
- **Financial structural integrity:** Enforces `schemaVersion == 3`, `encryptedPayload <= 24576`, 12B nonce & 16B tag bounds, atomic batch coupling across `operations`, `transactions`, and `wallets/current`, monotonic wallet `revision == before + 1`, single-use `operationId` replay prevention, and write-once transaction reversal markers.
- **Audit finding resolved during E2E testing:** Discovered and fixed two bugs through device integration testing:
  1. `E2eeSessionController.saveUnlockedKeyring` previously disposed newly unwrapped keyrings if no account was bound (`clearCurrentAccount`), and `eraseAccount` did not reset `_scope`/`_uid` after deleting the active account (`lib/core/e2ee/e2ee_session.dart`).
  2. `validEncryptedReceiptSelf` previously enforced `createdAt == request.time` on `operations` updates during `v2->v3` migration (`firestore.rules`).

---

## 5. Build Isolation & Security Hygiene

- `scripts/trackx-build.ps1 -UnsignedVerification -Yes` verified `app-production-release.apk` (`com.srishanth.trackx`) is non-debuggable, contains **zero mock markers**, and **zero emulator markers** in AOT `libapp.so` and `classes*.dex`.
- Production Security Rules and production user data (`trackx-23`) were **not** touched or deployed.
- Known boundaries and server-arithmetic trade-offs are documented transparently in [E2EE_KNOWN_LIMITATIONS.md](E2EE_KNOWN_LIMITATIONS.md) and [E2EE_THREAT_MODEL.md](E2EE_THREAT_MODEL.md).
