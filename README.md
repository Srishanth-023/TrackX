# TrackX

TrackX is a personal Android expense tracker for manually tracking money in INR.

Project documentation is in [docs/](docs/). Read the [repository instructions](docs/AGENTS.md) before contributing.

## Run TrackX locally

Install Flutter 3.47.8 with Dart 3.13.7, Android SDK platform 36, NDK `28.2.13676358`, and JDK 21. Use `flutter doctor -v` to check the Android toolchain. For Android virtual device testing, start an AVD and the local Firebase emulators.

On Windows, keep the pub cache on the same drive as the checkout to avoid Kotlin incremental compilation errors. For example, set `$env:PUB_CACHE = Join-Path (Get-Location) '.pub-cache'` from the repository root in PowerShell before fetching dependencies. If Kotlin still reports a stale incremental cache, run the build or Android integration test from a PowerShell session with these Gradle options:

```powershell
$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false -Dorg.gradle.project.kotlin.compiler.execution.strategy=in-process'
```

```bash
flutter pub get --enforce-lockfile
flutter run --dart-define=TRACKX_ENV=emulator
```

Debug mode defaults to the local Firebase Emulator environment. Use the **TrackX Mock** APK to test sign-in, wallets, transfers, Logs, and Analytics entirely on-device. A disposable `@example.test` registration starts with empty wallets. For Flutter runs and the Firebase Emulator USB variant, use the [Android testing guide](docs/development/functional-android-testing.md).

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

Follow the [USB installation and backend steps](docs/development/functional-android-testing.md). The ARM64 **TrackX USB Test** APK uses a separate app ID and talks to the local Firebase emulators over ADB reverse. Register with a disposable email and test data.

### Archive a mock APK

Build and archive the isolated mock workspace with PowerShell.

```powershell
./scripts/trackx-build.ps1 -Action Build -Configuration mock
./scripts/trackx-build.ps1 -Action Verify
```

See the [build archive guide](releases/README.md) for configuration names and the [Android release runbook](docs/RELEASE.md) for staging, release checks, and rollback.
