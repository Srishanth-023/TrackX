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
  device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; groups=json.load(sys.stdin)["devices"]; d=[d for key in sorted(groups, key=lambda k: tuple(int(x) for x in k.split("iOS-")[-1].split("-") if x.isdigit()), reverse=True) if "iOS-" in key for d in groups[key] if d["name"].startswith("iPhone")]; print(next((x["udid"] for x in d if x["state"]=="Booted"), d[0]["udid"]))')
  xcrun simctl boot "$device" || true
  xcrun simctl bootstatus "$device" -b
  flutter build ios --simulator --debug --flavor testing --no-pub --dart-define=TRACKX_STREAM=testing --dart-define=TRACKX_ENV=mock
  flutter test integration_test/ios_smoke_test.dart --no-pub -d "$device" --flavor testing --dart-define=TRACKX_STREAM=testing --dart-define=TRACKX_ENV=mock
fi
