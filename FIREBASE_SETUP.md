# TrackX — Firebase and Cloud Firestore Setup

**Status:** Setup guide, not an executed deployment. See [ARCHITECTURE.md](ARCHITECTURE.md) for the proposed model, open decisions and transaction contract. Cloud Firestore is confirmed; do not enable Realtime Database for TrackX.

## 1. Environments and prerequisites

Install Flutter stable, approved mobile SDK/toolchains, Git, compatible Node.js/npm, Firebase CLI, FlutterFire CLI and emulator prerequisites (including the Java runtime version required by the current Firebase CLI). Check platform support before provisioning. Keep development and production Firebase projects separate; add staging if release requirements justify it. Choose Firestore Standard edition as a proposed simple baseline; select location, data residency and billing only after D11 approval (location cannot simply be changed in place). Never use production personal data in tests.

```bash
flutter doctor -v
node --version
npm install -g firebase-tools
firebase --version
firebase login
dart pub global activate flutterfire_cli
flutterfire --version
```

Ensure the Dart pub cache bin directory is in PATH. On Windows PowerShell this is commonly `$env:LOCALAPPDATA\Pub\Cache\bin` (verify your installation).

## 2. Console and Flutter setup

1. In Firebase Console, create the approved dev project. Analytics service is optional and not required for TrackX's in-app charts; avoid extra collection by default.
2. Under Build → Firestore Database, create the database in the approved location, in production/locked mode (not open test mode).
3. Under Authentication → Sign-in method, enable only the approved provider. Anonymous Auth is a proposal pending D01; do not enable it for production until account recovery is resolved. Username and nickname are Firestore profile fields.
4. From the Flutter app root, add dependencies and configure only approved platforms. Substitute actual project IDs; use the owner's app IDs/package names. Do not add packages speculatively.

```bash
flutter pub add firebase_core firebase_auth cloud_firestore firebase_app_check
flutter pub add fl_chart intl provider go_router
flutterfire configure --project=<DEV_PROJECT_ID>
flutter pub get
```

Select approved platforms in the interactive wizard. Repeat with explicit production project only when release configuration is approved; keep environment-specific generated options separate and use a compile-time environment mapping. Verify package IDs, signing certificates and application IDs for each environment. Generated client Firebase options and platform config are identifiers, not Admin credentials; treat them per repository policy but never rely on hiding them for authorization. Do not bundle service-account keys, API secrets, debug App Check tokens, or privileged tokens in Flutter.

Initialize before constructing repositories (minimal example; integrate emulator/App Check before first service access):

```dart
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';
import 'firebase_options.dart';

Future<void> initializeFirebase() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
}
```

Listen to `FirebaseAuth.instance.authStateChanges()`; use authenticated UID exclusively for path construction. Distinguish offline failure from missing profile. For anonymous auth if approved, `signInAnonymously()` is called only when no existing session and the user initiates onboarding. Explain recovery limitations; use `linkWithCredential` for approved account upgrade, and handle credential-already-in-use with an explicit merge decision rather than creating or moving financial data silently.

## 3. Version-controlled rules, indexes and emulators

```bash
firebase init firestore
firebase init emulators
# Select Authentication and Firestore; add Functions only if approved.
firebase emulators:start --only auth,firestore --project demo-trackx
```

Use `demo-trackx` for hermetic local tests, matching the Flutter emulator app's project ID. Configure emulators after initialization and before any auth or Firestore operation. Android emulator host is normally `10.0.2.2`; iOS simulator/host desktop normally `127.0.0.1`; physical devices need an explicitly configured local host and safe network. Never fall back to prod if emulator connection fails. The default ports are Auth 9099 and Firestore 8080; check `firebase.json`.

```dart
// Development-only, guarded by environment AND non-release build policy.
await FirebaseAuth.instance.useAuthEmulator(host, 9099);
FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
```

Commit `firebase.json`, `firestore.rules`, `firestore.indexes.json`, rules test source and non-secret environment aliases. Start with a deployable default-deny baseline, not permissive sample rules:

