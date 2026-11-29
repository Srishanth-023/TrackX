# TrackX Performance Optimization Report

Date: 29 November 2026  
Branch: `perf/optimization-responsiveness` (from `dev` at `974d92a`)

## 1. Executive Summary

TrackX was profiled across pure-Dart host micro-benchmarks, the `Pixel_10` x86_64 Android API 37 AVD, and a physical `vivo V2403` (`arm64-v8a`, Android 16) device. Targeted optimizations focused on eliminating synchronous startup timezone database parsing, precomputing animated splash vector paths, isolating root theme rebuilds and chart repaints, adding bounded in-memory Analytics period/balance caching, replacing O(N * B) bucket scans with binary search, memoizing Logs search and day grouping, and removing redundant full-JSON encode/decode round-trips and full-map re-sorts in `MockWorkspace`.

Key measured gains:
- **Cold `reportingZone` initialization (host VM)**: `24,122 µs` -> `2,507–3,454 µs` (**~7x–9.6x faster**).
- **`MockWorkspace` 402-entry writes (host VM)**: `1,816 ms` -> `430–553 ms` (**~3.3x–4.2x faster**).
- **`MockWorkspace` 17-page cursor scan (host VM)**: `8,896 µs` -> `2,565–3,408 µs` (**~2.6x–3.5x faster**).
- **`Pixel_10` AVD UI p95 frame time**: `118.3 ms` -> **`67.3 ms`** (**-43.1%**); raster p95 frame time: `44.0 ms` -> **`11.3 ms`** (**-74.3%**, within the 16.7 ms 60 Hz budget).
- **`Pixel_10` AVD frames over 16.7 ms budget**: `55.1%` (`245/445`) -> **`29.1%`** (`153/525`).
- **`Pixel_10` AVD cold startup (debug `mock` vs prior debug `emulator` baseline)**: median `4,008 ms` -> **`2,559 ms`** (**-36.2%**); hot resume **`167 ms`**.
- **Unsigned ARM64 release APK size**: `21,947,014` bytes -> **`21,816,122` bytes** (**-130,892 bytes / -127.8 KiB**).

## 2. Original Bottlenecks & Root-Cause Analysis

| Area | Root Cause | Impact |
| --- | --- | --- |
| Startup timezone init ([reporting_time.dart](../../lib/core/reporting_time.dart)) | `database.initializeTimeZones()` synchronously parsed the full global IANA tzdb (~400+ zones) on first `reportingTime()` call during initial Home render, even though TrackX exclusively uses fixed-offset `Asia/Kolkata`. | 24.1 ms main-isolate stall + ~131 KiB extra release binary data. |
| Launch vector animation ([launch_intro.dart](../../lib/features/onboarding/launch_intro.dart)) | `_MoneyTrails.paint` constructed two `Path` instances and called `computeMetrics().single` twice on every frame; reveal duration was `1,120 ms`. | Unnecessary per-frame geometry allocation during startup animation and 300 ms extra reveal time. |
| Root theme rebuilds ([trackx_app.dart](../../lib/app/trackx_app.dart)) | `_restoreAppearance` and `_setAppearance` called `setState` at `_TrackXAppState`, rebuilding the root widget tree above `FutureBuilder<AppDependencies>`. | Redundant root tree rebuilds on startup appearance restore and theme switches. |
| Analytics queries & bucket lookup ([analytics_page.dart](../../lib/features/analytics/analytics_page.dart), [cash_flow.dart](../../lib/features/analytics/cash_flow.dart)) | Period switching re-fetched up to 5,000 ledger entries and re-read `wallets/current` on every chip tap; `summarize()` used O(N * B) `lastIndexWhere` across `TZDateTime` objects; charts lacked `RepaintBoundary` and recomputed `highest` on touch highlights. | Unnecessary Firestore reads, UI work on period switches, and coupled repaints on touch scrub. |
| Logs filtering & row layout ([logs_page.dart](../../lib/features/logs/logs_page.dart)) | `_entries.where(...)` rebuilt search strings (`'${entry.note} ...'.toLowerCase()`) inside `build()`, and `SliverList.builder` called `reportingDateLabel()` twice per visible item. | Redundant string/date allocations on every keystroke and scroll frame. |
| Home hero animation ([home_page.dart](../../lib/features/home/home_page.dart)) | `_HeroBalance` animated opacity without a `RepaintBoundary`. | Expanded dirty paint region to adjacent Home widgets during balance updates. |
| Mock workspace persistence & paging ([mock_workspace.dart](../../lib/data/mock_workspace.dart)) | `_change()` performed `encode() -> decode()` to clone `_WorkspaceState` and `encode()` again before writing; `_MockLedger.fetchPage()` copied and sorted the full `entries` map on every page call. | 2x JSON encode + 1x JSON decode per write and O(P * N log N) paging cost. |

## 3. Applied Optimizations & Modified Files

