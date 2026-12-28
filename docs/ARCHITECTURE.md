# TrackX — Application Architecture

**Status** Phases 01–06 and the Phase 07 local release candidate have passed local verification. Signed staging validation and production signoff remain pending. Cloud Firestore is confirmed.

## 1. Product scope

TrackX is a personal mobile expense tracker, not a banking or payment application. It records manually entered money movements, current balances and graphical spending analysis. Currency is INR, formatted to two decimal places. The application should be elegant, responsive, secure and maintainable without unnecessary infrastructure.

| Layer | Technology |
|---|---|
| Mobile | Flutter / Dart, Material 3 |
| Charts | fl_chart |
| Database | Cloud Firestore (not Realtime Database) |
| Identity | Firebase Authentication with email and password and email-based password reset |
| App attestation | Firebase App Check |
| Proposed state / DI | provider, ChangeNotifier ViewModels |
| Proposed navigation | go_router, persistent bottom navigation |
| Formatting | intl; timezone support after reporting policy approval |
| Testing | flutter_test, integration_test, Firebase Emulator Suite |

Use compatible stable versions at implementation time; commit the application lockfile. Avoid additional services unless justified. No bank integration, automatic SMS scraping, payment execution, category management, custom backend or ML is in scope by default. Cloud Functions may be justified for privileged deletion or integrity operations if client Security Rules cannot safely express them.

## 2. User flow

```mermaid
flowchart TD
  A[Launch / original logo animation] --> B[Initialize Firebase and restore Auth state]
  B --> C{Authenticated profile complete?}
  C -->|No| D[Landing: username and nickname]
  D --> E[Approved authentication flow]
  E --> F[Idempotent profile and wallet initialization]
  F --> G[Home]
  C -->|Yes| G
  G --> H[Credit, Debit or Transfer sheet]
  H --> I[Validate amount, wallet and note]
  I --> J[Atomic Firestore transaction]
  J -->|Committed| G
  J -->|Error| K[Show error and retry safely]
  K --> H
  G <--> L[Analytics]
  G <--> M[Logs]
  G <--> N[Settings]
  M --> O[Transaction details and edit]
  O --> J
  G --> P[Edit cash or digital balance]
  P --> J
```

### Startup

The native launch window and Flutter reveal share the `#F5F5F7` background. Flutter waits for its first rasterized frame and the Android 12+ splash handoff. Two tracks approach from opposite directions and resolve into the horizontal and rising strokes of the supplied mark. The 1.12-second sequence fades into the resolved route or a quiet, stationary-brand progress view. Environment initialization and appearance loading overlap. Authentication restores its session before routing, and the profile and pending-transaction checks finish before Home. The reveal plays once per cold launch, skips under reduced motion, and does not replay after retry or resume.

### Page 0 — Landing

Username and nickname are profile fields. Trim them and require one line of up to 40 characters. New users enter both names, their email, and a password. Returning users sign in with email and password. Password reset uses the account’s email address. If profile initialization fails after Auth succeeds, retry under the existing UID. Startup distinguishes a missing profile from a connectivity failure.

### Page 1 — Home

Home shows the nickname, total available, and separate Cash and Digital cards with edit actions. Credit (left) and Debit (right) stay above bottom navigation. A compact outlined Transfer action sits below the wallet cards. Its sheet selects two distinct wallets, previews both balances and the unchanged total, and accepts a decimal INR amount and optional note. Wallet balance changes through the wallet edit action are signed adjustments. Show success after confirmation and retry an uncertain submission with the original operation ID. Credits and debits offer Undo in a four-second feedback notice, with reversal still available from Logs. Home defaults to hidden amounts and stores explicit visibility choices per device account scope. Undo targets the saved entry ID and revision.

### Page 2 — Analytics

General reports cover the selected 30 calendar days and show the current wallet balance separately. Daily, Weekly, Monthly, and Yearly reports use hours, days, days, and months respectively. Each view shows its coverage in Asia/Kolkata and includes a table of numeric interval totals alongside the chart.

