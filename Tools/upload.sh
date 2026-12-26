#!/usr/bin/env bash
# Signs the archive and uploads it to TestFlight.
set -euo pipefail

plutil -insert teamID -string "$APPLE_TEAM_ID" -o build/export-options.plist Tools/export-options.plist
# Apple's cloud-managed certificate signs here, so none is made or kept.
xcodebuild -exportArchive -archivePath build/DaVinci.xcarchive \
    -exportOptionsPlist build/export-options.plist -exportPath build/export -allowProvisioningUpdates \
    -authenticationKeyPath "$RUNNER_TEMP/asc-key.p8" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
    2>&1
