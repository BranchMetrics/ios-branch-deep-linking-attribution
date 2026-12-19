#!/usr/bin/env bash
#
# Runs the L1 wire contracts against Branch Link Simulator (BLS), a SwiftUI app with no scene
# delegate, built against this SDK checkout (EMT-6482), on a local simulator. Then renders the test
# results report.
#
# BLS is fetched at a pinned commit and built from a workspace that holds it and this checkout, so its
# BranchSDK package dependency resolves to this checkout. Its debug build writes Documents/branchlogs.txt
# as the TestBed does, with the requests, the responses and the lifecycle markers, and applies
# -testAttributionLevel or the testAttributionLevel default. The scenarios run the TestBed's drivers
# (run_cold_launch.sh, run_h2_hot.sh, run_no_stickiness.sh) with APP_PATH set to BLS; install,
# cold_firstInstall and attribution_none run here. Every link carries the scenario and RUN_ID, and
# validate_l1_logs.py --url checks the requests carry the link this run delivered.
#
# BLS gets a link through onOpenURL, so its delivery marker is openURL for a Universal Link too, where
# the TestBed logs continueUserActivity. late_userActivity is a launch with no link, then the link
# opened into the foregrounded app once the launch's /v3/events/open completed.
#
# The scenarios in KNOWN_FAILURES fail for a ticket that is still open. Their failures do not fail the
# run; a pass does, so the mark is removed once the ticket's fix merges.
#
# Usage, from the repository root:
#   scripts/run_l1_bls.sh
#
# Optional env:
#   BLS_DIR         an existing BranchLinkSimulator checkout to build. Default: BLS_REPO at BLS_REF,
#                   fetched into $WORK_DIR/bls.
#   BLS_REPO        default https://github.com/BranchMetrics/BranchLinkSimulator.git
#   BLS_REF         the BLS commit to build when BLS_DIR is not set. Default: the pinned commit below.
#   WORK_DIR        the BLS checkout, its build and the run folder (default ./l1-bls)
#   SIM_NAME        simulator to run on (default "Branch L1 iPhone 16"). Created on SIM_RUNTIME with
#                   SIM_DEVICE_TYPE when no simulator has this name.
#   SIM_RUNTIME     runtime the simulator must be on (default iOS-18-5, as in run_l1_local.sh)
#   SIM_DEVICE_TYPE device type for a new simulator (default iPhone-16)
#   SCENARIOS       which scenarios to run, in order (default: all twelve below)
#   RUN_ID          the l1_run_id this run's links carry (default: bls- and the time)
#   KNOWN_FAILURES  "<scenario>:<ticket>" pairs (default: the cold link launches, EMT-6481)
#
# Writes $WORK_DIR/run in the layout collect_results.py reads, with SUMMARY.txt listing every step's exit
# code, then collect_results.py --app bls writes report.html and report.md there. Exits 1 when a step
# fails, apart from a known failure.

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BLS_REPO="${BLS_REPO:-https://github.com/BranchMetrics/BranchLinkSimulator.git}"
BLS_REF="${BLS_REF:-ee6622c1c4f5cd40459928259a416007bb084c06}"
WORK_DIR="${WORK_DIR:-$ROOT/l1-bls}"
SIM_NAME="${SIM_NAME:-Branch L1 iPhone 16}"
SIM_RUNTIME="${SIM_RUNTIME:-iOS-18-5}"
SIM_DEVICE_TYPE="${SIM_DEVICE_TYPE:-iPhone-16}"
SCENARIOS="${SCENARIOS:-install organic_open cold_uriScheme cold_https cold_firstInstall warm_uriScheme hot_uriScheme warm_https_onNewIntent hot_https_foreground late_userActivity no_stickiness attribution_none}"
RUN_ID="${RUN_ID:-bls-$(date +%s)}"
# EMT-6481: a cold link launch of a SwiftUI app without a scene delegate sends two /v3/deeplink.
KNOWN_FAILURES="${KNOWN_FAILURES:-cold_https:EMT-6481 cold_uriScheme:EMT-6481 cold_firstInstall:EMT-6481 attribution_none:EMT-6481}"
export BUNDLE_ID=io.branch.link-simulator
SETTLE_S="${SETTLE_S:-10}"
SETTLE_MAX_S="${SETTLE_MAX_S:-120}"
OPENURL_MAX_S="${OPENURL_MAX_S:-120}"
# BLS's app.link domain for its default key, where the server resolves a long link, its data in the URL.
LINK_DOMAIN=https://prod-freedom.app.link

