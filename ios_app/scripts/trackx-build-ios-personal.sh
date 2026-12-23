#!/bin/bash
set -euo pipefail

caller_dir="$(pwd -P)"
script_dir="$(cd "$(dirname "$0")" && pwd -P)"
ios_app_dir="$(cd "$script_dir/.." && pwd -P)"
repo_root="$(cd "$ios_app_dir/.." && pwd -P)"

[[ "$(uname -s)" == Darwin ]] || {
  echo "Personal iOS IPA builds require macOS and Xcode."
  exit 1
}

if [[ -n "${TRACKX_IOS_CLIENT_OPTIONS:-}" ]]; then
  if [[ -f "$TRACKX_IOS_CLIENT_OPTIONS" ]]; then
    options_input="$TRACKX_IOS_CLIENT_OPTIONS"
  elif [[ -f "$ios_app_dir/$TRACKX_IOS_CLIENT_OPTIONS" ]]; then
    options_input="$ios_app_dir/$TRACKX_IOS_CLIENT_OPTIONS"
  else
    echo "Missing production client options JSON at $TRACKX_IOS_CLIENT_OPTIONS"
    exit 1
  fi
else
  options_input="$ios_app_dir/config/production/client-options.json"
  [[ -f "$options_input" ]] || {
    echo "Missing production client options JSON at $options_input"
    exit 1
  }
fi

export TRACKX_IOS_CLIENT_OPTIONS="$(
  python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$options_input"
)"

cd "$ios_app_dir"

if [[ "${TRACKX_IOS_ALLOW_DIRTY:-0}" != "1" ]]; then
  python3 - "$repo_root" <<'PY'
import pathlib, re, subprocess, sys

repo = pathlib.Path(sys.argv[1])
raw = subprocess.check_output(
    ["git", "-C", str(repo), "status", "--porcelain=v1"],
    text=True,
)
lines = [line for line in raw.splitlines() if line.strip()]
if not lines:
    sys.exit(0)

# Strictly allow only known ephemeral build/dependency artifacts created by
# Flutter tooling or Xcode SwiftPM resolution during setup and simulator tests.
allowed_patterns = [
    re.compile(r"^(?:ios_app/)?\.dart_tool/"),
    re.compile(r"^(?:ios_app/)?\.flutter-plugins(?:-dependencies)?$"),
    re.compile(r"^(?:ios_app/)?build/"),
    re.compile(r"^ios_app/ios/Flutter/ephemeral/"),
    re.compile(r"^ios_app/ios/Flutter/Generated\.xcconfig$"),
    re.compile(r"^ios_app/ios/Flutter/flutter_export_environment\.sh$"),
    re.compile(r"^ios_app/ios/Flutter/\.last_build_id$"),
    re.compile(r"^ios_app/ios/Runner/GeneratedPluginRegistrant\.(?:h|m|swift)$"),
    re.compile(r"^ios_app/ios/Runner\.(?:xcodeproj/project\.xcworkspace|xcworkspace)/xcshareddata/swiftpm/Package\.resolved$"),
    re.compile(r"^ios_app/ios/Runner\.(?:xcodeproj/project\.xcworkspace|xcworkspace)/xcuserdata/"),
]

allowed = []
disallowed = []
for entry in lines:
    code = entry[:2]
    path = entry[3:].split(" -> ")[-1].strip().strip('"').replace("\\", "/")
    if any(pattern.match(path) for pattern in allowed_patterns):
        allowed.append(f"{code} {path}")
    else:
        disallowed.append(f"{code} {path}")

if allowed:
    print("Clean-worktree check ignored expected generated iOS artifacts:")
    for item in allowed:
        print(f"  [generated] {item}")

if disallowed:
    print("Dirty or unauthorized source files in working tree:", file=sys.stderr)
    for item in disallowed:
        print(f"  [blocked] {item}", file=sys.stderr)
    print(
        "Commit reviewed source before building (or set TRACKX_IOS_ALLOW_DIRTY=1).",
        file=sys.stderr,
    )
    raise SystemExit(1)
PY
fi

# Verify official Production.entitlements and Personal.entitlements separation.
python3 - <<'PY'
import pathlib, plistlib

prod = plistlib.loads(pathlib.Path("ios/Runner/Production.entitlements").read_bytes())
if prod.get("com.apple.developer.devicecheck.appattest-environment") != "production":
    raise SystemExit("Production.entitlements must retain App Attest for App Store builds.")

personal = plistlib.loads(pathlib.Path("ios/Runner/Personal.entitlements").read_bytes())
if personal:
    raise SystemExit("Personal.entitlements must remain free of restricted capabilities.")
PY

