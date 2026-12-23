#!/bin/sh
# Runs the UI journeys against the dev server and exports their screenshots.
# Usage: scripts/ui_test.sh <simulator-udid> <output-name> [test filter]
set -u
cd "$(dirname "$0")/.."
out=.build/ui/$2; rm -rf "$out" "$out.xcresult"; mkdir -p "$out"
xcodebuild -project Mealie.xcodeproj -scheme Mealie -destination "platform=iOS Simulator,id=$1" -derivedDataPath .build/dd \
  -resultBundlePath "$out.xcresult" -only-testing:"MealieUITests/JourneyTests${3:+/$3}" test-without-building 2>&1 |
  grep -E "error:|Test Case.*(passed|failed)|\*\*" | sort -u
xcrun xcresulttool export attachments --path "$out.xcresult" --output-path "$out" >/dev/null
python3 - "$out" <<'P'
import json, os, sys
out = sys.argv[1]
for test in json.load(open(f"{out}/manifest.json")):
    for a in test["attachments"]:
        name = a["suggestedHumanReadableName"].split("_0_")[0] + ".png"
        if a["exportedFileName"].endswith(".png"): os.replace(f"{out}/{a['exportedFileName']}", f"{out}/{name}")
P
sips -Z 1000 "$out"/*.png >/dev/null 2>&1; ls "$out"
