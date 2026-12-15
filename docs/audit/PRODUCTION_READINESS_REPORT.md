# TrackX — Consolidated Production Readiness Report (`main`)

**Branch:** `main` (uncommitted production-readiness changes awaiting owner review and approval)  
**Target Release:** Google Play Store Android (`com.srishanth.trackx`) + GitHub Releases APK stream  
**Overall Release Verdict:** **CONDITIONALLY READY FOR PRODUCTION** — All local code, security hardening, Firestore Security Rules emulator verification, 16 KB alignment, Play/GitHub distribution separation, automated unit/widget suites, and Android emulator E2E verification passed on the working tree; release publication remains blocked only on external owner-executed steps listed in Section K.

---

## A. Executive Release Readiness Summary

TrackX has been hardened across Android packaging, Dart/Kotlin release builds, Firebase Spark account deletion, Play Store compliance disclosures, CI/dependency hygiene, and automated testing without compromising existing Testing vs Production stream isolation, integer-paise financial invariants, atomic Firestore transactions, or Firebase Spark zero-billing constraints.

**Key Readiness Highlights:**
- Android manifest auto-backup and device-to-device extraction disabled (`android:allowBackup="false"`, `data_extraction_rules.xml`, `backup_rules.xml`), while `TrackXAppSecurity` and `PendingLedgerStorage` retain independent Android Keystore AES-GCM sealing in `noBackupFilesDir`.
- Release APK and Play App Bundle (AAB) enable R8 code shrinking, resource shrinking (`proguard-rules.pro`), Dart `--obfuscate --split-debug-info`, `arm64-v8a`-only native packaging, and 16 KB ELF `PT_LOAD` segment alignment verification in `scripts/trackx-build.ps1`.
- Off-Play GitHub APK update checks (`AppUpdates`, `TrackXUpdateJob`, `TrackXNotifications`, `NotificationSettings`) are gated behind compile-time `TRACKX_DISTRIBUTION=play` (`BuildConfig.TRACKX_PLAY_DISTRIBUTION` / `kTrackXPlayDistribution`), preventing Play Store AABs from checking or downloading third-party APKs while preserving self-update behavior on GitHub APKs.
- Spark-compatible multi-step In-App Account Deletion implemented across `AccountDeletionPage`, `FirebaseAccountDeletionRepository`, `SessionGate` interrupted-deletion resume screen, `MockWorkspace`, native Android Keystore/PendingLedger/Notification cleanup, and `firestore.rules` write freeze (`users/{uid}/accountMeta/deletion`).
- In-app Privacy Policy, Terms & Conditions, Financial Disclaimer, FAQ/Support with sanitized runtime diagnostics copy, About TrackX, and OSS License links added to `AuthLanding` and `SettingsPage` with `[Owner review required]` banners for legal/contact placeholders.

---

## B. Architecture & Code Quality

- **State & Dependency Wiring:** Single Firebase Auth state stream backs `SessionGate`; repositories remain isolated behind abstract interfaces in `lib/app/app_dependencies.dart` (`AuthSessionRepository`, `AccountSetupRepository`, `AccountDeletionRepository`, `LedgerRepository`, `DebtRepository`, `AppSecurityRepository`).
- **Stream & Distribution Isolation:** `plain flutter run` continues launching TrackX Testing; `scripts/trackx-build.ps1` manages Production APK (`TRACKX_DISTRIBUTION=github`) and Play Store AAB (`TRACKX_DISTRIBUTION=play`), removing stale APK/AAB build outputs before compilation so Gradle never returns stale artifact timestamps.
- **SDK & CI Alignment:** Synchronized Flutter `3.44.5` / Dart `3.12.2` across local PATH resolution in `scripts/trackx-build.ps1`, `.github/workflows/ci.yml`, `.github/workflows/production-release.yml`, and `scripts/trackx-maintenance.ps1`.
- **Default Wallet Safety:** Configurable `DefaultWalletStorage` added so Credit/Debit require explicit wallet selection by default unless a user saves a preferred default wallet in Settings.

---

## C. Security & Privacy Hardening

- **Backup Exclusion:** `android/app/src/main/AndroidManifest.xml` sets `android:allowBackup="false"`, `android:dataExtractionRules="@xml/data_extraction_rules"`, and `android:fullBackupContent="@xml/backup_rules"`. Verified in release APK manifest via `aapt dump xmltree` (`android:allowBackup=0x0`, `extractNativeLibs=0x0`).
- **Firestore Security Rules (`firestore.rules`):** Added `deletionPath(uid)`, `isDeleting(uid)`, and `notDeleting(uid)` across `users/{uid}`, `wallets/current`, `archivedWallets`, `transactions`, `operations`, `walletOps`, `reminders`, `reminderOccurrences`, `debts`, and `debtRepayments`. `users/{uid}/accountMeta/deletion` locks the account to deletion recovery once created and may only be deleted after `!exists(profilePath(uid)) && !exists(walletPath(uid))`; deleting `users/{uid}` requires `!exists(walletPath(uid))`. Verified across 28 Firestore Emulator tests including cross-user isolation and write-freeze enforcement.
- **In-App Account Deletion Flow:**
  1. Consequences disclosure (explicitly distinguishes TrackX data vs real-world bank accounts and external exports).
  2. Optional data export / encrypted `.txbk` backup step.
  3. Mandatory App Lock PIN or biometric verification (if enabled).
  4. Mandatory fresh Firebase password reauthentication.
  5. Explicit `DELETE` text confirmation + unpoppable progress with retry/sign-out recovery if interrupted, clearing `PendingLedgerStorage`, `TrackXAppSecurity`, `TrackXCustomReminders`, `TrackXNotifications`, local tutorial/wallet prefs, and Firebase Auth user only after server emptiness verification.
