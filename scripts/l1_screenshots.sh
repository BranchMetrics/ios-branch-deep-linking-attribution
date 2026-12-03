#!/bin/bash
# Takes a screenshot of the simulator every 2 seconds while the TestBed is running on it, and keeps the
# last one for each scenario as <dir>/<scenario>.png. The current scenario is the text of <scenario file>.
# Stops when <stop file> exists or its folder is gone.
#
# Usage: scripts/l1_screenshots.sh <dir> <scenario file> <stop file>
# Environment: BUNDLE_ID, the TestBed's bundle ID (default io.branch.sdk.Branch-TestBed); SIM_UDID, the
# simulator to watch (default: the booted one)
set -u
DIR="$1" SCENARIO_FILE="$2" STOP_FILE="$3"
BUNDLE_ID="${BUNDLE_ID:-io.branch.sdk.Branch-TestBed}"
DEVICE="${SIM_UDID:-booted}"
mkdir -p "$DIR"
while [ ! -f "$STOP_FILE" ] && [ -d "$(dirname "$STOP_FILE")" ]; do
    name=$(cat "$SCENARIO_FILE" 2>/dev/null || true)
    if [ -n "$name" ] && xcrun simctl spawn "$DEVICE" launchctl list 2>/dev/null | grep -q "UIKitApplication:$BUNDLE_ID"; then
        if xcrun simctl io "$DEVICE" screenshot "$DIR/.$name.png" >/dev/null 2>&1; then
            mv "$DIR/.$name.png" "$DIR/$name.png"
        fi
    fi
    sleep 2
done
