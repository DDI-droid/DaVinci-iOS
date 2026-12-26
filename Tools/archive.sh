#!/usr/bin/env bash
# Archives the app for the iPad, unsigned, as build/DaVinci.xcarchive: exporting the archive signs it. DAVINCI_NODE bakes a main node in.
set -euo pipefail

BUILD=${1:?usage: archive.sh <build number>}
ARCHIVE=build/DaVinci.xcarchive

rm -rf "$ARCHIVE"
xcodebuild archive \
    -project DaVinci.xcodeproj -scheme DaVinci -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath build -archivePath "$ARCHIVE" \
    CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$BUILD" DAVINCI_NODE="${DAVINCI_NODE:-}" \
    2>&1 | tee build/archive.log | grep -E "error:|warning:|Undefined symbols|referenced from|ARCHIVE (SUCCEEDED|FAILED)"
# An archive of anything but an app has no such entry, and can't be exported.
/usr/libexec/PlistBuddy -c "Print :ApplicationProperties" "$ARCHIVE/Info.plist"
