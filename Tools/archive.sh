#!/usr/bin/env bash
# Archives the app unsigned; the export signs it.
set -euo pipefail

BUILD=${1:?usage: archive.sh <build number>}
ARCHIVE=build/DaVinci.xcarchive

rm -rf "$ARCHIVE"
xcodebuild archive \
    -project DaVinci.xcodeproj -scheme DaVinci -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath build -archivePath "$ARCHIVE" \
    CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$BUILD" DAVINCI_NODE="${DAVINCI_NODE:-}" \
    2>&1 | tee build/archive.log | grep -E "error:|warning:|Undefined symbols|referenced from|ARCHIVE (SUCCEEDED|FAILED)"
# Only an app's archive has this entry.
/usr/libexec/PlistBuddy -c "Print :ApplicationProperties" "$ARCHIVE/Info.plist"
