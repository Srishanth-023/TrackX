# TrackX

TrackX is a personal Android expense tracker for manually tracking money in INR.

## Run the Phase 01 preview

Install Flutter 3.47.8 with Dart 3.13.7, Android SDK platform 36, NDK `28.2.13676358`, and JDK 21. Use `flutter doctor -v` to check the Android toolchain. Start an Android virtual device or connect an Android device for the preview.

On Windows, keep the pub cache on the same drive as the checkout to avoid Kotlin incremental compilation errors. For example, set `$env:PUB_CACHE = Join-Path (Get-Location) '.pub-cache'` from the repository root in PowerShell before fetching dependencies. If Kotlin still reports a stale incremental cache, run the build or Android integration test from a PowerShell session with these Gradle options:

```powershell
$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false -Dorg.gradle.project.kotlin.compiler.execution.strategy=in-process'
```

```bash
flutter pub get --enforce-lockfile
flutter run
```

The preview opens Home with fictional Cash and Digital balances and navigation to Analytics, Logs, and Settings. Credit and Debit become available when the ledger is implemented. The generated Android launcher remains in use until the original logo is supplied. The scaffold uses `com.srishanth.trackx` as its local application ID. Confirm the final ID before Firebase app registration.

## Run the checks

```bash
dart format --output=none --set-exit-if-changed .
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --debug --no-pub
```

For local emulator and Rules verification, use Node.js 24.18.0 and JDK 21.

```bash
npm --prefix rules-tests ci --ignore-scripts
npm --prefix rules-tests run test:emulator
```

See [Firebase setup](FIREBASE_SETUP.md) for the Android emulator build configuration and [Architecture](ARCHITECTURE.md) for the decision log.

## Run onboarding locally

Start the Firebase Auth and Firestore emulators, then use an Android virtual device to sign up, reset a password, and sign back in with the same account. The emulators use the `demo-trackx` project. See the [Firebase setup](FIREBASE_SETUP.md) for commands and the Android integration test.

See the [Android release runbook](RELEASE.md) for the local candidate build, approved staging and production configuration, release checks, and rollback steps.
