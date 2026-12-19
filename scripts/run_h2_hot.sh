#!/usr/bin/env bash
#
# Driver for the iOS Branch SDK TestBed's hot and warm link scenarios: hot_uriScheme,
# hot_https_foreground, warm_uriScheme and warm_https_onNewIntent.
#
# Launches the TestBed and snapshots branchlogs.txt once the launch settles. A warm
# scenario then sends the app to the background with Preferences and snapshots again.
# Opens H2_URL, a scheme URL or a Universal Link, with `simctl openurl`, and snapshots
# again. For hot_https_foreground and warm_https_onNewIntent it then runs
# check_foreground_markers.py on the two snapshots. Validate with:
#
#   validate_l1_logs.py "$OUTPUT_DIR/wire-hot_uriScheme.post.txt" \
#       --scenario hot_uriScheme --pre "$OUTPUT_DIR/wire-hot_uriScheme.pre.txt"
#
# Required env:
#   H2_EXPECT_RUNTIME  - runtime the device must be on, for example iOS-18-5
# Optional env:
#   DERIVED_DATA_DIR   - build-for-testing output (default ./DerivedData)
#   SIM_NAME           - simulator device name (default "iPhone 16 Plus")
#   SIM_UDID           - select this device instead of matching SIM_NAME
#   BUNDLE_ID          - TestBed bundle id (default io.branch.sdk.Branch-TestBed)
#   APP_PATH           - a built simulator app to install instead of the TestBed, with BUNDLE_ID
#                        its bundle id. It must write branchlogs.txt and the lifecycle markers
#                        as the TestBed does (default: the TestBed under DERIVED_DATA_DIR)
#   OUTPUT_DIR         - where the snapshots go (default .)
#   SETTLE_S           - seconds the log must stay unchanged (default 10)
#   SETTLE_MAX_S       - give up settling after this many seconds (default 120)
#   OPENURL_MAX_S      - retry budget for LaunchServices error 115 (default 120)
#   HOT_SCENARIO       - hot_uriScheme (default), hot_https_foreground, warm_uriScheme or
#                        warm_https_onNewIntent; a warm_ scenario backgrounds the app first
#   H2_URL             - URL to deliver (default branchtest://open?scenario=H2)
#   WARM               - 1 with hot_uriScheme selects warm_uriScheme, as older callers
#                        do; refused with hot_https_foreground
#   CAPTURE_NAME       - snapshot file prefix (default wire-<HOT_SCENARIO>)
#   DELIVERY_MARKER    - the lifecycle marker a Universal Link delivery logs, for
#                        check_foreground_markers.py --delivery (default: the TestBed's,
#                        continueUserActivity)

set -euo pipefail

: "${H2_EXPECT_RUNTIME:?H2_EXPECT_RUNTIME is required, for example iOS-18-5}"
DERIVED_DATA_DIR="${DERIVED_DATA_DIR:-./DerivedData}"
SIM_NAME="${SIM_NAME:-iPhone 16 Plus}"
SIM_UDID="${SIM_UDID:-}"
BUNDLE_ID="${BUNDLE_ID:-io.branch.sdk.Branch-TestBed}"
APP_PATH="${APP_PATH:-}"
OUTPUT_DIR="${OUTPUT_DIR:-.}"
SETTLE_S="${SETTLE_S:-10}"
SETTLE_MAX_S="${SETTLE_MAX_S:-120}"
OPENURL_MAX_S="${OPENURL_MAX_S:-120}"
H2_URL="${H2_URL:-branchtest://open?scenario=H2}"
WARM="${WARM:-}"
HOT_SCENARIO="${HOT_SCENARIO:-hot_uriScheme}"
DELIVERY_MARKER="${DELIVERY_MARKER:-}"

# The consent SpringBoard otherwise asks for on the first `simctl openurl` of the scheme.
APPROVAL_DOMAIN="com.apple.launchservices.schemeapproval"
APPROVAL_KEY="com.apple.CoreSimulator.CoreSimulatorBridge-->${H2_URL%%:*}"

fail() { echo "ERROR: $*"; exit 1; }

