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

1. Once cloud setup is authorized, create the approved Firebase project on Spark.
2. Under Build → Firestore Database, create the database in Mumbai with locked access as the starting point.
3. Under Authentication → Sign-in method, enable Email/Password and review the password reset email template. Username and nickname are Firestore profile fields.
4. Register `com.srishanth.trackx.testing` for staging or `com.srishanth.trackx` for Production, with the corresponding approved signing certificate. Supply the matching Android client options to the build script. Keep service-account keys, signing secrets, and debug App Check tokens in approved secure storage.

The [Android release runbook](RELEASE.md) lists the exact client and signing inputs. TrackX initializes Play Integrity before creating the cloud Auth and Firestore repositories.

The app listens to `FirebaseAuth.instance.authStateChanges()` and uses the authenticated UID for Firestore paths. Existing users restore the same account after sign-in. A profile lookup error leads to a retry, while an account with no profile and wallet enters setup. Password reset shows the same confirmation for known and unknown email addresses.

## 3. Version-controlled rules, indexes and emulators

Use `flutter run --dart-define=TRACKX_ENV=emulator` on an Android virtual device (`default-flavor: dev` automatically selects **TrackX Testing**, `com.srishanth.trackx.testing`; plain `flutter run` without overrides starts local `mock` mode). The SDK maps to host loopback through `10.0.2.2`. Auth listens on port 9099 and Firestore on port 8180. The app initializes Firebase with `demo-trackx`, points both SDKs at the emulators, and disables Firestore persistence before feature access. The debug manifest allows cleartext only to the emulator host and device loopback. A USB-connected phone uses the same local demo project through ADB reverse under the **TrackX Testing** (`com.srishanth.trackx.testing`) application ID with `TRACKX_EMULATOR_USB=true`. [Testing & release streams](RELEASE_STREAMS.md) · [USB testing commands](development/functional-android-testing.md)

The debug emulator entry point supports email and password sign-in, account creation, and password reset. Emulator password reset links appear in Auth emulator output. Account creation writes the INR profile and zero wallet atomically. Repeat setup preserves the existing account data.

`firebase.json` and `.firebaserc` select the local emulators and demo project. The rules allow matching owners to get their profile and wallet and to create both in one request. A matching owner may update username and nickname with the server audit timestamp. Each credit, debit, adjustment, or transfer requires exact wallet deltas, the ledger entry, and its immutable receipt in the same write. A transfer must name two different wallets under the same UID. Both its entry and receipt must agree on the source, destination, and amount, and both resulting balances must stay in the existing range. Edits preserve the original creation time and require the current revision. A credit or debit reversal writes the wallet, compensating entry, immutable reversal receipt, and the original entry’s reciprocal link together. Rules require the exact inverse and the observed original revision, and reject changes to an already reversed entry. Admin SDK operations bypass Rules and depend on IAM and application authorization.

### Required production rule behavior (specification, not complete executable rules)

| Document | Read | Mutation constraints |
|---|---|---|
| users/{uid} | authenticated matching UID | approved schema, immutable identity/currency/createdAt, profile-only updates; bootstrap consistency |
| wallets/current | matching UID | only coupled atomic ledger mutation or approved bootstrap; revision +1, lastOperationId and exact cash/digital delta, approved bounds |
| transactions/{entryId} | matching UID | validated enums, integer amount, note length, timestamps, revision, immutable createdAt; paired wallet/receipt validation; deny delete until approved |
| operations/{operationId} | matching UID, as needed | create-only, unique immutable receipt, canonical request fields and matching entry/revision; prevent orphan receipts and replay |
| all other paths | deny | deny |

