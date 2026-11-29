# TrackX Crash Handling, Fault Tolerance & Recovery Audit

Assessment date: 29 November 2026  
Branch: `perf/optimization-responsiveness`  
Version: `0.1.0+1` (`RELEASE` archive status: rebuilt local builds verified; cloud release gates remain external)

## 1. Executive Summary

TrackX uses a defense-in-depth reliability architecture designed so unexpected runtime exceptions, UI build errors, Android native crashes, network interruptions, and corrupted local files degrade gracefully without leaking credentials, amounts, or notes and without corrupting or duplicating financial records.

The core financial invariant remains server-authoritative:
- Every monetary balance is stored and verified in integer paise (`[0, maxWalletPaise]` where `maxWalletPaise = 100000000`).
- `Total Available = Cash + Digital` is derived consistently from verified wallet totals and reconcilable against ledger history (`verifyWalletInvariant`, `reconcileLedgerEntries`).
- Financial mutations are never blindly retried by generic transport helpers; instead they execute inside idempotent atomic Firestore transactions keyed by `operations/{operationId}` paired with encrypted local intent persistence before dispatch (`RecoverableLedger` + `AndroidPendingLedgerStore`).

---

## 2. Global Error & Crash Handling Architecture

### 2.1 Centralized Flutter & Isolate Capture
[lib/main.dart](../../lib/main.dart) wraps startup in `runTrackXGuarded(...)` from [lib/core/app_reliability.dart](../../lib/core/app_reliability.dart):
- `runZonedGuarded`: captures uncaught asynchronous zone exceptions across the application root.
- `FlutterError.onError`: captures framework build/layout/painting/gesture errors and records sanitized diagnostics (`flutter.framework` or widget context description). Calls `FlutterError.presentError(details)` only when `kDebugMode` is true.
- `PlatformDispatcher.instance.onError`: intercepts unhandled platform/root-isolate asynchronous errors and returns `!classified.fatal` so recoverable failures do not crash the process while fatal configuration/programming `Error` instances remain unswallowed.
- `Isolate.current.addErrorListener`: listens via `RawReceivePort` on non-web targets and records isolate exceptions safely.
- `ErrorWidget.builder`: replaces the red screen of death with `TrackXErrorFallback`, a minimal-dependency, self-contained `Directionality` + `SingleChildScrollView` card styled in Soft Minimal Finance (`#F5F5F7` canvas, `#FFFFFF` card, `#4338CA` accent, `#E5E7EB` border, `Inter` typography).
- **Automated Test Harness Compatibility**: when `BindingBase.debugBindingType() != null` or `!identical(Zone.current, Zone.root)` (e.g., `IntegrationTestWidgetsFlutterBinding`), `runTrackXGuarded` executes `runner()` directly so Flutter's test binding zone and `FlutterError.onError` assertions remain intact.

### 2.2 Error Classification Matrix
`classifyError(Object error)` maps every failure to an explicit `AppErrorCategory` in [lib/core/app_reliability.dart](../../lib/core/app_reliability.dart):

| Category | Label | Fatal Default | Primary Triggers | User-Facing Stance |
|---|---|---|---|---|
| `configuration` | `Configuration` | `true` | `BuildConfigurationFailure` | Explains build config unavailable; blocks startup cleanly. |
| `network` | `Network` | `false` | `TimeoutException`, `LedgerFailure(uncertain: true)`, `FirebaseException` (`network-request-failed`, `unavailable`, `deadline-exceeded`), offline `OnboardingFailure` | Calm retry guidance; preserves last confirmed data or pending intent. |
| `authentication` | `Authentication` | `false` | `FirebaseException` (`unauthenticated`, `user-token-expired`, `invalid-credential`, or `firebase_auth`), `OnboardingFailure` | Prompts user to sign in / verify credentials without wiping local ledger history. |
| `financialOperation` | `Financial operation` | `false` | Deterministic `LedgerFailure(uncertain: false)` (e.g., insufficient funds, wallet cap, stale edit revision) | Shows actionable financial reason; clears pending lock. |
| `database` | `Database` | `false` | Other `FirebaseException` (e.g., `permission-denied`, Firestore errors) | Generic safe retry message; logs sanitized plugin+code only. |
| `recoverable` | `Recoverable` | `false` | `FormatException`, `StateError`, `ArgumentError` | Recovers safely with safe fallback or explicit user recovery screen. |
| `unexpectedRuntime` | `Unexpected runtime` | `false` | Uncategorized `Exception` | Recoverable fallback (`Something went wrong. Please try again.`). |
| `fatal` | `Fatal` | `true` | Uncaught Dart `Error` subclasses | Recorded and surfaced via native/startup recovery if repeated. |

