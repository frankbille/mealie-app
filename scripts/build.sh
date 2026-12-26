#!/bin/sh
# Regenerates the project and makes a Debug build for the given simulator. Full log in .build/build.log.
cd "$(dirname "$0")/.."
mkdir -p .build; log=.build/build.log
xcodegen generate --quiet || exit 1
xcodebuild -project Mealie.xcodeproj -scheme Mealie -configuration Debug -destination "platform=iOS Simulator,id=$1" -derivedDataPath .build/dd build >"$log" 2>&1
status=$?
grep -E "error|warning: [^M]|BUILD" "$log" | sort -u
exit $status
