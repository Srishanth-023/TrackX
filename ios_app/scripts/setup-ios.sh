#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ "$(uname -s)" == Darwin ]] || { echo "iOS native setup requires macOS."; exit 1; }
flutter --version
flutter --version --machine | python3 -c 'import json,sys; assert json.load(sys.stdin)["frameworkVersion"] == "3.44.5", "Install Flutter 3.44.5"'
xcodebuild -version
flutter pub get --enforce-lockfile
cd ios_app
flutter pub get --enforce-lockfile
