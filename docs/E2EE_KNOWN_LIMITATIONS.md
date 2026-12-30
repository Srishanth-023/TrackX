# TrackX — E2EE Known Limitations & Residual Risks

**Branch:** `feature/automatic-e2ee-recovery`

This document records verified security boundaries, architectural trade-offs approved under owner decisions `D-E2EE-01`..`D-E2EE-11` (`A1`/`A2`), and honest limitations of the current E2EE and automatic Block Store recovery implementation. TrackX does **not** claim protection outside this boundary.

---

## 1. Fundamental Client-Side Threat Boundaries

| Limitation | Technical Reality | Mitigation / User Guidance |
|---|---|---|
| **Compromised / unlocked device or malicious OS** | Once the user unlocks TrackX (and `E2eeSessionController` holds unwrapped keys in memory), malware with root/memory inspection or an attacker with an unlocked screen and App PIN can read decrypted balances and transactions in RAM. | Keys are wiped from memory on lock/sign-out/wipe via `zeroBytes` (best-effort in Dart managed runtime), sealed at rest via Android Keystore (`AES-256-GCM`), and gated by optional App PIN / biometrics. Managed Dart GC cannot provide deterministic hardware memory zeroization guarantees for transient UTF-8/JSON objects. |
| **Compromised app update (supply-chain attack)** | Anyone who obtains the Play App Signing / GitHub release signing key and pushes a malicious APK update can exfiltrate future user keys on unlocked devices. | Release signing keys live outside the repo; every release is signed and reproducible verification scripts inspect APK certs and AOT markers. |
| **Irrecoverable key loss** | Neither TrackX nor Firebase has any escrow master key. New users start immediately via silent auto-init with a temporary device-local recovery backup copy; if a user loses or uninstalls their phone **before** saving a Recovery Key or Recovery Passphrase (or loses both all authorized devices and their backup), encrypted data is permanently unrecoverable. | Non-blocking Home & Data Protection reminders encourage saving a Recovery Kit PDF or setting an optional Argon2id passphrase; Clear Local Data warns before erasing unbacked-up keys. Legacy `v1`/`v2` accounts never start irreversible migration until independent recovery is verified. |
| **Revoked device historical exposure** | Revoking a stolen/old device marks `devices/{id}` as `revoked` and rotates `keyVersion` (`N -> N+1`), blocking future key-epoch access and re-encrypting live state. However, revocation **cannot** remotely wipe keys (`v1..N`) or decrypted local data the device already accessed while trusted. | Explicitly documented in Recovery UI & `RECOVERY_GUIDE.md`; recommend changing Firebase Auth password and rotating Recovery Key alongside device revocation. |

---

## 2. Server-Side Arithmetic Validation Trade-off (`D-E2EE-02`)

- **Previous plaintext guarantee (`v1`/`v2`):** Firestore Security Rules inspected integer `cashPaise` / `digitalPaise` / `amountPaise` in plaintext, rejecting non-owner mathematical balance mismatches directly on the server.
- **E2EE `v3` trade-off:** Firestore Rules **cannot** evaluate arithmetic inside `AES-256-GCM` ciphertext.
  - **What Firestore Rules STILL enforce:** owner UID isolation, `schemaVersion == 3` anti-downgrade, `keyVersion >= 1` monotonic enforcement, valid envelope size (`encryptedPayload <= 24576`), 12-byte nonce & 16-byte authTag lengths, monotonic wallet `revision` (`+1`), single-use deterministic `operationId` (`!exists(...)`), atomic batch coupling (`existsAfter` / `getAfter` across `operations`, `transactions`, `wallets/current`), write-once `reversedByEntryId` / `reversed` markings, and migration/deletion locks.
  - **What moved to trusted clients:** non-negative wallet balance invariants, transfer total conservation, and ledger reconciliation (`reconcileLedgerEntries`), protected against tampering by AEAD AAD authentication tags.
  - **Honest scope:** Client-side checks prevent accidental bugs, corrupted payloads, and unauthorized server edits, **not** a malicious client already possessing the user's valid MEK & Firebase Auth token.

---

## 3. Visible Unencrypted Metadata (`D-E2EE-01`)

