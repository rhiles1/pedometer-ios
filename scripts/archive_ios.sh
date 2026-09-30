#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"

# Uses the registered bundle ID and team from ignored Config/Local.xcconfig.
# Override the build number for subsequent App Store Connect uploads.
build_number="${PEDOMETER_BUILD_NUMBER:-1}"
archive_path="${PEDOMETER_ARCHIVE_PATH:-$PWD/build-appstore/Pedometer.xcarchive}"
xcodebuild -project PedometerPOC.xcodeproj -scheme PedometerPOC \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build-release -archivePath "$archive_path" \
  -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$build_number" archive
