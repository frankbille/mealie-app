#!/bin/sh
# Regenerates the project and builds app and UI tests for the given simulator.
cd "$(dirname "$0")/.."
xcodegen generate --quiet && xcodebuild -project Mealie.xcodeproj -scheme Mealie -destination "platform=iOS Simulator,id=$1" -derivedDataPath .build/dd build-for-testing 2>&1 | grep -E "error|warning: [^M]|BUILD" | sort -u
