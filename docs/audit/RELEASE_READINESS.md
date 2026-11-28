# TrackX Android release readiness

**READY FOR LOCAL RELEASE CANDIDATE VERIFICATION ONLY.**

Version `0.1.0+1`. Branch `audit/final-quality-gate`. Build source `2c81a1a` (plus integration test scroll-alignment fix in `integration_test/firebase_emulator_test.dart` and final audit documentation). The [QA report](QA_TEST_REPORT.md) summarizes current run evidence. The [runbook](../RELEASE.md) and [archive guide](../../releases/README.md) govern distribution and rollback.

| Gate | Status | Evidence or blocker |
| --- | --- | --- |
| Local quality regression | Passed | See [UI and usability](UI_UX_AUDIT.md), [accessibility](ACCESSIBILITY_REPORT.md), [QA](QA_TEST_REPORT.md), [performance](PERFORMANCE_REPORT.md) and [security](SECURITY_AUDIT.md). |
| Android artifact checks | Passed | Actual package, version, build number, Flutter ABI, size, signature category, font assets, checksums and Firebase environment checked. |
| Release isolation | Passed | Both unsigned ARM64 builds checked for debug network XML, local endpoints, seed fixtures and 16 KiB ZIP alignment. Original historical findings remain in the archive. |
| Approved cloud targets | Blocked | Mumbai and Spark already approved. Separate staging and production Firebase project IDs, app registrations and authorized build inputs are still required. |
| Android production signing | Blocked | Requires approved signing configuration. Unsigned APKs serve local compiler and package verification. |
| Hosted CI | Not Executed | Local checks were run from the audit branch. No hosted run was created. |
| Physical signed staging | Blocked | Requires the authorized staging target and a release-signed physical-device run. |
| Play Integrity | Blocked | The app selects Play Integrity. Project enrollment and real signed attestation remain unverified. |
| Store publication and owner signoff | Blocked | Owner signoff, account-deletion paths where required, privacy disclosures, support arrangements and rollout authorization are open. [Google Play account deletion policy](https://support.google.com/googleplay/android-developer/answer/13327111) |
| iOS | Not Applicable | The approved product target is Android only. |

## Versioned builds

All paths below are relative to `releases/archive/v0.1.0+1/`. The [manifest](../../releases/latest/manifest.json) and [catalog](../../releases/archive/v0.1.0+1/metadata.json) contain full SHA-256 values, signing certificates where applicable, build UTC timestamps, exact bytes and provenance. APK files are local and ignored by Git.

| Configuration | Application ID | ABIs | Signing | Size (bytes) | Archive path & SHA-256 prefix |
| --- | --- | --- | --- | ---: | --- |
| `emulator-usb` | `com.srishanth.trackx.usbtest` | `arm64-v8a` | `debug-signed` | 87,928,124 | `android/emulator/trackx-v0.1.0+1-arm64-v8a-emulator-d6c4dcf610b7.apk` (`d6c4dcf610b7`) |
| `emulator` | `com.srishanth.trackx` | `x86_64` | `debug-signed` | 73,928,981 | `android/emulator/trackx-v0.1.0+1-x86_64-emulator-9277b2f6bba3.apk` (`9277b2f6bba3`) |
| `preview` | `com.srishanth.trackx` | `arm64-v8a`, `armeabi-v7a`, `x86_64` | `debug-signed` | 186,075,071 | `android/debug/trackx-v0.1.0+1-arm64-v8a-armeabi-v7a-x86_64-debug-6cd36cdb289d.apk` (`6cd36cdb289d`) |
| `staging-unsigned` | `com.srishanth.trackx` | `arm64-v8a` | `unsigned` | 21,762,739 | `android/unsigned/trackx-v0.1.0+1-arm64-v8a-unsigned-73b5fdf35d93.apk` (`73b5fdf35d93`) |
| `production-unsigned` | `com.srishanth.trackx` | `arm64-v8a` | `unsigned` | 21,762,739 | `android/unsigned/trackx-v0.1.0+1-arm64-v8a-unsigned-4d7ead23115d.apk` (`4d7ead23115d`) |

The managed command is `./scripts/trackx-build.ps1 -Action Build -Configuration <configuration>`. The final check `./scripts/trackx-build.ps1 -Action Verify` validated 18 archived APKs and latest pointers. The archive retains prior hashes and versions, including previously flagged historical builds.

## Git and rollout

The branch stayed local. The pre-existing edit to `docs/FS.md` remains outside the audit commits. Versions, billing, cloud deployment, signing keys and remote branch operations stayed outside the work performed. Resolve pending transactions before rolling back to a build that cannot read device recovery records. See the [Android runbook](../RELEASE.md).