- **Privacy & Data Inventory:** Documented in `docs/audit/PRIVACY_DATA_INVENTORY.md`.

---

## D. Financial Integrity & Data Isolation

- All monetary accounting retains integer-paise arithmetic and atomic Firestore transaction batching (`planLedgerMutation`, `FirebaseLedgerRepository`, `FirebaseDebtRepository`).
- Immutable transaction receipts and operation replay protection remain intact during normal financial operations; internal transfers (`Cash` <-> `Digital` and multi-wallet digital transfers) remain excluded from income/expense aggregates.
- Account deletion is non-destructive to other UIDs, strictly scoped by `isOwner(uid)` and `isDeleting(uid)`, and tested in both Flutter unit/widget tests (`account_deletion_test.dart`) and Firestore Rules Emulator (`rules-tests/firestore.test.js`).

---

## E. Legal, Privacy & Google Play Compliance

- **Added Screens (`lib/features/settings/legal_support_pages.dart`):**
  - `PrivacyPolicyPage` / `LegalDocumentPage` (Privacy Policy, Terms & Conditions, Financial Disclaimer)
  - `HelpSupportPage` (FAQ, sanitized diagnostic bug-report/feedback copier excluding balances, notes, email, and UID; export and deletion shortcuts)
  - `AboutTrackXPage` (app version/build, release channel, legal links, and Flutter `showLicensePage` including SIL OFL 1.1 fonts)
- **Navigation Integration:** Compact footer links added to `AuthLanding` and a `Support & legal` section added to `SettingsPage`.
- **Play Distribution Compliance:** Play AAB (`TRACKX_DISTRIBUTION=play`) strips GitHub Releases updater behavior (`kTrackXPlayDistribution` + native `BuildConfig.TRACKX_PLAY_DISTRIBUTION`), confirmed by AOT/APK checks in `scripts/trackx-build.ps1`.
- **Owner Review Flagged:** Support email / web privacy policy URL / web account deletion URL carry explicit `[Owner review required]` callouts rather than fabricated placeholders.

---

## F. UI/UX, Accessibility & Responsive Verification

- Reusable `FinanceBanner` added to `lib/app/finance_widgets.dart`.
- `test/app/responsive_audit_test.dart`, `test/features/onboarding/auth_landing_test.dart`, and `test/features/settings/legal_support_test.dart` verify 320dp–600dp viewports across 100%–200% text scaling in Light and Dark themes without layout overflow.
- Existing `test/features/tutorial/tutorial_test.dart` (all assertions passing) retains a non-fatal hit-test warning at `tutorial_test.dart:696` during simulated rapid double-tap while a spotlight step is transitioning off-screen on a `320x568` viewport.

---

## G. Performance, Memory & 16 KB Page-Size Verification

- **Release Native Page-Size Compliance:** `scripts/trackx-build.ps1` (`Test-TrackXZip16KbElfAlignment`) verifies ELF64 `PT_LOAD` segment `p_align` is a multiple of `16384` across all `arm64-v8a` `.so` libraries in both the Production APK and Play Store AAB.
- **Query & Battery Bounds:** `Home`, `Analytics`, `Logs`, and `Settings` continue using bounded one-shot Firestore reads (`5,000`-entry analytics guard, cursor-paged Logs, single active Auth stream). Native `TrackXUpdateJob` is disabled on Play Store builds.
- **Unmeasured Real-Device Profiling:** Release/profile startup timings, live physical-device frame jank, and live Firestore read quotas under production App Check remain unmeasured inside this offline workstation/AVD environment.

---

## H. Dependency & Supply-Chain Security (SBOM)

- **Software Bill of Materials:** Recorded in `docs/audit/SBOM_LICENSES.md` (`49` hosted Pub packages plus `androidx.biometric:biometric:1.1.0` and SIL OFL 1.1 bundled font attributions).
- **Pub Advisory Check (`trackx-maintenance.ps1 -Advisories`):** `0` OSV advisories across `49` locked Pub packages.
- **Tooling Advisory Check (`rules-tests`):** Upgraded `firebase-tools` (`15.40.0`) with `tar` override (`^8.1.8`) in `rules-tests/package.json`; `rules-tests` dev/CI npm audit stands at `0` critical, `0` high, `14` moderate (excluded from Android builds).

---

