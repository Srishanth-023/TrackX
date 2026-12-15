# TrackX Software Bill of Materials (SBOM) & License Inventory

Generated from `flutter pub deps --json` (`pubspec.lock`) and `rules-tests/package.json`.

## 1. Runtime & Build Application Dependencies (Pub)

| Package | Version | Kind | Source |
| --- | --- | --- | --- |
| `cloud_firestore` | `7.2.0` | Direct | `hosted` |
| `firebase_app_check` | `0.5.2` | Direct | `hosted` |
| `firebase_auth` | `7.1.0` | Direct | `hosted` |
| `firebase_core` | `5.2.0` | Direct | `hosted` |
| `fl_chart` | `1.3.1` | Direct | `hosted` |
| `timezone` | `0.11.2` | Direct | `hosted` |
| `_flutterfire_internals` | `1.4.0` | Transitive | `hosted` |
| `async` | `2.13.1` | Transitive | `hosted` |
| `boolean_selector` | `2.1.2` | Transitive | `hosted` |
| `characters` | `1.4.1` | Transitive | `hosted` |
| `clock` | `1.1.2` | Transitive | `hosted` |
| `cloud_firestore_platform_interface` | `8.2.0` | Transitive | `hosted` |
| `cloud_firestore_web` | `5.9.0` | Transitive | `hosted` |
| `collection` | `1.19.1` | Transitive | `hosted` |
| `equatable` | `3.0.0` | Transitive | `hosted` |
| `fake_async` | `1.3.3` | Transitive | `hosted` |
| `file` | `7.0.1` | Transitive | `hosted` |
| `firebase_app_check_platform_interface` | `0.5.2+4` | Transitive | `hosted` |
| `firebase_app_check_web` | `0.3.2+4` | Transitive | `hosted` |
| `firebase_auth_platform_interface` | `9.2.0` | Transitive | `hosted` |
| `firebase_auth_web` | `6.4.0` | Transitive | `hosted` |
| `firebase_core_platform_interface` | `8.2.0` | Transitive | `hosted` |
| `firebase_core_web` | `4.2.0` | Transitive | `hosted` |
| `http` | `1.6.0` | Transitive | `hosted` |
| `http_parser` | `4.1.2` | Transitive | `hosted` |
| `leak_tracker` | `11.0.2` | Transitive | `hosted` |
| `leak_tracker_flutter_testing` | `3.0.10` | Transitive | `hosted` |
| `leak_tracker_testing` | `3.0.2` | Transitive | `hosted` |
| `lints` | `6.1.0` | Transitive | `hosted` |
| `matcher` | `0.12.19` | Transitive | `hosted` |
| `material_color_utilities` | `0.13.0` | Transitive | `hosted` |
| `meta` | `1.18.0` | Transitive | `hosted` |
| `path` | `1.9.1` | Transitive | `hosted` |
| `platform` | `3.2.0` | Transitive | `hosted` |
| `plugin_platform_interface` | `2.1.8` | Transitive | `hosted` |
| `process` | `5.0.6` | Transitive | `hosted` |
| `source_span` | `1.10.2` | Transitive | `hosted` |
| `stack_trace` | `1.12.1` | Transitive | `hosted` |
| `stream_channel` | `2.1.4` | Transitive | `hosted` |
| `string_scanner` | `1.4.1` | Transitive | `hosted` |
| `sync_http` | `0.3.1` | Transitive | `hosted` |
| `term_glyph` | `1.2.2` | Transitive | `hosted` |
| `test_api` | `0.7.11` | Transitive | `hosted` |
| `typed_data` | `1.4.0` | transitive | `hosted` |
| `vector_math` | `2.2.0` | Transitive | `hosted` |
| `vm_service` | `15.4.0` | Transitive | `hosted` |
| `web` | `1.1.1` | Transitive | `hosted` |
| `webdriver` | `3.2.0` | Transitive | `hosted` |
| `flutter_lints` | `6.0.0` | Dev | `hosted` |

## 2. Native Android & Font Attributions

- `androidx.biometric:biometric:1.1.0` (`android/app/build.gradle.kts`, Apache-2.0)
- `Inter` variable font (`assets/fonts/Inter-OFL.txt`, SIL Open Font License 1.1, registered via `LicenseRegistry` in `lib/main.dart`)
- `Noto Sans Devanagari` variable font (`assets/fonts/NotoSansDevanagari-OFL.txt`, SIL OFL 1.1, registered via `LicenseRegistry`)
- `Noto Sans Tamil` variable font (`assets/fonts/NotoSansTamil-OFL.txt`, SIL OFL 1.1, registered via `LicenseRegistry`)

## 3. Rules & Emulator Tooling (`rules-tests/package.json` — dev/CI only, not shipped in APK/AAB)

- `@firebase/rules-unit-testing`: `5.0.0`
- `firebase`: `12.10.0`
- `firebase-tools`: `15.40.0` (with npm `overrides`: `@grpc/grpc-js: 1.13.7`, `tar: ^8.1.8`)

## 4. Advisory Scan Status

- **Pub / OSV (`https://api.osv.dev/v1/querybatch`)**: `0` affected out of `49` locked hosted packages.
- **Rules/Emulator npm audit**: `0` critical, `0` high, `14` moderate (dev/emulator tooling only, excluded from Android builds).
