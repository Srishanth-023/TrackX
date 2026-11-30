# TrackX maintenance

## Pinned compatibility

| Area | Project baseline |
| --- | --- |
| Flutter and Dart | Flutter 3.47.8, Dart 3.13.7 |
| Java and Gradle | Temurin JDK 21, Gradle wrapper 9.1.0 |
| Android Gradle and Kotlin | AGP 9.0.1, Kotlin 2.3.20 |
| Android SDK | Minimum API 24 inherited from Flutter. Compile and target API 36. |
| Android architectures | Production APK arm64-v8a. Local testing can use x86_64. |
| Firebase Flutter plugins | Core 5.2.0, Auth 7.1.0, Firestore 7.2.0, App Check 0.5.2 |
| Charts and time | fl_chart 1.3.1, timezone 0.11.2 |
| Tooling | Node 24.18.0, Firebase CLI 15.36.0, Rules unit testing 5.0.0 |

The Gradle wrapper, app SDK settings, CI pins and dependency lockfile are the primary sources for this matrix. Supported SDK ranges are configuration values. Actual test devices and results are recorded in [MASTER_PROGRESS.md](final-audit/MASTER_PROGRESS.md).

## Review routine

1. Run `./scripts/trackx-maintenance.ps1 -Advisories` from PowerShell with the pinned Flutter and Node installations. Use `-Flutter '<path to flutter>'` when Flutter is outside PATH. The script checks SDK pins, prints resolver candidates, queries OSV for locked Pub packages, and summarizes npm advisories. CI checks SDK pins, lockfile resolution, Dart formatting, analysis, tests and Android builds. Its Actions pins remain immutable.
2. Before changing dependencies, review the [Flutter migration guides](https://docs.flutter.dev/release/breaking-changes), [Firebase Flutter release notes](https://firebase.google.com/support/release-notes/flutter), [AGP 9.0 compatibility](https://developer.android.com/build/releases/agp-9-0-0-release-notes), and the affected package changelogs. Update one compatible set at a time. Review Flutter, Firebase plugins, charts and time-zone data against the locked resolver, and inspect native transitive dependencies separately from npm.
3. Verify the approved Android baseline and a current Android device. Smoke test edge-to-edge safe areas and system bars, file-picker import/export, browser handoff, Play Integrity, session recovery, Android backup behavior and 16 KB native-library compatibility. TrackX uses Android's system document picker and its existing Android Keystore encryption. Test physical devices for OEM restrictions and attestation. [Android 16 behavior changes](https://developer.android.com/about/versions/16/behavior-changes-16) · [16 KB page sizes](https://developer.android.com/guide/practices/page-sizes) · [Android Auto Backup](https://developer.android.com/identity/data/autobackup) · [Play Integrity App Check](https://firebase.google.com/docs/app-check/android/play-integrity-provider)
4. Run the full local and hosted release gates before promotion. Review release APK identity and archive hashes, try an installation over a historical approved APK, and retain app and Rules rollback paths. The maintenance scripts report findings without upgrading dependencies. Billing and production deployment remain owner-controlled.

The previous Rules/emulator audit reported 14 moderate npm tooling advisories. Track these separately from dependencies packaged in the Android APK. A new SDK or a resolved dependency version can require source changes even if its constraints allow resolution.
