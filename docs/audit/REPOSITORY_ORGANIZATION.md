# Repository organization

The starting point was `db6e698` on `phase/07-hardening-release` and `dev`. The version remains `0.1.0+1`.

| Area | Before | After |
| --- | --- | --- |
| Application and Android | `lib/`, `android/`, `pubspec.yaml`, `pubspec.lock` | Existing paths retained, including native launcher resources |
| Firebase and tests | Root Firebase config, Rules, and indexes, plus `rules-tests/`, `test/`, and `integration_test/` | Existing paths retained for the Firebase CLI, Rules tests, and Flutter |
| Automation | `.github/workflows/` and local helper scripts in ignored tooling | CI calls the versioned `scripts/trackx-build.ps1` |
| Documentation | Project guides at the root and notes beside archived APKs | Guides and changelog in `docs/`, with versioned notes in `docs/release-notes/`. README files stay in their respective directories. |
| Build output | `build/app/outputs/` and manual copies under `build/verification/` | Normal Flutter output retained, with distributable copies cataloged under `releases/archive/` and pointers under `releases/latest/` |
| Local state | `.dart_tool/`, `.idea/`, `.pub-cache/`, `.trackx-tooling/`, Gradle caches and Firebase logs | Local and ignored |

The Firebase CLI and Rules tests resolve config, Rules, and indexes from their existing locations. Flutter expects the root pubspecs and generated metadata, and Android consumes the current Gradle, manifest, and resource layout. The project has no standalone Flutter assets to move. Existing local helpers and manually saved APKs remain in place. Flutter regenerates its normal output paths during builds.

## Original APK inventory

Seven paths contained three distinct TrackX APKs. All three report `com.srishanth.trackx` at `0.1.0+1`. No original AAB or signed release APK was found. The archive records source aliases before Flutter reused its generated output paths.

| SHA-256 prefix | Original paths | Classification | Bytes |
| --- | --- | --- | ---: |
| `71fde257e269` | `build/verification/trackx-preview.apk` | Universal debug with debug certificate. Firebase environment unknown. | 197,936,009 |
| `512fe0dd77f9` | `build/verification/trackx-emulator-x64.apk`, `build/app/outputs/flutter-apk/app-debug.apk`, `build/app/outputs/apk/debug/app-debug.apk` | x86_64 Firebase emulator build with debug certificate. | 157,825,934 |
| `11016f29a45d` | `build/verification/trackx-release-unsigned-arm64.apk`, `build/app/outputs/flutter-apk/app-release.apk`, `build/app/outputs/apk/release/app-release-unsigned.apk` | Unsigned ARM64 staging candidate. Its manifest passed the network configuration check and its Dart AOT code failed the emulator marker check. | 20,225,614 |

The original binaries lack confirmed exact build times and source commits. The catalog records the original file modification times in UTC. The earlier release runbook identifies the original unsigned staging APK by its full checksum. See [the version catalog](../../releases/archive/v0.1.0%2B1/metadata.json) for full checksums and archive paths, and [the latest manifest](../../releases/latest/manifest.json) for verified rebuilds.

## Local verification

The lockfile check, formatting, static analysis, 17 Flutter tests, 12 Firestore Rules tests, and one Android emulator integration test passed again. The preview and x86_64 emulator debug APKs and both unsigned ARM64 release configurations built successfully. The rebuilt release APKs passed the Android manifest and Dart emulator marker checks. The rebuilt APKs contain a local source change, so the catalog leaves their exact source commit unknown.

The archive verifies seven distinct APKs against the full SHA-256 checksums. Import tests covered paths with spaces, duplicate files, a damaged scratch artifact, and the missing-signing preflight. Hosted CI, approved cloud client configuration and signing, a signed device smoke test, and the release signoff remain open. Firebase configuration and Spark billing were unchanged.