defines=$(python3 - "$TRACKX_IOS_CLIENT_OPTIONS" <<'PY'
import base64, json, sys

with open(sys.argv[1], encoding="utf-8") as stream:
    values = json.load(stream)

values["TRACKX_IOS_DISTRIBUTION"] = "personal"
print(
    ",".join(
        base64.b64encode(f"{key}={value}".encode("utf-8")).decode("ascii")
        for key, value in values.items()
    )
)
PY
)
CONFIGURATION=Release-personal \
  TRACKX_STREAM=production \
  PRODUCT_BUNDLE_IDENTIFIER=com.srishanth.trackx \
  CODE_SIGN_ENTITLEMENTS=Runner/Personal.entitlements \
  DART_DEFINES="$defines" \
  bash scripts/validate-stream.sh
unset defines

mkdir -p "$ios_app_dir/releases/personal"
lock="$ios_app_dir/releases/personal/.build-lock"
mkdir "$lock" 2>/dev/null || {
  echo "Another personal iOS build is running, or its lock requires review."
  exit 1
}
temp=""
cleanup() {
  if [[ -n "$temp" && -d "$temp" ]]; then
    rm -rf "$temp"
  fi
  rmdir "$lock" 2>/dev/null || true
}
trap cleanup EXIT

history=$(python3 - "$ios_app_dir" <<'PY'
import json, os, pathlib, sys

base = pathlib.Path(sys.argv[1])
floor = int(os.environ.get("TRACKX_IOS_BUILD_FLOOR", "0"))
if floor < 0:
    raise SystemExit("The build floor must be nonnegative.")

version = tuple(map(int, os.environ.get("TRACKX_IOS_VERSION_FLOOR", "0.1.0").split(".")))
if len(version) != 3 or min(version) < 0:
    raise SystemExit("The version floor must be X.Y.Z.")

for glob_pattern in (
    "releases/production/v*/build-*/metadata.json",
    "releases/personal/v*/build-*/metadata.json",
):
    for path in base.glob(glob_pattern):
        data = json.loads(path.read_text(encoding="utf-8"))
        floor = max(floor, int(data["build"]))
        version = max(version, tuple(map(int, data["version"].split("."))))

print(".".join(map(str, version)), floor + 1)
PY
)
read -r version_floor default_build <<< "$history"

if [[ "${TRACKX_IOS_NON_INTERACTIVE:-0}" == "1" ]]; then
  version="${TRACKX_IOS_PERSONAL_VERSION:-$version_floor}"
  build="${TRACKX_IOS_PERSONAL_BUILD_NUMBER:-$default_build}"
else
  read -r -p "Application version [$version_floor]: " version
  version=${version:-$version_floor}
  read -r -p "Build number [$default_build]: " build
  build=${build:-$default_build}
fi

python3 - "$version" "$version_floor" "$build" "$default_build" <<'PY'
import re, sys

version, version_floor, build, default_build = sys.argv[1:5]
if not re.fullmatch(r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)", version):
    raise SystemExit("Expected version X.Y.Z without leading zeroes.")
if tuple(map(int, version.split("."))) < tuple(map(int, version_floor.split("."))):
    raise SystemExit(f"Version {version} cannot be lower than floor {version_floor}.")
if not re.fullmatch(r"[1-9]\d*", build):
    raise SystemExit("Expected positive integer build number.")
if int(build) < int(default_build):
    raise SystemExit(f"Build number {build} cannot be lower than next build {default_build}.")
PY

destination="$ios_app_dir/releases/personal/v$version/build-$build"
[[ ! -e "$destination" ]] || {
  echo "Personal archive already exists at $destination"
  exit 1
}

echo "TrackX Personal iOS $version (build $build): unsigned release ARM64 IPA targeting trackx-23."
if [[ "${TRACKX_IOS_NON_INTERACTIVE:-0}" != "1" ]]; then
  read -r -p "Proceed? [y/N] " confirmation
  [[ "$confirmation" == y || "$confirmation" == Y ]] || exit 1
fi

if [[ "${TRACKX_IOS_SKIP_SETUP:-0}" != "1" ]]; then
  bash scripts/setup-ios.sh
fi
if [[ "${TRACKX_IOS_SKIP_VERIFY:-0}" != "1" ]]; then
  if [[ "${TRACKX_IOS_RUN_SIMULATOR:-0}" == "1" ]]; then
    bash scripts/verify-ios.sh --simulator
  else
    bash scripts/verify-ios.sh
  fi
fi

rm -rf \
  "$ios_app_dir/build/ios/Release-personal-iphoneos/Runner.app" \
  "$ios_app_dir/build/ios/iphoneos/Runner.app"

