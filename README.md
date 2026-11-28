# TrackX

TrackX is a personal Android expense tracker for manually tracking money in INR.

Project documentation is in [docs/](docs/). Read the [repository instructions](docs/AGENTS.md) before contributing.

## Run the local preview

Install Flutter 3.47.8 with Dart 3.13.7, Android SDK platform 36, NDK `28.2.13676358`, and JDK 21. Use `flutter doctor -v` to check the Android toolchain. Start an Android virtual device or connect an Android device for the preview.

On Windows, keep the pub cache on the same drive as the checkout to avoid Kotlin incremental compilation errors. For example, set `$env:PUB_CACHE = Join-Path (Get-Location) '.pub-cache'` from the repository root in PowerShell before fetching dependencies. If Kotlin still reports a stale incremental cache, run the build or Android integration test from a PowerShell session with these Gradle options:

```powershell
$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false -Dorg.gradle.project.kotlin.compiler.execution.strategy=in-process'
```

```bash
flutter pub get --enforce-lockfile
flutter run
```

The preview opens Home with fictional Cash and Digital balances and navigation to Analytics, Logs, and Settings. Use the Firebase emulators to exercise onboarding and the ledger with test accounts. The generated Android launcher remains in use until the original logo is supplied. The local application ID is `com.srishanth.trackx`. Confirm the final ID before Firebase app registration.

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

Run `npm --prefix rules-tests run emulators` from the repository root in one PowerShell window. In a second window, connect and authorize your Android phone, then run from the repository root. Replace `YOUR_DEVICE_ID` with the ID shown by `flutter devices`.

```powershell
$device = 'YOUR_DEVICE_ID'
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
& $adb -s $device reverse tcp:9099 tcp:9099
& $adb -s $device reverse tcp:8180 tcp:8180
flutter run -d $device --dart-define=TRACKX_ENV=emulator --dart-define=TRACKX_EMULATOR_USB=true
```

Use a disposable account. Cash and Digital start at zero, and Credit and Debit write to the local emulators. Keep the emulators running while you test. Remove the two port mappings when finished.

```powershell
& $adb -s $device reverse --remove tcp:9099
& $adb -s $device reverse --remove tcp:8180
```

### Archive a preview APK

Build and archive a preview APK with PowerShell.

```powershell
./scripts/trackx-build.ps1 -Action Build -Configuration preview
./scripts/trackx-build.ps1 -Action Verify
```

See the [build archive guide](releases/README.md) for configuration names and the [Android release runbook](docs/RELEASE.md) for staging, release checks, and rollback.