### 2.3 Bounded Sanitized Diagnostics & Privacy
`TrackXDiagnostics.instance` maintains an in-memory ring buffer bounded strictly to:
- `maxBreadcrumbs = 80` (`DiagnosticBreadcrumb(timestampUtc, tag)`)
- `maxEvents = 60` (`DiagnosticEvent(timestampUtc, category, fatal, type, operation, frames)`)
- **Privacy Sanitization**: exception `.toString()` messages, emails, UIDs, amounts, notes, and user identifiers are **never** stored in diagnostic events or breadcrumbs. Stack traces (`_sanitizeStack`) retain at most 6 frames matching `package:trackx/...` or `dart:...`.
- Users and testers can inspect and copy the report via **Settings → Diagnostics** (`Sanitized diagnostics` bottom sheet → `Copy report`) or from startup/recovery screens (`View diagnostics` / `View sanitized diagnostics`).

---

## 3. Startup Crash-Loop Guard & Native Android Resilience

### 3.1 Native Uncaught Exception Breadcrumb (`MainActivity.kt`)
In [android/app/src/main/kotlin/com/srishanth/trackx/MainActivity.kt](../../android/app/src/main/kotlin/com/srishanth/trackx/MainActivity.kt):
- `onCreate` registers a `Thread.setDefaultUncaughtExceptionHandler` once (`AtomicBoolean`) backed by synchronous `.commit()` writes to `SharedPreferences("trackx_recovery_guard")`.
- On any uncaught Android JVM/Kotlin crash, it increments `consecutive_failures` and records a sanitized summary (`"${throwable.javaClass.simpleName} @ ${Instant.now()}"`) before delegating to the prior Android exception handler so OS crash propagation is preserved.
- `trackx/appearance` wraps `getString("mode", null)` in `try/catch(ClassCastException)` to recover cleanly from corrupted preference entries.

### 3.2 Startup Crash-Loop Recovery Mode (`TrackXApp` + `trackx/recovery`)
[lib/data/app_recovery_store.dart](../../lib/data/app_recovery_store.dart) (`AndroidRecoveryStore`) and [lib/app/trackx_app.dart](../../lib/app/trackx_app.dart) coordinate startup gating:
1. `TrackXApp.initState` invokes `recoveryStore.beginStartup()`, which reads and increments `consecutive_failures` atomically on the Android side.
2. When `StartupGuardState.needsRecovery` is `true` (`consecutiveFailures >= 2 || lastNativeCrash != null`), `TrackXApp` halts normal auto-boot and displays `_StartupRecoveryScreen` (**Startup recovery mode**) before initializing heavy runtime dependencies or mutating ledger records.
3. From `_StartupRecoveryScreen`, the user can:
   - **Clear local cache**: clears in-memory diagnostic breadcrumbs/events and temporary per-UID shell UI state (`clearUiState`), **preserving sign-in and encrypted pending financial transactions**.
   - **Reset local preferences**: restores `ThemeMode.light` and clears `trackx_appearance` + `trackx_ui_state`.
   - **View sanitized diagnostics**: inspects the previous native crash summary, recent categories, and breadcrumbs inside `Sanitized diagnostics`.
   - **Try again**: proceeds with initialization and invokes `markHealthy()` (`consecutive_failures = 0`, clears `last_native_crash`) once `AppDependencies` resolve cleanly.

