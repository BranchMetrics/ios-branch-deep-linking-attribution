#!/usr/bin/env bash
#
# Runs the L1 wire gate on a local simulator, step for step as the validate-wire-logs job in
# .github/workflows/layer1-logger-tests.yml runs it, plus warm_https_onNewIntent (W1) and
# hot_https_foreground (H1), which only run locally. Then renders the test results report.
# A scenario runs only when this tree's scripts/validate_l1_logs.py has a contract for it.
#
# Usage, from the repository root:
#   scripts/run_l1_local.sh [output folder]          (default ./l1-run)
#
# Optional env:
#   SIM_NAME          - simulator to run on (default "Branch L1 iPhone 16"). Created on SIM_RUNTIME
#                       with SIM_DEVICE_TYPE when no simulator has this name; must be the only one
#                       with this name, since run_l1_instrumented.sh picks its simulator by name.
#   SIM_RUNTIME       - runtime the simulator must be on (default iOS-18-5, as in the workflow)
#   SIM_DEVICE_TYPE   - device type for a new simulator (default iPhone-16)
#   ONLY              - space-separated scenario names to run, for example "cold_https hot_uriScheme"
#                       (default: all)
#   DERIVED_DATA_DIR  - build output (default ./DerivedData)
#
# Writes the outputs scripts/collect_results.py reads into the output folder, with SUMMARY.txt
# listing every step's exit code, then report.html and report.md there. Exits 1 when a step fails.

set -u

OUT_ARG="${1:-./l1-run}"
SIM_NAME="${SIM_NAME:-Branch L1 iPhone 16}"
SIM_RUNTIME="${SIM_RUNTIME:-iOS-18-5}"
SIM_DEVICE_TYPE="${SIM_DEVICE_TYPE:-iPhone-16}"
export DERIVED_DATA_DIR="${DERIVED_DATA_DIR:-./DerivedData}"
export BUNDLE_ID="io.branch.sdk.Branch-TestBed"
export PROJECT_PATH="Branch-TestBed/Branch-TestBed.xcodeproj" SCHEME="TestBed-GPTDriverTests" SIM_OS=latest
LINK="https://bnctestbed.app.link/7HTLJ2jXi3b"

fail() { echo "ERROR: $*" >&2; exit 2; }

[ -f scripts/validate_l1_logs.py ] || fail "run this from the repository root"
[ "$(basename "$PWD")" = "ios-branch-deep-linking-attribution" ] \
    || fail "the repository folder must be named ios-branch-deep-linking-attribution: the TestBed finds the SDK package at ../../ios-branch-deep-linking-attribution"
mkdir -p "$OUT_ARG" || fail "cannot create $OUT_ARG"
OUT="$(cd "$OUT_ARG" && pwd)"

# The simulator: the only available one named SIM_NAME, on SIM_RUNTIME.
devices=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, items in json.load(sys.stdin)["devices"].items():
    for d in items:
        if d.get("name") == sys.argv[1]:
            print(d["udid"], runtime.rsplit(".", 1)[-1])' "$SIM_NAME")
if [ -z "$devices" ]; then
    echo "Creating simulator \"$SIM_NAME\" ($SIM_DEVICE_TYPE, $SIM_RUNTIME)"
    xcrun simctl create "$SIM_NAME" "com.apple.CoreSimulator.SimDeviceType.$SIM_DEVICE_TYPE" \
        "com.apple.CoreSimulator.SimRuntime.$SIM_RUNTIME" > /dev/null \
        || fail "could not create it; install the $SIM_RUNTIME runtime, or set SIM_RUNTIME to one you have"
    devices=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, items in json.load(sys.stdin)["devices"].items():
    for d in items:
        if d.get("name") == sys.argv[1]:
            print(d["udid"], runtime.rsplit(".", 1)[-1])' "$SIM_NAME")
fi
[ "$(printf '%s\n' "$devices" | grep -c .)" -eq 1 ] \
    || fail "more than one simulator is named \"$SIM_NAME\"; set SIM_NAME to a name only one has"
export SIM_NAME SIM_UDID="${devices%% *}"
[ "${devices#* }" = "$SIM_RUNTIME" ] \
    || fail "\"$SIM_NAME\" is on ${devices#* }, not $SIM_RUNTIME; set SIM_RUNTIME=${devices#* } or SIM_NAME"

