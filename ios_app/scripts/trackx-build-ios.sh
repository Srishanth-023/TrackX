#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo "Production iOS builds require macOS and Xcode."; exit 1; }
: "${TRACKX_IOS_CLIENT_OPTIONS:?Set the path to your private production JSON}"
: "${TRACKX_IOS_EXPORT_OPTIONS:?Set the path to your Xcode export options plist}"
[[ -f "$TRACKX_IOS_CLIENT_OPTIONS" && -f "$TRACKX_IOS_EXPORT_OPTIONS" ]] || { echo "Configuration file missing."; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit reviewed source before building."; exit 1; }
read -r -p "Application version [0.1.0]: " version
version=${version:-0.1.0}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Expected X.Y.Z."; exit 1; }
build=$(python3 - <<'PY'
import json, os, pathlib
floor=int(os.environ.get("TRACKX_IOS_BUILD_FLOOR","0"))
for path in pathlib.Path("releases/production").glob("v*/build-*/metadata.json"):
    floor=max(floor,int(json.loads(path.read_text())["build"]))
print(floor+1)
PY
)
destination="releases/production/v$version/build-$build"
[[ ! -e "$destination" ]] || { echo "Archive already exists."; exit 1; }
echo "Production $version build $build; signed App Store archive."
read -r -p "Proceed? [y/N] " confirmation
[[ "$confirmation" == y || "$confirmation" == Y ]] || exit 1
bash scripts/setup-ios.sh
flutter build ipa --release --flavor production --no-pub --dart-define-from-file="$TRACKX_IOS_CLIENT_OPTIONS" --build-name="$version" --build-number="$build" --export-options-plist="$TRACKX_IOS_EXPORT_OPTIONS"
archive="build/ios/archive/Runner.xcarchive"
[[ -d "$archive" ]] || { echo "Xcode archive missing."; exit 1; }
shopt -s nullglob
ipas=(build/ios/ipa/*.ipa)
[[ ${#ipas[@]} == 1 ]] || { echo "Expected exactly one IPA."; exit 1; }
mkdir -p "$(dirname "$destination")"
temp=$(mktemp -d "$(dirname "$destination")/.archive.XXXXXX")
trap 'rm -rf "$temp"' EXIT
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
    with f.open("rb") as stream: digest=hashlib.file_digest(stream,"sha256").hexdigest()
    items.append({"file":f.name,"bytes":f.stat().st_size,"sha256":digest})
(p/"SHA256SUMS.txt").write_text("".join(i["sha256"]+"  "+i["file"]+"\n" for i in items))
(p/"metadata.json").write_text(json.dumps({"version":sys.argv[2],"build":int(sys.argv[3]),"commit":subprocess.check_output(["git","rev-parse","HEAD"],text=True).strip(),"firebase":"trackx-23","createdAt":datetime.datetime.now(datetime.timezone.utc).isoformat(),"status":"signature verified; device and release review pending","artifacts":items},indent=2)+"\n")
PY
(cd "$temp" && shasum -a 256 -c SHA256SUMS.txt)
mv -n "$temp" "$destination"
echo "Archived: $destination"