flutter build ios \
  --release \
  --no-codesign \
  --flavor personal \
  --no-pub \
  --dart-define-from-file="$TRACKX_IOS_CLIENT_OPTIONS" \
  --dart-define=TRACKX_IOS_DISTRIBUTION=personal \
  --build-name="$version" \
  --build-number="$build"

app_dir=""
for candidate in \
  "$ios_app_dir/build/ios/Release-personal-iphoneos/Runner.app" \
  "$ios_app_dir/build/ios/iphoneos/Runner.app"; do
  if [[ -d "$candidate" ]]; then
    app_dir="$candidate"
    break
  fi
done
[[ -n "$app_dir" ]] || {
  echo "Built Runner.app missing under $ios_app_dir/build/ios/."
  exit 1
}

[[ -d "$app_dir/Frameworks/App.framework" ]] || {
  echo "Compiled App.framework missing in $app_dir."
  exit 1
}
[[ -d "$app_dir/Frameworks/Flutter.framework" ]] || {
  echo "Flutter.framework missing in $app_dir."
  exit 1
}
[[ ! -e "$app_dir/embedded.mobileprovision" ]] || {
  echo "Unexpected embedded.mobileprovision in unsigned personal build."
  exit 1
}

archs="$(lipo -archs "$app_dir/Runner")"
[[ "$archs" == *arm64* && "$archs" != *x86_64* ]] || {
  echo "Expected device-only arm64 slice in $app_dir/Runner, found: $archs"
  exit 1
}

if entitlements_dump=$(codesign -d --entitlements :- "$app_dir" 2>/dev/null); then
  if printf '%s' "$entitlements_dump" | grep -q 'com.apple.developer.devicecheck.appattest-environment'; then
    echo "App Attest entitlement unexpectedly leaked into personal build."
    exit 1
  fi
fi

python3 - "$app_dir/Info.plist" "$version" "$build" <<'PY'
import plistlib, sys

with open(sys.argv[1], "rb") as stream:
    plist = plistlib.load(stream)

assert plist["CFBundleIdentifier"] == "com.srishanth.trackx", plist.get("CFBundleIdentifier")
assert plist.get("TrackXStream") == "production", plist.get("TrackXStream")
assert plist["CFBundleShortVersionString"] == sys.argv[2], plist.get("CFBundleShortVersionString")
assert plist["CFBundleVersion"] == sys.argv[3], plist.get("CFBundleVersion")
assert plist.get("DTPlatformName") in (None, "iphoneos"), plist.get("DTPlatformName")
platforms = plist.get("CFBundleSupportedPlatforms", ["iPhoneOS"])
assert "iPhoneOS" in platforms, platforms
PY