SUMMARY="$OUT/SUMMARY.txt"
: > "$SUMMARY"
FAILED=0
note() { echo "$*" | tee -a "$SUMMARY"; }
# step <name> <log file in OUT> <command...>: runs the command with its output in the log file and records its exit code.
step() {
    local name="$1" log="$2" start rc
    shift 2
    start=$(date +%s)
    "$@" > "$OUT/$log" 2>&1
    rc=$?
    [ "$rc" -eq 0 ] || FAILED=1
    note "$(printf '%-46s rc=%-3s %4ss  %s' "$name" "$rc" "$(( $(date +%s) - start ))" "$log")"
    return "$rc"
}
want() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
has_contract() { grep -q "\"$1\": {" scripts/validate_l1_logs.py; }
runs() { want "$1" && has_contract "$1"; }
scenario() { echo "$1" > "$OUT/.scenario"; }

note "HEAD:     $(git rev-parse HEAD) ($(git log -1 --format=%s))"
note "changes:  $(git status --porcelain --untracked-files=no | grep -c .) files differ from HEAD"
note "xcode:    $(xcodebuild -version | tr '\n' ' ')"
note "L1 sim:   $SIM_NAME $SIM_UDID $SIM_RUNTIME"
note "started:  $(date -u +%Y-%m-%dT%H:%M:%SZ)"
note ""

rm -f "$OUT/.scenario" "$OUT/.screenshots-stop"
SIM_UDID="$SIM_UDID" ./scripts/l1_screenshots.sh "$OUT/screenshots" "$OUT/.scenario" "$OUT/.screenshots-stop" &
SCREENSHOTS=$!
trap 'touch "$OUT/.screenshots-stop"; wait "$SCREENSHOTS" 2>/dev/null; rm -f "$OUT/.scenario" "$OUT/.screenshots-stop"' EXIT

step "L1: vendor guard (git grep)" vendor-guard.txt \
    bash -c "! git grep -n -i -e 'mobile[b]oost' -e 'gptd[-_]swift' -e 'BaseG[p]tDriverTest' -- ':!ChangeLog.md'"
step "L1: build TestBed for testing" build.txt \
    xcodebuild build-for-testing -project "$PROJECT_PATH" -scheme "$SCHEME" -derivedDataPath "$DERIVED_DATA_DIR" \
        -destination "platform=iOS Simulator,id=$SIM_UDID" CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO \
        CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER=""
BIN="$DERIVED_DATA_DIR/Build/Products/Debug-iphonesimulator/Branch-TestBed.app/Branch-TestBed"
step "L1: associated-domains entitlement" entitlement.txt \
    bash -c "test -f '$BIN' && strings -a '$BIN' | grep -q com.apple.developer.associated-domains"
step "L1: [TestHook] literal in binary" testhook.txt bash -c "strings -a '$BIN' | grep -qF '[TestHook]'"

# The deterministic L1 XCUITest classes.
for pair in install:L1WireValidationTest cold_firstInstall:ColdLinkWireValidationTest \
            cold_https:ColdLinkInstalledWireValidationTest; do
    name="${pair%%:*}"
    runs "$name" || continue
    scenario "$name"
    step "L1: capture $name" "capture-$name.log" \
        env ONLY_TESTING="TestBed-GPTDriverTests/${pair#*:}" OUTPUT_LOG="$OUT/wire-$name.txt" UNINSTALL_FIRST=1 \
            ./scripts/run_l1_instrumented.sh
done

# The simctl drivers.
if runs cold_uriScheme; then
    scenario cold_uriScheme
    step "L1: capture cold_uriScheme" c2-driver.txt env OUTPUT_DIR="$OUT/c2" COLD_EXPECT_RUNTIME="$SIM_RUNTIME" \
        CAPTURE_NAME=wire-cold_uriScheme COLD_URL='branchtest://open?l1_scenario=cold_uriScheme' ./scripts/run_cold_launch.sh
fi
if runs organic_open; then
    scenario organic_open
    step "L1: capture organic_open" n1-driver.txt env OUTPUT_DIR="$OUT/n1" COLD_EXPECT_RUNTIME="$SIM_RUNTIME" \
        CAPTURE_NAME=wire-organic_open ./scripts/run_cold_launch.sh
fi
if runs attribution_none; then
    scenario attribution_none
    step "L1: capture attribution_none" n3-driver.txt env OUTPUT_DIR="$OUT/n3" COLD_EXPECT_RUNTIME="$SIM_RUNTIME" \
        CAPTURE_NAME=wire-attribution_none COLD_LAUNCH_ARGS="-testAttributionLevel NONE -testDeepLinkURL $LINK" \
        ./scripts/run_cold_launch.sh
fi
if runs late_userActivity; then
    scenario late_userActivity
    step "L1: capture late_userActivity" n4-driver.txt env OUTPUT_DIR="$OUT/n4" COLD_EXPECT_RUNTIME="$SIM_RUNTIME" \
        CAPTURE_NAME=wire-late_userActivity COLD_LAUNCH_ARGS="-testLateDeepLinkURL $LINK" \
        COLD_EXPECT_MARKER=continueUserActivity ./scripts/run_cold_launch.sh
