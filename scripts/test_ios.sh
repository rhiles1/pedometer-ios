#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
# Override with an available iPhone simulator UUID from `xcrun simctl list devices available`.
simulator_id="${PEDOMETER_SIMULATOR_ID:?Set PEDOMETER_SIMULATOR_ID to an available iPhone simulator UUID}"
xcodebuild -project PedometerPOC.xcodeproj -scheme PedometerPOC \
  -destination "platform=iOS Simulator,id=$simulator_id" \
  -derivedDataPath build test CODE_SIGNING_ALLOWED=NO
