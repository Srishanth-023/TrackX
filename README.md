# TrackX

TrackX is a personal Android expense tracker for manually tracking money in INR.

Read the [repository instructions](docs/AGENTS.md) before contributing. See the [repository layout](docs/repository-organization.md) and [historical audits](docs/audit/README.md) for workspace maintenance and earlier findings.

## Run TrackX locally

Install Flutter 3.44.5 with Dart 3.12.2, Android SDK platform 36, NDK `28.2.13676358`, and JDK 21. Use `flutter doctor -v` to check the Android toolchain. For Android virtual device testing, start an AVD and the local Firebase emulators.

On Windows, keep the pub cache on the same drive as the checkout to avoid Kotlin incremental compilation errors. For example, set `$env:PUB_CACHE = Join-Path (Get-Location) '.pub-cache'` from the repository root in PowerShell before fetching dependencies. If Kotlin still reports a stale incremental cache, run the build or Android integration test from a PowerShell session with these Gradle options:

```powershell
$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false -Dorg.gradle.project.kotlin.compiler.execution.strategy=in-process'
```

```bash
flutter pub get --enforce-lockfile
flutter run                                # Launches TrackX Testing (mock workspace)
flutter run --dart-define=TRACKX_ENV=emulator
```

Plain `flutter run` defaults to **TrackX Testing** (`dev` flavor via `default-flavor: dev` in `pubspec.yaml`, `com.srishanth.trackx.testing`) using the interactive local `mock` workspace with hot reload and DevTools preserved. Sign in with `demo@example.test` / `TrackX@1234` or register a disposable `@example.test` account with empty wallets. Pass `--dart-define=TRACKX_ENV=emulator` when targeting the local Firebase Emulators, and see the [Android testing guide](docs/development/functional-android-testing.md) for USB testing.

## Financial reports and statement import

On the development branch, Settings ? Export & backup supports PDF, CSV and JSON reports. Logs ? Import PDF statement offers local PDF parsing and a mandatory transaction review. See the [development integration and PDF guide](docs/DEV_INTEGRATION_REPORT.md) for supported formats, privacy and testing.

## Run the checks

```bash
dart format --output=none --set-exit-if-changed .
flutter analyze --no-pub
flutter test --no-pub
```

For local emulator and Rules verification, use Node.js 24.18.0 and JDK 21.

```bash
npm --prefix rules-tests ci --ignore-scripts
npm --prefix rules-tests run test:emulator
```

Use the [step-by-step Firebase Console guide](docs/FS.md) to set up cloud staging. See [Firebase setup](docs/FIREBASE_SETUP.md) for the emulator build configuration and [Architecture](docs/ARCHITECTURE.md) for the decision log.

## Run onboarding locally

Start the Firebase Auth and Firestore emulators, then use an Android virtual device to sign up, reset a password, and sign back in with the same account. The emulators use the `demo-trackx` project. See the [Firebase setup](docs/FIREBASE_SETUP.md) for commands and the Android integration test.

### Test a real ledger flow on an Android phone over USB

Follow the [USB installation and backend steps](docs/development/functional-android-testing.md). The USB build uses the **TrackX Testing** package, `com.srishanth.trackx.testing`, and reaches the local Firebase emulators over ADB reverse. Use a disposable email and test data.

### Build and Archive APKs

Build and verify Testing or Production APKs with PowerShell:

```powershell
.\scripts\trackx-build.ps1 -Environment mock
.\scripts\trackx-build.ps1                         # Interactive Production APK release
.\scripts\trackx-build.ps1 -Verify                 # Verify release archives
```

See the [build archive guide](releases/README.md) for configuration names and the [Android release runbook](docs/RELEASE.md) for staging, release checks, and rollback.
