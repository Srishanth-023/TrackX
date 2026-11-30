# TrackX Android release runbook

## Release status

Use the [release tracker](../releases/RELEASE_TRACKER.md) to find the current Testing catalog, the local Production archive, and open release gates. See the [final hardening audit](final-audit/FINAL_AUDIT_REPORT.md) and [backup and upgrade guide](final-audit/BACKUP_RESTORE.md) for this candidate. Earlier results are in the [historical audits](audit/README.md).

## Local checks

Use the pinned Flutter, Node, and Java versions in the [setup guide](../README.md) and the two-stream release policy in [RELEASE_STREAMS.md](RELEASE_STREAMS.md). Plain `flutter run` defaults directly to **TrackX Testing** (`dev` flavor + interactive `mock` mode). Run formatter, analysis, Flutter tests, the rules suite, and Android integration tests on `dev`/feature branches before release promotion.

Build and archive **Testing Stream** builds (**TrackX Testing**, `com.srishanth.trackx.testing`):

```powershell
.\scripts\trackx-build.ps1 -Environment mock
.\scripts\trackx-build.ps1 -Environment emulator
.\scripts\trackx-build.ps1 -Environment emulator -Usb
.\scripts\trackx-build.ps1 -Environment staging -Unsigned
```

Build and verify the **Production Stream** release (**TrackX**, `com.srishanth.trackx`):

```powershell
flutter pub get --enforce-lockfile
.\scripts\trackx-build.ps1                         # Interactive signed Production release into git-ignored releases/production/
.\scripts\trackx-build.ps1 -UnsignedVerification   # Isolation verification only (never updates releases/production/latest.json)
.\scripts\trackx-build.ps1 -Verify                 # Verify archives across legacy, Testing, and Production catalogs
```

See [releases/README.md](../releases/README.md) and [releases/RELEASE_TRACKER.md](../releases/RELEASE_TRACKER.md) for stream manifests, promotion status, and preserved pre-stream `0.1.0+1` historical archives.

## Configure an approved target

