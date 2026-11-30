# TrackX repository organization

| Location | Purpose |
| --- | --- |
| `android/`, `lib/`, `assets/` | Android platform and flavor resources, shared Flutter app, branding masters, and licensed fonts |
| `test/`, `integration_test/`, `rules-tests/` | Flutter checks, Android device scenarios, and Firebase Emulator tests |
| `firebase.json`, `.firebaserc`, `firestore.rules`, `firestore.indexes.json` | Firebase configuration, access controls, and indexes |
| `.github/workflows/`, `scripts/` | CI, the shared Android build entry point, and development utilities |
| `docs/`, `docs/audit/` | Current guides and historical reports |
| `releases/testing/`, `releases/production/`, `releases/archive/`, `releases/recovered/` | Testing catalog, local Production archive, pre-stream releases, and local recovery copies |

Plain `flutter run` launches **TrackX Testing**. `scripts/trackx-build.ps1` builds **TrackX** for Production by default and prompts for a version starting at `0.1.0`. Pass `-Environment` to build a Testing configuration. [Release streams](RELEASE_STREAMS.md)

Flutter normally generates files in `build/` and `.dart_tool/`. Before cleaning generated outputs, inventory the APKs, AABs, and native symbols and preserve any unique release evidence with SHA-256 checksums. Gradle's project caches live inside `android/`. Local SDKs, dependency installations, IDE settings, release archives, credentials, and emulator data have different retention needs. [Build archive guide](../releases/README.md)

## Cleanup inventory

| Classification | Items |
| --- | --- |
| Required | Platform manifests and Gradle flavor setup, Firebase config and Rules, pinned Flutter and Node dependencies, both build entry points, the interactive mock and its fault controls, typography resources, Android density variants, and the source artwork |
| Removable | The unreachable static preview environment and obsolete application-ID overrides. Widget tests have an explicit fixture. The legacy `TRACKX_ENV=preview` input still selects interactive mock mode. |
| Regenerable | Flutter and Gradle project caches, standard intermediate APK copies, Python bytecode, and stopped-emulator diagnostic logs |
| Archivable | Versioned Testing and pre-stream APKs, and the [earlier repository audit](audit/REPOSITORY_ORGANIZATION.md). The signed `0.1.1+3` Production APK and native symbols were preserved in the local recovery folder with SHA-256 checksums. |
| Requires owner approval | Disposition of original signed output copies, restoration of the official Production catalog, and removal of local SDK installers, diagnostic utilities or IDE state that may still be useful |

The empty directories in the inventory belonged to Git, tool installations, Android, or generated output. The release catalog and the source assets should be verified before moving or removing any build evidence.

## Cleanup verification

- Dependency resolution with the existing lockfile, formatting, analysis, 91 Flutter tests, and 17 Firestore Rules tests passed. The APK inspection verified all bundled assets and the source artwork and font hashes.
- On a disposable Pixel 10 AVD, the default Flutter run selected `com.srishanth.trackx.testing`. Both the offline mock and Firebase Emulator integration tests passed, including transaction recovery and an interrupted transfer. The Testing build script passed its APK and stream-archive checks.
- The Production build script accepted a blank version response as `0.1.0`. The unsigned verification APK used `com.srishanth.trackx` and passed release isolation checks.
- The managed archive contained 42 pre-stream and four Testing APKs. The signed Production recovery copy is `0.1.1+3` with APK SHA-256 `9c3fbd0f1f34d52e11dbb3f37eb9b1d9eb5b16c98c092c4cc26ab8f8b355746a`. The APK and native-symbol checksum receipts live in `releases/recovered/v0.1.1+3/`.
- The follow-up cleanup used `flutter clean` to remove 1,712,251,846 bytes from generated Flutter output, including the temporary Production copies in `build/app/outputs/`. The signed APK and native symbols are in the verified recovery folder. The session blocked separate removal of the remaining Gradle and Python caches. Restore the approved Production catalog before relying on automatic build numbering on this machine. [Release tracker](../releases/RELEASE_TRACKER.md)
