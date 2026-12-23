#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dart format --output=none --set-exit-if-changed lib ios_app/lib ios_app/test ios_app/integration_test
flutter analyze --no-pub
flutter test --no-pub
cd ios_app
flutter analyze --no-pub
flutter test --no-pub
if [[ "${1:-}" == --simulator ]]; then
  device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; d=[d for group in json.load(sys.stdin)["devices"].values() for d in group if d["name"].startswith("iPhone")]; print(next((x["udid"] for x in d if x["state"]=="Booted"), d[0]["udid"]))')
  xcrun simctl boot "$device" || true
  xcrun simctl bootstatus "$device" -b
  flutter build ios --simulator --debug --flavor testing --no-pub --dart-define=TRACKX_STREAM=testing --dart-define=TRACKX_ENV=mock
  flutter test integration_test/ios_smoke_test.dart --no-pub -d "$device" --dart-define=TRACKX_STREAM=testing --dart-define=TRACKX_ENV=mock
fi
