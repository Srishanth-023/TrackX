# TrackX — E2EE Known Limitations & Residual Risks

**Branch:** `feature/end-to-end-encryption`

This document records verified security boundaries, architectural trade-offs approved under owner decisions `D-E2EE-01`..`D-E2EE-06`, and honest limitations of the current E2EE implementation. TrackX does **not** claim protection outside this boundary.

---

## 1. Fundamental Client-Side Threat Boundaries

| Limitation | Technical Reality | Mitigation / User Guidance |
|---|---|---|
| **Compromised / unlocked device or malicious OS** | Once the user unlocks TrackX (and `E2eeSessionController` holds unwrapped keys in memory), malware with root/memory inspection or an attacker with an unlocked screen and App PIN can read decrypted balances and transactions in RAM. | Keys are wiped from memory on lock/sign-out/wipe via `zeroBytes` (best-effort in Dart managed runtime), sealed at rest via Android Keystore (`AES-256-GCM`), and gated by optional App PIN / biometrics. Managed Dart GC cannot provide deterministic hardware memory zeroization guarantees for transient UTF-8/JSON objects. |
| **Compromised app update (supply-chain attack)** | Anyone who obtains the Play App Signing / GitHub release signing key and pushes a malicious APK update can exfiltrate future user keys on unlocked devices. | Release signing keys live outside the repo; every release is signed and reproducible verification scripts inspect APK certs and AOT markers. |
| **Irrecoverable key loss** | Neither TrackX nor Firebase has any escrow master key. If a user loses **all** authorized devices **and** their 256-bit Recovery Key, encrypted data is permanently unrecoverable. | Multi-step `E2eeOnboardingPage` requires saving the key (or offline PDF Recovery Kit) and verifying 3 random 4-char groups + acknowledgment. Account deletion remains possible without the key. |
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

1. **QR device-to-device pairing deferred (`D-E2EE-05`):** Authorizing a new device currently uses the 256-bit Recovery Key (manual entry or from the offline PDF Recovery Kit). Live ephemeral ECDH/QR cross-device transfer is intentionally deferred to a follow-up enhancement.
2. **Unencrypted report & notification boundaries:**
   - Exported **PDF reports, CSV files, and JSON exports** are plaintext files created on-device at the user's request (`financial_export_page.dart` displays `"Report files are unencrypted."` whereas `.txbak` backups remain passphrase-encrypted).
   - Scheduled system notifications (`TrackXCustomReminders.kt` + `TrackXNotifications.kt`) keep their schedule store sealed at rest via `AndroidKeyStore` AES-256-GCM and omit sensitive payloads from `AlarmManager` intents, displaying privacy-preserving generic notification text when detailed notification mode is off.
3. **Provider-retained cloud history prior to migration:** Encrypting an existing `v1`/`v2` account removes plaintext fields from current live Firestore documents via replacement writes (`set`), after round-trip & reconciliation checks. Any historical provider-managed backups, audit logs, or previously exported files created *before* migration cannot be retroactively purged by client application code.
4. **iOS Keychain runtime verification pending:** Cryptographic envelope formats, HKDF derivation, and Crockford Base32 recovery keys are 100% platform-independent Dart code (`cryptography: ^2.9.0`), designed for future `Apple Keychain` storage parity via `DeviceKeyStorage`. `feature/ios-platform-support` was kept untouched per project scope.
