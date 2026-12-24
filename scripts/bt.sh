#!/bin/sh
# Regenerates the project and builds app and UI tests for the given simulator. Full log in .build/bt.log.
cd "$(dirname "$0")/.."
mkdir -p .build; log=.build/bt.log
xcodegen generate --quiet || exit 1
xcodebuild -project Mealie.xcodeproj -scheme Mealie -destination "platform=iOS Simulator,id=$1" -derivedDataPath .build/dd build-for-testing >"$log" 2>&1
status=$?
grep -E "error|warning: [^M]|BUILD" "$log" | sort -u
exit $status