fail() { echo "ERROR: $*" >&2; exit 2; }

[ "$(basename "$ROOT")" = "ios-branch-deep-linking-attribution" ] \
    || fail "the repository folder must be named ios-branch-deep-linking-attribution: BLS's package dependency has that identity"
for s in $SCENARIOS; do
    grep -q "\"$s\": {" scripts/validate_l1_logs.py || [ "$s" = no_stickiness ] || fail "no contract for $s"
done

RUN="$WORK_DIR/run"
rm -rf "$RUN"
mkdir -p "$RUN/screenshots"

# The simulator: the only available one named SIM_NAME, on SIM_RUNTIME.
find_sim() {
    xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, items in json.load(sys.stdin)["devices"].items():
    for d in items:
        if d.get("name") == sys.argv[1]:
            print(d["udid"], runtime.rsplit(".", 1)[-1])' "$SIM_NAME"
}
devices=$(find_sim)
if [ -z "$devices" ]; then
    echo "Creating simulator \"$SIM_NAME\" ($SIM_DEVICE_TYPE, $SIM_RUNTIME)"
    xcrun simctl create "$SIM_NAME" "com.apple.CoreSimulator.SimDeviceType.$SIM_DEVICE_TYPE" \
        "com.apple.CoreSimulator.SimRuntime.$SIM_RUNTIME" > /dev/null \
        || fail "could not create it; install the $SIM_RUNTIME runtime, or set SIM_RUNTIME to one you have"
    devices=$(find_sim)
fi
[ "$(printf '%s\n' "$devices" | grep -c .)" -eq 1 ] \
    || fail "more than one simulator is named \"$SIM_NAME\"; set SIM_NAME to a name only one has"
export SIM_UDID="${devices%% *}"
[ "${devices#* }" = "$SIM_RUNTIME" ] \
    || fail "\"$SIM_NAME\" is on ${devices#* }, not $SIM_RUNTIME; set SIM_RUNTIME=${devices#* } or SIM_NAME"
xcrun simctl boot "$SIM_UDID" 2> /dev/null || true
xcrun simctl bootstatus "$SIM_UDID" -b > /dev/null

if [ -z "${BLS_DIR:-}" ]; then
    BLS_DIR="$WORK_DIR/bls"
    rm -rf "$BLS_DIR"
    git init -q "$BLS_DIR"
    git -C "$BLS_DIR" fetch -q --depth 1 "$BLS_REPO" "$BLS_REF" || fail "could not fetch BLS $BLS_REF from $BLS_REPO"
    git -C "$BLS_DIR" checkout -q FETCH_HEAD
fi
BLS_DIR="$(cd "$BLS_DIR" && pwd)"
WORKSPACE="$WORK_DIR/L1.xcworkspace"
mkdir -p "$WORKSPACE"
cat > "$WORKSPACE/contents.xcworkspacedata" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<Workspace version = "1.0">
   <FileRef location = "absolute:$ROOT"></FileRef>
   <FileRef location = "absolute:$BLS_DIR/BranchLinkSimulator.xcodeproj"></FileRef>
</Workspace>
EOF
export APP_PATH="$WORK_DIR/DerivedData/Build/Products/Debug-iphonesimulator/BranchLinkSimulator.app"

SUMMARY="$RUN/SUMMARY.txt"
: > "$SUMMARY"
FAILED=0
note() { echo "$*" | tee -a "$SUMMARY"; }
# step <name> <log file in RUN> <command...>: runs the command with its output in the log file and records
# its exit code. A failure fails the run unless EXPECTED_FAILURE names a ticket.
EXPECTED_FAILURE=""
step() {
    local name="$1" log="$2" start rc
    shift 2
    start=$(date +%s)
    "$@" > "$RUN/$log" 2>&1
    rc=$?
    [ "$rc" -eq 0 ] || [ -n "$EXPECTED_FAILURE" ] || FAILED=1
    note "$(printf '%-46s rc=%-3s %4ss  %s' "$name" "$rc" "$(($(date +%s) - start))" "$log")"
    return "$rc"
}
known_ticket() {
    local pair
    for pair in $KNOWN_FAILURES; do [ "${pair%%:*}" = "$1" ] && echo "${pair#*:}"; done
    return 0
}