The checked-in rules use `get()` for prior state and `getAfter()` for the coupled commit. They bind the operation and entry IDs, action, event fields, revision transition, and exact before-and-after values for both wallets. Only transfer documents carry `destination`. The existing query and index definitions still apply, and v1 documents need no rewrite. Review the client upgrade sequence before enabling transfer writes. [Architecture](ARCHITECTURE.md) · [Release runbook](RELEASE.md)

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
- Verify atomic credit, debit, adjustment, and transfer writes. Reject independent writes, missing or forged receipts, replay, stale revisions, same-wallet and cross-account transfers, and arithmetic outside the wallet bounds.
- Reject two entries sharing one operation receipt and mutations to unrelated wallets/entries in same batch; verify access limits and approved bounds.
- Replay with the same operation ID does not duplicate the balance change. Reversals also permit only one compensating entry per original, including under concurrent edits or reversal attempts. Competing transactions preserve sum; stale edit rejected, note/time edit zero delta, amount/wallet edits correct delta. Check failed writes leave all documents unchanged.
- Test cache vs server read, connection interruption, commit response loss, retries, deletion protection, pagination, account separation after sign-out.

## 5. App Check and IAM

The Android cloud entry point initializes Play Integrity before creating the Auth and Firestore repositories. Build options, staged attestation checks, and rollout approvals are documented in the [Android release runbook](RELEASE.md).

Register approved platform apps in Firebase App Check. For Android use Play Integrity with correct signing/distribution configuration; for iOS use approved App Attest/DeviceCheck strategy. Initialize Flutter App Check before using protected services, following the installed package API. Development debug provider/token only in dev and CI secret store; never enable in production builds. Monitor valid/invalid request metrics before enabling enforcement for Firestore and supported services. Test release-signed builds on real devices before enforcement. App Check supplements Firebase Auth and Rules; it does not prove a user is allowed to access a document.

Use least privilege for console and CI. Prefer short-lived workload identity/ADC for authorized deployments; avoid downloaded long-lived service accounts. Separate deploy identity from runtime identity; review project IDs before every command. Disable unused providers/services. TLS is provided by Firebase SDK; do not bypass certificate checks or store tokens manually.

## 6. Cache, clear data and account deletion

Clear Cache discards temporary report and history views in memory. Firestore persistence is disabled and the app refreshes visible data from the server. The current sign-in and any unconfirmed retry remain available.

Clear Data requires confirmation, clears temporary app state, and signs out of Firebase Auth on the device. The cloud account, wallet, and ledger remain available on sign-in. Account deletion and cloud erasure require a separate approved operational process.

### Delete one user account and its Firestore records

[flush_database.py](../scripts/flush_database.py) also supports erasing a single account (`--user-email <email>` or `--uid <uid>`) in staging or (when paired with `--allow-production-user` and explicit confirmation) in `trackx-23`. It deletes `users/{uid}` and all nested wallet, transaction, and operation documents, verifies the subtree is empty, and then removes the Firebase Authentication account. Running `flush_database.py` without `--user-email` / `--uid` still refuses `trackx-23`.

```powershell
python -m pip install 'firebase-admin>=7,<8'
$env:GOOGLE_CLOUD_PROJECT = 'trackx-23'
gcloud auth application-default login --project trackx-23
python scripts/flush_database.py --project trackx-23 --user-email <email> --allow-production-user
```

### Clear all documents from TrackX staging

Use [flush_database.py](../scripts/flush_database.py) without `--user-email` / `--uid` only for an approved staging reset. Set `TRACKX_STAGING_PROJECT_ID` to your separately approved staging project. The script rejects the live project `trackx-23`. It deletes every document in the selected staging project’s `(default)` Firestore database, including nested data below already-deleted parent documents. It preserves Firebase Authentication accounts, Rules, indexes, and project settings. The Firestore profiles, balances, transactions, and receipts are deleted. Existing users can still sign in and may be asked to set up a new profile and empty wallets.

