#!/usr/bin/env bash
# Build the signed TrackX Production Google Play bundle (AAB) on Linux/macOS.
# Mirrors the Play part of scripts/trackx-build.ps1 (same flags, floor check and isolation scan).
#
#   scripts/build-play-aab.sh <version X.Y.Z> <build number> [client-options.json]
#
# Inputs (never passed on the command line, never printed):
#   client options JSON   arg 3, or $TRACKX_PRODUCTION_OPTIONS, or android/production-client-options.json
#   signing               TRACKX_KEYSTORE_FILE, TRACKX_KEYSTORE_PASSWORD, TRACKX_KEY_ALIAS, TRACKX_KEY_PASSWORD
#   optional              TRACKX_EXPECTED_CERT_SHA256 (hex, no colons) to pin the upload certificate,
#                         TRACKX_SKIP_DEP_VALIDATION=1 for a Flutter older than the pinned toolchain (scratch builds only)
# Output: build/play-release/v<version>+<build>/ (AAB, SHA256SUMS.txt, R8 mapping, Dart symbols). Git-ignored.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }
cd "$(dirname "$0")/.."

[ $# -ge 2 ] || die "usage: $0 <version X.Y.Z> <build number> [client-options.json]"
VERSION=$1; BUILD=$2; OPTIONS=${3:-${TRACKX_PRODUCTION_OPTIONS:-android/production-client-options.json}}
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version must be MAJOR.MINOR.PATCH"
[[ $BUILD =~ ^[1-9][0-9]*$ ]] || die "build number must be a positive integer"
for t in flutter python3 unzip sha256sum keytool; do command -v "$t" >/dev/null || die "missing tool: $t"; done

# 1. Build number must be above the verified published floor and any archived build.
python3 - "$VERSION" "$BUILD" <<'PY' || exit 1
import json, re, sys, glob
ver, build = sys.argv[1], int(sys.argv[2])
floor = json.load(open("releases/production-build-floor.json"))
assert floor["applicationId"] == "com.srishanth.trackx", "floor file has the wrong applicationId"
top = int(floor["buildNumber"])
for p in glob.glob("releases/**/metadata.json", recursive=True):
    try:
        m = json.load(open(p))
        if m.get("applicationId") == "com.srishanth.trackx": top = max(top, int(m.get("buildNumber", 0)))
    except Exception: pass
if build <= top:
    sys.exit(f"error: build number {build} must be higher than {top} (published floor / archive)")
key = lambda v: tuple(map(int, v.split(".")))
if key(ver) < key(floor["version"]):
    sys.exit(f"error: version {ver} is lower than the published floor {floor['version']}")
PY

# 2. Production client options: required keys, no testing keys, valid Firebase ids, not the demo project.
[ -f "$OPTIONS" ] || die "production client options not found ($OPTIONS). Download google-services values for com.srishanth.trackx from project trackx-23 (docs/FS.md)."
python3 - "$OPTIONS" <<'PY' || exit 1
import json, re, sys
o = json.load(open(sys.argv[1]))
bad = [k for k in o if k in ("TRACKX_ENV", "TRACKX_STREAM", "TRACKX_EMULATOR_USB") or k.upper().startswith("TRACKX_STAGING_")]
if bad: sys.exit(f"error: client options contain disallowed keys: {bad}")
for s in ("PROJECT_ID", "APP_ID", "API_KEY", "SENDER_ID"):
    if not str(o.get("TRACKX_PRODUCTION_" + s, "")).strip(): sys.exit(f"error: missing TRACKX_PRODUCTION_{s}")
pid, app, sid = (str(o["TRACKX_PRODUCTION_" + s]).strip() for s in ("PROJECT_ID", "APP_ID", "SENDER_ID"))
if not re.fullmatch(r"[a-z][a-z0-9-]{4,28}[a-z0-9]", pid) or pid.startswith("demo-"): sys.exit("error: invalid Firebase project id")
if not sid.isdigit() or not re.fullmatch(rf"1:{sid}:android:[0-9a-f]+", app): sys.exit("error: APP_ID / SENDER_ID mismatch")
if pid != "trackx-23": print(f"warning: project id is '{pid}', docs designate trackx-23 for Production", file=sys.stderr)
PY

# 3. Signing (env only) and a clean, committed tree so the build is reproducible.
for v in TRACKX_KEYSTORE_FILE TRACKX_KEYSTORE_PASSWORD TRACKX_KEY_ALIAS TRACKX_KEY_PASSWORD; do
  [ -n "${!v:-}" ] || die "$v is not set (see header). Do not put these in files in the repo."
done
[ -f "$TRACKX_KEYSTORE_FILE" ] || die "keystore not found: $TRACKX_KEYSTORE_FILE"
export TRACKX_SIGN_RELEASE=true
git diff --quiet && git diff --cached --quiet || die "working tree has uncommitted changes; commit first"
COMMIT=$(git rev-parse --short HEAD)

# 4. Build (same flags as the PowerShell builder's Play bundle).
OUT=build/play-release/v$VERSION+$BUILD
SYMBOLS=$OUT/dart-symbols
mkdir -p "$SYMBOLS"
extra=()
[ "${TRACKX_SKIP_DEP_VALIDATION:-}" = 1 ] && extra+=(--android-skip-build-dependency-validation)
echo "Building TrackX $VERSION+$BUILD ($COMMIT)..."
flutter build appbundle --flavor production --release --target-platform android-arm64 --obfuscate \
  --build-name "$VERSION" --build-number "$BUILD" \
  --dart-define=TRACKX_STREAM=production --dart-define=TRACKX_ENV=production --dart-define=TRACKX_DISTRIBUTION=play \
  --dart-define-from-file="$OPTIONS" --split-debug-info="$SYMBOLS" "${extra[@]}"

AAB=build/app/outputs/bundle/productionRelease/app-production-release.aab
[ -f "$AAB" ] || die "bundle not produced"

# 5. Verify: signed, certificate pinned if requested, no testing/emulator markers in the shipped code.
SIG=$(keytool -printcert -jarfile "$AAB" 2>/dev/null) || die "bundle is not signed"
CERT=$(printf '%s\n' "$SIG" | sed -n 's/^[[:space:]]*SHA256: //p' | head -1 | tr -d ':' | tr 'A-F' 'a-f')
[ -n "$CERT" ] || die "could not read signing certificate"
if [ -n "${TRACKX_EXPECTED_CERT_SHA256:-}" ] && [ "$CERT" != "$(echo "$TRACKX_EXPECTED_CERT_SHA256" | tr -d ':' | tr 'A-F' 'a-f')" ]; then
  die "signing certificate $CERT does not match TRACKX_EXPECTED_CERT_SHA256"
fi
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
unzip -q "$AAB" 'base/lib/*/libapp.so' 'base/dex/*.dex' -d "$TMP"
if grep -rlaE '10\.0\.2\.2|127\.0\.0\.1|TRACKX_EMULATOR_USB|demo-trackx|FIRESTORE_EMULATOR_HOST|FIREBASE_AUTH_EMULATOR_HOST|TrackX@1234|trackx-local-mock' "$TMP" >/dev/null; then
  die "testing/emulator markers found in the production bundle"
fi

# 6. Collect artifacts.
cp "$AAB" "$OUT/TrackX-v$VERSION+$BUILD.aab"
M=build/app/outputs/mapping/productionRelease/mapping.txt
[ -f "$M" ] && cp "$M" "$OUT/mapping.txt" || echo "warning: R8 mapping.txt not found" >&2
( cd "$OUT" && sha256sum "TrackX-v$VERSION+$BUILD.aab" > SHA256SUMS.txt )
printf 'version=%s\nbuild=%s\ncommit=%s\nupload_cert_sha256=%s\n' "$VERSION" "$BUILD" "$COMMIT" "$CERT" > "$OUT/build-info.txt"
echo "OK  $OUT"; cat "$OUT/SHA256SUMS.txt"; echo "Upload certificate SHA-256: $CERT"
echo "Upload TrackX-v$VERSION+$BUILD.aab plus mapping.txt and dart-symbols/ to Play Console (internal testing first)."
