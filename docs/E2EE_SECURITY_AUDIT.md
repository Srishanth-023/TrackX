# TrackX — E2EE Security Review & Audit

**Branch:** `feature/automatic-e2ee-recovery` (extending `dev`)  
**Review Distinction:** Sections 1–5 document the **internal automated & code-level security review** executed on `feature/automatic-e2ee-recovery`. Section 6 states what remains for an **independent external cryptographic and Security Rules assessment**.

---

## 1. Encryption & Key Derivation Controls (Verified)

| Control | Implementation | Verification Evidence |
|---|---|---|
| **Authenticated encryption** | AES-256-GCM (`cryptography: ^2.9.0`), fresh 12-byte CSPRNG nonce per write, 16-byte authentication tag (`E2eeCryptoEngine` in `lib/core/e2ee/e2ee_crypto.dart`) | `e2ee_crypto_test.dart` validates NIST SP 800-38D Case 16, fail-closed tag tamper rejection, and cross-UID / cross-docId / cross-revision AAD swap rejection |
| **Domain & epoch key separation** | HKDF-SHA-256 from random 256-bit per-user MEK (`E2eeKeyring.domainKey`) across 7 isolated `E2eeDomain` contexts (`profile`, `wallets`, `ledger`, `categories`, `debts`, `reminders`, `devices`) and monotonic `keyVersion` | `e2ee_crypto_test.dart` validates RFC 5869 Case 1 and post-rotation key isolation (`v1` key cannot decrypt `v2` records) |
| **Optional passphrase KDF (`Argon2id`)** | `PassphraseKdfParams`: `Argon2id`, `19,456 KiB` memory, `2` iterations, `2` lanes, random 16-byte salt per epoch slot, minimum 12 characters; wraps active/historical MEK bytes inside `keyEnvelope.passphraseSlots` | Wrong passphrase fails authentication cleanly; weak passphrase dictionary risk is explicitly disclosed (`D-E2EE-08` / [E2EE_KNOWN_LIMITATIONS.md](E2EE_KNOWN_LIMITATIONS.md)) |

---

## 2. Recovery, Keystore Protection & Session Restoration (Verified)

- **High-entropy Recovery Key:** Auto-generated 256-bit CSPRNG entropy + 24-bit SHA-256 checksum encoded as 14×4 Crockford Base32 (`RecoveryKeyCodec`) + offline A4 PDF/QR Recovery Kit. Single-character typos fail offline; neither Recovery Key nor passphrase plaintext is sent to Firebase; `regenerateRecoveryKey` invalidates prior Recovery Keys while keeping active passphrase slots cleanly updated.
- **Android Keystore Sealing (`TrackXE2eeKeyStore.kt`):** Device keyrings are serialized and sealed using `AES/GCM/NoPadding` (`128`-bit tag, 12-byte IV, AAD `e2ee:<scope>:<uid>`) under hardware/OS-backed `AndroidKeyStore` key `trackx-e2ee-device-seal-v1`, written via `AtomicFile` inside `Context.noBackupFilesDir` (`trackx-e2ee-v1-<sha256>`), excluded from Android Auto Backup, with plaintext byte arrays zeroed in `finally` blocks.
- **Session Restoration vs Clear-Data & Block Store Separation (`E2eeSessionController` + `TrackXBlockStoreBackup.kt`):**
  - **Automatic Block Store Staging:** `AndroidBlockStoreRecoveryStore` calls `BlockstoreClient.isEndToEndEncryptionAvailable()` and refuses `storeBytes()` unless GMS returns `true` (`capability == supported`), enforcing device screen-lock E2EE and capping entries at `2048 B` keyed by `tkx_e2ee_v1_<sha256(scope:uid)>`. Because `storeBytes()` only confirms local storage (`cloudSyncVerified: false`), legacy `v1`/`v2` migration stays gated on explicit offline recovery.
  - **Sign out vs Clear Local Data / Deletion / Revocation:** Routine **Sign out** invokes `lock()`, zeroing in-memory `_keyring` and clearing `_pendingRecoveryKey` while preserving `(scope, uid)`-sealed Keystore and Block Store records for seamless re-login. Explicit **Clear Local Data**, device revocation (`!deviceActive`), and keyless deletion (`AccountDeletionOrchestrator`) remove both Keystore records and the `(scope, uid)` Block Store entry (`clearCurrentAccount` / `eraseAccount`).
  - **Fail-Closed Cloud Recovery (`tryAutoRecoverFromCloudBackup`):** Rejects mismatched `scope`, `uid`, Recovery Key checksum, or stale rotated `recoveryKeyId` (scrubbing stale entries and zeroing recovery entropy), and never re-initializes a replacement `MEK` over an existing encrypted account.
