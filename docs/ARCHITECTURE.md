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
  G --> H[Credit or Debit dialog]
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

Use a native splash while Flutter starts, followed by an original short logo animation inspired by the polish of BookMyShow (no copied assets or animation sequence). Owner supplies logo. Initialize Firebase concurrently; route only after auth/profile state is known. No artificial multi-second delay. Honor reduced-motion settings. Offer retry on startup failure; never silently create a second user because a network read failed.

### Page 0 — Landing

Username and nickname are profile fields. Trim them and require one line of up to 40 characters. New users enter both names, their email, and a password. Returning users sign in with email and password. Password reset uses the account’s email address. If profile initialization fails after Auth succeeds, retry under the existing UID. Startup distinguishes a missing profile from a connectivity failure.

### Page 1 — Home

Greeting with nickname, large total available, separate Cash and Digital cards with edit actions. Credit (left) and Debit (right) buttons sit above Material 3 bottom navigation. Dialog: amount (decimal INR), Cash/Digital selector, small note, submit/cancel; disable submit while in flight. Create occurrence time automatically and persist server creation time. Show confirmation only after the atomic commit; if result is uncertain, retry the same operation ID. A compact timestamp and transaction details/edit are accessible from Logs. Editing a wallet amount is proposed as a signed adjustment, not a silent overwrite; obtain approval first.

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

Display credits, debits, net flow (credits minus debits), cash/digital spending split, trend. Adjustment entries must be separated from income/spending. Use line or grouped bar charts; use donut only for meaningful nonnegative parts of a whole. Never plot negative balances as pie slices. Empty periods show zero with explanatory text; unavailable data is not zero. Use exact integer paise for calculations and convert to double only at chart boundary. Avoid an unbounded all-time collection scan: use Firestore aggregation queries for filtered totals when appropriate, and bounded trend windows. Add materialized period rollups only once measured scale justifies them, updated atomically or explicitly reconciled. Use half-open UTC ranges derived from approved reporting timezone and week start; re-bucket after occurrence edits.

### Page 3 — Logs

Newest-first ledger history shows direction, amount, wallet, note, and compact date and time. Pages use a cursor made from occurrence time and document ID. Credit and debit edits show the saved amount, wallet, and date before confirmation. An edit can change the amount, wallet, note, and occurrence in Asia/Kolkata while preserving the server creation time. Future edits are rejected. Revision checks prompt a reload after another device saves. Balance adjustments remain visible in the history. The v1 ledger retains entries and immutably records each edit receipt.

### Page 4 — Settings

General settings show the profile, currency, and app version. Clear Cache releases temporary in-app views and refreshes data when it is needed. After confirmation, Clear Data clears device-only state and signs out. The cloud account and ledger are available at the next sign-in. Unconfirmed transaction retries remain available while clearing the display cache and must be resolved before signing out.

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

Debug builds default to the functional `demo-trackx` emulator environment for email sign-in and account setup. The visual preview requires explicit `TRACKX_ENV=preview`; it labels samples and omits financial writes. A physical Android USB build selects device loopback and needs ADB reverse. New accounts create the profile and zero wallet together in a Firestore transaction. The owner-supplied logo appears in the Android launcher and splash and in the shared Flutter wordmark. Flutter starts a one-second logo reveal after the first frame and the Android 12+ system splash handoff. Initialization and session restoration proceed concurrently. The reveal runs once per launch and skips itself when reduced motion is enabled. Staging and production use separate compile-time Firebase Android client options. Release startup validates those options and initializes Android Play Integrity. All preview financial data comes from in-memory fixtures.

## 5. Firestore model (proposed schema v1)

All paths scoped to Auth UID. No global username lookup unless approved. Documents have schemaVersion and validated keys. No client-supplied owner UID determines authorization.

| Path | Fields |
|---|---|
| `users/{uid}` | username, nickname, currency=`INR`, schemaVersion, createdAt, updatedAt |
| `users/{uid}/wallets/current` | cashPaise:int, digitalPaise:int, revision:int, lastOperationId:string, updatedAt, schemaVersion |
| `users/{uid}/transactions/{entryId}` | kind:credit/debit/adjustment, wallet:cash/digital, amountPaise:int (positive), adjustmentDirection:int, note:string, occurredAt:Timestamp, createdAt:server Timestamp, updatedAt:server Timestamp, revision:int, schemaVersion:int, lastOperationId:string |
| `users/{uid}/operations/{operationId}` | entryId, action, kind, wallet, amountPaise, note, occurredAt, expectedRevision, resultRevision, createdAt; immutable receipt for retry and rule validation |

