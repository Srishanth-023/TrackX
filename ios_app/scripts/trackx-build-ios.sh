#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo "Production iOS builds require macOS and Xcode."; exit 1; }
: "${TRACKX_IOS_CLIENT_OPTIONS:?Set the path to your private production JSON}"
: "${TRACKX_IOS_EXPORT_OPTIONS:?Set the path to your Xcode export options plist}"
[[ -f "$TRACKX_IOS_CLIENT_OPTIONS" && -f "$TRACKX_IOS_EXPORT_OPTIONS" ]] || { echo "Configuration file missing."; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit reviewed source before building."; exit 1; }
defines=$(python3 - "$TRACKX_IOS_CLIENT_OPTIONS" <<'PY'
import base64,json,sys
with open(sys.argv[1]) as stream:
    values=json.load(stream)
print(",".join(base64.b64encode(f"{key}={value}".encode()).decode() for key,value in values.items()))
PY
)
CONFIGURATION=Release-production TRACKX_STREAM=production PRODUCT_BUNDLE_IDENTIFIER=com.srishanth.trackx DART_DEFINES="$defines" bash scripts/validate-stream.sh
unset defines
if ! security find-identity -v -p codesigning | grep -q 'Apple Distribution:'; then
  echo "Install a valid Apple Distribution signing identity before building."
  exit 1
fi
mkdir -p releases/production
lock=releases/production/.build-lock
mkdir "$lock" 2>/dev/null || { echo "Another production build is running, or its lock requires review."; exit 1; }
temp=
cleanup() {
  if [[ -n "$temp" && -d "$temp" ]]; then rm -rf "$temp"; fi
  rmdir "$lock"
}
trap cleanup EXIT
history=$(python3 - <<'PY'
import json, os, pathlib
floor=int(os.environ.get("TRACKX_IOS_BUILD_FLOOR","0"))
if floor < 0:
    raise SystemExit("The build floor must be nonnegative.")
version=tuple(map(int,os.environ.get("TRACKX_IOS_VERSION_FLOOR","0.1.0").split(".")))
if len(version) != 3 or min(version) < 0:
    raise SystemExit("The version floor must be X.Y.Z.")
for path in pathlib.Path("releases/production").glob("v*/build-*/metadata.json"):
    data=json.loads(path.read_text())
    floor=max(floor,int(data["build"]))
    version=max(version,tuple(map(int,data["version"].split("."))))
print(".".join(map(str,version)), floor+1)
PY
)
read -r version_floor build <<< "$history"
read -r -p "Application version [$version_floor]: " version
version=${version:-$version_floor}
python3 - "$version" "$version_floor" <<'PY'
import re,sys
if not re.fullmatch(r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)",sys.argv[1]):
    raise SystemExit("Expected X.Y.Z without leading zeroes.")
if tuple(map(int,sys.argv[1].split("."))) < tuple(map(int,sys.argv[2].split("."))):
    raise SystemExit("Version cannot be lower than the verified release floor.")
PY
destination="releases/production/v$version/build-$build"
[[ ! -e "$destination" ]] || { echo "Archive already exists."; exit 1; }
echo "Production $version build $build; signed App Store archive."
read -r -p "Proceed? [y/N] " confirmation
[[ "$confirmation" == y || "$confirmation" == Y ]] || exit 1
bash scripts/setup-ios.sh
bash scripts/verify-ios.sh --simulator
flutter build ipa --release --flavor production --no-pub --dart-define-from-file="$TRACKX_IOS_CLIENT_OPTIONS" --build-name="$version" --build-number="$build" --export-options-plist="$TRACKX_IOS_EXPORT_OPTIONS"
archive="build/ios/archive/Runner.xcarchive"
[[ -d "$archive" ]] || { echo "Xcode archive missing."; exit 1; }
shopt -s nullglob
ipas=(build/ios/ipa/*.ipa)
[[ ${#ipas[@]} == 1 ]] || { echo "Expected exactly one IPA."; exit 1; }
mkdir -p "$(dirname "$destination")"
temp=$(mktemp -d "$(dirname "$destination")/.archive.XXXXXX")
name="TrackX-v$version-build-$build"
cp "${ipas[0]}" "$temp/$name.ipa"
ditto -c -k --keepParent "$archive" "$temp/$name.xcarchive.zip"
mkdir "$temp/check"
ditto -x -k "$temp/$name.ipa" "$temp/check"
apps=("$temp"/check/Payload/*.app)
[[ ${#apps[@]} == 1 ]] || exit 1
codesign --verify --deep --strict "${apps[0]}"
python3 - "${apps[0]}/Info.plist" "$version" "$build" <<'PY'
import plistlib,sys
with open(sys.argv[1],"rb") as f: p=plistlib.load(f)
assert p["CFBundleIdentifier"]=="com.srishanth.trackx"
assert p["CFBundleShortVersionString"]==sys.argv[2]
assert p["CFBundleVersion"]==sys.argv[3]
PY
rm -rf "$temp/check"
python3 - "$temp" "$version" "$build" <<'PY'
import datetime, hashlib, json, pathlib, subprocess, sys
p=pathlib.Path(sys.argv[1])
items=[]
for f in sorted(p.iterdir()):
    digest=hashlib.sha256()
    with f.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024*1024),b""):
            digest.update(chunk)
    items.append({"file":f.name,"bytes":f.stat().st_size,"sha256":digest.hexdigest()})
(p/"SHA256SUMS.txt").write_text("".join(i["sha256"]+"  "+i["file"]+"\n" for i in items))
toolchain=json.loads(subprocess.check_output(["flutter","--version","--machine"],text=True))
(p/"metadata.json").write_text(json.dumps({"version":sys.argv[2],"build":int(sys.argv[3]),"commit":subprocess.check_output(["git","rev-parse","HEAD"],text=True).strip(),"firebase":"trackx-23","createdAt":datetime.datetime.now(datetime.timezone.utc).isoformat(),"toolchain":{"flutter":toolchain["frameworkVersion"],"dart":toolchain["dartSdkVersion"],"xcode":subprocess.check_output(["xcodebuild","-version"],text=True).strip()},"status":"signature verified; simulator suite passed; device and release review pending","artifacts":items},indent=2)+"\n")
PY
(cd "$temp" && shasum -a 256 -c SHA256SUMS.txt)
python3 - "$temp" "$destination" <<'PY'
import os,sys
if os.path.lexists(sys.argv[2]):
    raise SystemExit("Archive already exists; refusing to overwrite.")
os.rename(sys.argv[1],sys.argv[2])
PY
temp=
echo "Archived: $destination"
