# TrackX — Engineering Standards

**Applicability:** All code, configuration, tests, and releases. See [ARCHITECTURE.md](ARCHITECTURE.md) for requirements and pending decisions; [AGENTS.md](AGENTS.md) for workflow; [FIREBASE_SETUP.md](FIREBASE_SETUP.md) for infrastructure. These standards are proposed engineering gates, not claims of implemented functionality.

## 1. Dart and Flutter

- Use sound null safety, explicit public types, immutable value objects where practical, named parameters for clarity, `final` by default, `const` where possible. Avoid dynamic and force-unwrapping except justified boundaries. Treat Firestore documents as untrusted external data and validate at decoding.
- `snake_case.dart` filenames; `UpperCamelCase` types; `lowerCamelCase` members. Prefer names such as `amountPaise`, `occurredAt`, `cashPaise`; never ambiguous `amount` across storage boundaries. Keep functions focused and code readable. Comment why invariants exist rather than obvious syntax.
- Enable `flutter_lints`, use formatter, avoid suppressing lint without rationale. Separate widgets, state, repositories and pure domain logic. No Firebase SDK calls or business logic in widget `build`. Inject dependencies, use typed failures, avoid global mutable state. Dispose listeners/controllers, check mounted after await where applicable. Avoid expensive work in build; use lazy lists and narrow rebuilds.
- Prefer small immutable view states with loading/ready/empty/error/stale/in-flight variants. Handle exceptions and preserve user input on recoverable errors. Never swallow exceptions or leak raw backend error/credentials to users. Use actionable error messages, explicit retry and safe cancel.

## 2. Money and ledger integrity

- INR exclusively, display two decimal places; integer paise in storage and calculations. Parse input as decimal text using integer arithmetic; accept up to two fraction digits, no exponent/NaN/infinity, reject malformed or negative transaction magnitude. No `double.parse(value) * 100` for persistence. Apply owner-approved upper bounds and checked arithmetic (including platform safe range); do not silently round invalid input.
- Display with locale `en_IN` and rupee sign, e.g. ₹1,25,000.50; use integer-based formatter or verified formatting within bounded precision. Convert to chart double only after aggregation; tooltips derive from exact integers. Always display direction via text/icon as well as color.
- Cash plus Digital gives the derived total. Credit adds, debit subtracts, and adjustments use a signed delta. Transfers subtract from the source and add the same integer amount to the destination and preserve the total. Exclude transfers and adjustments from external income and spending. Record the positive magnitude and apply the wallet, ledger entry and immutable receipt atomically. Use a stable operation ID outside a retriable callback, validate the canonical replay and complete all reads before writes.
- Make direct balance changes through recorded adjustments. Keep transaction callbacks free of navigation, analytics events, and external side effects.
- Edit reverses old contribution then applies new contribution, including wallet change. Note/time edits produce zero monetary delta. Use revision to reject stale edits. Never silently overwrite conflicts, change server creation timestamps or delete audit trail without approved policy. Reconcile wallet against opening balances and ledger in tests; never repair production data automatically without authorization.

## 3. Time, analytics and logs

Persist server audit timestamps and editable occurrence instant separately. Use UTC instants for storage, approved reporting zone for display/range calculations. Use half-open intervals `[start,end)`; derive calendar boundaries in the reporting zone (do not add fixed 24h to calendar days in zones with DST). Week start, timezone and future-date behavior require owner approval. Stable log ordering by occurrence and document ID; use cursor pagination. Label aggregation coverage, range, and cache freshness. No silent zero for missing or failed data. Test midnight, leap day, month/year and week transitions, timezone changes, equal timestamps and edits across periods. Keep charts accessible via textual totals and data summaries.

## 4. Security and privacy

| Control | Standard |
|---|---|
| Authentication | Firebase Auth UID; username/nickname are profile only; approve recovery and session behavior |
| Authorization | Default deny; explicit owner-scoped paths, validated schema and coupled atomic writes; adversarial Rules tests |
| Attestation | App Check staged enforcement, real-device verification; no debug provider in prod |
| Secrets | No service account JSON, passwords, private signing keys, CI credentials or debug tokens in code, logs, artifacts or app bundle |
| Transport | Firebase TLS; no certificate bypass; no unnecessary external endpoints |
| Local storage | Minimize cached finance data; approved persistence policy, platform protection, clear lifecycle and account switching |
| Privacy | No transaction notes/amounts/user identifiers in telemetry; no third-party tracking without approval; redact diagnostics; see [E2EE_ARCHITECTURE.md](E2EE_ARCHITECTURE.md) & [E2EE_THREAT_MODEL.md](E2EE_THREAT_MODEL.md) for zero-knowledge cloud encryption (`schemaVersion: 3`) |
| Destruction | Explicit confirmation/scope, resumable verified recursive deletion, account/data/cache distinctions |
| IAM | Separate envs, least privilege and short-lived credentials where possible; review access and deploy target |

Use OWASP MASVS as a mobile security review baseline; assess storage, cryptography, authentication, network, platform, code, resilience and privacy. Obfuscation is defense in depth, not secret protection. Don't create custom crypto, auth or token storage unless justified. Inspect release logs and manifest permissions. Avoid unnecessary permissions for a manual tracker. Cache clearing is not guaranteed forensic erasure. Document residual risk including device compromise and anonymous account recovery. Do not claim bank-grade or regulatory certification without evidence.

