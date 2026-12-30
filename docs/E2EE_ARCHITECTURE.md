# TrackX — End-to-End Encryption Architecture

**Status:** Phase 02 Architecture Approved by Owner (`feature/end-to-end-encryption`)  
**Target Schema:** Firestore Schema `v3` (E2EE) alongside temporary `v1`/`v2` coexistence for un-migrated accounts during opt-in rollout.

---

## 1. Approved Owner Architectural Decisions

| ID | Decision Area | Approved Choice |
|---|---|---|
| **D-E2EE-01** | Visible sync metadata | **Coarse `YYYYMM` (`occurredYm` / `lentYm`) month buckets** in Firestore; **exact timestamps encrypted** inside AES-256-GCM payloads; client performs exact window filtering and chronological sorting locally after decryption |
| **D-E2EE-02** | Financial validation model | Server-enforced **ownership, anti-downgrade, atomic multi-doc coupling, monotonic revisions, single-use `operationId` replay prevention, write-once reversal locks, and payload bounds** + client-enforced **AEAD AAD integrity, integer-paise checks, and ledger reconciliation**. Server plaintext arithmetic validation loss is explicitly documented |
| **D-E2EE-03** | Recovery key design | Locally generated **256-bit CSPRNG Recovery Key** with **checksummed encoding** (14×4 Crockford Base32 groups including a 24-bit SHA-256 checksum) + **offline printable/QR Recovery Kit PDF**; never uploaded to Firebase |
| **D-E2EE-04** | Encryption onboarding | Require **verifying 2–3 recovery segments** plus explicit zero-knowledge loss disclosure before activating an encrypted account |
| **D-E2EE-05** | Multi-device authorization | **Recovery key authorization** on new devices + `users/{uid}/devices/{deviceId}` **authorized-device registry, revocation, and MEK key rotation** (QR pairing deferred until core E2EE is verified) |
| **D-E2EE-06** | Migration & legacy compatibility | Temporary **`v1`/`v2` coexistence**, starting with **opt-in migration**; once migrated (or locked for migration), **legacy APK financial writes and plaintext fallback are permanently blocked** by Security Rules |
| **D-E2EE-07** | Transparent auto-init & recovery backup | Newly registered accounts **automatically** initialize 256-bit MEK + 256-bit Recovery Key and `schemaVersion: 3` on sign-up and route **straight to Home** (`SessionGate`), keeping a device-local Keystore-sealed copy of the recovery key until the user confirms offline backup (non-blocking Home/Settings banner) |
| **D-E2EE-08** | Optional Argon2id passphrase | Users may optionally configure a **`>= 12`-character Recovery Passphrase** wrapped with **Argon2id** (`m=19456 KiB`, `t=2`, `p=2`) + HKDF-SHA-256 into `keyEnvelope.passphraseSlots` alongside primary Recovery Key slots |
| **D-E2EE-09** | Same-device Sign Out vs Clear Local Data | Ordinary **Sign out** scrubs in-memory keys (`lock()`) while keeping `(scope, uid)`-bound Android Keystore keys sealed so returning on the same authorized device restores transparently; **Clear Local Data**, account deletion, and server revocation wipe sealed keys cleanly (with an explicit recovery backup warning before Clear Local Data) |
| **D-E2EE-10** | Conditional legacy migration | Existing `v1`/`v2` plaintext accounts defer irreversible migration safely until independent recovery (verified Recovery Key / Recovery Kit / Passphrase) is established, preventing permanent data loss from premature unbacked-up migration |
| **D-E2EE-11** | Automatic Block Store backup & reinstall recovery (`A1`/`A2`) | New and unlocked `v3` Android accounts automatically stage a `(scope, uid)`-scoped recovery record via Google Play Services Block Store (`setShouldBackupToCloud(true)`) **only when `isEndToEndEncryptionAvailable() == true`**, enabling silent reinstall/compatible-device restore via `tryAutoRecoverFromCloudBackup`. Because `storeBytes()` does not report whether off-device cloud backup finished or Android Backup is enabled, `cloudSyncVerified` stays `false` and `v1`/`v2 -> v3` migration remains gated on verified independent recovery; `Clear Local Data`, revocation, and account deletion delete the `(scope, uid)` Block Store entry (`lock()` preserves it). |

---

## 2. Cryptographic Stack Selection

All primitives rely on peer-reviewed, maintained libraries without custom cryptography or paid backend APIs:

| Function | Selection | Standard / Parameterization |
|---|---|---|
| Symmetric AEAD Encryption | **AES-256-GCM** (`cryptography` `2.9.0`) | 256-bit key, 96-bit CSPRNG nonce (`Random.secure()`), 128-bit authentication tag, canonical AAD |
| Key Derivation & Domain Separation | **HKDF-SHA-256** (`cryptography` `2.9.0`) | RFC 5869 Extract-and-Expand with explicit domain context labels (`trackx.e2ee.v1.*`) |
| Local Key Sealing (Android) | **Android Keystore (`AndroidKeyStore`)** | AES-256-GCM wrapping key (`trackx-e2ee-device-seal-v1`) in `noBackupFilesDir` + `AtomicFile` + `allowBackup="false"` |
| Automatic Android Backup / Reinstall Recovery | **Google Play Services Block Store** (`com.google.android.gms:play-services-auth-blockstore:16.4.0` + `CloudRecoveryBackupStore`) | Calls `isEndToEndEncryptionAvailable()` before staging `tkx_e2ee_v1_<32hex(sha256(scope:uid))>` (`max 2048 B`, `setShouldBackupToCloud(true)`) via platform channel `trackx/e2ee-blockstore`; fails closed if Play Services or screen-lock E2EE is unavailable |
| Local Key Sealing & Cloud Backup (Future iOS) | Platform interfaces `DeviceKeyStorage` & `CloudRecoveryBackupStore` | Apple Keychain / iCloud Keychain compatible — canonical wire format is platform-agnostic |

| **Argon2id Optional Passphrase Wrap** | **Argon2id** (`cryptography` `2.9.0`) + **HKDF-SHA-256** | Optional user-chosen passphrase (`>= 12` chars), `memory: 19456 KiB`, `iterations: 2`, `parallelism: 2`, 16B random salt |

> **Deferred Mechanisms (D-E2EE-05):** Ephemeral X25519 QR trusted-device pairing remains deferred; multi-device unlock uses the 256-bit Recovery Key or optional Argon2id Recovery Passphrase.

---

## 3. Envelope Key Hierarchy

```text
  [ Primary Recovery Key: 256-bit CSPRNG Entropy ]
   (14x4 Crockford Base32 groups w/ 24-bit SHA-256 checksum)
                         |
            HKDF-SHA-256 (salt + info)
                         v
         [ Recovery Key Encryption Key (KEK_rec) ]
                         |
             AES-256-GCM Wrap + AAD
                         v
         [ Encrypted User Master Key (MEK_256) ]
           Stored in Firestore: users/{uid}/encryption/keyEnvelope
           Decrypted MEK stored locally sealed by Android Keystore
                         |
           HKDF-SHA-256(ikm: MEK, salt: keyVersionSalt, info: context)
                         |
    +------------+-------+-------+------------+------------+------------+
    v            v               v            v            v            v
[DEK_profile] [DEK_wallets] [DEK_ledger] [DEK_cats]  [DEK_debts] [DEK_rem]
```

### Key Properties
- **Separate Root Keys per User:** Every TrackX account generates an independent 256-bit CSPRNG `MEK` on-device.
- **Purpose Separation (HKDF-SHA-256):** Subkeys (`DEK_*`) are derived per functional domain using distinct HKDF `info` strings (`trackx.dek.v1.profile`, `trackx.dek.v1.wallets`, `trackx.dek.v1.ledger`, `trackx.dek.v1.categories`, `trackx.dek.v1.debts`, `trackx.dek.v1.reminders`, `trackx.dek.v1.device`), plus key version `keyVersion`.
- **Key Rotation Support:** Incrementing `keyVersion` generates a new `MEK` (or re-wraps/rotates `DEK` epoch via new `keyVersion`), keeps previous wrapped envelopes indexed or re-encrypts records cleanly so rotated/revoked devices cannot decrypt future keys or records.
- **Canonical Wire Encoding:** Versioned Base64 / UTF-8 JSON envelope (`encVersion: 1`, `alg: "A256GCM"`, `keyVersion: <int>`, `nonce: <12B base64>`, `tag: <16B base64>`, `ct: <base64>`).

### Authenticated Associated Data (AAD) Binding
Every AES-256-GCM encryption/decryption computes deterministic canonical UTF-8 AAD:
```text
trackx:v1|<uid>|<recordType>|<docId>|s:<schemaVersion>|k:<keyVersion>|r:<revisionOrOpId>
```
This binds every ciphertext to:
1. Account owner (`uid`) — prevents cross-account copy attacks.
2. Record domain (`recordType`: `profile`, `wallet_current`, `archived_wallet`, `transaction`, `operation`, `wallet_op`, `category`, `debt`, `debt_repayment`, `reminder`, `reminder_occurrence`, `key_envelope`).
3. Document ID (`docId`).
4. `schemaVersion` & `keyVersion` — prevents version confusion / downgrade.
5. `revision` (for wallets/entries) or `operationId` (for immutable receipts) — prevents rollback/stale ciphertext swaps.