The client reads ledger pages of at most 100 entries within the selected half-open UTC window and aggregates up to 5,000 entries in integer paise. Larger periods prompt for a shorter selection. The feature uses `fl_chart` 1.3.1 for graphs and `timezone` 0.11.2 for the IANA reporting calendar. [fl_chart](https://pub.dev/packages/fl_chart/versions/1.3.1) and [timezone](https://pub.dev/packages/timezone/versions/0.11.2).

Default General / Cash-flow & balance overview. Provide interactive Daily, Weekly, Monthly, Yearly selectors, with date navigation, tooltips, accessible chart descriptions and numeric alternatives. Proposed chart mapping:

| View | Suggested breakdown |
|---|---|
| General | Current balance, cash/digital, all-time totals or explicitly labeled selected coverage; trend |
| Daily | Hourly credits/debits |
| Weekly | Daily credit/debit grouped bars |
| Monthly | Daily or weekly buckets |
| Yearly | Monthly buckets |

Display credits, debits, net flow (credits minus debits), cash/digital spending split, and trend. Adjustments and transfers are separate from external cash flow. Exclude both sides of a reversal from cash-flow totals, activity counts, and the reported balance trend, including when their occurrence dates fall in different Asia/Kolkata periods. The current wallet balance still reflects the actual committed ledger. Transfers affect the current wallet distribution and have a secondary count in the selected period. Use line or grouped bar charts and reserve donuts for nonnegative parts of a whole. Empty periods show zero with explanatory text. Unavailable data has its own state. Use exact integer paise for calculations and convert to double at the chart boundary. Queries are bounded. Use half-open UTC ranges derived from Asia/Kolkata and Monday-start weeks, and re-bucket after occurrence edits.

### Page 3 — Logs

Newest-first history pages use an occurrence-time and document-ID cursor. Transfers appear once, with a neutral amount and both wallets. The Transfer type filter isolates them, and a wallet filter matches either side. Credit and debit edits support amount, wallet, note, and occurrence. On 29 November 2026 the owner approved editing transfer amount, direction, note, and date. Edits use Asia/Kolkata, reject future occurrences, retain the original server creation time, and check revision before saving. The ledger keeps all entries and immutable operation receipts. Confirm a credit or debit reversal from Logs with a server-balance preview. Reversed entries and their compensating records show reciprocal references. They are read-only.

### Page 4 — Settings

Settings show the editable profile, appearance, currency, and reporting time zone. The sign-in screen links to the bundled open-source licenses. Testing diagnostics retain the installed version and environment. Clear Cache releases temporary in-app views and refreshes data when it is needed. After confirmation, Clear Data clears device-only state and signs out. The cloud account and ledger are available at the next sign-in. Unconfirmed transaction retries remain available while clearing the display cache and must be resolved before signing out.

## 3. Design system (delegated design proposal)

Material 3 ColorScheme from seed `#4946B8`; neutral light surface `#F8F9FC`, dark surface `#14151B`. Semantic credit `#147D58`, debit `#B42335`, neutral digital accent `#4164AA`; derive accessible dark variants and verify actual contrast. Use semantic tokens, not hardcoded page colors. Inter Variable, bundled with license (system fallback supports rupee glyph); tabular figures for monetary amounts. Suggested scale: 32–36sp balance, 22sp headings, 16sp body, 12–14sp metadata; support larger system text. Spacing 4/8/12/16/24/32dp, 16dp page gutters, 16dp card radius. 48dp touch targets; avoid color-only distinctions. Use consistent Material dialogs, NavigationBar and restrained motion. Test small phones, landscape, large text and keyboard insets. No heavy gradients or gratuitous animation.

## 4. Software boundaries

```text
lib/
  main.dart
  app/                  # bootstrap, router, theme, dependency injection
  core/                 # money, date/time, typed failures, shared UI
  features/
    onboarding/         # presentation, viewmodels, domain/data as needed
    home/
    ledger/             # transaction entity, repository contract, mutations
    analytics/
    logs/
    settings/
  data/                 # Firebase adapters and shared repositories
assets/                 # logo, licensed fonts
 test/                  # mirrors lib/
 integration_test/
 firestore.rules
 firestore.indexes.json
 firebase.json
```

View → ViewModel → Repository interface → Firebase adapter. Views render state and send intents; ViewModels coordinate operations and expose immutable UI state; repositories implement persistence and transaction orchestration; pure Dart money/date functions remain independently testable. Share a single ledger repository between Home, Logs and Analytics. Avoid direct Firebase calls in widgets and unnecessary use-case layers. Inject clock, auth identity, and repositories in tests. Keep loading, empty, error, stale cache, pending and ready states distinct.

Plain `flutter run` selects the `dev` flavor and the interactive mock workspace in **TrackX Testing**. The legacy `TRACKX_ENV=preview` flag is an alias for mock mode. Set `TRACKX_ENV=emulator` to connect Testing to `demo-trackx`. A USB run reaches the emulators through ADB reverse on device loopback. Mock mode reuses the production screens, profile and ledger contracts, reporting code, and transaction calculations, and starts without initializing Firebase. Staging and Production use separate compile-time Firebase Android client options, and cloud startup validates those options and initializes Android Play Integrity.

Mock storage is available in the debug variant of `com.srishanth.trackx.testing`. It stores salted password verifiers, the current session, and account-scoped records in an atomic replacement file in Android's app-private, non-backed-up storage. Mock auth accepts disposable `@example.test` addresses. New accounts start at zero unless the tester explicitly registers `sample@example.test`. Local password reset updates the verifier on the device. Serialized commits apply the shared ledger plan and persist both balances, the entry, and its receipt together. The guide covers sign-out, clearing temporary data, and resetting the workspace. [Android testing guide](development/functional-android-testing.md)

## 5. Firestore model (proposed schema v1)

All paths scoped to Auth UID. No global username lookup unless approved. Documents have schemaVersion and validated keys. No client-supplied owner UID determines authorization.

| Path | Fields |
|---|---|
| `users/{uid}` | username, nickname, currency=`INR`, schemaVersion, createdAt, updatedAt |
| `users/{uid}/wallets/current` | cashPaise:int, digitalPaise:int, revision:int, lastOperationId:string, updatedAt, schemaVersion |
| `users/{uid}/transactions/{entryId}` | kind:credit/debit/adjustment/transfer/reversal, wallet:cash/digital, destination:cash/digital on transfers only, amountPaise:int (positive), adjustmentDirection:int, note:string, occurredAt:Timestamp, createdAt:server Timestamp, updatedAt:server Timestamp, revision:int, schemaVersion:int, lastOperationId:string, reversesEntryId:string (reversal only), reversedByEntryId:string (reversed credit or debit only) |
| `users/{uid}/operations/{operationId}` | entryId, action, kind, wallet, destination on transfers only, amountPaise, note, occurredAt, expectedRevision, resultRevision, createdAt. Immutable receipt for retry and rule validation. A reverse receipt has its own entry ID, reversesEntryId, the original expected revision, and result revision 0. |

Optional future paths include audit revisions and period aggregates after approval and schema review. Derive `totalPaise` from cash and digital balances. New accounts start both wallets at zero. Store amounts as integer paise and enforce the approved amount and wallet limits before writes. Store absolute instants as Firestore Timestamps. `createdAt` is immutable and server-assigned, `occurredAt` is editable, and `updatedAt` is server-assigned. New entries use the current device time for occurrence and the server time for auditing. Handle unresolved server timestamps explicitly.

### Ledger invariants and writes

- Credit contributes +amount, debit contributes −amount, and adjustment contributes its signed delta. A transfer contributes −amount to its source wallet and +amount to its destination. Both fields are in the same current-wallet document. Cash plus Digital gives the total and each transfer preserves that sum.
- Use Firestore `runTransaction` for all balance-changing operations. Read the operation receipt, wallet, and affected entry before writing. Generate a cryptographically random 128-bit operation ID once outside the transaction callback. The operation ID is the entry ID for a creation and remains stable while the app retries an unconfirmed result. Atomically write the entry, wallet, and operation receipt. The adjustment receipt records the requested wallet balance, and the entry records the signed difference.
- Creation applies the operation's wallet contributions once. An edit subtracts the old contributions and applies the new ones on both wallets. A note-only or time-only edit keeps both deltas at zero. Adjustments apply the difference between requested and existing balance. All wallets remain within the approved bounds. Reversing a credit or debit creates a separate compensating entry and receipt and adds a reciprocal link on the original in the same wallet transaction. The original’s revision, timestamps, and financial fields stay intact. Its marker prevents edits and further reversals. The compensating entry stores its sign in the existing adjustmentDirection field. Deletion remains disabled.
- Receipt replay: if operation exists and matches the canonical request, return committed result without mutation; if mismatched, reject. Disable duplicate taps but do not rely on UI for idempotency. Use one operation per atomic request. Never reuse an ID for a different intent.
- Financial reads and transactions require server connectivity. Reject an operation in full if it would make a wallet negative or exceed its approved bound. Retain the operation ID while retrying an uncertain result.
- On Android, record the exact pending intent before submission and restore it for the same Firebase project and UID after a process restart. Store it in app-private, non-backed-up storage encrypted with Android Keystore. Remove it when the server confirms the operation or definitively rejects it. Clear Cache preserves the pending record.
- Security Rules must validate ownership, schema, immutable fields, version transition and exact coupled ledger/wallet delta using get/getAfter and operation receipts. If rule complexity or access limits prevent a demonstrably correct proof, deny client mutations and propose a minimal callable Cloud Function; do not ship permissive rules.

Existing records and pending payloads keep the same keys and schema version. `destination` is required for transfers and prohibited for other types. The existing query uses the same index and sort order. No data backfill or destructive migration is required. Older clients cannot interpret a transfer in the ledger, so production enablement requires an approved client rollout sequence. [Release runbook](RELEASE.md)

Example: cash ₹1,000.00 (100000 paise), digital ₹500.00 (50000). Cash debit ₹125.50 (12550) leaves cash 87450 and total 137450 = ₹1,374.50. Editing debit to ₹100.00 restores 2550 paise to cash.

## 6. Queries, performance and reliability

Listen only to profile/current wallet when relevant. Logs: order by occurredAt descending and stable document ID tie-break, limit 25–50 initially, startAfterDocument cursor. Add filters and composite indexes on actual query requirements. Analytics: date-filter and paginate; aggregate amount totals server-side where supported. Avoid listening to full ledger or storing unbounded arrays. Cache derived aggregates in memory by range and invalidate on committed changes. Measure reads per session, p95 screen load, transaction contention, chart render jank; add rollups only if justified. Per-user wallet summary contention is acceptable for a personal tracker but measure and handle transaction retries. Do not promise limitless scale or zero costs.

## 7. Owner decisions and implementation gates

| ID | Decision | Status / gate |
|---|---|---|
| D01 | Auth and recovery | Approved 2026-11-27. Email and password sign-in with email password reset. |
| D02 | Platforms | Approved 2026-11-27. Android only. |
| D03 | Negative balances / maximums / opening balance | Approved 2026-11-27. Start both wallets at ₹0.00, reject negative balances, and cap each entry and wallet at ₹10,00,000.00. |
| D04 | Direct balance edit | Approved 2026-11-27. Balance edits create ledger adjustments. |
| D05 | Offline and multi-device support | Approved 2026-11-27. Online-only writes, server-confirmed reads, and multi-device access through the same sign-in. |
| D06 | Reporting timezone / week start | Approved 2026-11-27. Asia/Kolkata and Monday-start weeks. Reject future occurrence times on transaction edits. |
| D07 | Clear Data / Delete Account | Approved 2026-11-27; extended 2026-12-09. Clear Cache resets temporary in-app data. Clear Data clears device-only TrackX state and signs out while keeping cloud data intact. Self-service Delete Account uses a 5-step verified flow + irreversible Spark `accountMeta/deletion` lock to delete all cloud data and Firebase Auth before wiping local state. |
| D08 | Transaction deletion / audit history | Approved 2026-11-27. Editing uses immutable operation receipts. Transfer amount, direction, note, and date can be edited. The transaction Undo brief approved credit and debit reversals. The owner approved excluding both sides from cash-flow reports in all periods. Transfers and adjustments keep their existing correction workflows. Deletion remains disabled. |
| D09 | Note required / length | Approved 2026-11-27. Optional, up to 200 characters. |
| D10 | Categories | Approved 2026-11-27; updated 2026-12-09 on `feature/categories-analytics-account-deletion`. Optional Credit & Debit categories (suggested defaults + immutable-ID custom categories), historical Uncategorized preservation, archive without deleting history, and optional default Debit category on recurring reminders. |
| D11 | Firebase location and billing | Approved 2026-11-27. Mumbai (`asia-south1`) and Spark only. Owner designated `trackx-23` for Production on 2026-11-30. Local Testing uses mock or `demo-trackx`, and cloud staging requires a separate project. |
| A1 | Multi-wallet Home layout | Approved on `feature/multi-wallet-reminders`. Keep Cash + Combined Digital cards on top; when 2–5 active Digital wallets exist, add a compact 2-column grid of individual Digital wallets + `Manage` shortcut below. |
| A2 | Multi-wallet schema v2 migration | Approved on `feature/multi-wallet-reminders`. Lazy `v1 -> v2` upgrade on the first multi-wallet action (`add`, `rename`, `customize`, `reorder`, or `archive`). Untouched accounts stay `v1`; upgraded `v2` accounts block stale `v1` writes in Firestore Rules. |
| A3 | Custom reminder scheduling | Approved on `feature/multi-wallet-reminders`. Extend TrackX's native Android alarm & notification engine (`TrackXNotifications.kt` / `TrackXCustomReminders.kt` + `AlarmManager.setAndAllowWhileIdle`) with zero external polling or auto-debit plugins. |
| D-E2EE-01 | E2EE visible sync metadata | Approved on `feature/end-to-end-encryption`. Expose coarse UTC `YYYYMM` integer buckets (`occurredYm`, `lentYm`) in Firestore; keep exact timestamps (`occurredAtMs`, `lentAtMs`, `scheduledAtMs`) encrypted inside AES-256-GCM envelopes and sort/filter locally. |
| D-E2EE-02 | E2EE validation model | Approved on `feature/end-to-end-encryption`. Retain server-enforced ownership, anti-downgrade (`schemaVersion == 3`), atomic batch coupling, monotonic `revision`, single-use `operationId`, write-once reversals, and payload size bounds in Rules; enforce AEAD AAD/tag and ledger balance checks locally on unlocked devices. |
| D-E2EE-03 | Recovery key design | Approved on `feature/end-to-end-encryption`. Locally generated 256-bit CSPRNG recovery key encoded in 14×4 Crockford Base32 with 24-bit SHA-256 checksum + offline A4 PDF/QR Recovery Kit; never uploaded to Firebase. |
| D-E2EE-04 | E2EE onboarding confirmation | Approved on `feature/end-to-end-encryption`. Require 3-group recovery verification and explicit zero-knowledge acknowledgment before activating encrypted storage. |
| D-E2EE-05 | Multi-device authorization | Approved on `feature/end-to-end-encryption`. Authorize new devices via recovery key (`devices/{deviceId}` registry), support device revocation with monotonic MEK epoch rotation (`keyVersion + 1`); QR pairing deferred. |
| D-E2EE-06 | Legacy compatibility & rollout | Approved on `feature/end-to-end-encryption`. Temporary `v1`/`v2` coexistence alongside `v3`; migration lock permanently blocks legacy APK writes and plaintext fallback once activated. |

The owner supplied the TrackX logo in PNG and SVG. The source files are stored together under assets/branding/. The owner also authorized local `dev` fast-forwards after each phase passes its tests and its product decisions are approved.

On 28 November 2026 the owner approved device-local recovery of an unconfirmed operation and retained existing Android app backup behavior. The recovery record itself is excluded from backup. These decisions extend D05 and preserve the D07 device-only clearing and cloud-ledger semantics.

The owner approved profile edits for username and nickname in Prompt 3. Only the signed-in owner can change these two fields with a server audit timestamp. Email, UID, currency, and other account fields retain their existing protections. The owner retained the Home-only balance visibility control and existing date and time formatting. Haptics and additional formatting preferences are outside this change.

## 8. Verification and references

See [AGENTS.md](AGENTS.md) for phases, [FIREBASE_SETUP.md](FIREBASE_SETUP.md) for Firebase configuration, [STANDARDS.md](STANDARDS.md) for implementation gates, [MULTI_WALLET_ARCHITECTURE.md](MULTI_WALLET_ARCHITECTURE.md) for v2 multi-wallet schema/operations, [WALLET_MIGRATION.md](WALLET_MIGRATION.md) for v1-to-v2 compatibility, [RECURRING_REMINDERS.md](RECURRING_REMINDERS.md) for SIP and recurring financial reminders, [CATEGORIES_ANALYTICS_AND_ACCOUNT_DELETION.md](CATEGORIES_ANALYTICS_AND_ACCOUNT_DELETION.md) for custom categories, 4-view Analytics, and self-service account deletion, and [E2EE_ARCHITECTURE.md](E2EE_ARCHITECTURE.md) / [E2EE_THREAT_MODEL.md](E2EE_THREAT_MODEL.md) / [KEY_MANAGEMENT.md](KEY_MANAGEMENT.md) / [RECOVERY_GUIDE.md](RECOVERY_GUIDE.md) / [E2EE_FINAL_REPORT.md](E2EE_FINAL_REPORT.md) for schema `v3` end-to-end encryption. [README.md](../README.md) lists the available foundation checks.

- [Flutter app architecture](https://docs.flutter.dev/app-architecture/guide)
- [Material Design for Flutter](https://docs.flutter.dev/ui/design/material)
- [fl_chart](https://pub.dev/packages/fl_chart)
- [Firestore data model](https://firebase.google.com/docs/firestore/data-model)
- [Atomic transactions](https://firebase.google.com/docs/firestore/manage-data/transactions)
- [Offline persistence](https://firebase.google.com/docs/firestore/manage-data/enable-offline)
- [Query cursors](https://firebase.google.com/docs/firestore/query-data/query-cursors)
- [Firestore best practices](https://firebase.google.com/docs/firestore/best-practices)
