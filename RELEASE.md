# TrackX Android release runbook

## Candidate status

The 28 November 2026 local candidate passed formatting, the pinned lockfile check, Flutter analysis, 17 Flutter tests, 12 Firestore rules tests, and the Android emulator integration test. The x64 emulator build and unsigned ARM64 release build assembled successfully. The release manifest excludes the emulator network configuration and Android debug mode.

The unsigned ARM64 candidate SHA-256 is `11016f29a45d4a56a9ce0c684b44f5d21291bb9f5d7aab7ff7c781931781c279`. The npm audit found 14 moderate advisories in the Node emulator tooling. Hosted CI, a release-signed staging smoke test on a physical device, Play Integrity attestation, and production signoff remain pending.

## Local checks

Use the pinned Flutter, Node, and Java versions in the [setup guide](README.md). Run formatter, analysis, Flutter tests, the rules suite, and the Android Firebase integration test. Use disposable demo accounts and an Android virtual device for integration. The integration test exercises onboarding, wallet writes, replay, contention, analytics, Logs edits, and device-only clearing.

Build an emulator APK that talks to the Auth and Firestore emulators running on the same host as the Android virtual device.

```bash
flutter build apk --debug --dart-define=TRACKX_ENV=emulator
```

An unsigned ARM64 release APK can verify compilation. Let Flutter regenerate plugin metadata when switching from a debug build to release. Provide approved cloud client options and signing to exercise staging. [Flutter release plugin registration](https://github.com/flutter/flutter/issues/169336).

```bash
flutter build apk --release --target-platform android-arm64 --dart-define=TRACKX_ENV=staging
```

## Configure an approved target

Use separate staging and production Firebase projects. Register the final Android application ID and the correct signing certificate in each project. Enable email and password sign-in. Create the approved Firestore database in Mumbai on Spark. Register each signed Android app for Play Integrity and review App Check metrics before enabling enforcement. [Flutter App Check](https://firebase.google.com/docs/app-check/flutter/default-providers) and [Android Play Integrity configuration](https://firebase.google.com/docs/app-check/android/play-integrity-provider).

Supply the public Firebase Android client options through a Dart define file on the build machine. Use the prefix `TRACKX_STAGING_` for staging or `TRACKX_PRODUCTION_` for production.

| Suffix | Firebase Android client setting |
|---|---|
| `PROJECT_ID` | Firebase project ID |
| `APP_ID` | Firebase Android app ID |
| `API_KEY` | Firebase client API key |
| `SENDER_ID` | Firebase project number |

Set `TRACKX_ANDROID_APPLICATION_ID` to the approved Android ID. For a signed build, supply `TRACKX_SIGN_RELEASE=true`, `TRACKX_KEYSTORE_FILE`, `TRACKX_KEYSTORE_PASSWORD`, `TRACKX_KEY_ALIAS`, and `TRACKX_KEY_PASSWORD` through the approved signing environment. The Android staging client configuration and signing credentials use separate inputs.

```bash
flutter build appbundle --release --dart-define=TRACKX_ENV=staging --dart-define-from-file=<STAGING_CLIENT_OPTIONS>
```

For production, use `TRACKX_ENV=production`, the production client options, and the approved release signing credentials. Only release builds can select production. Local preview and emulator modes are available in debug builds. Cloud startup rejects missing or demo identifiers and initializes Play Integrity before creating Auth and Firestore repositories.

## Stage and release

1. Obtain approval for the exact Firebase project and deployment scope. Run hosted CI from the review branch and retain its results.
2. Verify the approved project is on Spark in Mumbai. Deploy the reviewed rules and indexes to staging using the explicit project ID. Record the previous rules and app version before any deployment.
3. Smoke test the release-signed Android app on a physical device. Verify app attestation, sign-in and reset, account isolation, a credit and debit, receipt replay, cross-wallet editing, date boundaries, and device-only clearing. Verify chart labels and numeric alternatives with TalkBack, large text, and reduced motion.
4. Measure cold and warm startup and scrolling on the release device. Check read counts for ledger and report queries, Auth usage, and App Check metrics. Review the privacy notice and support contact before publishing.
5. Obtain the owner's production signoff for the exact app build, rules, indexes, and rollout. Record the build number, release commit and artifact checksum.

## Rollback and recovery

Pause rollout and retain the current release metadata when a regression is confirmed. Review compatibility with wallet, transaction, and receipt schema v1 before restoring an earlier app build or ruleset. Publish a rollback app build with a new build number where the distribution channel requires increasing versions. Restore only reviewed rules whose behavior matches the currently stored documents. Restrict affected writes if the last compatible release cannot preserve the ledger invariant.

Rules and app rollbacks leave stored documents in place. For a suspected ledger inconsistency, inspect the wallet, its immutable operation receipts, and the corresponding entries using authorized access. Work from bounded reads and capture only sanitized findings. Obtain separate approval for any repair or cloud deletion. Spark billing and backup constraints apply to recovery planning.