## I. Automated Testing & Emulator Verification Results

- **Formatting & Static Analysis:** Verified clean with `dart format --output=none --set-exit-if-changed lib test integration_test` (`0` changes) and `flutter analyze --no-pub` (`0` issues).
- **Flutter Unit & Widget Suite (`flutter test --no-pub --coverage`):** `173` tests passed (`9950 / 13077` lines covered = `76.09%` across `67` files in `coverage/lcov.info`).
- **Firestore Security Rules Emulator (`npm --prefix rules-tests run test:emulator`):** `28 / 28` tests passed (`0` failures, `0` skipped), including multi-wallet lifecycle, v1->v2 lazy migration, debt repayment integrity, concurrency contention, and ordered account deletion write-freeze/cleanup.
- **Android Integration Tests on `Pixel_10` Emulator (`emulator-5554`, API 37.1 16 KB page-size system image):**
  - `integration_test/mock_workspace_test.dart`: `3 / 3` passed (mock backup tampering check, offline multi-account isolation, multi-wallet v1->v2 migration, Home expand/collapse, transfer, Analytics, Logs, Custom reminders, Support UI).
  - `integration_test/app_security_device_test.dart`: `2 / 2` passed (Android Keystore PIN encryption, 5-attempt persistent cooldown, `FLAG_SECURE` channel, full PIN setup, manual lock, back-button lock block, Forgot PIN recovery).
  - `integration_test/notifications_test.dart`: `1 / 1` passed (after granting `POST_NOTIFICATIONS` and AppOps `allow` on `com.srishanth.trackx.testing`, verifying account-scoped notification prefs and preview delivery).

---

## J. Release Artifacts & Verification Metrics

Verified via `./scripts/trackx-build.ps1 -Version 0.1.0 -Yes -UnsignedVerification -ReleaseDirectory "$env:TEMP\trackx-prod-verify"`:
- **Unsigned Production APK (`app-production-release.apk`, `TRACKX_DISTRIBUTION=github`):**
  - Size: `22,603,361` bytes (`21.6 MB`), `arm64-v8a` only, `debuggable: false`
  - SHA-256: `c83a51195b0f122c1635eaebfc4ac6b4697868574af83913b3e93d9697159834`
  - Isolation & Alignment: R8 minified, `--obfuscate --split-debug-info`, `emulatorNetworkConfig: false`, `emulatorMarkersInAot: false`, `mockImplementationPresent: false`, 16 KB ELF aligned.
- **Unsigned Play Store App Bundle (`app-production-release.aab`, `TRACKX_DISTRIBUTION=play`):**
  - Size: `24,108,722` bytes (`23.0 MB`), `arm64-v8a` only
  - SHA-256: `75FFC416619DE642ED94893248E385ABBD8AE2EEBDB657B349D769A6CA79DE5C`
  - Isolation & Alignment: R8 minified, `--obfuscate --split-debug-info`, off-Play GitHub URL absence verified, 16 KB ELF aligned.
- **Release Archive Integrity (`./scripts/trackx-build.ps1 -Verify`):** Verified `42` legacy APKs, `4` Testing stream APKs, and `10` Production stream APKs cleanly.
- Temporary verification outputs in `%TEMP%\trackx-prod-verify` were removed after inspection.

---

## K. Release Verdict & Remaining Owner Blockers

**Verdict: CONDITIONALLY READY FOR PRODUCTION**

TrackX's repository implementation, local security hardening, Spark account deletion, Play compliance UI, automated tests, and unsigned release bundles pass verification. Public Play Store submission and live release remain gated on these external owner actions:

1. **Deploy Updated `firestore.rules` to Live Production Project (`trackx` / approved project ID):**
   Earlier CLI attempts failed with HTTP 403 (`roles/serviceusage.serviceUsageConsumer` missing on caller). Deploy updated `firestore.rules` (including `accountMeta/deletion` and multi-wallet/debt rules) using owner IAM permissions or Firebase Console Rules editor.
2. **Signed Production Build & Keystore Execution:**
   Run `./scripts/trackx-build.ps1` interactively with the real `trackx-production.p12` keystore password to generate signed `app-production-release.apk` / `app-production-release.aab` and retain the generated `--split-debug-info` symbols and R8 mapping files for crash deobfuscation.
3. **Play App Signing & Firebase App Check Enforcement:**
   Enroll `com.srishanth.trackx` SHA-256 certificates in Firebase Console and Play Console, verify Play Integrity provider attestation on a signed physical Android device, and enforce App Check in Firebase Console once attested.
4. **Replace `[Owner review required]` Legal & Contact Placeholders:**
   Supply the verified support email, public Privacy Policy webpage URL, and external Web Account Deletion request URL in `lib/features/settings/legal_support_pages.dart` and Play Console Data Safety forms.
5. **Physical Device Release/Profile Smoke Test & Git Signoff:**
   Run a signed physical Android smoke pass (cold/warm launch, live Firebase Auth + App Check + Firestore deletion end-to-end on a disposable account) and explicitly approve committing and pushing `main`.
