# Test TrackX on Android

## Pick the right build

The reported sample wallet matches TrackX's visual preview path. Through Prompt 2, running Flutter without `TRACKX_ENV` selected `preview`. That path supplied the fake Sam profile and ₹3,625.50 total and intentionally omitted Auth and the ledger writer. The Prompt 2 APK installed for the typography check used that configuration and the separate `com.srishanth.trackx.typographytest` app ID. The exact Settings message “Preferences are unavailable in this build” was in the older preview UI and was removed in the Prompt 1 redesign. Without inspecting the other installed binary, those symptoms identify the preview path but cannot identify its source commit.

Debug mode (`flutter run`) now defaults to **TrackX Testing** (`dev` flavor via `default-flavor: dev` in `pubspec.yaml`, `com.srishanth.trackx.testing`) in the interactive local `mock` environment. Pass `--dart-define=TRACKX_ENV=emulator` to connect to the local `demo-trackx` Firebase Emulators instead. A failed Firebase initialization stays in the selected environment and shows recovery controls. A missing cloud configuration reports a build error.

| Build | How it connects |
| --- | --- |
| TrackX Testing (`mock`) | Isolated local offline simulation (`com.srishanth.trackx.testing`, `TrackX Testing` amber `TEST` icon). |
| TrackX Testing (`emulator`) | `demo-trackx` through Android's virtual host `10.0.2.2` (`com.srishanth.trackx.testing`). |
| TrackX Testing (`emulator -Usb`) | `demo-trackx` through device loopback and ADB reverse (`com.srishanth.trackx.testing`, ARM64). |
| Cloud staging or production | Testing `staging` (`com.srishanth.trackx.testing`) vs Production (`com.srishanth.trackx`, `TrackX`). |

## TrackX Testing (Mock) on a phone or AVD

1. From the repository root, run `.\scripts\build_testing.ps1 -Environment mock` in PowerShell. The [Testing manifest](../../releases/testing/latest/manifest.json) gives the APK path under `configurations.mock`.
2. Install that APK and open **TrackX Testing** (visually marked with an amber `TEST` badge; coexists safely alongside **TrackX**). If using ADB, select your phone or AVD with `adb -s <device-id> install -r <apk-path>`.
3. Sign in directly with the pre-seeded mock account `demo@example.test` and password `TrackX@1234` (which opens the `Demo` profile with starter sample entries), or choose **Create account** with any disposable `@example.test` address and a 6+ character password (which starts both wallets at ₹0.00).
4. Credit either wallet, then try Debit, both balance edits, and **Transfer** under the wallet cards. The transfer preview shows both projected balances and the unchanged total. Logs treats it as one item. Analytics reports it separately from credits and debits.
5. You can also opt into a fresh synthetic ledger by registering `sample@example.test` on the same mock installation with a disposable password you choose. Its four sample records are created once. Under **Settings → Testing tools**, use **Generate sample data** or **Reset mock database** to reset mock state without affecting Production.
6. **Forgot password?** on the mock sign-in screen sets a new local password for that mock address. **Clear Cache** refreshes temporary views. **Clear Local Data** clears those views and signs out while retaining the mock records and appearance preference on the device.
7. To start the entire mock workspace over, use **Settings → Testing tools → Reset mock database**, or Android **App info → TrackX Testing → Storage → Clear storage**.

Use this PowerShell session for hot reload (`default-flavor: dev` and mock default require no extra arguments). Choose the device ID reported by `flutter devices` if multiple devices are attached:

```powershell
flutter run
```

Mock mode works in airplane mode. Firebase Emulator and cloud builds use separate application configuration and data. Keep credentials and all sample transactions disposable.

## Install on a physical Android phone

1. Open PowerShell in the TrackX repository. Install the local tooling once using the [project setup](../../README.md). Start Auth and Firestore and leave this window running.

   ```powershell
   npm --prefix rules-tests ci --ignore-scripts
   npm --prefix rules-tests run emulators
   ```

2. Enable USB debugging on the phone, connect it with a data cable, unlock it, and accept the computer authorization prompt. In a second PowerShell window, list the attached devices.

   ```powershell
   $adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
   & $adb devices -l
   ```

3. Replace `YOUR_DEVICE_ID` with the ID on the row marked `device`. Forward the phone's two loopback ports to the development computer. If the USB session is interrupted, reconnect and check the mappings again.

   ```powershell
   $device = 'YOUR_DEVICE_ID'
   & $adb -s $device reverse tcp:9099 tcp:9099
   & $adb -s $device reverse tcp:8180 tcp:8180
   & $adb -s $device reverse --list
   ```

4. From the repository root, read the current USB APK path and install it. If the APK is absent, build it first with `.\scripts\build_testing.ps1 -Environment emulator -Usb`.

   ```powershell
   $manifest = Get-Content releases/testing/latest/manifest.json -Raw | ConvertFrom-Json
   $apk = Join-Path (Resolve-Path releases/testing).Path $manifest.configurations.'emulator-usb'.path
   & $adb -s $device install -r $apk
   ```

