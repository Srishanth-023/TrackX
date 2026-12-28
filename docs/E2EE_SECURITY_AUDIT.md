# TrackX — E2EE Security Audit

**Branch:** `feature/transparent-e2ee`  
**Audit Scope:** Client cryptography, automatic key initialization, Android Keystore persistence across `Sign out`, optional `Argon2id` passphrase recovery, native reminder storage, Firestore Security Rules, financial integrity, and test verification

> [!IMPORTANT]
> An independent external cryptographic and Security Rules review, plus physical-device integration execution (`--flavor dev`), is recommended before merging `feature/transparent-e2ee` or enabling E2EE for production `trackx-23` users.

---

## 1. Cryptographic & Key Management Controls Verified

| Control | Implementation | Verification Evidence |
|---|---|---|
| **Authenticated encryption** | AES-256-GCM (`cryptography: ^2.9.0`), fresh 12-byte CSPRNG nonce per write, 16-byte authentication tag (`E2eeCryptoEngine` in `lib/core/e2ee/e2ee_crypto.dart`) | `e2ee_crypto_test.dart` validates NIST SP 800-38D Test Case 16, fail-closed tag tamper, cross-UID / cross-docId / cross-revision AAD swap rejection |
| **Domain & epoch key separation** | HKDF-SHA-256 from 256-bit random per-user MEK (`E2eeKeyring.domainKey`) across 7 isolated `E2eeDomain` contexts and monotonic `keyVersion` | `e2ee_crypto_test.dart` validates RFC 5869 Test Case 1 and post-rotation key isolation (`v1` keyring cannot decrypt `v2` records) |
| **Transparent Recovery Key & optional Passphrase** | Auto-generated 256-bit CSPRNG Recovery Key (14×4 Crockford Base32 + 24-bit SHA-256 checksum) + offline A4 PDF/QR Recovery Kit; optional user passphrase wrapped with `Argon2id` (`19,456 KiB`, `2 iterations`, `2 parallelism`, 16B salt, `>=12` chars) | Single-character Recovery Key typos rejected offline; wrong passphrase rejected fail-closed; neither secret nor passphrase plaintext is sent to Firebase; `regenerateRecoveryKey` invalidates prior Recovery Key while preserving active `Argon2id` epoch slots unless cleared |
| **On-device Android key sealing & session lifecycle** | `TrackXE2eeKeyStore.kt` (`trackx/e2ee-keys`) wraps device keyring bytes via `AndroidKeyStore` AES-256-GCM (`AES/GCM/NoPadding`, 12B IV, AAD `e2ee:<scope>:<uid>`) inside `noBackupFilesDir/trackx-e2ee-v1-*` | Excluded from Android Auto Backup; **in-memory** `_keyring` and `_pendingRecoveryKey` are zeroed on `Sign out` (`lock()`) while per-`(scope, uid)` sealed Keystore file enables silent restore for the same user on that authorized device; wiped on explicit **Clear Local Data** (guarded by Recovery Warning), device revocation, or account deletion |
| **Conditional Legacy Migration (`A3`)** | Existing plaintext `v1`/`v2` users do not run irreversible migration until a verified recovery backup (confirmed Recovery Key / Kit PDF or configured Argon2id passphrase) exists | Prevents orphaned legacy accounts locked without a backup while ensuring zero plaintext fallback once migration begins |
| **Keyless identity separation** | Firebase UID, PIN, biometrics, email, and login password never directly derive MEK or KEK | Separate PIN verification (`TrackXAppSecurity.kt`) gates local unlock only; Forgot Password copy explicitly notes password reset cannot unlock financial keys |

---

## 2. Remediated Local Plaintext Exposure (`TrackXCustomReminders.kt` & Pending Recovery Scrubbing)

1. **Native Scheduled Reminders (`TrackXCustomReminders.kt`):** Reminder schedules (`items` and `actions`) are sealed with `AndroidKeyStore` AES-256-GCM (`trackx-custom-reminders-seal-v1`) inside `noBackupFilesDir`, legacy plain `SharedPreferences` entries are automatically cleared, and sensitive financial extras are stripped from `AlarmManager` `PendingIntent`s.
2. **Pending Recovery Key Lifecycle (`E2eeSessionController`):** While a newly auto-initialized account has not yet backed up its Recovery Key, the locally sealed `DeviceKeyRecord` may retain `pendingRecoveryKey` inside the Keystore-sealed container so non-blocking Home/Settings prompts can display it without storing plaintext keys on disk or in Firebase. Once the user downloads the Recovery Kit PDF, marks backup complete, sets an optional passphrase, regenerates the Recovery Key, or locks/signs out (`_pendingRecoveryKey` cleared from RAM), the temporary recovery copy is scrubbed once marked backed up (`markRecoveryBackedUp(clearLocalRecoveryCopy: true)`).

---

## 3. Cloud Zero-Knowledge & Firestore Rules Verification

- **Firestore Security Rules (`33 / 33` automated emulator tests passed on `feature/transparent-e2ee`):**
  - **Key envelope passphrase validation:** `validPassphraseFields(data)` enforces strict `passphraseKdf` algorithm (`argon2id`), memory (`>= 19456`, `<= 131072`), iterations (`>= 2`, `<= 10`), parallelism (`>= 1`, `<= 4`), bounded salt, and `passphraseSlots` (`<= 4` integer epoch strings, well-formed base64 ciphertext/nonce/tag fields).
  - **Anti-downgrade & Migration Lock:** `v3` profiles, `wallets/current`, and migrated subcollection documents permanently block legacy `v1`/`v2` overwrites; `users/{uid}/encryption/migration` permits bounded idempotent `v3` migration writes only.
  - **Financial structural integrity:** Enforces `schemaVersion == 3`, `encryptedPayload <= 24576`, 12B nonce & 16B tag bounds, atomic batch coupling across `operations`, `transactions`, and `wallets/current`, monotonic wallet `revision == before + 1`, single-use `operationId` replay prevention, and write-once reversal markers.
- **Cloud Canary Verification Status:**
  - Verified clean (`0` canary plaintext strings/keys across `v3` onboarding, `v2->v3` migration, revocation/rotation, and keyless `HTTP 404` deletion) on the merged `feature/end-to-end-encryption` baseline (`Pixel_10` AVD).
  - After Transparent E2EE updates to `e2ee_emulator_e2e_test.dart` and `firebase_emulator_test.dart`, host + Rules suites passed, while physical-device emulator test re-execution on USB phone `10BEAY0E8X00393` remains pending (`adb logcat` disabled / lockscreen blocked VM Service attachment).

---

## 4. Build Isolation & Security Hygiene

- `scripts/trackx-build.ps1 -Version 1.0.9 -UnsignedVerification -Yes` verified `app-production-release.apk` (`com.srishanth.trackx`) is non-debuggable, contains **zero mock markers**, and **zero emulator markers** in AOT `libapp.so` and `classes*.dex`.
- Production Security Rules and production user data (`trackx-23`) were **not** touched or deployed.
- Existing Play Store install (`com.srishanth.trackx`, `0.1.1+1`) on `10BEAY0E8X00393` was preserved untouched.
- Known boundaries and server-arithmetic trade-offs are documented in [E2EE_KNOWN_LIMITATIONS.md](E2EE_KNOWN_LIMITATIONS.md) and [E2EE_THREAT_MODEL.md](E2EE_THREAT_MODEL.md).
