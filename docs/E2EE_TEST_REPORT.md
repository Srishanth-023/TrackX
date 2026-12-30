# TrackX — E2EE Test Report

**Branch:** `feature/automatic-e2ee-recovery` (branched from `dev` `10847b1`)  
**Environments Verified:** Host Flutter VM (`flutter test`), Firebase Auth & Firestore Emulators (`demo-trackx`), Android Emulator (`Pixel_10` / `emulator-5554`), Real USB Device (`10BEAY0E8X00393` — Vivo `V2403i`, Android 16 SDK 36, Google Play Services `26.49.34`), Dependency Advisory Audit (`trackx-maintenance.ps1 -Advisories`), and Testing / Production Unsigned Release Gradle Builds (`scripts/trackx-build.ps1`)

---

## 1. Automated Test Summary (`feature/automatic-e2ee-recovery`)

| Suite / Command | Scope | Result | Notes |
|---|---|---|---|
| `./scripts/trackx-maintenance.ps1 -Advisories` | Flutter `3.47.8` / Dart `3.13.7` pin parity + OSV + npm audit | **Pass** | `SDK pins match Flutter 3.47.8 and Dart 3.13.7`; `0` of `62` Pub advisories; `0` high/critical npm advisories |
| `dart format --output=none --set-exit-if-changed lib test integration_test` | All Dart files (`lib`, `test`, `integration_test`) | **Pass** | Clean formatting (`148 files`) |
| `flutter analyze --no-pub` | Static analysis across repository | **Pass (0 issues)** | Zero errors, warnings, or lints |
| `flutter test --no-pub` | Full host unit, ViewModel, crypto, Block Store model/session, UI, & benchmark suites | **211 / 211 passed** | Includes Block Store model/checksum validation, session sign-out vs Clear Local Data / erase semantics, `E2eeSettingsPage` staged vs missing-screen-lock status rendering, and `e2ee_performance_test.dart` |
| `npm --prefix rules-tests run test:emulator` | Firestore Security Rules & E2EE/migration invariants | **33 / 33 passed** | Note: an earlier parallel run failed once on the timing-sensitive `concurrent 5th digital wallet` race (`firestore.test.js:746`); isolated re-run passed `33 / 33` |
| `integration_test/e2ee_emulator_e2e_test.dart` (`TRACKX_ENV=emulator`, `Pixel_10` AVD) | Device + Firebase Emulator E2EE + native `trackx/e2ee-blockstore` channel (`emulator-5554`) | **1 / 1 passed** | Covers Parts A–F: canary zero-knowledge inspection, new-device unlock, revocation + rotation, `v2->v3` migration, keyless deletion, and native Block Store E2EE gating, auto-recovery on Keystore wipe, wrong-UID isolation, rotation replacement, and erase cleanup |
| `integration_test/firebase_emulator_test.dart` (`TRACKX_ENV=emulator`, `Pixel_10` AVD) | Device + Firebase Emulator core financial E2EE + `v1->v2` coexistence (`emulator-5554`) | **2 / 2 passed** | Test 1: E2EE `v3` flows & Clear Local Data warning; Test 2: legacy `v1->v2` coexistence |
| `integration_test/mock_workspace_test.dart` (`Pixel_10` AVD) | Device Mock E2E (`emulator-5554`) | **3 / 3 passed** | Encrypted `.txbak` tamper rejection, offline persistence, multi-wallet, transfers, reminders |
| `integration_test/app_security_device_test.dart` (`Pixel_10` AVD) | Device Android Keystore PIN & screen security (`emulator-5554`) | **2 / 2 passed** | Keystore PIN cooldown, account/stream isolation, `FLAG_SECURE`, Forgot PIN recovery |
| `integration_test/pdf_statement_device_test.dart` (`Pixel_10` AVD) | Device Android `PdfRenderer` statement parser (`emulator-5554`) | **1 / 1 passed** | Multi-page synthetic PDF extraction & malformed input rejection |
| `integration_test/notifications_test.dart` (`Pixel_10` AVD) | Device notification preference scoping (`emulator-5554`) | **1 / 1 passed** | Executed with `POST_NOTIFICATIONS` granted on `com.srishanth.trackx.testing` |
| **Real-device in-place upgrade (`10BEAY0E8X00393`)** | Upgrade `com.srishanth.trackx.testing` `versionCode 2 -> 3` without uninstalling | **Passed** | Preserved all 6 `shared_prefs` files; Play Store `com.srishanth.trackx` (`0.1.1+1`) untouched |
| **Real-device GMS Block Store reinstall persistence (`10BEAY0E8X00393`)** | Live GMS `26.49.34` on Android 16: `isEndToEndEncryptionAvailable()`, `storeBytes()`, full `adb uninstall com.srishanth.trackx.testing` + reinstall, `retrieveBytes()`, wrong-UID miss, `deleteBytes()` | **Passed** | `gms=true e2ee=true cap=supported`, staged `233` bytes (`cloudSyncVerified=false`), persisted across real uninstall/reinstall (`found=true match=true keyIdMatch=true`), wiped cleanly on `delete()` (`found=false`) |
| `scripts/trackx-build.ps1 -Environment mock -Unsigned` | Testing Mock APK build & verification | **Passed** | `trackx-testing-v0.2.0-alpha.1+2-mock-99254b1c2748.apk` (`com.srishanth.trackx.testing`) |
| `scripts/trackx-build.ps1 -Version 1.0.9 -UnsignedVerification -Yes` | Production Unsigned Isolation APK + Play AAB build | **Passed** | `app-production-release.apk` (`25,289,819` bytes, SHA-256 `2ef8cf89adb1c8754b22c6d07a839ec414c8a1091523ef3411a250ae14ba6209`) + `app-production-release.aab` (`26,513,978` bytes) |