5. Open **TrackX Testing** on the phone (`com.srishanth.trackx.testing`). Sign in with `demo@trackx.test` / `TrackX@1234` (after `npm --prefix rules-tests run seed:mock`) or register a disposable address ending in `@example.test`. A newly registered account starts with ₹0.00 in both wallets. Record Credit before a Debit and use the pencil on either wallet to adjust its balance. Test password reset links appear in the local Auth emulator output.
6. If account setup or balances cannot load, verify that the emulators are still running and both mappings are listed, then retry. The ports bind to the development computer's loopback. Wi-Fi and the Firebase Console are unnecessary. Remove each mapping at the end of testing.

   ```powershell
   & $adb -s $device reverse --remove tcp:9099
   & $adb -s $device reverse --remove tcp:8180
   ```

For hot reload, run `flutter run --flavor dev -d $device --dart-define=TRACKX_STREAM=testing --dart-define=TRACKX_ENV=emulator --dart-define=TRACKX_EMULATOR_USB=true`. Emulator sessions are temporary by default, so keep the same emulators running to verify ledger recovery after signing out and back in.

## Archived USB build

The current **TrackX Testing** USB build appears under `emulator-usb` in the [Testing manifest](../../releases/testing/latest/manifest.json) (preserving historical `TrackX USB Test` candidate builds in [releases/archive/v0.1.0+1/metadata.json](../../releases/archive/v0.1.0+1/metadata.json)).

## What Settings supports

- Account shows the signed-in email, profile names and initials. Edits to username and nickname require a server-confirmed update by the owner. A concurrent change is reported with a refresh action through reopening the editor. Reset password uses the signed-in email and existing Firebase flow.
- Appearance applies Light, Dark or System immediately. It is stored on the device and remains available from Device settings when startup or session checks fail.
- General displays INR and Asia/Kolkata. The approved balance visibility control stays on Home and resets with that screen's session. Visual masking only changes what's displayed.
- Clear Cache refreshes temporary in-app data and keeps the session. Clear Local Data clears temporary account views and signs out. The server account and ledger remain available after signing back in. It keeps the device appearance. An unconfirmed ledger operation blocks sign-out and clearing local data until its outcome is checked.
- About shows the installed Android version and build, the selected backend, and the bundled open-source licenses.

## Optional synthetic accounts for Firebase Emulator

For a single reusable local mock credential while the emulators are running, run:

```powershell
npm --prefix rules-tests run seed:mock
```

This idempotently creates the local emulator account `demo@trackx.test` with password `TrackX@1234` (profile `demo` / `Demo`) and starter Cash (`₹2,500.00`) and Digital (`₹4,579.50`) balances.

With the emulators running and an AVD available, you can also run one of the following selections through the integration test seeder. Replace `emulator-5568` with your AVD ID and choose `empty`, `single`, `typical`, or `large`.

```powershell
flutter test integration_test/seed_emulator_test.dart -d emulator-5568 --dart-define=TRACKX_ENV=emulator --dart-define=TRACKX_SEED=typical
```

The command creates a fresh synthetic account and prints its `@example.test` address. The local fixture password is `trackx-local-seed-only`. Use a different address and password for manual tests. The typical dataset includes Cash and Digital, credits and debits, an approved adjustment, dates spanning days, months and years, the maximum valid amount, and a 200-character note. The large dataset adds 240 movements. The seeder uses the actual account and ledger repositories and existing Firestore Rules. It verifies wallet totals and paginates the result. The separate test entry point accepts only the local demo environment and is excluded from the app entry point.

## Earlier verification

- Formatting and static analysis passed. All 31 Flutter tests and 14 Firestore Rules tests passed. The Rules tests checked owner-only profile changes and verified that account metadata cannot be modified through the name editor.
- The Android integration test passed with a new zero-balance account, Credit, Debit, balance adjustment, Analytics, Logs edit, profile editing, appearance selection, both clearing operations, and sign-in to the same ledger. It also exercised invalid credentials, duplicate operation replay, stale transaction edits, and an actual emulator network interruption.
- The native restart check force-stopped the disposable app, reinstalled the same-version emulator APK, and relaunched into the unconfirmed transaction. Retrying preserved the ₹3.50 Digital balance and cleared the pending record. The original smoke-test selector expected the amount in a separate Android accessibility node. The post-restart UI inspection verified it in the grouped wallet label.
- The large fixture created 245 entries over ADB reverse on the Android virtual device. The test verified both wallet totals and paginated through all entries. The USB test APK passed the archive checks, including byte-for-byte checksum verification for all 13 archived APKs.
- The unsigned ARM64 production-mode APK compiled and passed manifest and Dart snapshot inspection. It excludes the debug network configuration, emulator endpoint markers, and seed fixtures. The check used no cloud client configuration.
- On the ARM64 Vivo V2403, the archived package installed and ADB reverse routed requests to both the Auth and Firestore emulators. In-app sign-in on the Vivo and live Firebase token expiration were outside the verified results.

See the [versioned release notes](../release-notes/v0.1.0+1/RELEASE_NOTES.md) for the startup, mock, and transfer candidate. Use the [release runbook](../RELEASE.md) for the Android distribution gates.
