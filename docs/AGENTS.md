# TrackX — Agent Instructions

## 1. Governing rule: ASK, DON'T ASSUME

Read this file, [ARCHITECTURE.md](ARCHITECTURE.md), [FIREBASE_SETUP.md](FIREBASE_SETUP.md) and [STANDARDS.md](STANDARDS.md) before changing code. The owner is the product decision authority. Confirmed requirements override proposals. The architecture decision table (D01–D11) is the source of unresolved product choices. Never convert a proposal into a requirement without approval. Ask targeted questions before implementing affected behavior; offer concise options, recommendation and tradeoff. Record answers in the architecture/decision log; proceed with independent safe tasks while blocked. Do not repeatedly ask already answered questions. No fabricated test results, version claims or approvals.

## 2. Scope and engineering contract

- TrackX is a manual personal INR expense tracker with Flutter, Material 3, fl_chart, Firebase Authentication and confirmed Cloud Firestore. Never introduce Realtime Database.
- Preserve the approved user flow, original splash/logo (owner supplies asset), username/nickname onboarding, Home with Cash/Digital and Credit left/Debit right, interactive analytics, Logs and Settings.
- Username/nickname are not authentication credentials. UID is the ownership boundary. Never deploy insecure onboarding or generate a new identity on a transient failure.
- Use integer paise, server audit timestamps, editable occurrence timestamps, deterministic transaction IDs/receipts, exact ledger delta, atomic transactions and tested Security Rules. No arbitrary balance overwrite or separate ledger/wallet writes. No offline financial writes unless approved.
- Respect UI/data boundaries; avoid unnecessary frameworks, microservices, paid services or invented features. Use source-controlled rules and indexes, and emulator tests. Do not add a backend except for an identified security/operational need and approval.
- Do not log sensitive details, secrets or notes. No service credentials in app/repo. Do not deploy to production, delete data, rotate keys, modify billing, push commits or merge branches without owner authorization when not already expressly requested.

## 3. Git and phased delivery

Permanent branches `main` (stable production-ready code) and `dev` (Testing stream integration). All feature, fix, and testing work occurs outside `main` on temporary `feature/<name>`, `fix/<issue>`, `hotfix/<issue>`, `release/<version>`, or phase branches. Promote verified changes from `dev` to `main` only after full QA gates and explicit owner approval; merge production hotfixes back into `dev` immediately to prevent divergence. Do not force push or rewrite shared history. Suggested conventional commits: `feat`, `fix`, `test`, `docs`, `refactor`, `chore`.

See [RELEASE_STREAMS.md](RELEASE_STREAMS.md) for flavor separation (`testing` vs `production`), independent version tracking, archive manifests, and build automation:

- **Default Development Flow:** Plain `flutter run` automatically launches **TrackX Testing** (`dev` flavor via `default-flavor: dev` in `pubspec.yaml`, package `com.srishanth.trackx.testing`) in interactive local `mock` mode with hot reload and DevTools preserved. Pass `--dart-define=TRACKX_ENV=emulator` to target the local Firebase Emulators instead.
- **Android Releases:** Run `.\scripts\trackx-build.ps1` from the repository root to build **TrackX Production** by default (`com.srishanth.trackx`), enforce signing + production Firebase configuration, prompt cleanly for `MAJOR.MINOR.PATCH` version with monotonic build numbers, verify the APK, and archive artifacts locally under git-ignored `/releases/production/v<ver>/build-<num>/`. Select Testing with `-Environment mock`, `-Environment emulator`, or `-Environment staging`.

| Phase / branch | Deliverables | Acceptance gate |
|---|---|---|
| 01 `phase/01-foundation` | Flutter scaffold, theme, DI, routing skeleton, env config, CI, emulator, fake repositories | Builds on approved targets; default-deny rules, no secrets; D02/D11 resolved |
| 02 `phase/02-onboarding` | Logo motion, auth state, landing, profile and wallet bootstrap | Idempotent onboarding; retry/restart; account recovery disclosure; D01 and initialization decisions resolved |
| 03 `phase/03-home-ledger` | Home balances, Credit/Debit, direct balance edit, atomic persistence, validation | Invariant, concurrency, replay and adversarial rules tests; D03/D04/D05/D09 resolved |
| 04 `phase/04-analytics` | General plus daily/weekly/monthly/yearly, charts, accessibility | Exact aggregation and boundary tests; D06 and any categories decision resolved |
| 05 `phase/05-logs` | Paginated logs, editable details, conflict handling | Stable cursor, edit correctness, privacy; D08 resolved before enabling deletion/history behavior |
| 06 `phase/06-settings` | General, Clear Cache, Clear Data | Verified non-destructive cache clearing, owner-approved remote deletion semantics; D07 resolved |
| 07 `phase/07-hardening-release` | Performance, accessibility, rules review, app check, deployment and release | Full CI, staging smoke test, owner signoff, rollback/recovery plan |

Example branch creation after confirming clean state:

```bash
git switch dev
git pull --ff-only origin dev   # only if remote exists and fetch is authorized
git switch -c phase/01-foundation
```

Before each phase: summarize scope, prerequisites, open decisions, files expected to change, test plan. During phase: implement small reviewable changes and run relevant checks. After phase: report actual changed paths, command results, known gaps, screenshots if applicable, risks and next step. Do not start next phase without owner approval of current phase; merge only after authorization.

## 4. Definition of done

- Keep Production package identity, signing certificate and monotonic Android build codes compatible with published APKs. Update the verified release floor only from inspected artifacts. Verify the public manifest against the corresponding APK and archive metadata. See [updates](UPDATE_SYSTEM.md) and [upgrade compatibility](UPGRADE_COMPATIBILITY.md).
- Preserve account-scoped stale-state labels, bounded Firestore reads and receipt reconciliation across quota failures. Never retry an uncertain ledger write with a new operation ID. See [Spark handling](FIREBASE_QUOTA_HANDLING.md) and [maintenance](MAINTENANCE_GUIDE.md).

- Acceptance criteria met, no unrelated changes, no undocumented assumptions.
- `dart format --output=none --set-exit-if-changed .`, `flutter analyze`, `flutter test` pass; platform builds and integration tests as applicable.
- Firestore Rules tests prove unauthorized and malformed writes fail, atomic valid operations pass, independent balance write fails; test retries, conflicts and duplicate submission.
- Accessibility and error/loading/empty states verified; no secrets, unbounded queries, debug shortcuts or unsafe release configurations.
- Update all affected Markdown documents and indexes/rules together. Include migration and rollback implications for data changes. Report any skipped test explicitly and never claim pass without execution.

## 5. Dependency policy

Prefer Flutter/Dart built-ins. Evaluate maintenance, license, platform support, compatibility, permissions and build size before adding dependencies. Keep pubspec.lock committed for this application. Use pinned compatible SDK and CI tooling, not unverified latest version claims. For significant changes present alternatives before selecting. No destructive shell commands, broad filesystem changes or production Firebase commands without explicit scope approval.
