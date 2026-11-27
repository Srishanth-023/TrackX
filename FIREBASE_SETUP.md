# TrackX — Firebase and Cloud Firestore Setup

**Status** TrackX runs locally using the `demo-trackx` Firebase configuration. The owner approved Android only and Mumbai (`asia-south1`) on Spark. See [ARCHITECTURE.md](ARCHITECTURE.md) for the decision log and transaction contract.

## 1. Environments and prerequisites

The local toolchain uses Flutter 3.47.8 with Dart 3.13.7, Android SDK 36, Node.js 24.18.0, and JDK 21. The rules test package pins Firebase CLI 15.36.0. Install its dependencies before starting the emulators.

```bash
npm --prefix rules-tests ci --ignore-scripts
npm --prefix rules-tests run emulators
```

The emulators run without a Firebase account. Use the separately approved dev and production projects for cloud deployment. Spark permits one free-tier Firestore database per project. Firestore Standard edition remains the proposed starting point. Review the free quotas and the limits for the eventual sign-in provider before provisioning. [Firestore locations](https://firebase.google.com/docs/firestore/locations) and [Firestore quotas and pricing](https://firebase.google.com/docs/firestore/pricing).

## 2. Console and Flutter setup

1. Once cloud setup is authorized, create the approved dev project on Spark. TrackX's in-app charts use Firestore data.
2. Under Build → Firestore Database, create the database in the approved location, in production/locked mode (not open test mode).
3. Under Authentication → Sign-in method, enable Email/Password. Review the password reset email template before release. Username and nickname are Firestore profile fields.
4. From the Flutter app root, configure the approved Android app using the owner's application ID. Add Firebase packages when their features are implemented.

```bash
dart pub global activate flutterfire_cli
flutterfire configure --project=<DEV_PROJECT_ID> --platforms=android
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

The app listens to `FirebaseAuth.instance.authStateChanges()` and uses the authenticated UID for Firestore paths. Existing users restore the same account after sign-in. A profile lookup error leads to a retry, while an account with no profile and wallet enters setup. Password reset shows the same confirmation for known and unknown email addresses.

## 3. Version-controlled rules, indexes and emulators

Use `flutter run --dart-define=TRACKX_ENV=emulator` on an Android virtual device. The SDK maps to host loopback through `10.0.2.2`. Auth listens on port 9099 and Firestore on port 8180. The app initializes Firebase with `demo-trackx`, points both SDKs at the emulators, and disables Firestore persistence before feature access. Cleartext to the emulator host is allowed in the Android debug manifest.

The debug emulator entry point supports email and password sign-in, account creation, and password reset. Emulator password reset links appear in Auth emulator output. Account creation writes the INR profile and zero wallet atomically. Repeat setup preserves the existing account data.

`firebase.json` and `.firebaserc` select the local emulators and demo project. The rules allow matching owners to get their profile and wallet and to create both in one request. Credits, debits, and balance adjustments require a matching wallet delta, ledger entry, and immutable operation receipt in the same write. Edits preserve the original server creation time, require the current entry revision, and bind the exact change to both wallets. All other operations fall through to the default denial. Queries must match the path permissions and constraints. Admin SDK operations bypass Rules and depend on IAM and application authorization.

### Required production rule behavior (specification, not complete executable rules)

| Document | Read | Mutation constraints |
|---|---|---|
| users/{uid} | authenticated matching UID | approved schema, immutable identity/currency/createdAt, profile-only updates; bootstrap consistency |
| wallets/current | matching UID | only coupled atomic ledger mutation or approved bootstrap; revision +1, lastOperationId and exact cash/digital delta, approved bounds |
| transactions/{entryId} | matching UID | validated enums, integer amount, note length, timestamps, revision, immutable createdAt; paired wallet/receipt validation; deny delete until approved |
| operations/{operationId} | matching UID, as needed | create-only, unique immutable receipt, canonical request fields and matching entry/revision; prevent orphan receipts and replay |
| all other paths | deny | deny |

Use `request.resource.data.keys().hasOnly(...)` and required keys, type checks (`is int`, `is string`, `is timestamp`), `diff().affectedKeys()` for immutable fields, `request.time` for server timestamps, `get()` for prior state and `getAfter()` for coupled post-state. For each ledger/receipt/wallet rule require all expected participants and exact before/after transitions; prevent a valid-looking receipt from authorizing unrelated writes. Verify operation ID binding, entry ID binding, action, old/new contribution, revision, and both wallets, not just total. For create distinguish missing old document from existing; for updates account for wallet switch. Ensure bootstrap writes cannot reset an existing ledger. Respect Firestore rule document-access limits (including per-operation limits in atomic requests). If rules cannot safely prove invariants, deny client mutations and ask to implement a minimal callable backend with transactions. Do not release until adversarial tests pass. This guide does not supply fully implemented rules because product decisions and final schema are pending.

The ledger reader sorts by `occurredAt` and document ID, both descending, with a cursor containing the last occurrence instant and document ID. Rules require a matching UID and a limit of at most 100 for a ledger query. Analytics further narrows the query to its selected period. Track additional indexes in `firestore.indexes.json` when new query shapes require them and verify them on staging.

## 4. Rules tests and integrity tests

The rules tests use Node's built-in runner and the Firebase rules testing SDK against the loaded `firestore.rules`. They cover valid bootstrap, malformed and partial writes, and access across UIDs. Run them from the repository root:

```bash
npm --prefix rules-tests run test:emulator
```

For the Android startup check, run `npm --prefix rules-tests run emulators` in one terminal. With an Android virtual device running, use a second terminal to verify Firebase initialization and an actual server read denied by the local Rules:

```bash
flutter test integration_test/firebase_emulator_test.dart -d <ANDROID_DEVICE_ID> --dart-define=TRACKX_ENV=emulator
```

The rules test package pins the patched gRPC dependency used by the Firebase JavaScript test client. Revisit the override when the upstream Firestore package updates its dependency. [gRPC advisory](https://github.com/grpc/grpc-node/security/advisories/GHSA-m9gg-hp2v-232j) and [gRPC patch versions](https://github.com/grpc/grpc-node/security/advisories/GHSA-f596-whhp-79r4).

Extend the suite as each phase enables the relevant behavior:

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
