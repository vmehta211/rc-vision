#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift test
xcodebuild -project RCVision.xcodeproj -scheme RCVision \
    -configuration Debug -destination 'generic/platform=iOS' \
    -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO build
