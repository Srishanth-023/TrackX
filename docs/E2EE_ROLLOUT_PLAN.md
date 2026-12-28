# TrackX — E2EE Safe Rollout & Release Plan

**Branch:** `feature/end-to-end-encryption`  
**Protected Branches Untouched:** `main`, `dev`, `feature/ios-platform-support`

> [!IMPORTANT]
> No production Firestore Security Rules deployment, Google Play Store release, or mandatory user migration should run without explicit owner approval after independent security review of this branch.

---

## 1. Existing Production Compatibility (`main`)

- `main` (`schemaVersion: 1` / `2` plaintext documents) continues operating against production `trackx-23` until owner-approved rules updates are staged and promoted.
- All development work on `feature/end-to-end-encryption` preserves TrackX's dual-schema `firestore.rules` design (`v1`/`v2` legacy coexistence alongside `v3` E2EE) during transition so existing production clients are not broken prematurely when rules roll out.

---

## 2. Staged Rollout Sequence

| Stage | Target Environment | Gate / Actions | Approval Required |
|---|---|---|---|
| **1. Dev & Emulator Verification** | Local (`mock` + Firebase Emulator `demo-trackx` + AVD) | Complete unit, widget, Security Rules (`rules-tests`), canary zero-knowledge inspection, migration, and device E2E tests on `feature/end-to-end-encryption`. | Complete locally |
| **2. Merge to `dev` Testing Stream** | Branch `dev` | Fast-forward/merge `feature/end-to-end-encryption` into `dev`; build signed `Testing` (`staging`) APK via `trackx-build.ps1`. | Owner merge approval |
| **3. Staging & Synthetic Migration Drill** | Isolated Firebase staging project (never `trackx-23`) | Run synthetic multi-device onboarding, `v1/v2 -> v3` batched migration, interrupted migration resume, revocation + `keyVersion` rotation, and keyless account deletion under Spark quotas. | Owner staging approval |
| **4. Independent Cryptographic & Rules Audit** | `feature/end-to-end-encryption` / `dev` | External review of `e2ee_crypto.dart`, `TrackXE2eeKeyStore.kt`, `e2ee_migration.dart`, and `firestore.rules` anti-downgrade / atomic invariants. | Owner sign-off |
| **5. Production Rules & App Release Preparation** | `trackx-23` (`firestore.rules` + `firestore.indexes.json`) & `main` | Deploy updated `firestore.rules` + `firestore.indexes.json` **before** releasing the E2EE-capable Production APK so the server enforces `v3` + migration-lock invariants before any client creates a `v3` account. | **Explicit Owner Production Approval** |
| **6. Minimum-Version Advisory & Automatic New-Account E2EE** | Production APK (`com.srishanth.trackx`) | New registrations automatically initialize `schemaVersion: 3` transparently without onboarding friction. Legacy users stay safely on `v1`/`v2` until they verify an independent recovery backup via the Home/Data Protection prompt, avoiding unrecoverable premature migration. | **Explicit Owner Release Approval** |
| **7. Closed Beta Opt-In Migration** | Invited testers on Production APK | Testers trigger **Settings → Security → End-to-End Encryption → Encrypt my account**, run `E2eeMigrationCoordinator`, verify zero plaintext fields remain in Firebase Console, and confirm cross-device Recovery Key restore. | Owner beta cohort |
| **8. Broad Opt-In Migration & Legacy Retirement** | All Production users | Monitor quota/failure telemetry (crash/status only—never financial payloads or keys). Once legacy APK adoption is retired via `production-build-floor.json` / Play Store update enforcement, schedule mandatory E2EE migration and deprecate legacy plaintext create/update rules in a later version. | **Explicit Owner Policy Approval** |

---

## 3. Rollback & Contingency Rules

- **Before encryption activation (`v1`/`v2` accounts):** Standard APK rollback remains compatible because untouched accounts stay plaintext `v1`/`v2`.
- **After encryption activation (`v3` or locked migration):**
  - **NEVER** roll back by converting encrypted `v3` records back into plaintext in Firestore.
  - Only E2EE-capable builds (`>=` the first E2EE production version code) are safe after an account locks or activates `v3`.
  - Any older legacy APK trying to write `v1`/`v2` documents to a `migrating` or `active` (`v3`) account is rejected server-side by `firestore.rules` (`isMigrationLocked(uid)` and `schemaVersion == 3` checks).
- **Emergency pause switch during beta:** Defer opt-in migration prompts in client config / update floor without changing `v3` server enforcement for already-migrated users.
