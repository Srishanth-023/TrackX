# TrackX — E2EE Threat Model & Security Boundaries

**Status:** Phase 02 Threat Assessment (Pending Owner Review & Architecture Sign-Off)  
**Baseline Standards:** OWASP MASVS v2 (MASVS-CRYPTO, MASVS-STORAGE, MASVS-AUTH, MASVS-NETWORK, MASVS-RESILIENCE, MASVS-PRIVACY)

---

## 1. Security Objectives

1. **Zero-Knowledge Confidentiality at Rest & In Transit (Cloud):** A Firebase project administrator, compromised read-only service account, leaked Firestore backup/export, or unauthorized party with Cloud Firestore read privileges **cannot** decrypt financial amounts, wallet balances, wallet names, transaction descriptions/notes, counterparties, category selections, debt borrower names, or recurring reminder details without the user's client-held encryption keys.
2. **Independence from Authentication & Password Resets:** Compromising a user's Firebase Auth password, forging a Firebase password reset email, or stealing a short-lived Firebase ID token **must not** allow decryption of existing encrypted financial data without the user's recovery key or an already-authorized device's Keystore-wrapped Master Key.
3. **Cryptographic Integrity & Context Binding:** Ciphertext substitution across users, across collections, across documents, or across wallet revisions **must fail authentication** (AES-256-GCM tag verification fails closed) before any plaintext is exposed.
4. **Financial Accuracy Preservation:** All monetary math continues in exact integer paise (`int`), atomic Firestore transactions, unique single-use operation IDs, monotonic revision counters, and verified ledger reconciliation.

---

## 2. Trust Boundaries

```text
[ Untrusted / Honest-but-Curious Cloud Infrastructure ]
  - Cloud Firestore (stores ciphertext + minimal routing/revision/locking metadata)
  - Firebase Auth (verifies UID ownership & recent auth; cannot access MEK/DEKs)
  - Cloud backups / Admin Console / Read-only service accounts

================= E2EE CRYPTOGRAPHIC TRUST BOUNDARY =================

[ Trusted Client Execution Environment (Authorized User Device) ]
  - Android OS + Android Keystore (Hardware/TEE/StrongBox backed where available)
  - TrackX Verified Binary (Play Integrity App Check)
  - In-memory plaintext processing strictly while unlocked
```

---

## 3. Threat-by-Threat Analysis

