#!/usr/bin/env bash
#
# Cold-launch driver for the iOS Branch SDK TestBed (cold_uriScheme,
# organic_open, attribution_none, late_userActivity).
#
# Installs the TestBed and launches it once with no link, so the cold launch is
# an open on an installed app, as in cold_https. Ends the process, then starts
# a new one: with COLD_URL set, by opening it with `simctl openurl`, so
# LaunchServices starts the TestBed with the URL in its scene connection
# options, as iOS does; without it, with `simctl launch` and COLD_LAUNCH_ARGS.
# Copies branchlogs.txt once the launch settles. The app deletes branchlogs.txt
# on every launch, so the capture holds the cold launch only. Validate
# cold_uriScheme with:
#
#   validate_l1_logs.py "$OUTPUT_DIR/wire-cold_uriScheme.txt" \
#       --scenario cold_uriScheme --url "$COLD_URL"
#
# Required env:
#   COLD_EXPECT_RUNTIME - runtime the device must be on, for example iOS-18-5
#   CAPTURE_NAME        - capture file name without .txt, for example wire-cold_uriScheme
# Optional env:
#   COLD_URL            - URL that starts the cold launch through LaunchServices
#   COLD_LAUNCH_ARGS    - launch arguments for `simctl launch` when COLD_URL is unset,
#                         for example "-testAttributionLevel NONE -testDeepLinkURL <url>"
#   COLD_EXPECT_MARKER  - a TestBed lifecycle marker the capture must hold exactly once,
#                         for example continueUserActivity
#   DERIVED_DATA_DIR   - build-for-testing output (default ./DerivedData)
#   SIM_NAME           - simulator device name (default "iPhone 16 Plus")
#   SIM_UDID           - select this device instead of matching SIM_NAME
#   BUNDLE_ID          - TestBed bundle id (default io.branch.sdk.Branch-TestBed)
#   APP_PATH           - a built simulator app to install instead of the TestBed, with BUNDLE_ID
#                        its bundle id. It must write branchlogs.txt and the lifecycle markers
#                        as the TestBed does (default: the TestBed under DERIVED_DATA_DIR)
#   OUTPUT_DIR          - where the capture goes (default .)
#   SETTLE_S            - seconds the log must stay unchanged (default 10)
#   SETTLE_MAX_S        - give up settling after this many seconds (default 120)
#   OPENURL_MAX_S       - retry budget for LaunchServices error 115 (default 120)

set -euo pipefail

: "${COLD_EXPECT_RUNTIME:?COLD_EXPECT_RUNTIME is required, for example iOS-18-5}"
: "${CAPTURE_NAME:?CAPTURE_NAME is required, for example wire-cold_uriScheme}"
DERIVED_DATA_DIR="${DERIVED_DATA_DIR:-./DerivedData}"
SIM_NAME="${SIM_NAME:-iPhone 16 Plus}"
SIM_UDID="${SIM_UDID:-}"
BUNDLE_ID="${BUNDLE_ID:-io.branch.sdk.Branch-TestBed}"
APP_PATH="${APP_PATH:-}"
OUTPUT_DIR="${OUTPUT_DIR:-.}"
SETTLE_S="${SETTLE_S:-10}"
SETTLE_MAX_S="${SETTLE_MAX_S:-120}"
OPENURL_MAX_S="${OPENURL_MAX_S:-120}"
COLD_URL="${COLD_URL:-}"
COLD_LAUNCH_ARGS="${COLD_LAUNCH_ARGS:-}"
COLD_EXPECT_MARKER="${COLD_EXPECT_MARKER:-}"

# The consent SpringBoard otherwise asks for on the first `simctl openurl` of the scheme.
APPROVAL_DOMAIN="com.apple.launchservices.schemeapproval"
APPROVAL_KEY="com.apple.CoreSimulator.CoreSimulatorBridge-->${COLD_URL%%:*}"

fail() { echo "ERROR: $*"; exit 1; }

# 1. Device on exactly COLD_EXPECT_RUNTIME. The same name can exist on several runtimes.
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
' "$SIM_NAME" "$SIM_UDID" "$COLD_EXPECT_RUNTIME") \
    || fail "no available ${SIM_UDID:+device with SIM_UDID}${SIM_UDID:-'$SIM_NAME'} on runtime $COLD_EXPECT_RUNTIME"