- **[reporting_time.dart](../../lib/core/reporting_time.dart)**: Replaced global `initializeTimeZones()` with a static `tz.Location('Asia/Kolkata', [tz.minTime], const [0], const [tz.TimeZone(Duration(hours: 5, minutes: 30), isDst: false, abbreviation: 'IST')])`.
- **[launch_intro.dart](../../lib/features/onboarding/launch_intro.dart)**: Cached static `_incomingMetric` and `_outgoingMetric` (`PathMetric`) once; reduced reveal duration from `1,120 ms` to `820 ms`.
- **[trackx_app.dart](../../lib/app/trackx_app.dart)**: Localized theme updates via `ValueListenableBuilder<ThemeMode>` on `_appearance`, eliminating root `setState` calls.
- **[cash_flow.dart](../../lib/features/analytics/cash_flow.dart)**: Replaced `lastIndexWhere` in `summarize()` with O(log B) binary search (`_bucketIndex`) over precomputed epoch-millisecond boundaries.
- **[analytics_page.dart](../../lib/features/analytics/analytics_page.dart)**: Added a 12-entry bounded in-memory `_reportCache` keyed by `(period, window.start, window.end)` and per-revision `_cachedBalance`, cleared on `cacheRevision`, `ledger` swap, or explicit refresh.
- **[analytics_charts.dart](../../lib/features/analytics/analytics_charts.dart)**: Wrapped `BarChart`, `LineChart`, and `PieChart` in `RepaintBoundary` and cached `_highest` in `_CreditDebitBarChartState`.
- **[logs_page.dart](../../lib/features/logs/logs_page.dart)**: Precomputed `_searchIndex`, `_visible`, and `_dayLabels` in `_rebuildVisible()`, and wrapped each `SliverList.builder` row in `RepaintBoundary`.
- **[home_page.dart](../../lib/features/home/home_page.dart)**: Wrapped `_HeroBalance` in `RepaintBoundary`.
- **[mock_workspace.dart](../../lib/data/mock_workspace.dart)**: Added `_WorkspaceState.clone()` and `_MockAccount.clone()` with `changed` tracking (single JSON encode per real mutation, zero JSON write on replay), plus lazy cached `_sortedEntries` on `_MockAccount` invalidated on mutation.
- **[performance_benchmark_test.dart](../../test/app/performance_benchmark_test.dart)** and **[analytics_page_test.dart](../../test/features/analytics/analytics_page_test.dart)**: Added pure-Dart host micro-benchmarks and Analytics cache/invalidation regression tests.

## 4. Profiling Methodology & Environments

- **Host**: Windows PowerShell 5.1, Flutter 3.47.8, Dart 3.13.7.
- **AVD**: `Pixel_10` x86_64 Android API 37 (debug builds, local Firebase Auth/Firestore emulators for `firebase_emulator_test.dart`, local sandbox for `mock_workspace_test.dart` and `am start -W`).
- **Physical Device**: `vivo V2403` (`10BEAY0E8X00393`, `arm64-v8a`, Android 16). Baseline cold/hot startup and memory were measured unlocked on the pre-optimization `mock` APK; post-optimization screen stayed on lockscreen (`mDreamingLockscreen=true`), so post-optimization physical startup timings are marked Blocked while physical `dumpsys meminfo` was recorded.

## 5. Before-and-After Measurements

### Host Micro-Benchmarks (`test/app/performance_benchmark_test.dart`)

| Benchmark | Before | After (2 runs) | Change |
| --- | ---: | ---: | --- |
| Cold `reportingZone` init (`tz_us`) | 24,122 µs | 3,454 µs / 2,507 µs | **7.0x–9.6x faster** |
| 5,000-entry `summarize` + `balanceTrend` (`agg5k_us`) | 9,143 µs | 8,626 µs / 7,816 µs | **6%–15% faster** |
| 402-entry `MockWorkspace` commits (`mock402_write_ms`) | 1,816 ms | 553 ms / 430 ms | **3.3x–4.2x faster** |
| 402-entry / 17-page `MockWorkspace` scan (`mock402_page_us`) | 8,896 µs | 3,408 µs / 2,565 µs | **2.6x–3.5x faster** |

### Android AVD Frame, Task, Startup & Memory (`Pixel_10`, Debug Mode)

