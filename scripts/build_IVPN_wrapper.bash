#!/bin/bash
# Wrapper for IVPN build script - only runs if on home network

# Short-circuit: if not on DEVINERTR, exit immediately
nmcli con show | grep -q "DEVINERTR" || exit 0

# Execute the build script, capture output
BUILD_OUTPUT=$(/home/mdevine/scripts/build_IVPN.bash 2>&1)
BUILD_EXIT=$?

# Only notify if a build was actually executed (not skipped as up-to-date)
if [[ "$BUILD_OUTPUT" == *"No compilation needed"* ]] || [[ $BUILD_EXIT -ne 0 ]]; then
    exit $BUILD_EXIT
fi

echo "$BUILD_OUTPUT" | hermes send --to telegram -q