link() { echo "$LINK_DOMAIN/?l1_scenario=$1&l1_run_id=$RUN_ID"; }
scheme_link() { echo "branchlinksimulator://open?l1_scenario=$1&l1_run_id=$RUN_ID"; }

log_path() {
    local container
    container=$(xcrun simctl get_app_container "$SIM_UDID" "$BUNDLE_ID" data 2> /dev/null) || return 1
    echo "$container/Documents/branchlogs.txt"
}
app_pid() {
    xcrun simctl spawn "$SIM_UDID" launchctl list 2> /dev/null |
        awk -v label="UIKitApplication:$BUNDLE_ID" 'index($3, label) == 1 { print $1 }'
}
# Waits until the log is non-empty and its size unchanged for SETTLE_S.
settle() {
    local path size last=-1 same=0 i
    for ((i = 0; i < SETTLE_MAX_S; i++)); do
        size=0
        if path=$(log_path) && [ -f "$path" ]; then size=$(stat -f %z "$path" 2> /dev/null) || size=0; fi
        if [ "$size" -gt 0 ] && [ "$size" = "$last" ]; then same=$((same + 1)); else same=0; fi
        last=$size
        if [ "$same" -ge "$SETTLE_S" ]; then echo "settled after ${i}s"; return 0; fi
        sleep 1
    done
    echo "branchlogs.txt did not settle within ${SETTLE_MAX_S}s"
    return 1
}
fresh_install() {
    xcrun simctl terminate "$SIM_UDID" "$BUNDLE_ID" 2> /dev/null || true
    xcrun simctl uninstall "$SIM_UDID" "$BUNDLE_ID" 2> /dev/null || true
    xcrun simctl install "$SIM_UDID" "$APP_PATH"
}
stop_app() {
    local i
    xcrun simctl terminate "$SIM_UDID" "$BUNDLE_ID" 2> /dev/null || true
    for ((i = 0; i < 10; i++)); do [ -z "$(app_pid)" ] && return 0; sleep 1; done
    echo "BLS still running after terminate"
    return 1
}
# Opens a URL with simctl openurl, retrying while LaunchServices is still settling, then waits for BLS.
open_url() {
    local start=$SECONDS output rc i
    while :; do
        rc=0
        output=$(xcrun simctl openurl "$SIM_UDID" "$1" 2>&1) || rc=$?
        echo "openurl $1 exit=$rc"
        [ "$rc" -eq 0 ] && break
        [[ $output == *Code=115* ]] && [ $((SECONDS - start + 10)) -le "$OPENURL_MAX_S" ] || { echo "$output"; return 1; }
        sleep 10
    done
    for ((i = 0; i < 30; i++)); do [[ $(app_pid) =~ ^[0-9]+$ ]] && return 0; sleep 1; done
    echo "BLS is not running after the link; it may have opened in Safari"
    return 1
}

# install: a first launch on a fresh install.
capture_install() {
    fresh_install && xcrun simctl launch "$SIM_UDID" "$BUNDLE_ID" > /dev/null && settle &&
        cp "$(log_path)" "$RUN/wire-install.txt"
}
# cold_firstInstall: a link starts BLS on a fresh install. Waits for iOS to fetch the associated domain.
capture_cold_firstInstall() {
    fresh_install && sleep 15 && open_url "$(link cold_firstInstall)" && settle &&
        cp "$(log_path)" "$RUN/wire-cold_firstInstall.txt"
}
# attribution_none: a first launch, then a link starts BLS at NONE.
capture_attribution_none() {
    mkdir -p "$RUN/n3"
    fresh_install && xcrun simctl launch "$SIM_UDID" "$BUNDLE_ID" > /dev/null && settle && stop_app &&
        xcrun simctl spawn "$SIM_UDID" defaults write "$BUNDLE_ID" testAttributionLevel NONE &&
        open_url "$(link attribution_none)" && settle && cp "$(log_path)" "$RUN/n3/wire-attribution_none.txt"
}
# late_userActivity: run_h2_hot.sh's hot Universal Link, whose snapshot after the delivery holds the launch too.
capture_late_userActivity() {
    OUTPUT_DIR="$RUN/n4" CAPTURE_NAME=wire-late_userActivity HOT_SCENARIO=hot_https_foreground \
        H2_URL="$(link late_userActivity)" H2_EXPECT_RUNTIME="$SIM_RUNTIME" DELIVERY_MARKER=openURL \
        ./scripts/run_h2_hot.sh && cp "$RUN/n4/wire-late_userActivity.post.txt" "$RUN/n4/wire-late_userActivity.txt"
}

