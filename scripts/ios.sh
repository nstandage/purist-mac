#!/bin/sh
# Builds the iPhone app for the simulator and shows only errors and warnings.
#   scripts/ios.sh            build
#   scripts/ios.sh build-for-testing
cd "$(dirname "$0")/.."; mkdir -p .build
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
if xcodebuild -project iOS/Purist.xcodeproj -scheme Purist -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/ios "${1:-build}" > .build/ios.log 2>&1; then status=0; else status=1; fi
grep -E "(error|warning):|FAILED" .build/ios.log | grep -v appintents | sort -u | head -40
[ $status = 0 ] && echo "Built .build/ios/Build/Products/Debug-iphonesimulator/Purist.app"; exit $status