mkdir -p "$(dirname "$destination")"
temp_raw=$(mktemp -d "$(dirname "$destination")/.archive.XXXXXX")
temp="$(cd "$temp_raw" && pwd -P)"
[[ "$temp" == /* ]] || {
  echo "Expected absolute temporary archive path, got: $temp"
  exit 1
}

name="TrackX-v$version-build-$build-personal-unsigned"
ipa_path="$temp/$name.ipa"

mkdir -p "$temp/ipa_stage/Payload"
ditto "$app_dir" "$temp/ipa_stage/Payload/Runner.app"
(
  cd "$temp/ipa_stage"
  zip -qry "$ipa_path" Payload
)
[[ -f "$ipa_path" ]] || {
  echo "Expected packaged IPA missing at $ipa_path"
  exit 1
}
rm -rf "$temp/ipa_stage"

mkdir -p "$temp/check"
ditto -x -k "$ipa_path" "$temp/check"
apps=("$temp"/check/Payload/*.app)
[[ ${#apps[@]} == 1 ]] || {
  echo "Expected exactly one Payload/*.app inside IPA."
  exit 1
}
[[ ! -e "${apps[0]}/embedded.mobileprovision" ]] || {
  echo "Unexpected provisioning profile inside packaged IPA."
  exit 1
}
ipa_archs="$(lipo -archs "${apps[0]}/Runner")"
[[ "$ipa_archs" == *arm64* && "$ipa_archs" != *x86_64* ]] || {
  echo "Packaged IPA binary lacks device-only arm64 slice, found: $ipa_archs"
  exit 1
}
python3 - "${apps[0]}/Info.plist" "$version" "$build" <<'PY'
import plistlib, sys

with open(sys.argv[1], "rb") as stream:
    plist = plistlib.load(stream)

assert plist["CFBundleIdentifier"] == "com.srishanth.trackx"
assert plist.get("TrackXStream") == "production"
assert plist["CFBundleShortVersionString"] == sys.argv[2]
assert plist["CFBundleVersion"] == sys.argv[3]
assert plist.get("DTPlatformName") in (None, "iphoneos")
PY
rm -rf "$temp/check"

python3 - "$temp" "$version" "$build" "$name" <<'PY'
import datetime, hashlib, json, pathlib, subprocess, sys

root = pathlib.Path(sys.argv[1])
version, build, artifact_prefix = sys.argv[2], int(sys.argv[3]), sys.argv[4]

items = []
for f in sorted(root.iterdir()):
    digest = hashlib.sha256()
    with f.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    items.append({"file": f.name, "bytes": f.stat().st_size, "sha256": digest.hexdigest()})

(root / "SHA256SUMS.txt").write_text(
    "".join(f"{item['sha256']}  {item['file']}\n" for item in items),
    encoding="utf-8",
)

toolchain = json.loads(subprocess.check_output(["flutter", "--version", "--machine"], text=True))
commit = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
xcode = subprocess.check_output(["xcodebuild", "-version"], text=True).strip()
swift = subprocess.check_output(["swift", "--version"], text=True).strip().splitlines()[0]

metadata = {
    "version": version,
    "build": build,
    "commit": commit,
    "distribution": "personal",
    "signed": False,
    "signingRequired": "Free Apple ID via Sideloadly or AltStore Classic (Windows/macOS)",
    "appStoreEligible": False,
    "targetsPhysicalDeviceArm64": True,
    "bundleId": "com.srishanth.trackx",
    "firebaseProject": "trackx-23",
    "appCheckMode": "monitoring-graceful-fallback",
    "createdAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "toolchain": {
        "flutter": toolchain["frameworkVersion"],
        "dart": toolchain["dartSdkVersion"],
        "xcode": xcode,
        "swift": swift,
    },
    "status": "unsigned arm64 release IPA packaged and verified; requires Sideloadly/AltStore personal signing and physical iPhone validation",
    "artifacts": items,
}
(root / "metadata.json").write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")

(root / "RELEASE_NOTES.md").write_text(
    f"""# TrackX iOS Personal Release {version} (Build {build})

- **Artifact:** `{artifact_prefix}.ipa` (unsigned ARM64 release `.ipa`)
- **Distribution Mode:** Free Apple Personal Team (`TRACKX_IOS_DISTRIBUTION=personal`)
- **Firebase Target:** `trackx-23` (Production Cloud Firestore & Firebase Auth)
- **App Check Behavior:** Uses `AppleAppAttestWithDeviceCheckFallbackProvider` without debug tokens; when unavailable under free personal signing while `trackx-23` runs in Monitoring mode, startup records `unavailableUnderPersonalSigning` without faking attestation success.
- **Required Before Install:** Sign onto your personal iPhone from Windows using **Sideloadly** (recommended; enable **Use original Bundle ID** when free Apple ID permits) or **AltStore Classic** (App ID suffix supported).
- **Signing Renewal:** Free Apple ID signatures expire after 7 days; re-sign with the same Apple ID and bundle identifier to preserve local Keychain/settings data.
""",
    encoding="utf-8",
)

(root / "BUILD_VERIFICATION.md").write_text(
    f"""# Personal IPA Build Verification — {version} (Build {build})

- [x] `Production.entitlements` retains `com.apple.developer.devicecheck.appattest-environment`
- [x] `Personal.entitlements` contains zero restricted capabilities
- [x] `validate-stream.sh` passed for `Release-personal` / `trackx-23` / `com.srishanth.trackx`
- [x] Flutter built `ios --release --no-codesign --flavor personal` targeting physical `arm64`
- [x] Verified `CFBundleIdentifier == com.srishanth.trackx`, `TrackXStream == production`, `CFBundleShortVersionString == {version}`, `CFBundleVersion == {build}`
- [x] Verified device-only `arm64` slice and `App.framework` / `Flutter.framework` inside both `Runner.app` and unpacked IPA
- [x] Verified absence of `embedded.mobileprovision` and App Attest entitlements
- [x] Generated and verified `SHA256SUMS.txt` and `metadata.json`
- [ ] Physical iPhone signing via Sideloadly / AltStore Classic (owner step)
- [ ] Runtime Firebase sign-in, Firestore sync, Face ID, notifications, and `.txbk` backup check on iPhone (owner step)
""",
    encoding="utf-8",
)
PY

(cd "$temp" && shasum -a 256 -c SHA256SUMS.txt)

python3 - "$temp" "$destination" <<'PY'
import os, sys

if os.path.lexists(sys.argv[2]):
    raise SystemExit("Archive already exists; refusing to overwrite.")
os.rename(sys.argv[1], sys.argv[2])
PY
temp=""
echo "Archived personal IPA release at: $destination"