1. Verify the project ID and database in Firebase Console. Stop all apps and jobs that write to that database for the duration of the reset. Proceed only if the records can be permanently discarded.
2. Open an interactive PowerShell window at the TrackX repository root. Use Python 3.11 or newer with the Google Cloud CLI installed. Sign in for Application Default Credentials using an authorized Google account with Firestore document list, read and delete access. The standard `roles/datastore.user` role supplies data access. User ADC may also require the Service Usage Consumer role on the quota project. Firebase CLI sign-in does not supply ADC. [Firestore authentication](https://docs.cloud.google.com/firestore/native/docs/authentication) · [Firestore IAM](https://docs.cloud.google.com/iam/docs/roles-permissions/firestore) · [ADC troubleshooting](https://docs.cloud.google.com/docs/authentication/troubleshoot-adc)

   ```powershell
   python -m pip install 'firebase-admin>=7,<8'
   # Replace this value with your approved staging Project ID.
   $env:TRACKX_STAGING_PROJECT_ID = 'your-staging-project-id'
   $env:GOOGLE_CLOUD_PROJECT = $env:TRACKX_STAGING_PROJECT_ID
   gcloud auth application-default login --project $env:TRACKX_STAGING_PROJECT_ID
   python scripts/flush_database.py
   ```

3. Check the printed project and database. Type the exact `DELETE <staging-project-id> (default)` phrase shown to confirm, or enter anything else to cancel. The script validates the SDK-resolved project independently of the local `demo-trackx` CLI alias. Close any shell using `FIRESTORE_EMULATOR_HOST` before running this cloud tool. If `FIREBASE_CONFIG` specifies a different project, use a clean shell and repeat the setup. Keep credentials outside the repository and prefer ADC with short-lived credentials.
4. Wait for `Verification: database is empty.` The script counts acknowledged deletions and verifies with a fresh scan. Quota, access, concurrent changes, or network errors may leave a partial reset. Review the printed error category and keep writers stopped before retrying. Rerunning requires a new confirmation. An unacknowledged batch may have committed.

The script uses standard Firestore reads and batched document deletes on Spark. The free quota can limit how much data can be cleared in one run. It does not use managed bulk deletion, managed exports, or changes to billing. [Firestore document deletion](https://firebase.google.com/docs/firestore/manage-data/delete-data) · [Firestore quotas](https://firebase.google.com/docs/firestore/quotas)

## 7. Cost, deployment and release checklist

Watch reads/writes/deletes, index storage, network and listener reconnect behavior. Prefer bounded queries and cursors; offset queries bill skipped reads. Review current [pricing](https://firebase.google.com/docs/firestore/pricing) for selected region and plan; never promise the free tier is sufficient. Budget alerts notify rather than cap spend. Add alerts and least-privilege quotas where available. Avoid paid Functions until need and plan confirmed. Review backup/restore options, retention and data deletion requirements with owner.

After local tests, deploy only to an explicitly approved project:

```bash
firebase projects:list
firebase deploy --only firestore:rules,firestore:indexes --project <DEV_PROJECT_ID>
# After owner approval, CI, staging smoke test and rollback preparation:
firebase deploy --only firestore:rules,firestore:indexes --project <PROD_PROJECT_ID>
```

Before release: approved D01–D11 and D-E2EE-01–06 as applicable, separate prod config verified, rules/index diff reviewed (including `categories`, optional category fields on `transactions`/`operations`/`reminders`, `accountMeta/deletion` lock rules, and E2EE `v3` / `encryption/*` / `devices/*` rules in [firestore.rules](../firestore.rules) — see [ENCRYPTED_FIRESTORE_SCHEMA.md](ENCRYPTED_FIRESTORE_SCHEMA.md) & [E2EE_ROLLOUT_PLAN.md](E2EE_ROLLOUT_PLAN.md)), emulator tests pass, real-device attestation verified, no dev tokens, access isolation tested, financial mutations verified, privacy and data deletion tested, billing alerts set, and rollback procedure documented. Rolling back code/rules does not roll back data; use compatible schema migrations and verified recovery procedures. No deployment has been executed by this document.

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
