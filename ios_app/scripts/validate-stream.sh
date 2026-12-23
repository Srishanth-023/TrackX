#!/bin/sh
set -eu
python3 - <<'PY'
import base64, os, re, sys
def fail():
    sys.exit("Invalid TrackX iOS build stream or Firebase configuration.")
try:
    values = dict(base64.b64decode(v).decode().split("=", 1) for v in os.environ.get("DART_DEFINES", "").split(",") if v)
    stream = os.environ["TRACKX_STREAM"]
    configuration = os.environ["CONFIGURATION"]
    bundle = os.environ["PRODUCT_BUNDLE_IDENTIFIER"]
    environment = values.get("TRACKX_ENV", "mock")
    distribution = values.get("TRACKX_IOS_DISTRIBUTION", "official")
    if distribution not in ("official", "personal"):
        fail()
    if values.get("TRACKX_STREAM", "testing") != stream:
        fail()
    if distribution == "personal":
        if stream != "production" or configuration != "Release-personal" or environment != "production" or bundle != "com.srishanth.trackx":
            fail()
        entitlements = os.environ.get("CODE_SIGN_ENTITLEMENTS", "")
        if entitlements and entitlements.replace("\\", "/") != "Runner/Personal.entitlements":
            fail()
        prefix = "TRACKX_PRODUCTION_"
        if values.get(prefix + "PROJECT_ID") != "trackx-23":
            fail()
    else:
        if not configuration.endswith("-" + stream):
            fail()
        if stream == "production":
            if configuration != "Release-production" or environment != "production" or bundle != "com.srishanth.trackx":
                fail()
            prefix = "TRACKX_PRODUCTION_"
            if values.get(prefix + "PROJECT_ID") != "trackx-23":
                fail()
        elif stream == "testing":
            if bundle != "com.srishanth.trackx.testing":
                fail()
            if configuration == "Debug-testing" and environment in ("mock", "emulator"):
                sys.exit(0)
            if environment != "staging":
                fail()
            prefix = "TRACKX_STAGING_"
            if values.get(prefix + "PROJECT_ID") in ("trackx-23", None):
                fail()
        else:
            fail()
    sender = values.get(prefix + "SENDER_ID", "")
    if not sender.isdigit() or not re.fullmatch("1:" + sender + ":ios:[0-9a-f]+", values.get(prefix + "APP_ID", "")) or not values.get(prefix + "API_KEY") or values.get(prefix + "IOS_BUNDLE_ID") != bundle:
        fail()
except (ValueError, KeyError):
    fail()
PY