note "HEAD:     $(git rev-parse HEAD) ($(git log -1 --format=%s))"
note "changes:  $(git status --porcelain --untracked-files=no | grep -c .) files differ from HEAD"
note "xcode:    $(xcodebuild -version | tr '\n' ' ')"
note "L1 sim:   $SIM_NAME $SIM_UDID $SIM_RUNTIME"
note "BLS:      $(git -C "$BLS_DIR" rev-parse HEAD)"
note "run id:   $RUN_ID"
note "started:  $(date -u +%Y-%m-%dT%H:%M:%SZ)"
note ""

rm -f "$RUN/.scenario" "$RUN/.screenshots-stop"
./scripts/l1_screenshots.sh "$RUN/screenshots" "$RUN/.scenario" "$RUN/.screenshots-stop" &
SCREENSHOTS=$!
trap 'touch "$RUN/.screenshots-stop"; wait "$SCREENSHOTS" 2> /dev/null; rm -f "$RUN/.scenario" "$RUN/.screenshots-stop"' EXIT

step "L1: build BLS" build.txt \
    xcodebuild build -workspace "$WORKSPACE" -scheme BranchLinkSimulator -configuration Debug \
        -derivedDataPath "$WORK_DIR/DerivedData" -destination "platform=iOS Simulator,id=$SIM_UDID" \
        CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" \
        PROVISIONING_PROFILE_SPECIFIER=""
step "L1: BLS builds against this checkout" package.txt grep -F "BranchSDK: $ROOT" "$RUN/build.txt"
[ -d "$APP_PATH" ] || { note "no BLS build at $APP_PATH"; exit 1; }

: > "$RUN/urls.txt"
for s in $SCENARIOS; do
    echo "$s" > "$RUN/.scenario"
    case "$s" in
        install) step "L1: capture install" capture-install.log capture_install ;;
        organic_open)
            step "L1: capture organic_open" n1-driver.txt env OUTPUT_DIR="$RUN/n1" COLD_EXPECT_RUNTIME="$SIM_RUNTIME" \
                CAPTURE_NAME=wire-organic_open ./scripts/run_cold_launch.sh ;;
        cold_uriScheme)
            echo "$s $(scheme_link "$s")" >> "$RUN/urls.txt"
            step "L1: capture cold_uriScheme" c2-driver.txt env OUTPUT_DIR="$RUN/c2" COLD_EXPECT_RUNTIME="$SIM_RUNTIME" \
                CAPTURE_NAME=wire-cold_uriScheme COLD_URL="$(scheme_link "$s")" ./scripts/run_cold_launch.sh ;;
        cold_https)
            echo "$s $(link "$s")" >> "$RUN/urls.txt"
            step "L1: capture cold_https" capture-cold_https.log env OUTPUT_DIR="$RUN" COLD_EXPECT_RUNTIME="$SIM_RUNTIME" \
                CAPTURE_NAME=wire-cold_https COLD_URL="$(link "$s")" ./scripts/run_cold_launch.sh ;;
        cold_firstInstall)
            echo "$s $(link "$s")" >> "$RUN/urls.txt"
            step "L1: capture cold_firstInstall" capture-cold_firstInstall.log capture_cold_firstInstall ;;
        warm_uriScheme | hot_uriScheme)
            dir=w2 && [ "$s" = hot_uriScheme ] && dir=h2
            echo "$s $(scheme_link "$s")" >> "$RUN/urls.txt"
            step "L1: capture $s" "$dir-driver.txt" env OUTPUT_DIR="$RUN/$dir" H2_EXPECT_RUNTIME="$SIM_RUNTIME" \
                HOT_SCENARIO="$s" H2_URL="$(scheme_link "$s")" ./scripts/run_h2_hot.sh ;;
        warm_https_onNewIntent | hot_https_foreground)
            dir=w1 && [ "$s" = hot_https_foreground ] && dir=h1
            echo "$s $(link "$s")" >> "$RUN/urls.txt"
            step "L1: capture $s" "$dir-driver.txt" env OUTPUT_DIR="$RUN/$dir" H2_EXPECT_RUNTIME="$SIM_RUNTIME" \
                HOT_SCENARIO="$s" H2_URL="$(link "$s")" DELIVERY_MARKER=openURL ./scripts/run_h2_hot.sh ;;
        late_userActivity)
            echo "$s $(link "$s")" >> "$RUN/urls.txt"
            step "L1: capture late_userActivity" n4-driver.txt capture_late_userActivity ;;
        no_stickiness)
            step "L1: no_stickiness driver and checker" ns-driver.txt env OUTPUT_DIR="$RUN/ns" \
                NS_EXPECT_RUNTIME="$SIM_RUNTIME" NS_URL="$(link "$s")" NS_OPENURL=1 ./scripts/run_no_stickiness.sh ;;
        attribution_none)
            echo "$s $(link "$s")" >> "$RUN/urls.txt"
            step "L1: capture attribution_none" n3-driver.txt capture_attribution_none
            xcrun simctl spawn "$SIM_UDID" defaults delete "$BUNDLE_ID" testAttributionLevel 2> /dev/null ;;
        *) fail "unknown scenario $s" ;;
    esac