| # | Threat Vector | Category | Mitigation Design | Residual Risk / Outcome |
|---|---|---|---|---|
| 1 | **Unauthorized Firebase Administrator Access** | Confidentiality | All financial payloads encrypted client-side with AES-256-GCM using a per-user 256-bit Master Encryption Key (`MEK`) wrapped by a locally generated 256-bit `Recovery Key`. Neither `Recovery Key` nor plaintext `MEK` ever reaches Firebase. | **Mitigated** for all encrypted fields. Admin can still observe Firebase Auth email/UID, document counts, and any approved visible sync metadata (Section 5). |
| 2 | **Firestore Database Exposure / Export Leak** | Confidentiality | Every sensitive field in `users/{uid}`, `wallets/current`, `transactions`, `operations`, `walletOps`, `categories`, `reminders`, `reminderOccurrences`, `debts`, `debtRepayments`, and `archivedWallets` is stored solely as authenticated ciphertext. | **Mitigated** for newly encrypted accounts and post-cleanup migrated accounts. Historically exported/viewed data prior to E2EE migration cannot be retroactively hidden. |
| 3 | **Compromised Read-Only Service Account** | Confidentiality | Same as Threat #2: Firestore reads return only ciphertext + AEAD nonces/tags + public metadata. | **Mitigated**. |
| 4 | **Stolen Firebase Auth Credentials / Password Reset** | Auth Separation | Firebase Authentication proves identity to Firestore Rules but provides zero cryptographic key material. Signing in on a **new** device succeeds at Auth and stops at **Authorize this device**, requiring the user's `Recovery Key` or configured `Argon2id` `Recovery Passphrase`. On an already-authorized phone, normal Sign Out locks RAM keys (`lock()`) while retaining the `(scope, uid)`-bound Android Keystore record so returning users don't re-enter recovery keys unnecessarily; other accounts on the same phone cannot access those keys (`AAD = e2ee:<scope>:<uid>`). | **Mitigated**. A credential thief on another device with only the Firebase password cannot read financial records. |
| 5 | **Malicious Modification / Tampering of Ciphertext** | Integrity | Every document uses AES-256-GCM (128-bit authentication tag). Any 1-bit flip in `ciphertext`, `nonce`, `tag`, or AAD causes immediate `SecretBoxAuthenticationError` before decoding. | **Mitigated**. App fails closed with a clear integrity error instead of rendering corrupted/forged values. |
| 6 | **Ciphertext Substitution (Cross-User / Cross-Doc / Cross-Revision)** | Integrity | AEAD Associated Authenticated Data (`AAD`) canonically commits to `uid`, `recordType`, `docId`, `schemaVersion`, `encryptionVersion`, `keyVersion`, and state binding (`revision` for wallets, `operationId` for receipts/transactions). Moving ciphertext from another user, another doc, or an older wallet revision breaks GCM tag verification. | **Mitigated**. |
| 7 | **Transaction Replay Attacks** | Ledger Integrity | Rules retain `!exists(operationPath(uid, opId))` and `!exists(walletOpPath(uid, opId))` single-use 32-hex IDs, coupled atomic writes (`wallet` + `entry` + `receipt`), and monotonic `revision == before.revision + 1`. Replaying an encrypted operation payload is rejected server-side by Rules and client-side by `revision`/operation AAD binding. | **Mitigated**. |
| 8 | **Unauthorized Device Registration** | Key Access | Registering a new device in `users/{uid}/devices/{deviceId}` or downloading the `MEK` requires decrypting the `Recovery Key` slot or optional `Argon2id` `Recovery Passphrase` slot locally. | **Mitigated**. |
| 9 | **Encryption Key Theft from Device Storage** | Local Storage | `MEK` / Device Key is never written in plaintext `SharedPreferences`. Sealed via `AndroidKeyStore` AES-256-GCM in `noBackupFilesDir` with `allowBackup="false"`, excluded from cloud backup/device transfer. Optional biometric-bound authentication gates key unwrap when enabled. | **Mitigated** against non-root/backup extraction; OS/root compromise remains outside software guarantees. |
| 10 | **Offline Recovery-Key Guessing** | Brute Force | Primary `Recovery Key` uses 256 bits (`2^256`) of CSPRNG entropy (`Random.secure()`), making offline brute force infeasible. When enabled, the optional user-chosen passphrase slot uses **Argon2id** (`m=19456 KiB`, `t=2`, `p=2`, `>= 12`-char minimum) + HKDF-SHA-256. | **Mitigated** for primary Recovery Key; passphrase resistance depends on user passphrase strength. App PIN (`6` digits) and login password are **never** used to encrypt the MEK. |
| 11 | **Accidental Plaintext Logging / Crash Reports** | Privacy Leakage | `TrackXDiagnostics` records only error class names and static breadcrumbs; new crypto modules prohibit logging keys, nonces, recovery phrases, or decrypted JSON in `debugPrint`, exceptions, or notifications. | **Mitigated** in app code. |
| 12 | **Stale / Legacy APK Writes** | Compatibility | Accounts with `schemaVersion >= 3` or active `encryptionMigration` lock cause updated Firestore Rules to reject legacy `schemaVersion 1` / `schemaVersion 2` writes and enforce `schemaVersion >= resource.data.schemaVersion`. | **Mitigated** once updated Firestore Rules are deployed. |
| 13 | **Unauthorized Account Recovery** | Auth/Key Recovery | Firebase email password reset only resets login access; it does not reset or bypass the encryption key envelope. Recovery key regeneration requires holding the valid unlocked `MEK`. | **Mitigated**. |
| 14 | **Database Rollback Attempts** | Freshness / Rollback | Firestore Rules enforce monotonic `revision == before.revision + 1` and prohibit decrementing `schemaVersion` or `keyVersion` (`schemaVersion >= resource.data.schemaVersion`). Client caches last known highest `revision` locally to detect suspicious partial server rollbacks. | **Partially mitigated** (see Section 4 for full-DB rollback limit). |
| 15 | **Interrupted Encryption Migrations** | Data Loss / Corruption | Resumable staged pipeline: lock writes -> migrate bounded batches with deterministic round-trip decrypt check + balance reconciliation -> activate schema v3 -> verify completeness -> wipe plaintext fields/backups. Interruption before activation leaves plaintext safely recoverable or migration resumable without double-counting. | **Mitigated**. |
| 16 | **Local Plaintext Cache / Notification Leakage** | Device Privacy | Firestore local cache stays disabled (`persistenceEnabled: false`). Custom reminders stay sealed in `AndroidKeyStore`-backed `noBackupFilesDir` (`TrackXCustomReminders.kt`), with privacy-preserving generic alerts when detailed previews are off. | **Mitigated**. |
| 17 | **Unencrypted OS Backup / Stale or Cross-Account Block Store Entry** | Recovery Security | `TrackXBlockStoreBackup.kt` refuses `storeBytes()` unless Google Play Services `isEndToEndEncryptionAvailable()` returns `true` (requiring device screen lock E2EE), scopes storage keys by `sha256(scope:uid)`, and `tryAutoRecoverFromCloudBackup` validates `scope`, `uid`, checksum, and active `keyEnvelope.recoveryKeyId`—deleting stale entries cleanly and never falling back to Firebase Auth or plaintext. | **Mitigated** for device-encrypted GMS Block Store; **unverified cloud sync** does not falsely trigger irreversible `v1`/`v2` migration. |