fi
if runs hot_uriScheme; then
    scenario hot_uriScheme
    step "L1: capture hot_uriScheme" h2-driver.txt env OUTPUT_DIR="$OUT/h2" H2_EXPECT_RUNTIME="$SIM_RUNTIME" \
        H2_URL='branchtest://open?scenario=H2' ./scripts/run_h2_hot.sh
fi
if runs warm_uriScheme; then
    scenario warm_uriScheme
    step "L1: capture warm_uriScheme" w2-driver.txt env OUTPUT_DIR="$OUT/w2" H2_EXPECT_RUNTIME="$SIM_RUNTIME" \
        H2_URL='branchtest://open?scenario=W2' WARM=1 CAPTURE_NAME=wire-warm_uriScheme ./scripts/run_h2_hot.sh
fi
if want no_stickiness; then
    scenario no_stickiness
    step "L1: no_stickiness driver and checker" ns-driver.txt env OUTPUT_DIR="$OUT/ns" NS_EXPECT_RUNTIME="$SIM_RUNTIME" \
        ./scripts/run_no_stickiness.sh
fi
if runs warm_https_onNewIntent; then
    scenario warm_https_onNewIntent
    step "L1: capture warm_https_onNewIntent" w1-driver.txt env OUTPUT_DIR="$OUT/w1" H2_EXPECT_RUNTIME="$SIM_RUNTIME" \
        WARM=1 HOT_SCENARIO=warm_https_onNewIntent H2_URL="$LINK" ./scripts/run_h2_hot.sh
fi
if runs hot_https_foreground; then
    scenario hot_https_foreground
    step "L1: capture hot_https_foreground" h1-driver.txt env OUTPUT_DIR="$OUT/h1" H2_EXPECT_RUNTIME="$SIM_RUNTIME" \
        HOT_SCENARIO=hot_https_foreground H2_URL="$LINK" ./scripts/run_h2_hot.sh
fi
rm -f "$OUT/.scenario"

step "L1: validator self-tests" validator-tests.txt python3 -m unittest discover -s scripts -p "test_*.py" -v

# validate <scenario> <capture> [arguments to validate_l1_logs.py]: validates a capture that this run made.
validate() {
    local name="$1" capture="$2"
    shift 2
    [ -f "$OUT/$capture" ] || return 0
    step "L1: validate $name" "validate-$name.txt" python3 scripts/validate_l1_logs.py "$OUT/$capture" --scenario "$name" "$@"
}
# --url for a Universal Link scenario, when this tree's validator reads universal_link_url.
link_url=()
python3 scripts/validate_l1_logs.py --help 2>/dev/null | grep -q universal_link_url && link_url=(--url "$LINK")
validate install wire-install.txt
validate cold_firstInstall wire-cold_firstInstall.txt
validate cold_https wire-cold_https.txt
validate cold_uriScheme c2/wire-cold_uriScheme.txt --url 'branchtest://open?l1_scenario=cold_uriScheme'
validate organic_open n1/wire-organic_open.txt
validate attribution_none n3/wire-attribution_none.txt
validate late_userActivity n4/wire-late_userActivity.txt ${link_url[@]+"${link_url[@]}"}
for pair in hot_uriScheme:h2:H2 warm_uriScheme:w2:W2; do
    name="${pair%%:*}" dir="$(echo "$pair" | cut -d: -f2)" id="${pair##*:}"
    validate "$name" "$dir/wire-$name.post.txt" --pre "$OUT/$dir/wire-$name.pre.txt" --url "branchtest://open?scenario=$id"
    if [ -f "$OUT/$dir/wire-$name.post.txt" ]; then
        extra=()
        [ "$name" = warm_uriScheme ] && extra=(--scenario warm_uriScheme)
        step "L1: foreground markers $name" "markers-$name.txt" python3 scripts/check_foreground_markers.py \
            "$OUT/$dir/wire-$name.post.txt" --pre "$OUT/$dir/wire-$name.pre.txt" ${extra[@]+"${extra[@]}"}
    fi
done
validate warm_https_onNewIntent w1/wire-warm_https_onNewIntent.post.txt --pre "$OUT/w1/wire-warm_https_onNewIntent.pre.txt" \
    ${link_url[@]+"${link_url[@]}"}
validate hot_https_foreground h1/wire-hot_https_foreground.post.txt --pre "$OUT/h1/wire-hot_https_foreground.pre.txt" \
    ${link_url[@]+"${link_url[@]}"}

xcrun simctl shutdown "$SIM_UDID" 2>/dev/null || true
note ""
note "finished: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

python3 scripts/collect_results.py "$OUT" --out "$OUT/report" || FAILED=1
echo "Report: $OUT/report.html"
exit "$FAILED"
