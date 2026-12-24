#!/usr/bin/env bash
set -euo pipefail

APP_PATH="${1:?Usage: capture-screenshots.sh <NamIOS.app> <output-dir>}"
OUT_DIR="${2:?Usage: capture-screenshots.sh <NamIOS.app> <output-dir>}"
BUNDLE_ID="com.alezanshe.namios"

mkdir -p "$OUT_DIR"

UDID=$(python3 - <<'PY'
import json, subprocess, sys
data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
for runtime, devices in sorted(data.get("devices", {}).items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for d in devices:
        if d.get("isAvailable") and "iPhone" in d.get("name", ""):
            print(d["udid"])
            sys.exit(0)
sys.exit(1)
PY
)

echo "Using iOS Simulator UDID: $UDID"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP_PATH"

for tab in rig live library setup editor; do
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl launch "$UDID" "$BUNDLE_ID" --ui-preview --ui-tab="$tab"
  sleep 3
  xcrun simctl io "$UDID" screenshot "$OUT_DIR/${tab}.png"
  echo "Captured $OUT_DIR/${tab}.png"
done

xcrun simctl shutdown "$UDID" || true
