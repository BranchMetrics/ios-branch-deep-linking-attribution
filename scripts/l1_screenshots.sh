#!/bin/bash
# Takes a screenshot of the simulator every 2 seconds while the TestBed is running on it, and keeps the
# last one for each scenario as <dir>/<scenario>.png. The current scenario is the text of <scenario file>.
# Stops when <stop file> exists or its folder is gone.
#
# Usage: scripts/l1_screenshots.sh <dir> <scenario file> <stop file>
# Environment: BUNDLE_ID, the TestBed's bundle ID (default io.branch.sdk.Branch-TestBed); SIM_UDID, the
# simulator to watch (default: every booted simulator, capturing the first one that is running the TestBed)
set -u
DIR="$1" SCENARIO_FILE="$2" STOP_FILE="$3"
BUNDLE_ID="${BUNDLE_ID:-io.branch.sdk.Branch-TestBed}"
mkdir -p "$DIR"
while [ ! -f "$STOP_FILE" ] && [ -d "$(dirname "$STOP_FILE")" ]; do
    name=$(cat "$SCENARIO_FILE" 2>/dev/null || true)
    if [ -n "$name" ]; then
        devices="${SIM_UDID:-$(xcrun simctl list devices booted 2>/dev/null | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}')}"
        for device in $devices; do
            if xcrun simctl spawn "$device" launchctl list 2>/dev/null | grep -q "UIKitApplication:$BUNDLE_ID"; then
                if xcrun simctl io "$device" screenshot "$DIR/.$name.png" >/dev/null 2>&1; then
                    mv "$DIR/.$name.png" "$DIR/$name.png"
                fi
                break
            fi
        done
    fi
    sleep 2
done