- **Local Plaintext Remediation:** `TrackXCustomReminders.kt` seals scheduled reminder stores in `noBackupFilesDir` via `AndroidKeyStore` AES-256-GCM (`trackx-custom-reminders-seal-v1`) and omits sensitive amounts/notes from `AlarmManager` `PendingIntent`s.

---

## 3. Cloud Zero-Knowledge & Migration Verification (Verified)

- **Live Canary Inspection (`e2ee_emulator_e2e_test.dart` on `Pixel_10` AVD + `demo-trackx`):** Inspected raw Firestore `users/{uid}`, `wallets/current`, and all owned subcollections with synthetic canary values across freshly auto-initialized `v3` accounts and migrated `v2 -> v3` accounts. Confirmed **0** plaintext canary values or forbidden plaintext field names leaked into Firestore, revocation rotated `wallets/current.keyVersion` `1 -> 2`, rotated Recovery Keys rejected prior keys, and keyless deletion returned `HTTP 404` on owner REST lookup.
- **Migration Safety (`E2eeMigrationCoordinator`):** Conditional migration defers `v1`/`v2 -> v3` upgrade for legacy accounts until an independent recovery backup or passphrase is verified. Once started: enforces `users/{uid}/encryption/migration` lock (`locking -> migrating -> verifying -> complete`), commits bounded 20-doc batches, performs decrypt round-trip + ledger balance reconciliation before flipping `schemaVersion: 3`, and resumes safely if interrupted.

---

## 4. Firestore Rules & Financial Integrity (Verified)

Executed **33 / 33** automated Rules emulator tests (`npm --prefix rules-tests run test:emulator`) and inspected `firestore.rules` + `firestore.indexes.json`:

- **Key Envelope & Passphrase Bounds (`validPassphraseFields`):** Allows `passphraseKdf`/`passphraseSlots` only together on `users/{uid}/encryption/keyEnvelope`, enforcing `alg == 'argon2id'`, `m` in `[1024, 65536]`, `t` in `[1, 16]`, `p` in `[1, 8]`, and `passphraseSlots.size()` in `[1, 50]`.
- **Legacy (`v1`/`v2`) Coexistence & Anti-Downgrade:** `v1`/`v2` plaintext accounts remain operational (`firebase_emulator_test.dart` Test 2 passed `v1 -> v2` multi-wallet workflows under updated Rules). Accounts with `schemaVersion >= 3` or active `migration` lock permanently reject `v1`/`v2` writes and schema downgrades.
- **Financial Structural Integrity:** Enforces `schemaVersion == 3`, `encryptedPayload <= 24576`, 12B nonce & 16B tag bounds, atomic coupling across `operations`, `transactions`, and `wallets/current`, monotonic `revision == before + 1`, single-use `operationId` replay guards, and write-once reversal markers. Server-side arithmetic trade-offs (`D-E2EE-02`) remain accurately bounded and client-verified via AEAD tags + `reconcileLedgerEntries`.
- **Dependency Hygiene (`trackx-maintenance.ps1 -Advisories`):** Verified **0** known OSV advisories across all **62** locked Pub packages and **0** high/critical npm advisories (`1` low, `14` moderate tooling-only).

---

## 5. Build Isolation Verification (Verified)

- `scripts/trackx-build.ps1 -Version 1.0.9 -UnsignedVerification -Yes` verified `app-production-release.apk` (`25,289,819` bytes, SHA-256 `2ef8cf89adb1c8754b22c6d07a839ec414c8a1091523ef3411a250ae14ba6209`) and `app-production-release.aab` (`26,513,978` bytes) are non-debuggable with zero mock or emulator markers in AOT `libapp.so` and `classes*.dex`.
- Play Store installation (`com.srishanth.trackx` `0.1.1+1`) on USB phone `10BEAY0E8X00393` and production Firebase (`trackx-23`) were **not** modified.

---

## 6. Independent External Security Assessment Status

> [!IMPORTANT]
> **Distinction:** Sections 1–5 represent an **automated and internal engineering security review** conducted within this repository. An **independent external cryptographic and Security Rules audit** by a qualified third party has **not yet been conducted** and remains recommended prior to broad production rollout on `trackx-23` ([E2EE_ROLLOUT_PLAN.md](E2EE_ROLLOUT_PLAN.md) Stage 4).