To retain Spark-compatible Firestore queries and server-side structural rules without downloading all history on every screen load:
- **Coarse buckets visible:** `occurredYm` (`transactions` / `debtRepayments`), `lentYm` (`debts`), and server audit timestamps (`createdAt`, `updatedAt`, `archivedAt`, `lastSeenAt`). Exact `occurredAtMs`, `lentAtMs`, `scheduledAtMs`, amounts, notes, merchant/borrower names, categories, wallet names, and device labels remain encrypted.
- **Structural identifiers & counts visible:** Firebase Auth identity (`uid`, `email`, auth providers), document counts per collection (`transactions`, `wallets`, `debts`, `categories`, `reminders`, `devices`), `revision` numbers, deterministic `operationId` / `walletId` / `debtId` / `reminderId` / `categoryId` formats, `activeKeyVersion`, `recoveryKeyId` (blind HMAC-like SHA/HKDF key identifier—does not expose key entropy), and `encryptionState` / `migration` state.

---

## 4. Platform, Export & Feature-Specific Limitations

1. **QR device-to-device pairing deferred (`D-E2EE-05`):** Authorizing a new device uses the 256-bit Recovery Key or the optional **Argon2id Recovery Passphrase**. Live ephemeral ECDH/QR cross-device transfer remains deferred. **Weak passphrase risk (`D-E2EE-08`):** Although protected by Argon2id (`memory: 19456 KiB`, `iterations: 2`, `parallelism: 2`), user-chosen passphrases carry lower entropy than the 256-bit CSPRNG Recovery Key and are vulnerable to offline guessing against stolen `keyEnvelope` snapshots if weak/reused passphrases are selected.
2. **Unencrypted report & notification boundaries:**
   - Exported **PDF reports, CSV files, and JSON exports** are plaintext files created on-device at the user's request (`financial_export_page.dart` displays `"Report files are unencrypted."` whereas `.txbak` backups remain passphrase-encrypted).
   - Scheduled system notifications (`TrackXCustomReminders.kt` + `TrackXNotifications.kt`) keep their schedule store sealed at rest via `AndroidKeyStore` AES-256-GCM and omit sensitive payloads from `AlarmManager` intents, displaying privacy-preserving generic notification text when detailed notification mode is off.
3. **Provider-retained cloud history prior to migration:** Encrypting an existing `v1`/`v2` account removes plaintext fields from current live Firestore documents via replacement writes (`set`), after round-trip & reconciliation checks. Any historical provider-managed backups, audit logs, or previously exported files created *before* migration cannot be retroactively purged by client application code.
4. **Google Play Services Block Store & iOS Boundaries (`A1`/`A2`):**
   - **No verified cloud upload signal:** Google Play Services `BlockstoreClient.storeBytes()` returns only local bytes written (`Task<Integer>`) and exposes no API confirming off-device cloud backup uploaded or user Android Backup is turned on. Therefore UI never displays `"Backup completed"` for Block Store (`cloudSyncVerified: false`), and legacy `v1`/`v2` accounts continue requiring explicit offline/passphrase recovery verification before irreversible `v3` migration.
   - **Android/GMS/Google-account/screen-lock requirement:** Block Store E2EE backup (`isEndToEndEncryptionAvailable() == true`) requires Google Play Services and an active device screen lock (PIN/pattern/password); devices without Google Play Services, without a screen lock, or switched to a different Google account cannot auto-backup/auto-restore via Block Store and rely on the manual 256-bit Recovery Key / Kit PDF / Argon2id passphrase. Cross-device Google cloud sync was **not** experimentally verified across two physical Google accounts; local persistence across `com.srishanth.trackx.testing` uninstall/reinstall was verified on Vivo `V2403i` (Android 16 / GMS `26.49.34`).
   - **Previously synced Block Store copies & iOS:** Deleting the Block Store entry on `Clear Local Data`, revocation, or account deletion removes the local entry on the active phone, **but cannot remotely erase copies already synced to Google backups on offline devices prior to revocation**. Cryptographic envelope formats, HKDF derivation, `CloudRecoveryBackupStore`, and Crockford Base32 recovery keys are 100% platform-independent Dart code (`cryptography: ^2.9.0`), designed for future `Apple Keychain` / iCloud Keychain parity. `feature/ios-platform-support` was kept untouched per project scope.
