# TrackX — E2EE Key Management Architecture

**Scope:** Per-user cryptographic key hierarchy, CSPRNG generation, key separation, Android Keystore device sealing, multi-device authorization, revocation, and epoch key rotation.

---

## 1. Key Hierarchy Overview

| Key Layer | Size / Algorithm | Storage & Protection | Lifetime / Scope |
|---|---|---|---|
| **Recovery Key** | 256-bit CSPRNG entropy (`Random.secure()`), encoded as 14×4 Crockford Base32 groups with 24-bit SHA-256 checksum | Held solely by user (written down, offline password manager, or offline Recovery Kit PDF). **Never sent to Firebase or logged.** | Until user explicitly regenerates Recovery Key from an unlocked session |
| **Recovery KEK** | 256-bit key derived via `HKDF-SHA-256(ikm: recoveryEntropy, salt: 16B random, info: "trackx.e2ee.v1.kek.recovery\|u:<uid>\|k:<keyVersion>")` | Transient in memory during auto-init, recovery unlock, key rotation, or recovery regeneration | Scrubbed immediately after wrap/unwrap (`zeroBytes`) |
| **Optional Passphrase KEK** | 256-bit key derived via `Argon2id(m: 19456 KiB, t: 2, p: 2)` + `HKDF-SHA-256(info: "trackx.e2ee.v1.kek.passphrase\|u:<uid>\|k:<keyVersion>")` | Transient in memory only when configuring or unlocking via optional user passphrase | Stored wrapped alongside `slots` in `keyEnvelope.passphraseSlots`; scrubbed cleanly (`zeroBytes`) |
| **Master Encryption Key (`MEK`)** | 256-bit CSPRNG per-user random key | Wrapped under Recovery KEK in Firestore `users/{uid}/encryption/keyEnvelope` (AES-256-GCM + AAD); unwrapped copy sealed locally in `AndroidKeyStore` (`noBackupFilesDir`) | Per key epoch (`keyVersion >= 1`) |
| **Purpose-Specific DEKs** | 256-bit keys derived via `HKDF-SHA-256(ikm: MEK, salt: "trackx.e2ee.v1.dek.salt\|k:<kv>", info: "trackx.e2ee.v1.dek.<domain>\|u:<uid>\|k:<kv>")` | Derived & cached in RAM inside `E2eeKeyring` strictly while unlocked (`profile`, `wallets`, `ledger`, `categories`, `debts`, `reminders`, `devices`) | Cleared on lock, sign-out, account switch, or deletion |
| **Device Seal Key** | AES-256-GCM 256-bit key inside `AndroidKeyStore` (`trackx-e2ee-device-seal-v1`) | Hardware-backed TEE/StrongBox on supported Android devices (`allowBackup="false"`, `noBackupFilesDir`) | Device-local only; never exported |

---

## 2. Cryptographic Separation from Auth & PIN

- **Firebase Auth (`uid`, email, password, ID tokens)** proves ownership to Firestore Security Rules but **contains zero encryption key material**. A stolen password or unauthorized password reset grants Firestore read access to ciphertext only.
- **6-Digit Application PIN & Biometrics (`TrackXAppSecurity.kt`)** protect local UI unlocking and failed-attempt rate limiting, using its own separate Android Keystore seal (`trackx-app-security-seal-v1`). The MEK is **never derived from the 6-digit PIN**.

---

## 3. Lifecycle Flows

### 3.1 Transparent New Encrypted Account Setup
1. User completes Firebase Auth sign-up (`Create account`).
2. `SessionGate` detects `!initialized`, automatically generates a fresh 256-bit CSPRNG `MEK` (`keyVersion = 1`) and 256-bit CSPRNG Recovery Key locally (`prepareNewKeyMaterial()`), wraps `MEK` into `users/{uid}/encryption/keyEnvelope`, registers the device under `devices/{deviceId}`, and atomically initializes encrypted `users/{uid}` and `wallets/current` (`schemaVersion: 3`). Duplicate concurrent writes fail closed if `recoveryKeyId` differs.
3. The device seals `MEK` **and** a temporary device-only `pendingRecoveryKey` inside hardware-backed `AndroidKeyStore` (`noBackupFilesDir`, `recoveryBackedUp: false`) and routes directly to **Home**.
4. A non-blocking banner on Home and **Settings → Security → Data protection** invites the user to save their Recovery Kit PDF / copy the key or configure an optional Argon2id Recovery Passphrase; once confirmed, `pendingRecoveryKey` is scrubbed cleanly from Android Keystore (`markRecoveryBackedUp`).

