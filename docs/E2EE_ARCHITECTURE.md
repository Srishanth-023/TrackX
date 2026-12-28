# TrackX — End-to-End Encryption Architecture (Proposed Specification)

**Status:** Draft for Owner Approval (Phases 01–02 Deliverable)  
**Target Schema:** Firestore Schema `v3` (E2EE) alongside `v1`/`v2` compatibility for un-migrated accounts during rollout.

---

## 1. Cryptographic Stack Selection

All primitives rely on peer-reviewed, maintained libraries without custom cryptography or paid backend APIs:

| Function | Selection | Standard / Parameterization |
|---|---|---|
| Symmetric AEAD Encryption | **AES-256-GCM** (`cryptography` package) | 256-bit key, 96-bit CSPRNG nonce (`Random.secure()`), 128-bit authentication tag, canonical AAD |
| Key Derivation & Domain Separation | **HKDF-SHA-256** (`cryptography` package) | RFC 5869 Extract-and-Expand with explicit domain context labels (`trackx.e2ee.v1.*`) |
| Optional Recovery Passphrase KDF | **Argon2id** (`cryptography` package) | Memory-hard key derivation (e.g. OWASP >= 19 MiB / 2–3 iterations, tuned for Android isolate) only if user chooses an optional secondary passphrase |
| Trusted Device Key Exchange (if enabled) | **X25519** + HKDF-SHA-256 (`cryptography` package) | Ephemeral ECDH session key + Short Authentication String (SAS) confirmation between devices |
| Local Key Sealing (Android) | **Android Keystore (`AndroidKeyStore`)** | AES-256-GCM wrapping key (`trackx-e2ee-device-seal-v1`) in `noBackupFilesDir` + `AtomicFile` + `allowBackup="false"` |
| Local Key Sealing (Future iOS) | Platform interface `DeviceKeyStorage` | Apple Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` or biometric ACL) — canonical wire format is platform-agnostic |

---

## 2. Envelope Key Hierarchy

```text
  [ Primary Recovery Key: 256-bit CSPRNG Entropy ]        [ Optional Recovery Passphrase ]
                         |                                               |
            HKDF-SHA-256 (salt + info)                        Argon2id (salt, params)
                         v                                               v
         [ Recovery Key Encryption Key (KEK_rec) ]       [ Passphrase KEK (KEK_pass) ]
                         |                                               |
             AES-256-GCM Wrap + AAD                           AES-256-GCM Wrap + AAD
                         +-----------------------+-----------------------+
                                                 |
                                                 v
                         [ Encrypted User Master Key (MEK_256) ]
                           Stored in Firestore: users/{uid}/encryption/keyEnvelope
                           Decrypted MEK stored locally sealed by Android Keystore
                                                 |
                   HKDF-SHA-256(ikm: MEK, salt: keyVersionSalt, info: context)
                                                 |
         +---------------+---------------+-------+-------+---------------+---------------+
         v               v               v               v               v               v
   [ DEK_profile ] [ DEK_wallets ] [ DEK_ledger ]  [ DEK_cats ]    [ DEK_debts ]   [ DEK_rem ]
     users/{uid}   wallets/current  transactions   categories       debts/          reminders/
                   archivedWallets  operations                     debtRepayments  occurrences
                                    walletOps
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

## 3. Versioned Firestore Schema (`schemaVersion: 3`) — Proposed

Pending owner sign-off on **Visible Metadata** (Section 4), encrypted Firestore documents keep only the minimum fields required by Firestore Rules, indexing, and atomic concurrency:

```json
// Example: users/{uid}/transactions/{id} (schemaVersion: 3)
{
  "schemaVersion": 3,
  "encryptionVersion": 1,
  "keyVersion": 1,
  "revision": 0,
  "lastOperationId": "9f2c...32hex...",
  "occurredAt": "<Timestamp — IF approved for bounded date-range pagination>",
  "reversesEntryId": "<32hex — present ONLY on reversals, write-once link>",
  "reversedByEntryId": "<32hex — added write-once upon reversal>",
  "createdAt": "<ServerTimestamp>",
  "updatedAt": "<ServerTimestamp>",
  "nonce": "<16-char / 12-byte base64>",
  "authTag": "<24-char / 16-byte base64>",
  "encryptedPayload": "<base64 JSON: kind, wallet, destination, snapshots, categoryId/Name, reminderId/Key, debtId, amountPaise, adjustmentDirection, note, occurredAt>"
}
```

And on `users/{uid}/wallets/current`:
```json
{
  "schemaVersion": 3,
  "encryptionVersion": 1,
  "keyVersion": 1,
  "revision": 42,
  "lastOperationId": "<32hex>",
  "updatedAt": "<ServerTimestamp>",
  "nonce": "<12-byte base64>",
  "authTag": "<16-byte base64>",
  "encryptedPayload": "<base64 JSON: cashPaise, digitalPaise, activeDigitalIds, digitalWallets map>"
}
```
Notice that on `wallets/current` and `transactions` / `operations`, **zero financial amounts (`cashPaise`, `digitalPaise`, `amountPaise`), zero wallet names, zero category names/IDs, zero notes, zero borrower names, and zero profile names** remain in plaintext in Firestore.

---

## 4. Critical Trade-Offs Requiring Owner Approval

Before modifying `firestore.rules`, adding `cryptography`, or building schema v3 migration code, please confirm these 6 design decisions:

### Decision 1 — Visible Synchronization Metadata (`occurredAt` & Query Timestamps)
- **Context:** TrackX currently uses `occurredAt` (on `transactions`, `debtRepayments`) and `lentAt` (on `debts`) with `orderBy(..., descending: true)` + `where('occurredAt', >= start, < end)` + `limit(100)` for Spark-compatible bounded queries in Analytics and Logs.
- **Option A (Recommended):** Keep `occurredAt` (and `lentAt` / `archivedAt`) as Firestore `Timestamp` query fields while also storing exact `occurredAt` inside authenticated `encryptedPayload` (so tampering fails AEAD). **Trade-off:** Server admin sees *when* a user recorded activity, preserving O(window) Spark read costs and stateless paging.
- **Option B (Coarse Month Bucket):** Store only `bucketYm` (e.g., `202612`) for Firestore indexing; keep exact timestamp encrypted. **Trade-off:** Reading 1 day or 1 week reads the whole month; cross-month pagination needs composite bucket cursors.
- **Option C (Full Timestamp Encryption):** Encrypt all timestamps completely. **Trade-off:** Requires downloading ALL transactions on every cold device login and maintaining an encrypted local query index, risking Spark quota exhaustion on large accounts.

### Decision 2 — Financial Validation Architecture under Encryption
- **Context:** Firestore Security Rules currently inspect plaintext numbers (`cashAfter == cashBefore + delta`). Under E2EE, Rules **cannot** compute arithmetic over AES-GCM ciphertext without paid server compute or ZK proofs.
- **Proposed Model (Recommended):**
  - **Firestore Rules still enforce:** `isOwner(uid)`, `!isDeleting(uid)`, `schemaVersion >= 3` monotonicity (anti-downgrade), valid AEAD envelope structure + byte bounds (`<= 16 KiB` / doc), monotonic `revision == before.revision + 1`, unique single-use 32-hex `operationId` (`!exists(operation)`), coupled atomic batch/transaction writes (`wallet` + `transaction` + `operation`), write-once `reversedByEntryId`, and account deletion locks.
  - **Authorized Client enforces:** AEAD tag/AAD verification, integer-paise overflow/domain checks, balance calculation, and ledger reconciliation.
- **Disclosed Trade-off:** Protects completely against admins, third parties, stolen Auth tokens, replay, and ciphertext tampering; does **not** stop a malicious *key-holding* user from forging inconsistent balances on their own account via a modified client.

### Decision 3 — Recovery Key Format & Optional Passphrase
- **Option A (Recommended):** **256-bit Recovery Key encoded as 24-word mnemonic OR 8×4 Crockford Base32 groups with check digit** + downloadable offline Recovery Kit PDF/QR (never uploaded to Firebase), derived directly via HKDF-SHA-256. No weak-password vulnerability.
- **Option B:** Same 256-bit Recovery Key **plus** an optional user-chosen Recovery Passphrase (wrapped via Argon2id memory-hard KDF in a second key slot).

### Decision 4 — Encryption Onboarding Confirmation
- **Option A (Recommended):** New accounts generate MEK + Recovery Key locally, display the zero-knowledge warning, offer Copy / Save Recovery Kit PDF, and require verifying **2–3 prompted segments/words** from their Recovery Key before activating `users/{uid}` (cannot silently skip or downgrade to plaintext).
- **Option B:** Display Recovery Key + single checkbox confirmation *"I have saved my recovery key"* (faster onboarding, slightly higher user-error risk).

### Decision 5 — Multi-Device Authorization
- **Option A (Recommended):** Support **both** (1) **Recovery Key import** on any new device AND (2) **Trusted-Device Key Transfer** (existing unlocked device approves a new device via ephemeral X25519 QR/SAS verification without retyping the Recovery Key), backed by `users/{uid}/devices/{deviceId}` with Settings -> Authorized Devices inspection & revocation + MEK rotation.
- **Option B:** **Recovery Key import only** on new devices (no ephemeral pairing protocol, still maintains device list / revocation audit).

### Decision 6 — Existing User Migration & Legacy APK Compatibility
- **Context:** Existing `main` Play Store test APK only understands plaintext Schema v1/v2. Deploying E2EE-only rules immediately would break un-upgraded `main` testers.
- **Proposed Sequencing (Recommended):**
  1. Keep `v1/v2` rules functional for accounts where `encryptionState` is absent (`schemaVersion in [1, 2]`).
  2. Add `v3` E2EE rules + strict lock: once an account enters `migrating` / `active` (`schemaVersion >= 3`), Rules permanently block any `v1/v2` write or schema downgrade.
  3. Roll out to new users & beta opt-in first (Settings banner + guided migration wizard) after owner approval, before making migration mandatory or deploying Rules to production Firebase (`trackx-23`).

---

## 5. Performance & Spark Quota Impact Estimate

- **Ciphertext Expansion:** `+28 bytes` (12B nonce + 16B tag) + Base64 overhead (`~1.33x`) + JSON keys -> typical transaction doc moves from `~350 B` to `~700 B`, well under Firestore's 1 MiB document cap and well within Spark's 1 GiB free storage.
- **Firestore Reads / Writes:** With approved `occurredAt` sync metadata, read counts remain **identical** to `dev` (`1` wallet read + `<= 100`/page queries). Only key envelope lookup adds **1 read on login/unlock**.
- **Crypto CPU Cost:** AES-256-GCM + HKDF on mobile takes `< 0.5 ms` per record in Dart/native; batch decryption of 100 records takes `< 25–40 ms` (or runs in `compute()` isolate for 1,000+ Analytics/Backup entries without UI jank).