---

## 4. Threats Outside E2EE Scope (Explicit Disclosed Limitations)

TrackX **must not** claim protection against the following threats:

1. **Compromised / Unlocked Device or Root/Accessibility Malware:** If an attacker controls the unlocked Android runtime (or device root/memory debugger) while the user has unlocked the app, plaintext decrypted in Dart/Kotlin memory or rendered on screen can be read or exfiltrated. Managed runtimes (Dart VM / ART) also do not guarantee immediate cryptographic erasure of strings/immutable buffers in RAM, though we minimize lifetime and clear byte arrays (`fillRange(..., 0)`) on lock/sign-out.
2. **Malicious Application Updates:** Because mobile E2EE runs inside the app binary distributed via Play Store / GitHub, an attacker capable of signing and installing a rogue binary update could exfiltrate keys upon launch. Mitigated operationally via reproducible releases, Play App Signing / verified APK SHA-256 checksums, and Firebase App Check.
3. **Administrator-Initiated Data Deletion (Denial of Service):** A Firebase administrator with write/delete permissions can still delete Firestore documents or disable an Auth account. E2EE protects confidentiality and detects tampering, not cloud availability. Users are advised to keep offline `.txbk` backups and their Recovery Key.
4. **Complete Database Rollback by Malicious Cloud Admin:** Without an external trusted monotonic notary / third-party timestamping anchor (not present in a pure Spark Firestore architecture), an admin with full Firestore control who snapshots and restores the *entire* `users/{uid}` subtree back to an earlier consistent state could roll back all revisions simultaneously unless the client's local cached revision watermark notices the regression.
5. **Malicious Key-Holding Client (Rules Arithmetic Limitation):** Once amounts and balances are encrypted in AES-256-GCM ciphertext, **Firestore Security Rules can no longer verify plaintext arithmetic (`cashAfter == cashBefore + delta`)**. Server rules continue enforcing ownership, schema monotonicity, monotonic wallet revisions, single-use operation IDs, atomic multi-doc coupling, and payload size caps, while arithmetic/reconciliation validation runs on the authorized client. **A malicious user holding their own valid encryption keys** could intentionally craft ciphertext with inconsistent balances for their own account — this is an inherent trade-off of zero-knowledge client encryption on Spark without Zero-Knowledge Proofs or trusted Cloud Functions.
6. **Lost Recovery Key & Lost Devices:** As a genuine zero-knowledge architecture with no backdoor escrow:
   > **TrackX cannot recover your encrypted financial data if you lose access to all authorized devices and your recovery information.**
7. **Unencrypted User-Initiated Exports:** Standard PDF, CSV, and JSON exports written outside TrackX are readable by any PDF viewer or spreadsheet tool. Only `.txbk` encrypted backups and cloud E2EE records are encrypted.
8. **Block Store Scope & Platform Boundaries:** Google Play Services Block Store depends on Android Play Services, an active device screen lock (`isEndToEndEncryptionAvailable()`), and the user's Google account backup state (which Block Store's `storeBytes()` API does not confirm). Previously backed-up Block Store bytes on other synced Android devices or Google backups cannot be remotely deleted once synced prior to local revocation, and Block Store does **not** recover keys on iOS or non-GMS devices.