### 3.3 Per-UID Shell State Restoration
`RestorableShellState` in [lib/data/app_recovery_store.dart](../../lib/data/app_recovery_store.dart) persists `{version: 1, uid, tabIndex, reportPeriod}` in `trackx_ui_state`:
- Strictly validated via `RestorableShellState.decode` (rejects malformed JSON, non-matching `uid`, wrong schema version, or out-of-range `tabIndex` outside `0..3`).
- [lib/app/app_shell.dart](../../lib/app/app_shell.dart) restores `initialTabIndex` (overridden safely to `Logs` when an unconfirmed edit operation is active) and `initialReportPeriod` in [lib/features/analytics/analytics_page.dart](../../lib/features/analytics/analytics_page.dart).
- Signing out explicitly calls `recoveryStore?.clearUiState()`.

---

## 4. Financial Transaction Crash Recovery & Ledger Integrity

### 4.1 Write-Ahead Encrypted Pending Intent (`RecoverableLedger`)
Financial mutations follow [lib/data/recoverable_ledger.dart](../../lib/data/recoverable_ledger.dart) and [android/app/src/main/kotlin/com/srishanth/trackx/PendingLedgerStorage.kt](../../android/app/src/main/kotlin/com/srishanth/trackx/PendingLedgerStorage.kt):
- Every transaction (credit, debit, adjustment, transfer, or edit) receives a canonical UUID `operationId` **before** leaving the device.
- Before calling `FirebaseLedgerRepository.commit(intent)` or mock commit, `RecoverableLedger` writes the serialized `LedgerIntent` to Android Keystore AES-GCM encrypted `AtomicFile` storage inside `noBackupFilesDir`, strictly scoped by `(projectId, uid)`.
- If persisting the local retry record fails before dispatch, the cloud write is **blocked** (`LedgerFailure(..., uncertain: true)`), guaranteeing no un-tracked mutation leaves the device.
- If a commit response is lost due to process kill, timeout, or offline drop (`uncertain: true`), the pending record remains intact. Upon reopening TrackX, `_LedgerRecoveryGate` detects the pending record, prevents conflicting mutations or accidental sign-out (`hasUnconfirmedOperation = true`), and lets the user **Retry** the exact same `operationId`—which checks/completes `operations/{operationId}` idempotently on Firestore without double-debiting or double-crediting.

### 4.2 Corrupted Pending Record Handling
`RecoverableLedger.loadPending()` validates JSON structure and `intent.validate()`. If the stored recovery payload is unreadable or corrupted:
- It logs a sanitized `FormatException` (`ledger.loadPending`) and throws `LedgerFailure(..., uncertain: true)` **without deleting the local file** or mutating balances.
- `_LedgerRecoveryGate` renders the **Recovery record unavailable** recovery screen (`No balances were modified`) with `Try again`, `Device settings`, and `View diagnostics`.

### 4.3 Read-Side Bounded Validation & Ledger Reconciliation
- [lib/data/firebase_account_setup_repository.dart](../../lib/data/firebase_account_setup_repository.dart) validates wallet reads strictly (`cashPaise` & `digitalPaise` must be `int` within `[0, maxWalletPaise]`), throwing `FormatException` on corrupted documents so [lib/features/home/home_page.dart](../../lib/features/home/home_page.dart) displays safe fallback (`Balances are unavailable.` with `Try again` and cached confirmed snapshot if present) while locking write buttons (`canWrite = false`).
- [lib/features/ledger/ledger.dart](../../lib/features/ledger/ledger.dart) provides `verifyWalletInvariant(cashPaise, digitalPaise)` and `reconcileLedgerEntries(entries, cashPaise: ..., digitalPaise: ...)` to verify wallet totals against ledger deltas cleanly.

---

## 5. Network Resilience & Retry Architecture

[lib/core/retry.dart](../../lib/core/retry.dart) provides bounded exponential backoff with randomized jitter (`retryTransient`):
- **Scope Restriction (Safety Invariant)**: applied **strictly to idempotent read operations** (`FirebaseAccountSetupRepository.isInitialized`, `readProfile`, `_FirebaseHomeRepository.readNickname`, `_FirebaseHomeRepository.readBalance`, and `FirebaseLedgerRepository.fetchPage`). Never used for financial writes.
- **Retry Policy**: `maxAttempts = 3`, `baseDelay = 200ms`, factor `1 << attempt` with `0.75–1.25x` jitter, cancellation check (`isCancelled`), and diagnostic breadcrumb `network.retry`.
- **Transient Filter**: retries only `TimeoutException` or `FirebaseException` codes `unavailable`, `deadline-exceeded`, `aborted`, `network-request-failed`. Authentication/permission/validation errors fail fast without wasting attempts.

