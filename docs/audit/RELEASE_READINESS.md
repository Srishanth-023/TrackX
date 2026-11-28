# TrackX Android release readiness

**NOT READY FOR RELEASE**

Version `0.1.0+1`. Branch `phase/07-hardening-release`, checkout base `db6e698`. Review the [local runbook](../../RELEASE.md), the [build workflow](../../releases/README.md), and the [latest archive manifest](../../releases/latest/manifest.json) together.

| Gate | Status | Evidence or blocker |
| --- | --- | --- |
| Emulator data isolation | Passed locally | Only `demo-trackx` and documented loopback/demo endpoints were used. |
| Android application ID and SDK | Inspected locally | `com.srishanth.trackx`, version `0.1.0`, code `1`, Android minimum API 24, compile and target API 36. The archive records actual Flutter runtime architectures. |
| APK optimization and 16 KiB alignment | Passed locally | Release build produced R8 mapping and resource reports and tree-shook the Material Icons font. Both unsigned release APKs passed `zipalign -c -P 16 -v 4` and inspection of the 64-bit ELF load segments. A signed AAB and a 16 KiB physical-device run remain outside this audit. [Android page size guidance](https://developer.android.com/guide/practices/page-sizes) |
| Approved cloud targets | Blocked | Mumbai and Spark are approved. Exact Firebase staging/production project IDs, configurations, and app registrations are not present as approved release inputs. |
| Production signing | Blocked | No authorized signing configuration or certificate evidence was available for this audit. Unsigned release APKs serve compilation and artifact inspection. |
| Hosted CI | Not executed | Workflow and local equivalents were reviewed. The current working tree has no hosted run. |
| Physical-device signed staging | Blocked | Needs the approved staging project, signed app, device validation and accessibility review. |
| Play Integrity | Blocked | Code selects the Play Integrity provider. A real signed app and project configuration are required to verify attestation, enforce App Check and confirm no production debug tokens. |
| Google Play account deletion | Blocked for Google Play | TrackX offers account creation. A separate in-app request path and external web resource are needed, with a verified process for deleting the account and associated data. Device-only clearing preserves the ledger as approved. Approve the deletion process and Spark-compatible operations separately. [Google Play account deletion policy](https://support.google.com/googleplay/android-developer/answer/13327111?hl=en-EN) |
| Store publication and owner approval | Blocked | Privacy disclosure, support contact, final release review, rollout and rollback authorization pending. |
| iOS | Not applicable | Product target is Android only. |

APK archive binaries remain local and hashes are recorded in [version metadata](../../releases/archive/v0.1.0%2B1/metadata.json). Prior verified outputs remain available. Signed APKs, AAB publishing, and Firebase deployment are gated.

| Audit rebuild | APK under `releases/archive/v0.1.0+1/android/` | Artifact checks |
| --- | --- | --- |
| Universal preview | `debug/trackx-v0.1.0+1-arm64-v8a-armeabi-v7a-x86_64-debug-bad535c3c3f0.apk` | Version, ABI, debug certificate and SHA-256 verified. |
| x86_64 emulator | `emulator/trackx-v0.1.0+1-x86_64-emulator-f7238fb8fa04.apk` | Version, ABI, debug certificate, emulator network configuration and SHA-256 verified. Used for the ADB restart check. |
| ARM64 staging | `unsigned/trackx-v0.1.0+1-arm64-v8a-unsigned-f646ee1b4256.apk` | Unsigned. Manifest, AOT marker, archive and 16 KiB checks passed. |
| ARM64 production | `unsigned/trackx-v0.1.0+1-arm64-v8a-unsigned-2f99942acb7e.apk` | Unsigned. Manifest, AOT marker, archive and 16 KiB checks passed. |

`./scripts/trackx-build.ps1 -Action Verify` verified all 12 historical and audit APKs and the latest pointers. The historical staging APK flagged for emulator markers remains archived as evidence outside the latest manifest.

## Rollback

Pause distribution and capture the exact signed artifact, Rules, indexes, and version before any rollout. Ship a compatible reviewed replacement with an approved greater build number if the distribution channel requires it. Review v1 wallet, ledger, and receipt compatibility before applying any Rules rollback. Keep cloud data in place. The pending record exists only on the Android device. An older app cannot read it, so resolve pending requests before an app rollback where possible. Managed Firestore backup and point-in-time recovery are outside the allowed Spark scope.