case "$HOT_SCENARIO" in
    hot_uriScheme) [ "$WARM" != "1" ] || HOT_SCENARIO=warm_uriScheme ;;
    hot_https_foreground) [ "$WARM" != "1" ] || fail "hot_https_foreground delivers into a foregrounded app; WARM=1 is for the warm scenarios" ;;
    warm_uriScheme|warm_https_onNewIntent) WARM=1 ;;
    *) fail "unknown HOT_SCENARIO: $HOT_SCENARIO (expected hot_uriScheme, hot_https_foreground, warm_uriScheme or warm_https_onNewIntent)" ;;
esac
CAPTURE_NAME="${CAPTURE_NAME:-wire-$HOT_SCENARIO}"

# 1. Device on exactly H2_EXPECT_RUNTIME. The same name can exist on several runtimes.
selection=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
name, udid, expected = sys.argv[1], sys.argv[2], sys.argv[3]
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if not runtime.endswith("." + expected):
        continue
    for d in devices:
        if d.get("isAvailable") and (d["udid"] == udid if udid else d.get("name") == name):
            print(d["udid"], runtime.rsplit(".", 1)[-1])
            sys.exit(0)
sys.exit(1)
' "$SIM_NAME" "$SIM_UDID" "$H2_EXPECT_RUNTIME") \
    || fail "no available ${SIM_UDID:+device with SIM_UDID}${SIM_UDID:-'$SIM_NAME'} on runtime $H2_EXPECT_RUNTIME"
udid=${selection% *}
echo "RUNTIME=${selection#* }"

# 2. Boot.
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null

# 3. Seed consent. It survives an uninstall, so once per device is enough.
xcrun simctl spawn "$udid" defaults write "$APPROVAL_DOMAIN" "$APPROVAL_KEY" -string "$BUNDLE_ID"
approval=$(xcrun simctl spawn "$udid" defaults read "$APPROVAL_DOMAIN" "$APPROVAL_KEY" 2>/dev/null) || approval=""
[ "$approval" = "$BUNDLE_ID" ] || fail "consent key did not read back"
echo "consent key: set"