Optional future paths include audit revisions and period aggregates after approval and schema review. Derive `totalPaise` from cash and digital balances. New accounts start both wallets at zero. Store amounts as integer paise and enforce the approved amount and wallet limits before writes. Store absolute instants as Firestore Timestamps. `createdAt` is immutable and server-assigned, `occurredAt` is editable, and `updatedAt` is server-assigned. New entries use the current device time for occurrence and the server time for auditing. Handle unresolved server timestamps explicitly.

### Ledger invariants and writes

- Define signed contribution: credit = +amount, debit = -amount, adjustment = signed delta if approved. Wallet totals equal opening balance plus contributions. Display total from both wallet values.
- Use Firestore `runTransaction` for all balance-changing operations. Read the operation receipt, wallet, and affected entry before writing. Generate a cryptographically random 128-bit operation ID once outside the transaction callback. The operation ID is the entry ID for a creation and remains stable while the app retries an unconfirmed result. Atomically write the entry, wallet, and operation receipt. The adjustment receipt records the requested wallet balance, and the entry records the signed difference.
- Create: apply signed contribution once. Edit: subtract old contribution from its previous wallet, then apply new contribution to its new wallet; update entry revision and timestamps. A note-only or time-only edit has zero monetary delta but remains consistent. An adjustment applies the difference between requested and existing balance inside the transaction. Delete/reverse is not enabled until approved.
- Receipt replay: if operation exists and matches the canonical request, return committed result without mutation; if mismatched, reject. Disable duplicate taps but do not rely on UI for idempotency. Use one operation per atomic request. Never reuse an ID for a different intent.
- Financial reads and transactions require server connectivity. Reject an operation in full if it would make a wallet negative or exceed its approved bound. Retain the operation ID while retrying an uncertain result.
- On Android, record the exact pending intent before submission and restore it for the same Firebase project and UID after a process restart. Store it in app-private, non-backed-up storage encrypted with Android Keystore. Remove it when the server confirms the operation or definitively rejects it. Clear Cache preserves the pending record.
- Security Rules must validate ownership, schema, immutable fields, version transition and exact coupled ledger/wallet delta using get/getAfter and operation receipts. If rule complexity or access limits prevent a demonstrably correct proof, deny client mutations and propose a minimal callable Cloud Function; do not ship permissive rules.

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
| D07 | Clear Data / Delete Account | Approved 2026-11-27. Clear Cache resets temporary in-app data. Clear Data clears device-only TrackX state and signs out. The cloud account and ledger are preserved. |
| D08 | Transaction deletion / audit history | Approved 2026-11-27. Editing with immutable operation receipts. Transaction deletion and reversal are disabled in v1. |
| D09 | Note required / length | Approved 2026-11-27. Optional, up to 200 characters. |
| D10 | Categories | Approved 2026-11-27. Omit expense categories in v1. |
| D11 | Firebase location and billing | Approved 2026-11-27. Mumbai (`asia-south1`) and Spark only. |

The owner supplied the TrackX logo in PNG and SVG. The source files are stored together under assets/branding/. The owner also authorized local `dev` fast-forwards after each phase passes its tests and its product decisions are approved.

On 28 November 2026 the owner approved device-local recovery of an unconfirmed operation and retained existing Android app backup behavior. The recovery record itself is excluded from backup. These decisions extend D05 and preserve the D07 device-only clearing and cloud-ledger semantics.

The owner approved profile edits for username and nickname in Prompt 3. Only the signed-in owner can change these two fields with a server audit timestamp. Email, UID, currency, and other account fields retain their existing protections. The owner retained the Home-only balance visibility control and existing date and time formatting. Haptics and additional formatting preferences are outside this change.

## 8. Verification and references

See [AGENTS.md](AGENTS.md) for phases, [FIREBASE_SETUP.md](FIREBASE_SETUP.md) for Firebase configuration, and [STANDARDS.md](STANDARDS.md) for implementation gates. [README.md](../README.md) lists the available foundation checks.

- [Flutter app architecture](https://docs.flutter.dev/app-architecture/guide)
- [Material Design for Flutter](https://docs.flutter.dev/ui/design/material)
- [fl_chart](https://pub.dev/packages/fl_chart)
- [Firestore data model](https://firebase.google.com/docs/firestore/data-model)
- [Atomic transactions](https://firebase.google.com/docs/firestore/manage-data/transactions)
- [Offline persistence](https://firebase.google.com/docs/firestore/manage-data/enable-offline)
- [Query cursors](https://firebase.google.com/docs/firestore/query-data/query-cursors)
- [Firestore best practices](https://firebase.google.com/docs/firestore/best-practices)
