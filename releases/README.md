# Android build archive

Use PowerShell 5.1 or newer on Windows, or PowerShell 7 in CI. Install the Flutter and Java versions in the [setup guide](../README.md) and Android SDK Build Tools with `aapt` and `apksigner`. Use `ANDROID_HOME` or pass `-AndroidSdk`. Windows also supports the standard SDK location under `LOCALAPPDATA`. Use `-Flutter` to select a Flutter executable when it is outside `PATH`.

```powershell
flutter pub get --enforce-lockfile
./scripts/trackx-build.ps1 -Action Build -Configuration emulator
./scripts/trackx-build.ps1 -Action Verify
```

| Configuration | APK | Firebase |
| --- | --- | --- |
| `mock` | Debug, standard Flutter ABIs, isolated app ID | Interactive offline mock workspace |
| `emulator` | Debug, x86_64 | Local Auth and Firestore via the AVD host alias |
| `emulator-usb` | Debug, ARM64, separate `com.srishanth.trackx.usbtest` application ID | Local Auth and Firestore via ADB reverse |
| `staging-unsigned` | Release, ARM64, unsigned | Staging mode with no client options |
| `production-unsigned` | Release, ARM64, unsigned | Production mode with no client options |
| `staging`, `production` | Release, ARM64, signed | Explicit client-options file and approved signing environment |

Flutter writes to its normal `build/` directory. Release mode regenerates Android plugin metadata. The script compares the APK version with `pubspec.yaml`, inspects manifest flags and network configuration, verifies signing status, and checks release Dart AOT and Android bytecode for emulator and mock markers. It copies a verified APK into `archive/vX.Y.Z+N/android/` and records its SHA-256, size, ABI, signing, environment, and available provenance. The hash prefix lets different builds of the same version coexist. Byte-identical files share one entry and keep their source paths.

Use `-Action Import -Artifact 'path to original.apk'` to add an existing APK. Supply `-FirebaseEnvironment` and `-OriginCommit` only when you can corroborate their values. Imported APKs use package metadata for the version. The filesystem modification timestamp has its own field. Unknown build timestamps, exact commits, and certificate fingerprints appear as `null`. An import with an isolation finding remains available for historical review and is excluded from the latest manifest. The default workflow creates [versioned release notes](../docs/release-notes/) and preserves them on rebuild. An isolated `-ReleaseDirectory` writes only the artifact and its catalog files.

The manifest records the most recent successful managed build for each configuration. `Verify` checks all available catalog entries against their SHA-256 and size, compares the checksum files with metadata, and checks every manifest pointer. The archive verification is a local artifact check. A signed staging or production build still requires the device and approval gates in the [release runbook](../docs/RELEASE.md).

The old `preview` build command resolves to `mock`. Earlier preview APKs retain their original catalog entries and checksums.

Git contains metadata, checksums, and notes. Keep the APKs locally or in approved artifact storage. A fresh clone has catalog records without the corresponding APKs. Restore the cataloged APKs before verifying that archive, or use `-ReleaseDirectory` with a separate location for builds and verification. CI uses a temporary release directory and never edits this catalog.

The script uses exit code `0` for success, `2` for configuration or tooling errors, `3` for inspection or archive verification failures, and `4` for Flutter build failures.