## 5. UI, accessibility and motion

Centralize Material 3 ColorScheme, typography and component styles; use semantic credit/debit and neutral surfaces. See architecture for palette/Inter proposal. Respect dark/system mode, text scale, reduced motion and safe areas. Touch target at least 48dp, visible focus, accessible labels, keyboard traversal where relevant, sufficient contrast (target WCAG AA), no color-only information. Validate rupee glyph, tabular numerals and layout with long amounts and notes. Use consistent error/loading/empty states, readable axes and explicit units. Native splash + short original animation; no copied branding or excessive duration. Don't use a spinner as sole feedback for financial commits.

## 6. Performance, cost and scalability

- Bounded Firestore reads, query cursors (no offset), index only needed queries; avoid unbounded listeners/arrays and repeated reads in builds. Cancel inactive subscriptions; prefer one summary listener for Home. Use lazy list builders and incremental pagination; reset cursor on filter changes.
- Profile actual devices in profile/release mode, record frame timing, startup, p95 screen load, memory and read/write counts. Initial targets proposed for review: smooth common interactions at device refresh rate, warm home render within 1s of available data, first logs page 25–50 entries. Separate network latency from rendering. Do not promise these targets before measurement.
- Use bounded date queries/aggregation rather than all-history downloads; add materialized period rollups only with cost evidence, atomic update/reconciliation design and migration plan. Avoid hot global documents, sequential IDs and expensive indexes on unused large fields. Wallet summary is per user; monitor contention and retry failures.
- Use explicit versioned schema and backwards-compatible readers for migrations. Backfill in bounded, resumable batches with dry-run, backup and approval. Track failures without sensitive payloads. No automatic destructive migrations.
- Document current Firebase quotas/pricing for chosen region; cost alerts are not hard caps. Avoid introducing paid services until justified. Monitor anomalous traffic and review App Check metrics.

## 7. Testing strategy

| Layer | Coverage |
|---|---|
| Pure unit | money parse/format, checked arithmetic, signed deltas, wallet changes, range boundaries, aggregations, validation |
| ViewModel | loading/error/empty/cache states, duplicate taps, retries, stale revision, lifecycle, dependency fakes |
| Widget | onboarding, Home, credit/debit dialogs, keyboard/insets, analytics selection, logs and settings, text scaling, semantic labels |
| Firebase emulator | Auth bootstrap, owner isolation, rules allow/deny, exact multi-doc invariants, replay, concurrency and failure atomicity |
| Integration | cold start, restart, offline behavior, commit response loss, editing, filter/pagination, cache and approved deletion flows |
| Device/release | startup and charts performance, accessibility, signed App Check, env isolation, release config, platform support |

Use deterministic clock and seeded fake data; test negative/zero/overflow, same-time entries, edits across wallets/periods, partial connection loss and concurrent operations. Test both allowed and denied behavior. Test actual rules with client SDK contexts rather than Admin SDK alone. Use Flutter accessibility guideline APIs and screen reader manual checks. For security tests, never target prod. Require tests for every fixed regression. Coverage metrics are signals, not substitutes for meaningful tests; critical ledger and auth paths need exhaustive boundary/failure cases.

## 8. CI and release

On each PR into dev/main use pinned Flutter and Node versions, clean environment, cached dependencies keyed by lockfiles, least-privilege CI token, no secrets in fork PRs. Verify:

```bash
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed .
flutter analyze --no-pub
flutter test --no-pub
npm --prefix rules-tests ci --ignore-scripts
npm --prefix rules-tests run test:emulator
```

Use the [APK archive workflow](../releases/README.md) to build and verify Testing mock, Testing staging, and unsigned Production isolation APKs. Use integration tests on an approved Android emulator or device. Keep release signing keys in approved secure storage. Check dependency advisories, licenses, manifest permissions, production config, rules and indexes. Review owner decisions and acceptance gates, then stage deployment and test before production. Use tagged releases with a changelog, version, build number, and known issues. Protect main and dev from force pushes. Cover app and rules compatibility, data migration, and recovery in the rollback plan. Record which checks actually ran.

## 9. Operational practices

Track sanitized error category, operation success/failure and aggregate performance only where approved; no notes or financial payloads. Document how to detect inconsistent wallet/ledger state, stop risky writes, inspect with authorized tooling and repair after owner approval. Document privacy policy, retention, recovery limits, data export/deletion scope and incident reporting before release. Keep README setup commands reproducible. Record deviations with reason, risk, owner approval and expiry; update related docs together.

## 10. References

- https://dart.dev/effective-dart
- https://docs.flutter.dev/app-architecture/guide
- https://docs.flutter.dev/testing/overview
- https://docs.flutter.dev/ui/accessibility/accessibility-testing
- https://docs.flutter.dev/perf/best-practices
- https://mas.owasp.org/MASVS/
- https://firebase.google.com/docs/firestore/best-practices
- https://firebase.google.com/docs/firestore/manage-data/transactions
- https://firebase.google.com/docs/firestore/security/test-rules-emulator
- https://firebase.google.com/docs/firestore/pricing