```text
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /{document=**} {
      allow read, write: if false;
    }
  }
}
```

This intentionally blocks every client operation. Implement explicit per-path rules as each phase lands; do not use broad owner-only recursive write grants, test mode or `allow write: if request.auth != null`. Rules do not filter query results; queries must be compatible with allowed paths and constraints. Admin SDK bypasses Rules: server handlers must enforce auth/authorization/validation and IAM separately.

### Required production rule behavior (specification, not complete executable rules)

| Document | Read | Mutation constraints |
|---|---|---|
| users/{uid} | authenticated matching UID | approved schema, immutable identity/currency/createdAt, profile-only updates; bootstrap consistency |
| wallets/current | matching UID | only coupled atomic ledger mutation or approved bootstrap; revision +1, lastOperationId and exact cash/digital delta, approved bounds |
| transactions/{entryId} | matching UID | validated enums, integer amount, note length, timestamps, revision, immutable createdAt; paired wallet/receipt validation; deny delete until approved |
| operations/{operationId} | matching UID, as needed | create-only, unique immutable receipt, canonical request fields and matching entry/revision; prevent orphan receipts and replay |
| all other paths | deny | deny |

Use `request.resource.data.keys().hasOnly(...)` and required keys, type checks (`is int`, `is string`, `is timestamp`), `diff().affectedKeys()` for immutable fields, `request.time` for server timestamps, `get()` for prior state and `getAfter()` for coupled post-state. For each ledger/receipt/wallet rule require all expected participants and exact before/after transitions; prevent a valid-looking receipt from authorizing unrelated writes. Verify operation ID binding, entry ID binding, action, old/new contribution, revision, and both wallets, not just total. For create distinguish missing old document from existing; for updates account for wallet switch. Ensure bootstrap writes cannot reset an existing ledger. Respect Firestore rule document-access limits (including per-operation limits in atomic requests). If rules cannot safely prove invariants, deny client mutations and ask to implement a minimal callable backend with transactions. Do not release until adversarial tests pass. This guide does not supply fully implemented rules because product decisions and final schema are pending.

For Logs use `orderBy('occurredAt', descending: true)` with stable document-ID tie-break and a document snapshot cursor. Apply bounded limits; introduce composite indexes for wallet/kind and date-order combinations only as required. Track them in `firestore.indexes.json`, deploy to dev before testing; emulators are not a substitute for staging validation of production index behavior. Use aggregation queries for supported totals, evaluate index/read cost and avoid unnecessary full scans.

## 4. Rules tests and integrity tests

Install `@firebase/rules-unit-testing`, Firebase JS SDK and a chosen test runner in a dedicated test package; lock dependencies. Use `initializeTestEnvironment`, authenticated contexts for two UIDs and unauthenticated context; seed data with `withSecurityRulesDisabled` only in emulator tests. Execute from repository root after adding an actual test script:

```bash
firebase emulators:exec --only auth,firestore --project demo-trackx "npm --prefix rules-tests test"
```

Required cases:

- Unauthenticated read/write and user A access to user B denied; unknown paths denied.
- Valid profile+wallet initialization succeeds once; repeat cannot reset existing balances.
- Valid atomic credit/debit succeeds; independent wallet write, independent entry write, missing or forged receipt, mismatched IDs, duplicate revision, malformed type/extra field, wrong currency, timestamp overwrite all fail.
- Reject two entries sharing one operation receipt and mutations to unrelated wallets/entries in same batch; verify access limits and approved bounds.
- Replay identical operation ID does not duplicate balance; different request with same ID fails. Competing transactions preserve sum; stale edit rejected, note/time edit zero delta, amount/wallet edits correct delta. Check failed writes leave all documents unchanged.
- Test cache vs server read, connection interruption, commit response loss, retries, deletion protection, pagination, account separation after sign-out.

## 5. App Check and IAM

