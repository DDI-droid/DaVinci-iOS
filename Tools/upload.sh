#!/usr/bin/env bash
# Signs the archive and uploads it to TestFlight.
set -euo pipefail

# The log is public, and a team's name can be a person's. -l: an upload that hangs shows its log.
hide_names() {
    sed -l -E \
        -e 's/([Tt]eam(s, including)?),?[ =]\\*"[^"]*"/\1 (name hidden)/g' \
        -e 's/(for team) [^(].*/\1 (name hidden)/' \
        -e 's/((Apple|iPhone|iOS) (Distribution|Development|Developer)): [^"]*\([A-Z0-9]{10}\)/\1 (name hidden)/g'
}

plutil -insert teamID -string "$APPLE_TEAM_ID" -o build/export-options.plist Tools/export-options.plist
# Apple's cloud-managed certificate signs here, so none is made or kept.
xcodebuild -exportArchive -archivePath build/DaVinci.xcarchive \
    -exportOptionsPlist build/export-options.plist -exportPath build/export -allowProvisioningUpdates \
    -authenticationKeyPath "$RUNNER_TEMP/asc-key.p8" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
    2>&1 | hide_names