---

## 2. Cryptographic & Adversarial Edge Cases Covered

- **Test Vectors:** NIST SP 800-38D Case 16 (AES-256-GCM w/ 12-byte IV & AAD), RFC 5869 Case 1 (HKDF-SHA-256).
- **Recovery Mechanisms:** High-entropy 14×4 Crockford Base32 encoding/checksum validation + optional `Argon2id` (`19,456 KiB`, `2 iterations`, `2 parallelism`) passphrase wrapping/unwrapping, minimum 12-character validation, wrong-passphrase authentication failure, and cross-version (`keyVersion`) isolation.
- **Adversarial Ciphertext/AAD Checks:** Tampered ciphertext, wrong authTag, cross-user UID substitution, cross-document ID substitution, cross-revision/operation substitution, epoch mismatch (`v1` key against `v2` ciphertext).
- **Compatibility & Lifecycle Safeguards:** `v1`/`v2` plaintext coexistence verified alongside `v3` encrypted accounts under unified `firestore.rules`, `keyEnvelope` optional `passphraseKdf`/`passphraseSlots` type & range checks, anti-downgrade (`v3` -> `v1`/`v2`), migration lock, atomic ledger batch coupling, single-use receipts, and keyless account deletion.

---

## 3. Remaining External / Hardware Verification Scope

- Full Firebase-connected E2EE suites passed on `Pixel_10` AVD (`emulator-5554`, `10/10`); on the USB Vivo `V2403i` (`10BEAY0E8X00393`), in-place upgrade (`v2 -> v3`) and live GMS Block Store `storeBytes` -> uninstall/reinstall `retrieveBytes` -> `deleteBytes` passed, while running `e2ee_emulator_e2e_test.dart` over USB `adb reverse` dropped at the phone's 30-second sleep timeout (`Service has disappeared`, passing cleanly on AVD).
- **Cross-device Google cloud restore** (reinstalling via Google account cloud sync on a separate physical device) and **cloud staging (`TRACKX_STAGING_PROJECT_ID`)** remain unverified by live hardware transfer because Block Store exposes no synchronous cloud-sync verification API. Production Firebase deployment and `dev` merge await owner approval.
