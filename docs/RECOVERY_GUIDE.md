# TrackX — End-to-End Encryption Recovery Guide

**Branch:** `feature/end-to-end-encryption`  
**Audience:** TrackX users, maintainers, and release support

---

## 1. Core Recovery Guarantee & Warning

> **TrackX cannot recover your encrypted financial data if you lose access to all authorized devices and your recovery information.**

- Financial balances, wallet names, transactions, categories, debts, and recurring reminders are encrypted on your device using AES-256-GCM before syncing to Cloud Firestore.
- **Firebase Authentication password reset does NOT restore encrypted financial data.** Email/password (and Firebase ID tokens) only authenticate your account identity; they do not contain or unlock your Master Encryption Key (MEK).
- Neither TrackX developers nor Firebase administrators possess a master decryption key or server-side escrow copy of your Recovery Key.

---

## 2. What Your Recovery Key Looks Like

- Generated locally on your device from a cryptographically secure random number generator (CSPRNG): **256-bit entropy** plus a **24-bit SHA-256 integrity checksum** (35 bytes total).
- Encoded in human-friendly **Crockford Base32** as **14 groups of 4 characters** (`XXXX-XXXX-…-XXXX`, 56 characters excluding separators), handled by `RecoveryKeyCodec` (`lib/core/e2ee/e2ee_crypto.dart`).
- The Recovery Key Codec normalizes lowercase/uppercase, ignores whitespace/hyphens, resolves Crockford visual lookalikes (`O->0`, `I/L->1`), and catches mistyped groups immediately via its 24-bit SHA-256 checksum before hitting Firestore.

---

## 3. Initial Setup & Recovery Kit

During encrypted onboarding (`E2eeOnboardingPage` in `lib/features/security/e2ee_onboarding_page.dart`):

1. **Generate & display:** Your 14-group Recovery Key is generated locally.
2. **Save offline:** Copy it to an offline password manager/encrypted vault, write it down safely, or tap **Save Recovery Kit PDF** (`lib/core/e2ee/e2ee_recovery_kit.dart`) to generate an offline A4 PDF containing both the 14-group key text and a scannable QR code. Store printed/exported Recovery Kits securely offline—anyone holding the Recovery Key and your Firebase account credentials can unwrap your Master Encryption Key.
3. **Verify 3 groups & confirm:** TrackX challenges 3 random 4-character groups and requires explicit acknowledgment before activating E2EE and uploading your wrapped key envelope (`users/{uid}/encryption/keyEnvelope`).

---

## 4. Authorizing a New Device or Reinstalling TrackX

Because device keys live inside hardware-backed Android Keystore storage (`noBackupFilesDir/trackx-e2ee-v1-*` via `TrackXE2eeKeyStore.kt`), they are intentionally **excluded from Android Auto Backup** and cleared on uninstall, sign-out, or **Clear Local Data**.

When you sign in on a new device or after reinstalling:

1. Firebase Authentication succeeds.
2. `SessionGate` (`lib/features/onboarding/session_gate.dart`) inspects `users/{uid}/encryption/keyEnvelope` and local Android Keystore state, sees this device has no active keys, and routes to **`Authorize this device`** (`E2eeDeviceUnlockPage` in `lib/features/security/e2ee_device_unlock_page.dart`).
3. Enter your **14-group Recovery Key** and an optional **Device name** (stored encrypted in `users/{uid}/devices/{deviceId}`).
4. Tap **Unlock encrypted data**. `FirebaseE2eeRepository.authorizeWithRecoveryKey` unwraps all key versions (`1..activeKeyVersion`) in memory, registers this device, persists the sealed keyring in Android Keystore, and unlocks your ledger.

---

## 5. Regenerating Your Recovery Key (Rotating Recovery Wrapping)

If you suspect someone glimpsed your written Recovery Key (or want a fresh backup), and you **still have an unlocked authorized device**:

1. Open **Settings → Security → End-to-End Encryption** (`E2eeSettingsPage` in `lib/features/settings/e2ee_settings_page.dart`).
2. Authenticate locally (App PIN / biometrics when enabled) and choose **Regenerate recovery key**.
3. Complete the 2-step `E2eeOnboardingPage` confirmation and save the new Recovery Kit.
4. `FirebaseE2eeRepository.regenerateRecoveryKey` re-wraps your existing Master Encryption Key versions under the new Recovery Key's derived Key Encryption Key (KEK) and updates `users/{uid}/encryption/keyEnvelope` (`recoveryKeyId` + `slots`).
5. **The old Recovery Key immediately stops working** against the updated cloud envelope. Existing authorized devices keep working without re-entering the key.

---

## 6. Revoking a Lost or Compromised Device

If a phone is lost, stolen, or sold:

1. From a remaining trusted device, open **Settings → Security → End-to-End Encryption → Authorized Devices**.
2. Select the lost device and tap **Revoke & rotate key** (requires your current Recovery Key confirmation because key rotation re-wraps `keyVersion + 1`).
3. `FirebaseE2eeRepository.revokeDeviceAndRotateKey` marks `users/{uid}/devices/{targetDeviceId}` as `revoked`, increments `activeKeyVersion` (`N -> N+1`), generates a new 256-bit MEK for epoch `N+1`, wraps it in `keyEnvelope`, and re-encrypts live state documents (`profile`, `wallets/current`, `categories`, `debts`, `reminders`, `archivedWallets`, active `devices`) under `keyVersion: N+1`.

> [!WARNING]
> **What device revocation cannot undo:** Revoking a device cannot erase encryption keys or plaintext data that the lost device already decrypted and cached locally while it was authorized. Always combine device revocation with changing your Firebase password and, if compromised, regenerating your Recovery Key as well.

---

## 7. Account Deletion Without Recovery Access

If you permanently lose your Recovery Key and all authorized devices, you can still delete your TrackX account cleanly (**Settings → Delete account** or after signing in on `E2eeDeviceUnlockPage` when deletion is triggered):

- `AccountDeletionOrchestrator` (`lib/features/settings/account_deletion.dart`) acquires an irreversible `deleting` lock on `users/{uid}`, deletes all owned Firestore subcollections in bounded batches (`<= 100`, including `operations`, `ledger`/`transactions`, `receipts`, `walletOps`, `archivedWallets`, `categories`, `debts`, `debtRepayments`, `reminders`, `reminderOccurrences`, `devices`, and `encryption`), deletes `wallets/current` and `users/{uid}`, wipes local Android Keystore/notification/pending stores, and deletes the Firebase Auth user—**all without requiring decryption of any ciphertext**.

---

## 8. Interrupted Migration Recovery

If an existing plaintext account closes or loses network mid-migration (`users/{uid}/encryption/migration` remains in `locking` or `migrating`):

- On next sign-in, `E2eeDeviceUnlockPage` automatically enters **Resume encryption** mode.
- If the local Android Keystore still holds the migration MEK (or once the user re-enters the Recovery Key verified before starting migration), `E2eeMigrationCoordinator.migrateAccount` idempotently finishes encrypting remaining non-`v3` documents, verifies wallet/ledger reconciliation, and atomically activates `schemaVersion: 3`.
