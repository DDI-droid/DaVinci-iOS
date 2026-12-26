#!/usr/bin/env bash
# Stops when something the upload to TestFlight needs is not set, and names it.
set -euo pipefail

missing=""
for name in ASC_KEY_ID ASC_ISSUER_ID ASC_PRIVATE_KEY APPLE_TEAM_ID; do
    [[ -n "${!name:-}" ]] || missing+=" $name"
done
if [[ -n "$missing" ]]; then
    echo "::error::The GitHub environment testflight lacks:$missing"
    exit 1
fi