---

## 6. Firebase Crashlytics Spark Compatibility Evaluation

| Criterion | Finding |
|---|---|
| **Spark Plan Cost** | Firebase Crashlytics has no paid-tier requirement and includes free crash reporting on the Spark plan. |
| **Why Not Added in This Change** | Adding `firebase_crashlytics` and its Android Gradle plugin introduces new external SDK + build-plugin dependencies across `pubspec.yaml`, `android/`, and Privacy/Play disclosure surfaces without separate owner approval (per `docs/AGENTS.md` dependency/Spark constraints). |
| **Implemented Alternative** | TrackX ships a zero-dependency local ring buffer (`TrackXDiagnostics`), privacy-filtered copyable report (`Sanitized diagnostics`), and Android native `UncaughtExceptionHandler` crash counter (`MainActivity.kt`) ready for optional Crashlytics forwarding later if approved. |

---

## 7. Fault-Injection & Verification Methodology

### 7.1 Debug-Only Mock Fault Injection (`MockFaultController`)
[lib/data/mock_faults.dart](../../lib/data/mock_faults.dart) implements `MockFaultController`, `FaultInjectingAuthRepository`, `FaultInjectingAccountSetupRepository`, and `FaultInjectingLedgerRepository`:
- Supports toggling `Simulate offline`, `Simulate slow network` (1,500 ms delay), `Fail next read`, `Fail next authentication`, and single-shot `MockCommitFault` (`Normal`, `Fail before write`, `Lost response after commit`, `Stale revision conflict`) inside **Settings → Mock fault injection**.
- **Strict Release Tree-Shaking**: instantiated in [lib/main.dart](../../lib/main.dart) solely under `if (kDebugMode && environment == AppEnvironment.mock)` and rendered in [lib/features/settings/settings_page.dart](../../lib/features/settings/settings_page.dart) solely under `if (kDebugMode && widget.mockFaults is MockFaultController)`. Verified absent from release AOT & DEX binaries via `./scripts/trackx-build.ps1`.

### 7.2 Automated Test & Build Verification Summary

| Suite / Artifact Check | Target / Command | Verified Result |
|---|---|---|
| Dart Formatting | `dart format --output=none --set-exit-if-changed lib test integration_test` | Passed (`0` changed across all 62 Dart files) |
| Static Analysis | `flutter analyze --no-pub` | `No issues found!` |
| Flutter Unit & Widget Suite | `flutter test --no-pub --concurrency=2 --reporter compact` | Passed (`87` tests passed, including `9` in [test/core/reliability_recovery_test.dart](../../test/core/reliability_recovery_test.dart)) |
| Firestore Rules Suite | `npm --prefix rules-tests run test:emulator` | Passed (`17/17` passed under Auth + Firestore emulators) |
| Android Mock Integration | `integration_test/mock_workspace_test.dart` on `Pixel_10` (`TRACKX_ENV=mock`, `com.srishanth.trackx.mock`) | Passed (verifies Settings/Dark restoration across restart, `Sanitized diagnostics`, and `Lost response after commit` -> `Retry` idempotent recovery to `₹60.00`) |
| Android Firebase Emulator Integration | `integration_test/firebase_emulator_test.dart` under `firebase emulators:exec --only auth,firestore --project demo-trackx` on `Pixel_10` | Passed (verifies encrypted `AndroidPendingLedgerStore`, `_LostResponse`, unconfirmed banner blocking sign-out, idempotent replay, transfers, edits, and balance reconciliation) |
| APK Archive & Release Isolation | `./scripts/trackx-build.ps1` (`mock`, `emulator-usb`, `emulator`, `staging-unsigned`, `production-unsigned`) + `-Action Verify` | All `38` archived APKs and `manifest.json` pointers verified (`artifact-checks-passed`); both `staging-unsigned` (`295da298b0bb`, 21,816,734 B) and `production-unsigned` (`cfdb1304f11c`, 21,816,734 B) report `mockImplementationPresent: false`, `emulatorMarkersInAot: false`, `emulatorNetworkConfig: false` |

