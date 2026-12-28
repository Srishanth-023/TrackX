# TrackX — E2EE Safe Rollout & Production Deployment Plan (`trackx-23`)

**Branch:** `dev` (merged `feature/end-to-end-encryption` `22ac9d7` and `feature/transparent-e2ee` `c967cb1`)  
**Protected Branches:** `main` (held until owner approval), `feature/ios-platform-support` (untouched), `play-release` (untouched)

> [!IMPORTANT]
> **Owner Approval Gate:** Do **not** deploy Rules/indexes to production `trackx-23`, run production migrations, or publish a Google Play Store release without explicit owner approval after reviewing the verification and security audit state.

---

## 1. Staging & Compatibility Verification Status

| Target Environment | Status | What Was Verified |
|---|---|---|
| **Local Isolated Staging Emulators (`demo-trackx`)** | **Verified** | `33 / 33` Firestore Security Rules tests (`npm --prefix rules-tests run test:emulator`) + `firebase_emulator_test.dart` (`2/2`) + `e2ee_emulator_e2e_test.dart` (`1/1`) on `Pixel_10` AVD: verified `v1`/`v2` coexistence (lazy `v1 -> v2` multi-wallet, debts, reminders), `v3` auto-init, `passphraseKdf`/`passphraseSlots` rules, `v2 -> v3` migration + balance reconciliation, revocation/key rotation, anti-downgrade, and keyless deletion. |
| **Dedicated Cloud Staging Project (`TRACKX_STAGING_PROJECT_ID`)** | **Not Provisioned** | `firebase projects:list` shows only `trackx-23`, `modellabdemo1`, and `staffattendancesystem-98835`. No dedicated cloud staging Firebase project exists on the account yet. Once provisioned, deploy `firestore.rules` + `firestore.indexes.json` to that staging project first and smoke-test a `staging`-flavored build before touching `trackx-23`. |

---

## 2. Observed Diff Between Live `trackx-23` and `dev`

Read-only inspection of live `trackx-23` (`firebase firestore:indexes --project trackx-23`) vs `dev`:

- **Currently live on `trackx-23`:**
  1. `debtRepayments`: `debtId ASC, occurredAt DESC, __name__ DESC`
  2. `reminderOccurrences`: `reminderId ASC, scheduledAt DESC, __name__ DESC`
- **Additional composite indexes required by `dev` (`firestore.indexes.json`):**
  3. `debtRepayments`: `debtId ASC, occurredYm DESC` (used by encrypted E2EE debt-repayment queries)
  4. `reminderOccurrences`: `reminderId ASC, createdAt DESC` (used by encrypted E2EE occurrence queries)
- **Rules compatibility (`firestore.rules`):** Dual-schema Rules preserve existing `v1`/`v2` production clients (`0.1.1+1` on Play Store) while adding `v3` E2EE, `encryption/keyEnvelope` (`slots`, `passphraseKdf`, `passphraseSlots`), `encryption/migration` lock, `devices/*`, categories, and account-deletion locks.

---

## 3. Exact Production Firebase Deployment Sequence for `trackx-23`

Execute **only after explicit owner approval** and strictly **before** shipping any E2EE-capable APK/AAB to production users:

```powershell
# 1. Verify authenticated CLI & target project (read-only)
.\rules-tests\node_modules\.bin\firebase.cmd projects:list

# 2. Record pre-deployment snapshot of live trackx-23 indexes & download/note current Rules revision in Firebase Console
.\rules-tests\node_modules\.bin\firebase.cmd firestore:indexes --project trackx-23 > .\.trackx-tooling\trackx-23-predeploy-indexes.json

# 3. Ensure rules emulator suite passes locally on exact commit being deployed
npm --prefix rules-tests run test:emulator

# 4. Deploy Firestore indexes FIRST, wait for READY, then deploy Firestore Rules (or combined deploy on same validated commit)
.\rules-tests\node_modules\.bin\firebase.cmd deploy --only firestore:indexes --project trackx-23
# Verify all 4 composite indexes finish building cleanly in Firebase Console / CLI:
.\rules-tests\node_modules\.bin\firebase.cmd firestore:indexes --project trackx-23

.\rules-tests\node_modules\.bin\firebase.cmd deploy --only firestore:rules --project trackx-23
```

### Post-Deploy Verification (Before Broad User Release)
1. Confirm **all 4 composite indexes** appear cleanly in `firebase firestore:indexes --project trackx-23` (`debtRepayments` ×2, `reminderOccurrences` ×2).
2. Confirm an existing `v1`/`v2` legacy client (`0.1.1+1`) continues reading & writing without regression.
3. With an approved production-signed test account on a physical Play-certified device, verify Play Integrity App Check + `v3` auto-init + inline Recovery Key / Kit PDF + optional `Argon2id` passphrase + opt-in `v2 -> v3` migration + new-device restore + keyless account deletion.

---

## 4. Staged Rollout & Rollback Limitations

| Stage | Target | Gate |
|---|---|---|
| **1. Dev & Emulator Verification** | `dev` + `demo-trackx` | **Completed** (`208/208` Flutter, `33/33` Rules, `10/10` AVD integration, `0/62` Pub advisories, CI pinned `3.47.8`). |
| **2. Hosted CI (`origin/dev`)** | GitHub Actions `ci.yml` | Verify green run on `origin/dev`. |
| **3. Optional Cloud Staging & External Audit** | Approved staging project / external auditor | Provision `TRACKX_STAGING_PROJECT_ID` for cloud staging test; obtain external review sign-off. |
| **4. Production Firebase (`trackx-23`)** | Rules & Indexes deploy | **Explicit Owner Approval Required.** Deploy before `main` APK/AAB release. |
| **5. `main` Merge & Play Closed/Open Rollout** | `main` -> Play Console | Promote only after stages 1–4 pass; roll out with staged opt-in legacy migration first. |

### Rollback Limitations (Critical)
- **Before an account activates `v3` or starts `migration`:** Older `v1`/`v2` APKs remain compatible, and `firestore.rules` can be rolled back to the prior Console revision without affecting plaintext accounts.
- **After an account starts `migration` or activates `schemaVersion: 3`:**
  - **NEVER** roll back by converting encrypted `v3` documents back into plaintext in Firestore.
  - Rolling back `firestore.rules` to pre-E2EE production rules would **lock out** every `v3` user because pre-E2EE rules reject `schemaVersion: 3` and unknown collections (`encryption/*`, `devices/*`).
  - Forward recovery only: keep `v3`-aware Rules live on `trackx-23` and ship a hotfix APK (`>=` first E2EE `versionCode`) respecting `schemaVersion: 3`.
- **Composite indexes (`firestore.indexes.json`):** Adding the two new `occurredYm` / `createdAt` indexes is additive and non-breaking for existing `v1`/`v2` clients (`0.1.1+1`).
