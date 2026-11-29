# TrackX Testing Stream Changelog

All Testing stream builds use Android application ID `com.srishanth.trackx.testing` (**TrackX Testing**) with the amber `TEST` launcher badge so testing installations coexist safely alongside Production (`com.srishanth.trackx`).

## 0.2.0-alpha.1 (Build 2) — Stream Separation & Testing Tooling

- Established separate Gradle `testing` and `production` product flavors (`com.srishanth.trackx.testing` vs `com.srishanth.trackx`).
- Added distinct amber `TEST` adaptive and legacy launcher icons for **TrackX Testing**.
- Added Testing-only **Settings → Testing tools** (`Generate sample data`, `Reset mock database`) and retained **Settings → Diagnostics** and **Mock fault injection** inside Testing builds while stripping all testing tools from Production.
- Added built-in mock sign-in credential (`demo@example.test` / `TrackX@1234`, `Demo` profile, 4 sample entries) plus live sign-in helper text.
- Archived separate Testing stream builds (`mock/`, `emulator/`, `staging/`) via `scripts/build_testing.ps1`.

## 0.1.0+1 — Historical Pre-Stream Candidate

- See the immutable pre-stream archive at [releases/archive/v0.1.0+1/](../archive/v0.1.0+1/metadata.json), including startup reveal animation, crash recovery & diagnostics (`d0d1587`), performance optimizations (`2350cf1`), graphical `fl_chart` analytics (`974d92a`), wallet transfers, and encrypted Android recovery.