---

## 3. Approved Firestore Document Layouts (`schemaVersion: 3`)

### 3.1 Transaction Document (`users/{uid}/transactions/{id}`)
```json
{
  "schemaVersion": 3,
  "encryptionVersion": 1,
  "keyVersion": 1,
  "revision": 0,
  "lastOperationId": "9f2c...32hex...",
  "occurredYm": 202612,
  "reversesEntryId": "<32hex — optional write-once reversal target>",
  "reversedByEntryId": "<32hex — optional write-once reversal marker>",
  "createdAt": "<ServerTimestamp>",
  "updatedAt": "<ServerTimestamp>",
  "nonce": "<base64 12B>",
  "authTag": "<base64 16B>",
  "encryptedPayload": "<base64 AES-256-GCM ciphertext: kind, wallet, destination, snapshots, categoryId, categoryNameSnapshot, reminderId, reminderOccurrenceKey, debtId, amountPaise, adjustmentDirection, note, occurredAtMillis>"
}
```

> **Pagination Note for Coarse `occurredYm` Buckets:** To guarantee exact newest-first ordering even when a single month has >100 transactions, Logs fetches complete month buckets in bounded `limit(100)` document-ID pages (using `.where('occurredYm', '<', cursorYm).orderBy('occurredYm', desc).limit(1)` to skip empty months in 1 read), decrypts the month in memory/isolate, sorts strictly by decrypted `(occurredAt, id)` descending, and serves pages locally. Analytics queries `[startYm, endYm]` covering the IST reporting window in bounded `limit(100)` pages, decrypts, and filters strictly against `[window.start, window.end)`.

### 3.2 Wallet State (`users/{uid}/wallets/current`)
```json
{
  "schemaVersion": 3,
  "encryptionVersion": 1,
  "keyVersion": 1,
  "revision": 42,
  "lastOperationId": "<32hex>",
  "updatedAt": "<ServerTimestamp>",
  "nonce": "<base64 12B>",
  "authTag": "<base64 16B>",
  "encryptedPayload": "<base64 JSON: cashPaise, digitalPaise, activeDigitalIds, digitalWallets[{id, name, balancePaise, icon, color, createdAtMs, updatedAtMs}]>"
}
```
Notice that **zero monetary balances, wallet names, amounts, notes, categories, borrower names, exact transaction timestamps, or profile names** remain in plaintext in Firestore.

---

## 4. Confirmed Security Trade-Offs & Operating Constraints

- **Rules Arithmetic Validation:** Firestore Rules cannot inspect inside AES-256-GCM ciphertext to assert `after.cashPaise == before.cashPaise + delta`. Rules continue enforcing ownership, schema monotonicity (`schemaVersion >= 3`), revision monotonicity (`revision == before.revision + 1`), single-use 32-hex `operationId` (`!exists(operation)`), atomic multi-doc coupling, write-once reversal marking, and payload size caps, while arithmetic/balance reconciliation and AEAD tag/AAD verification happen on authorized user devices.
- **Malicious Key-Holding Client:** A malicious user who possesses their own valid decryption keys could craft syntactically valid ciphertext with forged internal balances on their own account; admins and attackers without the user's key cannot decrypt or forge valid ciphertext.
- **Device Revocation Limit:** Revoking a device entry under `users/{uid}/devices/{deviceId}` and rotating the `MEK` to `keyVersion + 1` blocks future decryption of newly encrypted keys/records by that device, **but cannot remotely erase key material or plaintext copies the previously authorized device already obtained while trusted**.
- **Rollout Sequencing:** Legacy (`v1`/`v2`) and encrypted (`v3`) accounts temporarily coexist during beta/opt-in migration; once an account locks or activates `v3`, legacy APK financial writes and plaintext fallback are permanently blocked by Security Rules.

---

## 5. Performance & Spark Quota Impact Estimate

- **Ciphertext Expansion:** `+28 bytes` (12B nonce + 16B tag) + Base64 overhead (`~1.33x`) + JSON keys -> typical transaction doc moves from `~350 B` to `~700 B`, well under Firestore's 1 MiB document cap and well within Spark's 1 GiB free storage.
- **Firestore Reads / Writes:** Coarse `occurredYm` queries bound Analytics reads to covering months; Logs discovers non-empty months with 1 read (`limit(1)`) and fetches bounded pages (`limit(100)`). Only key envelope + device check adds 2 small reads on unlock.
- **Crypto CPU Cost:** AES-256-GCM + HKDF in Dart takes `< 1 ms` per record; batch decryption runs efficiently in memory or isolates without blocking UI frames.