Use `trackx-23` for Production. Cloud staging requires its own Firebase project. Register the final Android application ID and the correct signing certificate in each project. Enable email and password sign-in. Create the approved Firestore database in Mumbai on Spark. Register each signed Android app for Play Integrity and review App Check metrics before enabling enforcement. [Flutter App Check](https://firebase.google.com/docs/app-check/flutter/default-providers) and [Android Play Integrity configuration](https://firebase.google.com/docs/app-check/android/play-integrity-provider).

For an interactive Production build, run `.\scripts\trackx-build.ps1` and enter the version. When explicit configuration is absent, the builder looks for `trackx-production.json` in the repository or its parent and for `TrackX Signing/trackx-production.p12` under the user profile. It prompts for missing paths and reads signing passwords without echoing them. The options below also support automated builds with `-Yes`.

Supply the public Firebase Android client options through a Dart define file on the build machine. Use the prefix `TRACKX_STAGING_` for staging or `TRACKX_PRODUCTION_` for production.

| Suffix | Firebase Android client setting |
|---|---|
| `PROJECT_ID` | Firebase project ID |
| `APP_ID` | Firebase Android app ID |
| `API_KEY` | Firebase client API key |
| `SENDER_ID` | Firebase project number |

Set `TRACKX_PRODUCTION_OPTIONS` (or pass `-ClientOptions`, or create an ignored `.trackx-production.json` / `android/production-client-options.json`) for Production builds, or pass `-ClientOptions` to `scripts/trackx-build.ps1 -Environment staging`. For Android release signing, configure ignored `android/key.properties` or set `TRACKX_SIGN_RELEASE=true`, `TRACKX_KEYSTORE_FILE`, `TRACKX_KEYSTORE_PASSWORD`, `TRACKX_KEY_ALIAS`, and `TRACKX_KEY_PASSWORD` through the approved signing environment. The Android staging client configuration and signing credentials use separate inputs.

```powershell
.\scripts\trackx-build.ps1 -Environment staging -ClientOptions 'path to staging client options.json'
.\scripts\trackx-build.ps1 -ClientOptions 'path to production client options.json'
```

For Google Play, build the signed Production AAB with Flutter and retain it through the approved distribution process:

```bash
flutter build appbundle --flavor production --release --dart-define=TRACKX_STREAM=production --dart-define=TRACKX_ENV=production --dart-define-from-file=<PRODUCTION_CLIENT_OPTIONS>
```

For production, use `TRACKX_ENV=production`, the production client options, and the approved release signing credentials. Only release builds can select production. Mock and Firebase Emulator modes run in debug builds. The archive checks release AOT and Android bytecode for mock storage markers and checks the manifest and AOT for emulator configuration. Cloud startup validates Android client options and initializes Play Integrity before creating Auth and Firestore repositories.

## Stage and release

1. Obtain approval for the exact Firebase project and deployment scope. Run hosted CI from the review branch and retain its results.
2. Verify the approved project is on Spark in Mumbai. Deploy the reviewed rules and indexes to staging using the explicit project ID. Record the previous rules and app version before any deployment.
3. Smoke test the release-signed Android app on a physical device. Verify app attestation, sign-in and reset, account isolation, credit, debit, both transfer directions, receipt replay, transfer edits, Undo and reversal from Logs, date boundaries, and device-only clearing. Verify chart labels and numeric alternatives with TalkBack, large text, and reduced motion.
4. Measure cold and warm startup and scrolling on the release device. Check read counts for ledger and report queries, Auth usage, and App Check metrics. Review the privacy notice and support contact. For Google Play, verify the approved in-app and external account-deletion request paths before publishing.
5. Obtain the owner's production signoff for the exact app build, rules, indexes, and rollout. Record the build number, release commit and artifact checksum. Install the candidate over the previous APK and verify data and session continuity. See [upgrade compatibility](UPGRADE_COMPATIBILITY.md).
6. Publish the APK, `trackx-update.json` and `SHA256SUMS.txt` from the same clean signed build. Verify Settings offers the correct version on an eligible installed APK. See the [update runbook](UPDATE_SYSTEM.md).

Existing ledger records stay in place. A pre-transfer client can read the v1 ledger until it encounters a `transfer` entry, which its decoder cannot interpret. Agree on how affected clients will upgrade before enabling transfers in production. Keep a transfer-aware client build available for rollback once transfers exist.

Transaction Undo adds a reversal entry kind and reciprocal transaction references. Existing wallet, transaction, receipt, and backup data need no backfill. Verify the matched APK and Rules in the emulator or approved staging project. In production, publish the compatible Rules and ensure every device with access to the same ledger runs the updated client before recording the first reversal. An older client can fail to decode the reversal entry or count its marked original in a report. Retain an Undo-aware rollback build and avoid reverting to a ruleset that can edit a reversed original.

## Rollback and recovery

Pause rollout and retain the current release metadata when a regression is confirmed. Review compatibility with wallet, transaction, and receipt schema v1 before restoring an earlier app build or ruleset. Publish a rollback app build with a new build number where the distribution channel requires increasing versions. Restore only reviewed rules whose behavior matches the currently stored documents. Restrict affected writes if the last compatible release cannot preserve the ledger invariant.

Rules and app rollbacks leave stored documents in place. For a suspected ledger inconsistency, inspect the wallet, its immutable operation receipts, and the corresponding entries using authorized access. Work from bounded reads and capture only sanitized findings. Obtain separate approval for any repair or cloud deletion. Spark billing and backup constraints apply to recovery planning.

Resolve any pending transaction before an app downgrade when possible. Older APKs have no interface for the encrypted local retry record. Reinstalling can also remove Android's app data and the encryption key. Confirm the cloud receipt and ledger before manually re-entering a transaction interrupted by a device reset.