udid=${selection% *}
echo "RUNTIME=${selection#* }"

# 2. Boot.
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null

# 3. Seed consent for a scheme URL. It survives an uninstall, so once per device is enough.
if [ -n "$COLD_URL" ] && [[ ! $COLD_URL =~ ^https?: ]]; then
    xcrun simctl spawn "$udid" defaults write "$APPROVAL_DOMAIN" "$APPROVAL_KEY" -string "$BUNDLE_ID"
    approval=$(xcrun simctl spawn "$udid" defaults read "$APPROVAL_DOMAIN" "$APPROVAL_KEY" 2>/dev/null) || approval=""
    [ "$approval" = "$BUNDLE_ID" ] || fail "consent key did not read back"
    echo "consent key: set"
fi

# 4. Fresh install of the single built TestBed.
shopt -s nullglob
apps=("$DERIVED_DATA_DIR"/Build/Products/*-iphonesimulator/Branch-TestBed.app)
shopt -u nullglob
[ -z "$APP_PATH" ] || apps=("$APP_PATH")
[ "${#apps[@]}" -eq 1 ] || fail "expected one Branch-TestBed.app under $DERIVED_DATA_DIR/Build/Products, found ${#apps[@]}"
[ -d "${apps[0]}" ] || fail "no app at ${apps[0]}"
xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl uninstall "$udid" "$BUNDLE_ID" 2>/dev/null || true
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

# 5. A first launch with no link, so the TestBed is installed and holds its tokens.
xcrun simctl launch "$udid" "$BUNDLE_ID" >/dev/null
wait_settled "the first launch"
grep -qE '\[BranchLog\] Got https?://[^ ]+/v3/events/open Request:' "$(log_path)" \
    || fail "the first launch sent no /v3/events/open"
echo "installed: first launch sent /v3/events/open"

# 6. End the process, so the cold launch starts a new one.
xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
waited=0
while [ -n "$(app_pid)" ]; do
    [ "$waited" -lt 10 ] || fail "TestBed still running after terminate"
    sleep 1
    waited=$((waited + 1))
done
echo "process ended"
if stale=$(log_path); then rm -f "$stale"; fi

# 7. Start the cold launch: open the URL, retrying while LaunchServices is still
# settling after boot, or launch with the arguments.
attempt=0
start=$SECONDS
while [ -n "$COLD_URL" ]; do
    attempt=$((attempt + 1))
    rc=0
    output=$(xcrun simctl openurl "$udid" "$COLD_URL" 2>&1) || rc=$?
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
if [ -z "$COLD_URL" ]; then
    # Word splitting is intended: COLD_LAUNCH_ARGS is a list of arguments.
    # shellcheck disable=SC2086
    xcrun simctl launch "$udid" "$BUNDLE_ID" $COLD_LAUNCH_ARGS >/dev/null
fi

# 8. The TestBed must be running; wait for the launch to settle and copy it.
waited=0
until [[ $(app_pid) =~ ^[0-9]+$ ]]; do
    [ "$waited" -lt 30 ] || fail "TestBed did not launch"
    sleep 1
    waited=$((waited + 1))
done
if [ -n "$COLD_URL" ]; then echo "launched from the URL"; else echo "launched with arguments: ${COLD_LAUNCH_ARGS:-none}"; fi
wait_settled
mkdir -p "$OUTPUT_DIR"
capture="$OUTPUT_DIR/$CAPTURE_NAME.txt"
cp "$(log_path)" "$capture"

# 9. The scene delegate logs one openURL marker when a scheme URL arrives in its connection options.
if [ -n "$COLD_URL" ] && [[ ! $COLD_URL =~ ^https?: ]]; then
    markers=$(grep -c '\[TestBedLifecycle\] openURL' "$capture" || true)
    echo "openURL markers: $markers"
    [ "$markers" -eq 1 ] || fail "expected one openURL marker in the cold launch, found $markers"
fi

# 10. A lifecycle marker the scenario delivers through, exactly once.
if [ -n "$COLD_EXPECT_MARKER" ]; then
    markers=$(grep -c "\[TestBedLifecycle\] $COLD_EXPECT_MARKER" "$capture" || true)
    echo "$COLD_EXPECT_MARKER markers: $markers"
    [ "$markers" -eq 1 ] || fail "expected one $COLD_EXPECT_MARKER marker in the cold launch, found $markers"
fi
