#!/bin/sh
# Runs the UI journeys against the dev server and exports their screenshots, named <TestClass>-<testName>-<name>.png.
# Usage: scripts/ui_test.sh <simulator-udid> <output-name> [TestClass[/testName] | testName]...
set -u
cd "$(dirname "$0")/.."
sim=$1 out=.build/ui/$2; shift 2; rm -rf "$out" "$out.xcresult"; mkdir -p "$out"
[ $# -gt 0 ] || set -- MealieUITests
for test; do # turns the names into arguments for xcodebuild
  case $test in MealieUITests) set -- "$@" "-only-testing:$test" -skip-testing:MealieUITests/PerformanceTests;; */*|*Tests) set -- "$@" "-only-testing:MealieUITests/$test";; *) set -- "$@" "-only-testing:MealieUITests/JourneyTests/$test";; esac
  shift
done
xcodebuild -project Mealie.xcodeproj -scheme Mealie -destination "platform=iOS Simulator,id=$sim" -derivedDataPath .build/dd \
  -resultBundlePath "$out.xcresult" "$@" test-without-building >"$out.log" 2>&1
status=$?
grep -E "error:|Test Case.*(passed|failed)|\*\*" "$out.log" | sort -u
xcrun xcresulttool export attachments --path "$out.xcresult" --output-path "$out" >/dev/null
python3 - "$out" <<'P'
import json, os, sys
out = sys.argv[1]
for test in json.load(open(f"{out}/manifest.json")):
    prefix = test["testIdentifier"].replace("()", "").replace("/", "-")
    for a in test["attachments"]:
        name = f'{prefix}-{a["suggestedHumanReadableName"].split("_0_")[0]}.png'
        if a["exportedFileName"].endswith(".png"): os.replace(f"{out}/{a['exportedFileName']}", f"{out}/{name}")
P
sips -Z 1000 "$out"/*.png >/dev/null 2>&1; ls "$out" | grep png | grep png
exit $status