### 3.1b Sign-Out vs. Clear Local Data
- **Ordinary Sign out:** Calls `E2eeSessionController.lock()`, zeroing decrypted RAM keys cleanly while retaining the `(scope, uid)`-bound `AndroidKeyStore` record on this authorized device so signing back in restores transparently without re-entering recovery credentials. Other signed-in accounts cannot unwrap it (`AAD = e2ee:<scope>:<uid>`).
- **Clear Local Data / Account Deletion / Revocation:** Wipes the sealed device record (`clearCurrentAccount` / `eraseAccount`). Clear Local Data warns explicitly before destroying keys if recovery backup has not yet been confirmed.

### 3.2 New Device Authorization (Recovery Key or Optional Passphrase)
1. Returning user signs in with Firebase Auth on a new phone (`TrackXE2eeKeyStore` has no record for `(scope, uid)`).
2. `E2eeSessionController` detects missing device keys (`!hasDeviceKeys`) for an E2EE account (`schemaVersion >= 3`) and routes to **Authorize this device**.
3. User enters their 14-group Recovery Key (`RecoveryKeyCodec.decode` checks checksum offline) **or** switches to their optional **Argon2id Recovery Passphrase** if configured (`keyEnvelope.hasPassphraseRecovery`).
4. Client unwraps all key epochs `1..activeKeyVersion`, registers a new `dv_<24hex>` entry, seals the keyring locally, and proceeds to Home.

### 3.3 Device Revocation & Key Epoch Rotation
1. In **Settings → Security → End-to-End Encryption → Authorized Devices**, an unlocked user can revoke a lost/old device.
2. Client generates a new 256-bit `MEK` (`nextVersion = activeKeyVersion + 1`), wraps it with the Recovery Key (or asks the user for their Recovery Key if rotating the MEK envelope; *note: during an active session, can the device itself wrap the new `MEK_v2`? Wait — think! A `Recovery Key` isn't cached in `TrackXE2eeKeyStore`! That's why regenerating/adding a `Recovery KEK`-wrapped slot in `keyEnvelope` either prompts the user once for their Recovery Key OR issues a fresh Recovery Key, OR wraps `MEK_v2` inside a domain subkey of `MEK_v1` — wait: NO, if `MEK_v1` is compromised on a revoked device, wrapping `MEK_v2` under `MEK_v1` would let the revoked device unwrap `MEK_v2`! Requiring the **Recovery Key** (or issuing a rotated Recovery Key) to wrap `MEK_v2` guarantees that a compromised revoked device holding only `MEK_v1` CANNOT derive or unwrap `MEK_v2`!!*).
   Let's verify that cryptographic property!
   - If a device holds `MEK_v1` (in RAM/Keystore) and is stolen, it does **NOT** hold the user's `Recovery Key` (unless the user left it in notes/photos on that phone).
   - Therefore, when the user revokes the stolen device on another phone (or rotates keys): prompting for the `Recovery Key` (or issuing a brand-new `Recovery Key` + verifying it!) allows the client to wrap `MEK_v2` strictly under `Recovery Key` (`slot[2]`), set `activeKeyVersion = 2`, mark `devices/{revokedId}.revoked = true`, and re-encrypt current active state (`wallets/current`, `users/{uid}`, `categories`, `debts`, `reminders`) under `keyVersion: 2`!
   - Result: Even with full Firestore read access + `MEK_v1`, the stolen device **cannot unwrap `slot[2]` and cannot decrypt any post-rotation records encrypted under `keyVersion: 2`**.
3. **Important Disclosed Limitation:** Revoking a device cannot erase `MEK_v1`, previously synced records, or plaintext already rendered/copied on that device prior to revocation.