| Metric | Before (`qa-signedoff-run.log`) | After (`task-531`) | Change |
| --- | ---: | ---: | --- |
| `firebase_emulator_test.dart` duration | 79 s | **65 s** | **-17.7%** |
| Credit confirmation (Save -> balance) | 1,351 ms | **1,031 ms** | **-23.7%** |
| Debit confirmation (Save -> balance) | 1,891 ms | **1,083 ms** | **-42.7%** |
| Adjustment confirmation (Save -> balance) | 1,432 ms | **732 ms** | **-48.9%** |
| UI p95 frame time (`TRACKX_AUDIT_FRAMES`) | 118,262 µs (118.3 ms) | **67,326 µs (67.3 ms)** | **-43.1%** |
| Raster p95 frame time (`TRACKX_AUDIT_FRAMES`) | 44,045 µs (44.0 ms) | **11,311 µs (11.3 ms)** | **-74.3%** |
| Frames over 16.7 ms (60 Hz) budget | 245 / 445 (55.1%) | **153 / 525 (29.1%)** | **-26.0 pp** |
| Cold startup (`am start -W -S`, median of 3) | 4,008 ms (emulator) | **2,559 ms** (`mock`: 3,122 / 2,224 / 2,559) | **-36.2%** |
| Warm/Hot resume (`am start -W`) | 51–254 ms | **167 ms** (`LaunchState: HOT`) | Under 1 s target |
| Process memory (`dumpsys meminfo`) | 234,474 KiB PSS / 369,808 KiB RSS | 272,331 KiB PSS / 396,668 KiB RSS (`mock`) | Separate `mock` APK sample |

### Physical Device (`vivo V2403`, `10BEAY0E8X00393`, Debug `mock`)

| Metric | Before (unlocked) | After (lockscreen active) | Status |
| --- | ---: | ---: | --- |
| Cold startup (`am start -W -S`) | 6,951 / 4,208 / 3,284 ms (median 4,208 ms) | Blocked (`mDreamingLockscreen=true`) | Blocked on lockscreen |
| Hot resume | 208 ms | Blocked (`mDreamingLockscreen=true`) | Blocked on lockscreen |
| Memory (`dumpsys meminfo`) | 387,498 KiB PSS / 477,772 KiB RSS | 257,052 KiB PSS / 347,696 KiB RSS | Measured |

### APK Size Comparison (`v0.1.0+1`)

| Configuration | Before (bytes) | After (bytes) | Delta |
| --- | ---: | ---: | ---: |
| `production-unsigned` (`arm64-v8a`) | 21,947,014 | **21,816,122** | **-130,892 bytes** |
| `staging-unsigned` (`arm64-v8a`) | 21,947,014 | **21,816,122** | **-130,892 bytes** |
| `emulator-usb` (`arm64-v8a`) | 88,102,462 | **88,109,198** | +6,736 bytes |
| `emulator` (`x86_64`) | 75,760,063 | **74,110,059** | -1,650,004 bytes |
| `mock` (`arm64-v8a`, `armeabi-v7a`, `x86_64`) | 161,367,863 | **161,388,019** | +20,156 bytes |

## 6. Verification & Regression Results

- `dart format --output=none --set-exit-if-changed lib test integration_test`: **Passed** (57 files, 0 changed).
- `flutter analyze --no-pub`: **Passed** (0 issues).
- `flutter test --no-pub --concurrency=2 --reporter compact`: **Passed** (**78 passed, 0 failed**, including `performance_benchmark_test.dart`, `analytics_page_test.dart` caching tests, `cash_flow_test.dart`, `responsive_audit_test.dart`, `mock_workspace_test.dart`, and `auth_landing_test.dart`).
- `npm --prefix rules-tests run test:emulator`: **Passed** (**17 passed, 0 failed**).
- `integration_test/mock_workspace_test.dart` on `Pixel_10` AVD: **Passed** (51 s).
- `integration_test/firebase_emulator_test.dart` on `Pixel_10` AVD: **Passed** (65 s).
- `./scripts/trackx-build.ps1 -Action Verify`: **Passed** (33 archived APKs and all `releases/latest/manifest.json` pointers verified).
- **Not Executed / Blocked**: Physical unlocked profile/release-mode CPU & frame profiling on `vivo V2403` (blocked on device lockscreen and absence of signed staging/production Firebase client options); 10,000-row Firestore emulator stress run (covered up to 1,000 rows in Firestore emulator and 5,000/10,000 in unit suite); Android `isMinifyEnabled`/`shrinkResources` R8 verification (left unchanged pending signed staging ProGuard validation).

## 7. Remaining Bottlenecks & Future Opportunities

- **Debug AVD UI p95 (`67.3 ms`) vs 60 Hz (`16.7 ms`)**: Debug JIT compilation, instrumentation, and AVD software/nested virtualization inflate UI frame times; profile/release AOT profiling on an unlocked physical device is required to establish true release frame rates.
- **R8 Code & Resource Shrinking**: Enabling `isMinifyEnabled = true` and `isShrinkResources = true` in `android/app/build.gradle.kts` (with verified Firebase/Play Integrity ProGuard keep rules) can further reduce the 20.8 MB release APK size once signed staging builds are validated.
- **Unanchored Past Balance Trend**: Walking backwards from the current wallet balance preserves exactness without extra Firestore reads; future work could optionally add server-side period snapshots if cross-month historical trend lines are prioritized over Spark read cost.