# 4. Fresh install of the single built TestBed.
shopt -s nullglob
apps=("$DERIVED_DATA_DIR"/Build/Products/*-iphonesimulator/Branch-TestBed.app)
shopt -u nullglob
[ -z "$APP_PATH" ] || apps=("$APP_PATH")
[ "${#apps[@]}" -eq 1 ] || fail "expected one Branch-TestBed.app under $DERIVED_DATA_DIR/Build/Products, found ${#apps[@]}"
[ -d "${apps[0]}" ] || fail "no app at ${apps[0]}"
xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
case "$HOT_SCENARIO" in
    hot_uriScheme|warm_uriScheme) xcrun simctl uninstall "$udid" "$BUNDLE_ID" 2>/dev/null || true ;;
esac
xcrun simctl install "$udid" "${apps[0]}"

log_path() {
    local container
    container=$(xcrun simctl get_app_container "$udid" "$BUNDLE_ID" data 2>/dev/null) || return 1
    echo "$container/Documents/branchlogs.txt"
}

app_pid() {
    xcrun simctl spawn "$udid" launchctl list 2>/dev/null \
        | awk -v label="UIKitApplication:$BUNDLE_ID" 'index($3, label) == 1 { print $1 }'
}

# Waits until the log is non-empty and its size unchanged for SETTLE_S; $1 names what failed to settle.
wait_settled() {
    local what="${1:-branchlogs.txt}" path size last=-1 same=0 elapsed=0
    while [ "$elapsed" -lt "$SETTLE_MAX_S" ]; do
        size=0
        if path=$(log_path) && [ -f "$path" ]; then size=$(stat -f %z "$path" 2>/dev/null) || size=0; fi
        if [ "$size" -gt 0 ] && [ "$size" = "$last" ]; then same=$((same + 1)); else same=0; fi
        last=$size
        if [ "$same" -ge "$SETTLE_S" ]; then echo "settled after ${elapsed}s"; return 0; fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    fail "$what did not settle within ${SETTLE_MAX_S}s"
}

# Waits until the log is larger than $1 bytes, so a slow delivery is not snapshotted early.
wait_grown() {
    local path size elapsed=0
    while [ "$elapsed" -lt "$SETTLE_MAX_S" ]; do
        size=0
        if path=$(log_path) && [ -f "$path" ]; then size=$(stat -f %z "$path" 2>/dev/null) || size=0; fi
        if [ "$size" -gt "$1" ]; then return 0; fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    fail "branchlogs.txt did not grow past the pre snapshot within ${SETTLE_MAX_S}s"
}

# Waits until applicationDidEnterBackground is logged after the first $1 bytes.
wait_backgrounded() {
    local path found elapsed=0
    while [ "$elapsed" -lt "$SETTLE_MAX_S" ]; do
        found=0
        if path=$(log_path) && [ -f "$path" ]; then
            found=$(tail -c +$(($1 + 1)) "$path" | grep -c '\[TestBedLifecycle\] applicationDidEnterBackground' || true)
        fi
        if [ "$found" -gt 0 ]; then return 0; fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    fail "TestBed did not log applicationDidEnterBackground within ${SETTLE_MAX_S}s of launching Preferences"
}

mkdir -p "$OUTPUT_DIR"
pre="$OUTPUT_DIR/$CAPTURE_NAME.pre.txt"
post="$OUTPUT_DIR/$CAPTURE_NAME.post.txt"

# 5. Remove a log left by a previous run, then launch and settle.
if stale=$(log_path); then rm -f "$stale"; fi
xcrun simctl launch "$udid" "$BUNDLE_ID" >/dev/null
wait_settled
pid=$(app_pid)
[[ $pid =~ ^[0-9]+$ ]] || fail "TestBed is not running after launch"

# 6. Snapshot. A launch that never opened is not a hot app.
cp "$(log_path)" "$pre"
grep -qE '\[BranchLog\] Got https?://[^ ]+/v3/events/open Request:' "$pre" || fail "launch did not settle"

# 6b. Warm: background the same process, then retake pre so it holds the resign and background markers.
if [ "$WARM" = "1" ]; then
    xcrun simctl launch "$udid" com.apple.Preferences >/dev/null
    wait_backgrounded "$(stat -f %z "$pre")"
    wait_settled "backgrounding"
    bg_pid=$(app_pid)
    [[ $bg_pid =~ ^[0-9]+$ ]] || fail "TestBed not running after background"
    [ "$bg_pid" = "$pid" ] || fail "relaunched during background"
    echo "backgrounded, pid unchanged"
    cp "$(log_path)" "$pre"
fi

# 7. Deliver, retrying while LaunchServices is still settling after boot.
attempt=0
start=$SECONDS
while :; do
    attempt=$((attempt + 1))
    rc=0
    output=$(xcrun simctl openurl "$udid" "$H2_URL" 2>&1) || rc=$?
    echo "openurl attempt $attempt exit=$rc"
    [ "$rc" -eq 0 ] && break
    if [[ $output != *Code=115* ]]; then
        reason=""
        [[ $output =~ Domain=[A-Za-z]+\ Code=-?[0-9]+ ]] && reason=${BASH_REMATCH[0]}
        fail "openurl failed: $reason"
    fi
    [ $((SECONDS - start + 10)) -le "$OPENURL_MAX_S" ] || fail "openurl still returned Code=115 after ${OPENURL_MAX_S}s"
    sleep 10
done

# 8. Wait for the delivery to land, settle, snapshot, and prove it reached the same process.
wait_grown "$(stat -f %z "$pre")"
wait_settled
cp "$(log_path)" "$post"
post_pid=$(app_pid)
[[ $post_pid =~ ^[0-9]+$ ]] || fail "TestBed is not running after delivery"
[ "$post_pid" = "$pid" ] || fail "relaunched"
echo "pid unchanged"

# 9. Universal Link scenarios only: gate on the TestBed's lifecycle markers.
case "$HOT_SCENARIO" in
    hot_https_foreground|warm_https_onNewIntent)
        python3 "$(dirname "$0")/check_foreground_markers.py" "$post" --pre "$pre" --scenario "$HOT_SCENARIO" \
            ${DELIVERY_MARKER:+--delivery "$DELIVERY_MARKER"} ;;
esac