Rebuilt latest APKs in [releases/latest/manifest.json](../../releases/latest/manifest.json):
- `mock`: `archive/v0.1.0+1/android/debug/trackx-v0.1.0+1-arm64-v8a-armeabi-v7a-x86_64-debug-79fa3d75ba10.apk` (`sha256: 79fa3d75...17d017`)
- `emulator-usb`: `archive/v0.1.0+1/android/emulator/trackx-v0.1.0+1-arm64-v8a-emulator-430f32c33a33.apk` (`sha256: 430f32c3...d9b9`)
- `emulator`: `archive/v0.1.0+1/android/emulator/trackx-v0.1.0+1-x86_64-emulator-97b5423cf51b.apk` (`sha256: 97b5423c...5762c`)
- `staging-unsigned`: `archive/v0.1.0+1/android/unsigned/trackx-v0.1.0+1-arm64-v8a-unsigned-295da298b0bb.apk` (`sha256: 295da298...6e110`)
- `production-unsigned`: `archive/v0.1.0+1/android/unsigned/trackx-v0.1.0+1-arm64-v8a-unsigned-cfdb1304f11c.apk` (`sha256: cfdb1304...93e`)

---

## 8. Production Incident-Response & Ledger Recovery Runbook

1. **Collect Sanitized Diagnostics First**: Ask the user to copy the report from **Settings → Diagnostics → Copy report** (or **View sanitized diagnostics** on the Startup Recovery screen). Inspect the `Previous Native Crash`, `Category`, `operation`, and sanitized `Package:trackx` frames without requesting passwords, tokens, or screenshots of personal notes.
2. **Startup Crash Loops (`Startup recovery mode`)**:
   - Have the user run **Clear local cache** first (safe: preserves sign-in and pending encrypted ledger intents) and **Try again**.
   - If theme or UI persistence caused the crash, run **Reset local preferences** and **Try again**.
   - Avoid advising full app uninstall/data wipe before inspecting/resolving pending transactions, because Android Keystore keys for `PendingLedgerStorage` live in app-private device storage.
3. **Unconfirmed / Interrupted Financial Operations**:
   - Never advise re-typing a failed/timed-out transaction immediately. Direct the user to **Check transaction status → Retry** on Home (or the Logs edit sheet for pending edits) so the original `operationId` confirms or settles idempotently against Firestore `operations/{operationId}`.
4. **Suspected Balance vs. Ledger Discrepancy**:
   - Under authorized Firebase operator access on the approved project (Mumbai Spark), perform **bounded reads** only on `users/{uid}/wallets/current`, `users/{uid}/operations/{operationId}`, and `users/{uid}/transactions`.
   - Recompute expected totals using `reconcileLedgerEntries` and confirm receipt coverage before proposing any manual adjustment.
   - Any manual server-side document repair or deletion requires explicit owner approval under Spark quotas; never bypass Security Rules from client code.
5. **App Downgrade / Rollback Cautions**:
   - Follow [docs/RELEASE.md](../RELEASE.md): pause rollout, verify v1 ledger/transfer schema compatibility, and advise resolving any pending unconfirmed transactions on the current build before downgrading.

---

## 9. Known Limitations & Remaining External Gates

- **Single-Device Pending Storage**: `AndroidPendingLedgerStore` uses app-private AES-GCM Keystore encryption excluded from Android backup; if the OS uninstalls the app or wipes app data while an operation response was lost, the user must confirm the saved transaction in cloud History/Logs before re-entering it manually.
- **Native Signal / ANR Coverage**: `Thread.setDefaultUncaughtExceptionHandler` captures Java/Kotlin/JNI-uncaught JVM exceptions before crash exit, whereas native C/C++ SIGSEGV aborts inside Android ART/Flutter without JVM propagation require Android Vitals / Google Play Console crash reports in production.
- **External Staging & Release Gates Open**: Hosted CI execution, signed staging physical-device testing, Play Integrity enforcement verification, and Play Store account-deletion disclosure remain required before production release (`productionReady: false` in `releases/latest/manifest.json`).
