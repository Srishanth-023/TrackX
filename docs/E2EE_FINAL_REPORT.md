# TrackX — E2EE & Automatic Recovery Consolidated Report

**Development Branch:** `feature/automatic-e2ee-recovery` (branched from verified `dev` `10847b1`)  
**Protected Branches:** `main` (`831121c` — untouched), `dev` (`10847b1` — untouched until approval), `feature/ios-platform-support` (`a168c5c` — untouched), `play-release` (`be03a0a` — untouched)  
**Status:** Automatic Google Play Services Block Store E2EE backup, reinstall/device recovery, Clear Local Data / revocation cleanup, and `v1`/`v2` migration safety preserves are implemented and verified across host tests (`211/211`), Firestore Security Rules (`33/33`), all 6 AVD suites (`10/10`), unsigned `dev` & `production` builds (`play-services-auth-blockstore:16.4.0`), and live Android 16 physical-device Block Store upgrade + uninstall/reinstall checks (`10BEAY0E8X00393`, leaving Play Store `com.srishanth.trackx` `0.1.1+1` untouched).

---

## 1. End-to-End Encryption, Transparent UX & Automatic Block Store Summary

1. **Core Cryptographic Architecture (`lib/core/e2ee/`):** AES-256-GCM authenticated encryption, HKDF-SHA-256 epoch/domain key separation (`E2eeKeyring`), AAD binding, hardware/OS-backed `AndroidKeyStore` wrapping (`TrackXE2eeKeyStore.kt` in `noBackupFilesDir`), checksummed 256-bit Crockford Base32 Recovery Keys with A4 QR Recovery Kit PDFs, and optional **`Argon2id` recovery passphrase** (`19,456 KiB`, `2` iterations, `2` lanes, `>=12` chars).
2. **Automatic Google Play Services Block Store Backup & Restore (`TrackXBlockStoreBackup.kt`, `e2ee_cloud_recovery*.dart`, `session_gate.dart`):**
   - Platform-agnostic `CloudRecoveryBackupStore` abstraction (`AndroidBlockStoreRecoveryStore` on Android; extensible to future Apple Keychain/iCloud on iOS without modifying the iOS branch).
   - Strictly verifies Google Play Services + `isEndToEndEncryptionAvailable() == true` before calling `storeBytes()` (`setShouldBackupToCloud(true)`, `tkx_e2ee_v1_<sha256(scope:uid)>`, `<= 2048` bytes). Refuses non-E2EE backup cleanly on unsupported or screen-lockless devices.
   - `SessionGate` automatically stages Block Store backup for new/unlocked `v3` users and transparently restores access via `tryAutoRecoverFromCloudBackup()` after app reinstall before falling back to `E2eeDeviceUnlockPage`—validating `scope`, `uid`, checksum, and active `recoveryKeyId` cleanly.
   - Sign out (`lock()`) retains Keystore & Block Store records for routine re-login; **Clear Local Data**, revocation (`!deviceActive`), and keyless account deletion delete the `(scope, uid)` Block Store entry cleanly. Never displays `"Backup completed"` (`cloudSyncVerified: false`).
3. **Resumable Migration & Cloud Rules (`lib/data/e2ee_migration.dart`, `firestore.rules`):** Per owner decision `A1`, irreversible `v1`/`v2 -> v3` migration remains safely gated on verified offline/passphrase recovery (because GMS `storeBytes()` provides no signal confirming off-device cloud backup completed), enforces `users/{uid}/encryption/migration` write locks, commits 20-doc batches, reconciles decrypted balances, blocks legacy writes/downgrades, and supports keyless deletion (`AccountDeletionOrchestrator`).

---

## 2. Verification Summary (`feature/automatic-e2ee-recovery`)

- **Toolchain & Advisories (`scripts/trackx-maintenance.ps1 -Advisories`):** `Flutter 3.47.8` / `Dart 3.13.7` pinned cleanly; **0** of 62 Pub advisories; **0** high/critical npm advisories.
- **Format & Static Analysis:** `dart format --output=none --set-exit-if-changed lib test integration_test` (`148 files`, 0 changed) + `flutter analyze --no-pub` (0 issues).
- **Host Unit & Widget Tests (`flutter test --no-pub`):** **211 / 211 passed**.
- **Firestore Security Rules (`npm --prefix rules-tests run test:emulator`):** **33 / 33 passed**.
- **Android Emulator Integration Suites (`Pixel_10` / `emulator-5554`, `--flavor dev`):** **10 / 10 passed** across all 6 files ([E2EE_TEST_REPORT.md](E2EE_TEST_REPORT.md)).
- **Real USB Device Verification (`10BEAY0E8X00393`, Vivo `V2403i`, Android 16 SDK 36, GMS `26.49.34`, `--flavor dev` only):** Verified in-place APK upgrade (`versionCode 2 -> 3`, all `shared_prefs` intact), `isEndToEndEncryptionAvailable() == true`, `storeBytes` (`233` B, `cloudSyncVerified=false`), full `adb uninstall com.srishanth.trackx.testing` + reinstall Block Store recovery (`found=true`, `match=true`, `keyIdMatch=true`), cross-account isolation, and `deleteBytes` cleanup (`found=false`). Play Store `com.srishanth.trackx` (`0.1.1+1`) remained untouched.
- **Build Isolation (`scripts/trackx-build.ps1`):** Verified mock APK (`trackx-testing-v0.2.0-alpha.1+2-mock-99254b1c2748.apk`) and unsigned Production APK (`25,289,819` bytes, SHA-256 `2ef8cf89adb1c8754b22c6d07a839ec414c8a1091523ef3411a250ae14ba6209`) + AAB (`26,513,978` bytes).

---

## 3. Known Limitations & Remaining Gates

1. **Cross-device cloud restore limitation:** Block Store local reinstall persistence passed on Android 16; actual Google cloud backup transfer onto a second physical phone was not tested and cannot be verified programmatically via GMS Block Store APIs.
2. **External Review & Cloud Staging:** Independent external security audit ([E2EE_SECURITY_AUDIT.md](E2EE_SECURITY_AUDIT.md)) and dedicated cloud staging (`TRACKX_STAGING_PROJECT_ID`) remain open prior to production rollout.
3. **Approval Gates:** Merging `feature/automatic-e2ee-recovery` -> `dev`, deploying updated `firestore.rules` + `firestore.indexes.json` to `trackx-23` ([E2EE_ROLLOUT_PLAN.md](E2EE_ROLLOUT_PLAN.md)), and releasing `main` require explicit owner approval.
