# TrackX security audit

Audit date 28 November 2026. Scope includes the Flutter app, Android package, Firestore client and Rules, and local build and test tooling. OWASP MASVS is the review baseline. This is a repository and local emulator assessment. Device attestation and the production deployment were outside the tested environment. [OWASP MASVS](https://mas.owasp.org/MASVS/02-Frontispiece/)

## Prompt 4 final quality gate

| Gate | Status | Current evidence |
| --- | --- | --- |
| Owner isolation and atomic writes | Passed | The local 14-test Rules suite covered account isolation, allowed profile edits, wallet/entry/receipt integrity, immutability, contention and bounded queries. The Android flow reconciled both wallets with signed movements and rejected stale revisions and insufficient funds. |
| Tracked app/config secret patterns | Passed | A filename-only scan for private key blocks and service-account JSON markers found no matches in app, Android, workflow, or Firebase configuration paths. This was a scoped pattern scan. |
| Firebase use and cost controls | Passed | Local services bind to loopback. The source uses Auth, Firestore and App Check. The app performs bounded one-shot reads and account gates use one Auth subscription. No production, paid services or billing changes were exercised. |
| Release network and seed isolation | Passed | Unsigned APK manifest, resources and Dart snapshot checks distinguish debug network XML and local Firebase markers. Synthetic seeding is a separate integration-test executable. |
| Dependency lookup | Passed | OSV batch query covered 49 held Pub versions and returned zero matches. npm audit reproduced 14 moderate package entries in the pinned emulator/test graph, with zero high or critical entries. The pinned tooling graph remains unchanged pending a compatible upgrade. [OSV batch API](https://google.github.io/osv.dev/post-v1-querybatch/) |
| Zero known emulator-tooling advisories | Failed | npm audit exited with findings. The 14 moderate package entries remain confined to the pinned local and CI test graph found in this audit. A compatible upgrade was not validated. |
| Native Maven advisory inventory | Not Executed | No comprehensive native dependency advisory scan was run. |
| Play Integrity enforcement and cloud debug tokens | Blocked | Release Dart selects Play Integrity. Signed physical staging, project registration and cloud enforcement evidence require approved inputs. |
| Android backup transfer | Not Executed | The previously approved default backup policy and the excluded recovery store were retained. OEM migration behavior remains unverified. |
| Real authentication token expiry | Not Executed | The Android test covers invalid credentials, sign-out, restoration, connection loss and safe replay. A live expired token was not induced. |

No P0 security or financial defect was established by this local inspection. Historical findings and individual dependency advisory details follow.

## Controls and evidence

| Control | Evidence | Status |
| --- | --- | --- |
| MASVS-AUTH | Firebase email/password and reset, Auth UID scoping, failure and reauthentication in the Android test. Permission denials through separate authenticated client contexts. | Local pass. Cloud token expiry, revocation, email delivery, and enforcement are open. |
| MASVS-STORAGE | Firestore disk persistence is disabled. The Android pending operation is encrypted with AES-GCM using an Android Keystore key. The app-private `noBackupFilesDir` holds the record, scoped to Firebase project and UID. Its file name is bound as authenticated data. | Recovery verified locally. OS backup remains enabled as selected by the owner. Backup and transfer behavior of SDK-owned data is untested. |
| MASVS-NETWORK | Server-only reads and transactions. Debug-only cleartext configuration points to the isolated emulator. Release APK manifest and Dart AOT inspected. | Local pass for release isolation. Signed staging transport and attestation are blocked on configuration. |
| MASVS-PLATFORM | Inspected the merged manifest. Direct application permissions are Internet plus SDK-added network state, GServices read, and the app-scoped signature receiver permission. The launcher is exported. Firebase Auth adds redirect activities and SDK dependencies add profile and revocation components. No new exported component for recovery. | Reviewed. External component runtime probes and transfer tests were not executed. |
| MASVS-CODE | Tracked source was searched for private-key markers and common literal Google API-key patterns. No matches. Build configuration takes public Firebase identifiers and private signing inputs separately. | Source scan passed for the patterns used. This is not a full mobile dependency or historical secret scan. |
| MASVS-PRIVACY | No Analytics SDK or custom collection pipeline in the app. Ledger notes can appear in Firestore entries, immutable receipts, and the encrypted pending record until resolution. User errors omit backend payloads. | Source reviewed. Production privacy notice, retention disclosures, and support contact still need review. |

## App Check and Android backup

Cloud initialization explicitly activates `AndroidPlayIntegrityProvider` in `lib/data/firebase_cloud.dart`. FlutterFire also declares `firebase-appcheck-debug` in its Android Gradle file, and the merged release manifest contains the SDK debug registrar. This is packaged library code. The release entrypoint selects Play Integrity and the local APK inspection does not demonstrate production enforcement. Check the real signed app and make sure approved projects have no production debug tokens. Enabling enforcement requires project and owner approval. [Firebase App Check](https://firebase.google.com/docs/app-check) · [Android Play Integrity provider](https://firebase.google.com/docs/app-check/android/play-integrity-provider)

The merged manifest omits `android:allowBackup`, so Android's default backup behavior applies. The owner approved retaining that behavior on 28 November 2026. Android/SDK-managed session backup and OEM transfer behavior remain unverified. The new pending-operation file is explicitly outside backup. [Android Auto Backup](https://developer.android.com/identity/data/autobackup)

## npm advisory investigation

The OSV `/v1/querybatch` endpoint returned zero advisory matches for 49 exact hosted Pub versions in `pubspec.lock`. `dart pub outdated --json` also completed. The Pub lookup does not cover the native Maven graph or replace signed-device security testing. [OSV API](https://google.github.io/osv.dev/api/)

`npm --prefix rules-tests audit --json` reported 14 moderate vulnerable package entries, zero high and zero critical entries. The report groups four root advisories and their propagated dependencies. All entries below belong to the Rules-test Node toolchain. They are absent from the Flutter dependency graph. The remediation tool proposes moving Firebase CLI from `15.36.0` to `13.11.2` for most entries. That is a major downgrade of a pinned test runner and was not applied. The proposed follow-up is to validate a compatible updated CLI and lockfile against the full Rules and Android integration suite before changing CI. Exposure is limited to the local or CI tooling inputs listed below. Do not give the emulator job deployment credentials.

| ID | Package and npm chain | Relevance, potential impact, and remediation |
| --- | --- | --- |
| DEP-01 | `@opentelemetry/core` | Direct baggage allocation advisory. Untrusted tracing headers can consume memory where propagation is used. Upgrade through the supported upstream chain. [GHSA](https://github.com/advisories/GHSA-8988-4f7v-96qf) |
| DEP-02 | `@google-cloud/pubsub` → OpenTelemetry | Inherits DEP-01. No Pub/Sub is configured for TrackX. Upgrade the CLI graph rather than adding Pub/Sub. |
| DEP-03 | `glob` | Cancellation may allow filesystem traversal to continue beyond a timeout. CLI workspace scans are the relevant boundary. Upgrade the CLI glob chain. [GHSA](https://github.com/advisories/GHSA-3g3m-2fjr-6pw4) |
| DEP-04 | `minimatch` | Crafted patterns can amplify pattern-matching work. Risk is denial of service in tooling with untrusted patterns. Upgrade the resolved matcher through its parents. [GHSA](https://github.com/advisories/GHSA-g3hv-75wg-m249) |
| DEP-05 | `archiver` → `archiver-utils`, `zip-stream` | Inherits the workspace traversal/pattern chain. Avoid passing untrusted archives or patterns to deployment tooling and upgrade the CLI graph. |
| DEP-06 | `archiver-utils` → `glob` | Inherits DEP-03 and DEP-04 in archive input discovery. Upgrade the archiver chain. |
| DEP-07 | `exegesis` → `glob` | Inherits glob issues in CLI service tooling. Local tests bind to loopback. Upgrade the CLI parent. |
| DEP-08 | `firebase-tools` → Pub/Sub, archiver, exegesis, gaxios, glob | Direct test dependency with propagated advisories. Keep isolated to demo emulators and CI, then retest a supported replacement. |
| DEP-09 | `gaxios` → `rimraf`, `uuid` | Inherits traversal and UUID-buffer advisories in the toolchain. Upgrade via the CLI dependency. |
| DEP-10 | `gcp-metadata` → `gaxios` | Inherits DEP-09. This test environment does not use cloud metadata credentials. Verify the compatible update npm reports in a separate lockfile review. |
| DEP-11 | `google-gax` → `rimraf` | Inherits filesystem traversal/cancellation issues. Verify the compatible update npm reports with the CLI version under test. |
| DEP-12 | `rimraf` → `glob` | Inherits glob issues in filesystem cleanup paths. Control cleanup inputs and upgrade the parent graph. |
| DEP-13 | `uuid` | Direct missing bounds validation in v3/v5/v6 when writing to a caller-supplied buffer. Relevant to tooling code using affected APIs, not the Dart operation ID generator. Upgrade resolved UUID via the parent chain. [GHSA](https://github.com/advisories/GHSA-w5hq-g745-h8pq) |
| DEP-14 | `zip-stream` → `archiver-utils` | Inherits glob issues during archive assembly. Upgrade the supported archive chain. |

The unresolved runtime verification, SDK registrar, and backup findings are tracked in the [issue register](FINAL_AUDIT_REPORT.md).
