# TrackX — End-to-End Encryption Recovery Guide

**Branch:** `feature/automatic-e2ee-recovery`  
**Audience:** TrackX users, maintainers, and release support

---

## 1. Core Recovery Guarantee & Warning

> **TrackX cannot recover your encrypted financial data if you lose access to all authorized devices and your recovery information.**

- Financial balances, wallet names, transactions, categories, debts, and recurring reminders are encrypted automatically on your device using AES-256-GCM before syncing to Cloud Firestore.
- **Firebase Authentication password reset does NOT restore encrypted financial data.** Email/password resets only update sign-in credentials; they do not reveal or replace your Master Encryption Key (MEK).
- Neither TrackX developers nor Firebase administrators possess a master decryption key or server-side escrow copy of your Recovery Key or optional Recovery Passphrase.

---

## 2. Recovery Mechanisms

1. **Primary Recovery Key (Automatic on Sign-Up):**
   - Generated locally from a CSPRNG (**256-bit entropy** + **24-bit SHA-256 integrity checksum**, encoded in Crockford Base32 as **14 groups of 4 characters**, handled by `RecoveryKeyCodec`).
   - Normalizes case, hyphens, whitespace, and Crockford ambiguities (`O->0`, `I/L->1`) and catches mistyped characters locally before touching Firestore.
2. **Optional Recovery Passphrase (Argon2id):**
   - Users may optionally configure a memorable **12+ character passphrase** in **Settings → Security → Data protection**.
   - Derived using **Argon2id** (`memory: 19456 KiB`, `iterations: 2`, `parallelism: 2`) + HKDF-SHA-256 (`E2eeCryptoEngine.wrapMekWithPassphrase`).
   - **Important:** Passphrases rely on user strength; weak or reused passphrases carry offline guessing risk against copied key envelopes, so the high-entropy 256-bit Recovery Key remains primary.

---

## 3. Initial Transparent Setup & Offline Backup

- **Automatic Android Block Store Backup (Opportunistic Staged Recovery):** On devices with Google Play Services and an active device screen lock (`isEndToEndEncryptionAvailable() == true`), TrackX stages your account-scoped recovery key via Google Play Services Block Store (`setShouldBackupToCloud(true)`). Because Android does not confirm when Google cloud backup finishes or whether phone cloud backup is enabled, Settings displays `Block Store backup staged (cloud sync unverified)` (never `"Backup completed"`) and continues recommending an offline Recovery Key PDF or Recovery Passphrase.
- **Immediate start:** When you create a TrackX account, encryption keys and schema `v3` initialize automatically, stage Block Store backup if E2EE Block Store is supported, and route straight to **Home**.
- **Non-blocking backup reminder:** Until you confirm an offline backup or configure a Recovery Passphrase, Home and **Settings → Security → Data protection** show a non-intrusive backup reminder (or warn if automatic Block Store backup requires a screen lock / Play Services).
- **Saving offline:** Open **Back up 256-bit recovery key** (gated by local PIN/biometrics if enabled) to copy your key, save an offline A4 **Recovery Kit PDF** with QR code (`saveRecoveryKitPdfToDevice`), or set a Recovery Passphrase. Confirming **"I saved it offline"** scrubs the local temporary key copy from Android Keystore.

---

## 4. Returning on the Same Device vs. Reinstalls & New Devices

- **Normal Sign Out (Same Authorized Phone):** Signing out wipes decrypted financial keys from RAM (`lock()`) while keeping `(scope, uid)`-bound keys sealed in `AndroidKeyStore` (and preserving Block Store entry). Signing back into that same account unlocks transparently without re-entering recovery credentials.
- **App Reinstall / Supported Android Device Transfer:** On reinstall or transfer to a compatible Android phone with your Google backup intact, TrackX checks Google Play Services Block Store first (`tryAutoRecoverFromCloudBackup`). If a matching valid entry is present, TrackX restores access silently; if absent, stale after rotation, or on a different Google account/platform, TrackX falls back to **Authorize this device** (`E2eeDeviceUnlockPage`), where you unlock using your **14-group Recovery Key** or configured **Recovery Passphrase**.
- **Clear Local Data Safeguard:** Clearing device data while unbacked up warns explicitly before removing both local keys and this device's Block Store backup, offering a direct **Back up first** shortcut.

---

## 5. Replacing Recovery Keys & Revoking Devices

- **Replace recovery key (`Data protection → Replace recovery key`):** Generates a new 256-bit Recovery Key, invalidates all old Recovery Keys, and preserves any configured Argon2id passphrase slots.
- **Revoke a lost device (`Data protection → Authorized devices → Revoke`):** Marks the target device `revoked`, increments `activeKeyVersion` (`N -> N+1`), wraps epoch `N+1` cleanly, and re-encrypts active state (`profile`, `wallets/current`, `categories`, `debts`, `reminders`, `archivedWallets`).

> [!WARNING]
> **What device revocation cannot undo:** Revoking a device cannot erase encryption keys or plaintext data that device already decrypted and cached locally while it was authorized. Always combine device revocation with changing your Firebase login password and, if compromised, replacing your Recovery Key as well.

---

## 6. Keyless Account Deletion & Interrupted Migration Recovery

- **Keyless deletion:** `AccountDeletionOrchestrator` deletes all cloud records, key envelopes, and device entries before wiping local keys and Firebase Auth—no Recovery Key required.
- **Interrupted migration:** If legacy migration (`encryption/migration`) pauses mid-flight, re-signing in on an authorized device resumes it automatically, or `E2eeDeviceUnlockPage` prompts once to resume safely.
