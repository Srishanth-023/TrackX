#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ "$(uname -s)" == Darwin ]] || { echo "iOS native setup requires macOS."; exit 1; }
flutter --version
flutter --version --machine | python3 -c 'import json,sys; assert json.load(sys.stdin)["frameworkVersion"] == "3.44.5", "Install Flutter 3.44.5"'
xcodebuild -version
swift --version | python3 -c 'import re,sys; m=re.search(r"Swift version (\d+)\.(\d+)",sys.stdin.read()); assert m and tuple(map(int,m.groups())) >= (6,2), "Firebase iOS SDK requires Swift 6.2 or later (Xcode 26+)"'
flutter pub get --enforce-lockfile
cd ios_app
flutter pub get --enforce-lockfile
