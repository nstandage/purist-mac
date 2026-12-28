#!/bin/sh
# Builds the development app ("Purist Dev"), signed, into .build/. Pass Release for the other one.
set -eu
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
config=${1:-Debug}
xcodebuild -project App/Purist.xcodeproj -scheme Purist -configuration "$config" -derivedDataPath .build/xcode -destination 'platform=macOS,arch=arm64' -quiet build
echo ".build/xcode/Build/Products/$config"