Register approved platform apps in Firebase App Check. For Android use Play Integrity with correct signing/distribution configuration; for iOS use approved App Attest/DeviceCheck strategy. Initialize Flutter App Check before using protected services, following the installed package API. Development debug provider/token only in dev and CI secret store; never enable in production builds. Monitor valid/invalid request metrics before enabling enforcement for Firestore and supported services. Test release-signed builds on real devices before enforcement. App Check supplements Firebase Auth and Rules; it does not prove a user is allowed to access a document.

Use least privilege for console and CI. Prefer short-lived workload identity/ADC for authorized deployments; avoid downloaded long-lived service accounts. Separate deploy identity from runtime identity; review project IDs before every command. Disable unused providers/services. TLS is provided by Firebase SDK; do not bypass certificate checks or store tokens manually.

## 6. Cache, clear data and account deletion

Clear Cache is local only. Firestore persistence can contain sensitive records; review platform encryption and the approved offline threat model. Clear memory caches immediately and carefully coordinate listeners, pending writes, and SDK lifecycle. FlutterFire `terminate()` / `clearPersistence()` have lifecycle constraints; do not promise secure erasure, do not call while active, do not drop pending writes silently, and test actual supported platform behavior. Use an approved restart/reinitialization flow if required. Do not sign out or remove credentials as an incidental effect.

Clear Data scope is pending D07. A remote reset must confirm exactly which records/profile/account are affected, block concurrent mutations, use an idempotent resumable deletion job with bounded batches, verify subcollections and restore a consistent wallet if retaining account. Parent document deletion is not recursive. For arbitrary large data sets or account deletion, a narrowly scoped trusted backend may be required; obtain approval for cost and implementation. Verify caller UID, recent authentication where appropriate, and ensure no arbitrary path accepted. Do not expose recursive CLI deletion as an end-user feature. Auth account deletion is distinct from Firestore deletion; design ordering so partial failures can be recovered. Communicate irreversible effects and any backup retention.

## 7. Cost, deployment and release checklist

Watch reads/writes/deletes, index storage, network and listener reconnect behavior. Prefer bounded queries and cursors; offset queries bill skipped reads. Review current [pricing](https://firebase.google.com/docs/firestore/pricing) for selected region and plan; never promise the free tier is sufficient. Budget alerts notify rather than cap spend. Add alerts and least-privilege quotas where available. Avoid paid Functions until need and plan confirmed. Review backup/restore options, retention and data deletion requirements with owner.

After local tests, deploy only to an explicitly approved project:

```bash
firebase projects:list
firebase deploy --only firestore:rules,firestore:indexes --project <DEV_PROJECT_ID>
# After owner approval, CI, staging smoke test and rollback preparation:
firebase deploy --only firestore:rules,firestore:indexes --project <PROD_PROJECT_ID>
```

Before release: approved D01–D11 as applicable, separate prod config verified, rules/index diff reviewed, emulator tests pass, real-device attestation verified, no dev tokens, access isolation tested, financial mutations verified, privacy and data deletion tested, billing alerts set, and rollback procedure documented. Rolling back code/rules does not roll back data; use compatible schema migrations and verified recovery procedures. No deployment has been executed by this document.

## 8. Official references

- https://firebase.google.com/docs/flutter/setup
- https://firebase.google.com/docs/auth/flutter/anonymous-auth
- https://firebase.google.com/docs/firestore/security/get-started
- https://firebase.google.com/docs/firestore/security/test-rules-emulator
- https://firebase.google.com/docs/rules/emulator-setup
- https://firebase.google.com/docs/firestore/manage-data/transactions
- https://firebase.google.com/docs/firestore/manage-data/enable-offline
- https://firebase.google.com/docs/firestore/query-data/indexing
- https://firebase.google.com/docs/app-check/flutter/default-providers
- https://firebase.google.com/docs/firestore/manage-data/delete-data
- https://firebase.google.com/docs/firestore/solutions/delete-collections
- https://firebase.google.com/docs/firestore/pricing
