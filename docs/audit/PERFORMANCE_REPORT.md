# TrackX performance and Spark audit

## Prompt 4 local measurements

Host HP Pavilion 15-eg3xxx, Intel Core i7-1360P, 16 logical processors and approximately 16 GiB RAM, Windows. Device Pixel_10 AVD, Android API 37 x86_64 at 1080 × 2424 pixels and density 420. The app used debug mode and local Firebase emulators. An Android System UI timeout appeared in an early capture pass. The measurements include host and instrumentation overhead.

| Measurement | Status | Observation |
| --- | --- | --- |
| Empty and single-entry flow | Passed | The Android suite exercised registration, zero balances, and the first transaction. |
| 100-row real Firestore emulator | Passed | 100 records, 5 page requests including the final empty page, 479 ms paging, 9,644 ms for additional seeded writes. |
| 1,000-row real Firestore emulator | Passed | 1,000 records, 41 page requests including the final empty page, 2,183 ms paging, 95,253 ms for additional seeded writes. The test rechecked both wallets and all entries. |
| 5,000 and 10,000 client fixtures | Passed | The 5,000-row report calculated exact totals. The 10,000-entry simulated repository triggered the existing guard after 51 bounded requests. No 10,000-write Firestore emulator run was performed. |
| Transaction confirmation | Passed | Developer harness measured from Save to confirmed balance on Pixel_10 x86_64 AVD (debug, local emulator): credit-confirmation 1,351 ms, debit-confirmation 1,891 ms, adjustment-confirmation 1,432 ms. Test frames, route and sheet animations, and Firebase emulator traffic contribute to elapsed time. |
| Debug Flutter frame timings | Passed | 445 frames sampled during the full Android integration pass: UI p95 = 118,262 us (118.3 ms), raster p95 = 44,045 us (44.0 ms), 245 frames over the 16.7 ms 60 Hz budget. The 16.7 ms reference is a 60 Hz target. Debug AVD samples with instrumentation overhead cannot establish a failure rate for signed physical release builds. |
| Android cold, resumed and memory | Passed | Managed x86_64 emulator APK (`com.srishanth.trackx.finalpass`) after restart recovery: `adb shell am start -W -S` reported 4,822 ms, 4,008 ms, and 4,002 ms cold totals (median 4,008 ms). Launcher-return waits were 254 ms, 51 ms, and 179 ms; Android classified these `UNKNOWN (0)`, so they are resume waits only. One `dumpsys meminfo` sample reported 234,474 KiB TOTAL PSS, 369,808 KiB TOTAL RSS, and 79 KiB TOTAL SWAP PSS. |
| Isolated release profiling | Not Executed | Physical staging performance, first usable cloud data, repeated profile-mode jank, long-scroll frame traces, listener allocation profiles, and production quota consumption were not measured. |

The application retains one active Auth stream and uses one-shot Firestore reads. Home requests four recent entries. Logs requests 25 and uses cursor pagination. Reports request no more than 100 at a time and stop at the 5,001st record within the period. Restoring a previous tab can reuse its loaded state until refresh or invalidation. Source and the paging runs support a bounded query model. Actual cloud cost is unmeasured. [Firebase Firestore pricing](https://firebase.google.com/docs/firestore/pricing)

## Historical measurements

On the disposable Pixel_10 AVD, Android API 37, `adb shell am start -W -S` measured three cold launches of the archived universal preview APK `b891fdb5a96f`: **5,246 ms, 4,232 ms, and 4,082 ms** Android launch total. Median 4,232 ms. Returning from the launcher reported **246 ms, 68 ms, and 49 ms** wait time. Android classified these as `UNKNOWN (0)`, so report them as resume waits only. One `dumpsys meminfo` sample was **198,189 KiB PSS** and **315,020 KiB RSS**.

These measurements are from a debug build with sample Home data under a local emulator. They do not measure signed release startup, Firebase startup, first usable data, user-visible jank, or production device memory. The synthetic 5,000-entry Dart test measures client-side paging and aggregation separately from network and chart rendering. See the [QA report](QA_TEST_REPORT.md) for its run result.

## Query behavior and cost model

The app has one Auth state stream per active session gate. Home, Settings, Logs, and Analytics issue one-shot reads. Source review found no Firestore snapshot subscriptions. Opening a tab again refreshes it from the server. A failed or abandoned report can still finish an in-flight request. Changing tabs or periods prevents older pages from continuing. Logs have 25-entry pages. Analytics requests at most 100 documents per page, scans up to 5,001 entries to enforce the 5,000-entry coverage cap, and reports an explicit failure for larger periods. Reports share exact integer totals with a textual alternative to charts.

| Scenario per account/day | Assumptions | Estimated document reads | Estimated writes |
| --- | --- | ---: | ---: |
| Typical personal usage | One session check, four Home opens, five writes and balance refreshes, two Logs pages, one 150-entry General report, and one Settings profile read | 237 | 15 |
| Heavy usage | One session check, ten Home opens, 100 writes and refreshes, four Logs pages, three 5,000-entry General reports, and five Settings reads | 15,630 | 300 |

The estimates include three transaction document reads and three writes per successful operation. They exclude Rules-dependent reads, indexes, empty-query minimums, retries, and network overhead. Free quota is shared per Firebase project. A single configured free database currently includes 50,000 document reads, 20,000 writes, 20,000 deletes per day, 1 GiB storage, and 10 GiB outbound transfer per month. Repeated heavy report refreshes across a few accounts can approach the read limit. These are arithmetic estimates. No Firebase console usage was measured. [Firestore pricing](https://firebase.google.com/docs/firestore/pricing)

The repository uses Auth, Firestore, and the App Check client. It contains no Cloud Functions project or production-paid infrastructure. TTL deletes, managed backups, restore/clone, and point-in-time recovery require billing and are unused. The Play Integrity standard API has its own quota and needs registration and monitoring. Spark and Mumbai remain the approved targets. [Firebase pricing plans](https://firebase.google.com/docs/projects/billing/firebase-pricing-plans) · [Firebase App Check quotas](https://firebase.google.com/docs/app-check)

## Remaining measurements

Signed-device cold/warm startup, frame timing, chart rendering under load, long-Logs scrolling, slow-network latency, sustained memory, and real Firestore read counts remain unmeasured. Multi-page reads use separate Firestore requests. Concurrent occurrence edits can move an item across a cursor, which is why a manual refresh is available. A coherent reporting snapshot or an invalidation policy remains a product and cost decision.