done
rm -f "$RUN/.scenario"
xcrun simctl terminate "$SIM_UDID" "$BUNDLE_ID" 2> /dev/null || true

step "L1: validator self-tests" validator-tests.txt python3 -m unittest discover -s scripts -p "test_*.py" -v

# validate <scenario> <capture> [arguments to validate_l1_logs.py]: validates a capture this run made, with the
# URL it delivered. A known failure that fails writes known-failure-<scenario>.txt; one that passes fails the run.
validate() {
    local name="$1" capture="$2" url ticket
    shift 2
    [ -f "$RUN/$capture" ] || return 0
    url=$(awk -v s="$name" '$1 == s { print $2 }' "$RUN/urls.txt")
    ticket=$(known_ticket "$name")
    EXPECTED_FAILURE="$ticket"
    if step "L1: validate $name" "validate-$name.txt" python3 scripts/validate_l1_logs.py "$RUN/$capture" \
        --scenario "$name" ${url:+--url "$url"} "$@"; then
        if [ -n "$ticket" ]; then
            note "  $name passed: remove its known failure mark, $ticket"
            FAILED=1
        fi
    elif [ -n "$ticket" ]; then
        echo "$ticket" > "$RUN/known-failure-$name.txt"
        note "  $name failed as known: $ticket"
    fi
    EXPECTED_FAILURE=""
}
validate install wire-install.txt
validate organic_open n1/wire-organic_open.txt
validate cold_uriScheme c2/wire-cold_uriScheme.txt
validate cold_https wire-cold_https.txt
validate cold_firstInstall wire-cold_firstInstall.txt
for pair in warm_uriScheme:w2 hot_uriScheme:h2 warm_https_onNewIntent:w1 hot_https_foreground:h1; do
    name="${pair%%:*}" dir="${pair##*:}"
    validate "$name" "$dir/wire-$name.post.txt" --pre "$RUN/$dir/wire-$name.pre.txt"
done
for name in warm_uriScheme hot_uriScheme; do
    dir=w2 && [ "$name" = hot_uriScheme ] && dir=h2
    [ -f "$RUN/$dir/wire-$name.post.txt" ] || continue
    extra=()
    [ "$name" = warm_uriScheme ] && extra=(--scenario warm_uriScheme)
    step "L1: foreground markers $name" "markers-$name.txt" python3 scripts/check_foreground_markers.py \
        "$RUN/$dir/wire-$name.post.txt" --pre "$RUN/$dir/wire-$name.pre.txt" ${extra[@]+"${extra[@]}"}
done
validate late_userActivity n4/wire-late_userActivity.txt
validate attribution_none n3/wire-attribution_none.txt

note ""
note "finished: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

python3 scripts/collect_results.py "$RUN" --app bls --out "$RUN/report" || FAILED=1
echo "Report: $RUN/report.html"
[ "$FAILED" -eq 0 ] && echo "BLS RUN PASSED" || echo "BLS RUN FAILED"
exit "$FAILED"
