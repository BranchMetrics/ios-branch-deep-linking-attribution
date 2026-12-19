# L1 wire-validation scripts

`validate_l1_logs.py` is the Layer-1 PR gate that asserts the iOS SDK is
putting the right device/SDK fields on the wire. It is run by
`.github/workflows/layer1-logger-tests.yml` against a `branchlogs.txt`
produced by the L1 instrumented test, and can be run locally against any
captured log.

## Running locally

After capturing a `branchlogs.txt` (from a CI artifact, or by running
`scripts/run_l1_instrumented.sh` against a local simulator), point the
validator at it:

```bash
python3 scripts/validate_l1_logs.py path/to/branchlogs.txt --scenario install
```

`--scenario` is required: a capture is judged against the contract for the run
that produced it, so the validator has to be told which run that was.

To run the validator's own test suite:

```bash
python3 -m unittest scripts.test_validate_l1_logs -v
```

The tests use fixtures in `scripts/fixtures/` and exercise: the happy
path, a missing-field failure, the v2-`user_data` nested shape (iOS
nests device fields under `user_data` on `/v3/events/*`), the
open-must-be-captured guard, the deep-link contract, the
attribution-level tiers, and the uncontracted-endpoint case.

## Scenarios

Each scenario is one harness invocation with its own capture.
`-[AppDelegate setBranchLogFile]` deletes `branchlogs.txt` on every launch,
so two scenarios sharing one run would leave only the last one's capture.

Each scenario declares a contract: the exact number of requests per endpoint,
which endpoints must not appear, and the order between them. A field rule can
name one request by position, `/v3/events/open[0]` or `[-1]`, as the Android
validator does. There is no global
rule any more — a scenario that requires an open says so in its contract.

```bash
# install: the run the harness drives, one open preceded by the /v3/deeplink
# with no URL that the launch call sends when the launch carries no link
./scripts/run_l1_instrumented.sh
python3 scripts/validate_l1_logs.py branchlogs.txt --scenario install

# deeplink: taps "Request DeepLink", which posts /v3/deeplink
ONLY_TESTING=TestBed-GPTDriverTests/DeepLinkWireValidationTest \
OUTPUT_LOG=branchlogs-deeplink.txt \
  ./scripts/run_l1_instrumented.sh
python3 scripts/validate_l1_logs.py branchlogs-deeplink.txt --scenario deeplink
```

```bash
# cold_https / cold_firstInstall: a Universal Link into a cold launch. The
# TestBed puts the link in the scene's connection options
# (TestBedDeepLinkTestHook), as iOS does for a scene-based app, so the launch
# sends no /v3/deeplink without a URL. Expect one /v3/deeplink, then one open.
ONLY_TESTING=TestBed-GPTDriverTests/ColdLinkInstalledWireValidationTest \
OUTPUT_LOG=wire-cold_https.txt ./scripts/run_l1_instrumented.sh
python3 scripts/validate_l1_logs.py wire-cold_https.txt --scenario cold_https
```

```bash
# cold_uriScheme: a scheme URL that starts the TestBed from LaunchServices on a
# device that already has the app (simctl openurl into an ended process).
# Expect one /v3/deeplink carrying the URL in external_intent_uri, then one open
# carrying link_data.
COLD_EXPECT_RUNTIME=iOS-18-5 COLD_URL='branchtest://open?l1_scenario=cold_uriScheme' \
CAPTURE_NAME=wire-cold_uriScheme OUTPUT_DIR=/tmp/c2 ./scripts/run_cold_launch.sh
python3 scripts/validate_l1_logs.py /tmp/c2/wire-cold_uriScheme.txt \
  --scenario cold_uriScheme --url 'branchtest://open?l1_scenario=cold_uriScheme'
```

```bash
# organic_open: the same cold launch with no URL and no link (simctl launch).
# Expect one /v3/deeplink with no URL, then one open carrying no link_data.
COLD_EXPECT_RUNTIME=iOS-18-5 CAPTURE_NAME=wire-organic_open OUTPUT_DIR=/tmp/n1 \
  ./scripts/run_cold_launch.sh
python3 scripts/validate_l1_logs.py /tmp/n1/wire-organic_open.txt --scenario organic_open

# attribution_none: the same cold launch at consumer-protection level NONE, with
# a link. -testAttributionLevel sets the level before the launch call. Expect
# one /v3/deeplink and no open.
COLD_EXPECT_RUNTIME=iOS-18-5 CAPTURE_NAME=wire-attribution_none OUTPUT_DIR=/tmp/n3 \
COLD_LAUNCH_ARGS='-testAttributionLevel NONE -testDeepLinkURL https://bnctestbed.app.link/7HTLJ2jXi3b' \
  ./scripts/run_cold_launch.sh
python3 scripts/validate_l1_logs.py /tmp/n3/wire-attribution_none.txt --scenario attribution_none

# late_userActivity: the same cold launch with no link, then the link delivered
# late: -testLateDeepLinkURL hands it to the scene delegate's
# scene:continueUserActivity: once the launch's open completed. Expect the
# launch's /v3/deeplink and open, then the link's /v3/deeplink and open; only
# the last open carries link_data.
COLD_EXPECT_RUNTIME=iOS-18-5 CAPTURE_NAME=wire-late_userActivity OUTPUT_DIR=/tmp/n4 \
COLD_LAUNCH_ARGS='-testLateDeepLinkURL https://bnctestbed.app.link/7HTLJ2jXi3b' \
COLD_EXPECT_MARKER=continueUserActivity ./scripts/run_cold_launch.sh
python3 scripts/validate_l1_logs.py /tmp/n4/wire-late_userActivity.txt --scenario late_userActivity \
  --url https://bnctestbed.app.link/7HTLJ2jXi3b

# warm_https_onNewIntent: a Universal Link opened into the backgrounded TestBed,
# checked locally only: a GitHub runner sends the link to Safari (EMT-4446).
# The driver keeps the install, so the associated domain stays fetched, and
# exits with the lifecycle-marker check.
HOT_SCENARIO=warm_https_onNewIntent H2_EXPECT_RUNTIME=iOS-18-5 \
H2_URL=https://bnctestbed.app.link/7HTLJ2jXi3b OUTPUT_DIR=/tmp/w1 ./scripts/run_h2_hot.sh
python3 scripts/validate_l1_logs.py /tmp/w1/wire-warm_https_onNewIntent.post.txt \
  --scenario warm_https_onNewIntent --pre /tmp/w1/wire-warm_https_onNewIntent.pre.txt \
  --url https://bnctestbed.app.link/7HTLJ2jXi3b
```

The TestBed makes one launch call, `requestDeepLinkDataWithSceneOptions:scene:callback:`
in `SceneDelegate`'s `scene:willConnectToSession:options:`, with or without a link.
A second launch call from the app delegate sent a `/v3/deeplink` with no URL and
an open ahead of the link's on every cold launch from a link.

An unrecognised or missing `--scenario` exits 2, so a typo in a CI matrix
cannot silently validate a capture against nothing.

## Branch Link Simulator

`run_l1_bls.sh` runs the test plan scenarios and `install` against
[Branch Link Simulator](https://github.com/BranchMetrics/BranchLinkSimulator) (BLS), a SwiftUI app
with no scene delegate, on a local simulator. It fetches BLS at a pinned commit and builds it from a
workspace that also holds this checkout, so BLS's BranchSDK package resolves to this checkout. BLS's
debug build writes `branchlogs.txt` and the lifecycle markers as the TestBed does, and the scenarios run
the drivers above with `APP_PATH` set to BLS. Each link carries the scenario and the run id, and
`--url` checks the requests carry it.

BLS gets every link through `onOpenURL`, so a Universal Link's delivery marker is `openURL`
(`DELIVERY_MARKER`, `check_foreground_markers.py --delivery`). `late_userActivity` is a launch with no
link, then the link opened into the foregrounded app. `no_stickiness` opens its link with
`simctl openurl` (`NS_OPENURL=1`), and `attribution_none` sets NONE with the `testAttributionLevel`
default before the link launches BLS.

`KNOWN_FAILURES` lists the scenarios that fail for an open ticket: the cold link launches, which send
two `/v3/deeplink` (EMT-6481). Their failures do not fail the run, and a pass does, so the mark comes off
once the fix merges.

```bash
./scripts/run_l1_bls.sh
```

It writes `l1-bls/run` in the layout `collect_results.py` reads, and `collect_results.py --app bls`
writes `report.html` and `report.md` there. `BLS_DIR` builds a local BLS checkout instead. The script
header lists every input.

## Endpoints on this line

The `4.0.0-beta` line does **not** emit `/v1/install` or `/v1/open`.
Install and open both post to `/v3/events/open`:

| what happens            | endpoint             |
| ----------------------- | -------------------- |
| install (fresh install) | `/v3/events/open`    |
| open (cold and warm)    | `/v3/events/open`    |
| deep link resolution    | `/v3/deeplink`       |
| event                   | `/v3/events/standard` |
| link creation           | `/v1/url`            |

`/v3/events/open` is mandatory: every session posts one, so a capture
without it is a broken capture and fails the run. `/v3/deeplink` is only
emitted when a Branch link is resolved, or with no URL by the launch call
when the launch carries no link. The install contract requires that one
`/v3/deeplink` before the open.

## What gets validated

Presence-only. A required field is either there (pass) or absent (fail).
No type checks, no value-format checks — those are intentionally left to
the backend ingestion gate.

The required field lists live at the top of `validate_l1_logs.py`:

- `REQUIRED_COMMON` — the device/SDK context block, required
  unconditionally on every endpoint that carries it at the top level.
- `REQUIRED_COMMON_NOT_NONE` / `REQUIRED_COMMON_FULL` — the parts of that
  block the SDK only emits above attribution level None, and only at Full.
- `REQUIRED_OPEN_EXTRAS_NOT_NONE` / `REQUIRED_OPEN_EXTRAS_FULL` —
  `anon_id`, `first_install_time` and `is_hardware_id_real`, on
  `/v3/events/open` and `/v3/deeplink`. The latter two used to be
  `/v1/install`-only; the open absorbed them.
  `randomized_device_token` / `randomized_bundle_token` are deliberately
  **not** required — a first-ever install open has neither.
- `REQUIRED_V2_EVENT` (+ `REQUIRED_V2_EVENT_NOT_NONE`) — the standalone
  list for `/v3/events/standard`, which does not extend `REQUIRED_COMMON`.
  Request identity stays at the top level; the device block moves under
  `user_data`, where `hardware_id` is spelled `idfv` and `sdk` splits into
  `sdk` + `sdk_version`.
- `REQUIRED_PER_ENDPOINT` — the tiered contract per endpoint path.

### Attribution levels tier the contract

Much of the device block is conditional on the consumer-protection
attribution level, so each endpoint's contract is split into three tiers
and resolved per request by `required_fields_for()`:

| tier       | emitted when                           | source                        |
| ---------- | -------------------------------------- | ----------------------------- |
| `always`   | every level                            | outside every gate            |
| `not_none` | any level except `NONE`                | `BNCRequestFactory.m:747`     |
| `full`     | `FULL`, or before a level was ever set | `BNCRequestFactory.m:751-752` |

The level is read from the request's own `cpp_level`, which the SDK only
writes once a level has been set
(`BNCRequestFactory.addConsumerProtectionAttributionLevel:`). **Its absence
is meaningful, not missing data**: it means the level was never
initialized, which takes the same branch as `FULL` at `:751-752`, so an
uninitialized payload must still carry the hardware block. Captures taken
before any `setConsumerProtectionAttributionLevel` call have no `cpp_level`
at all, so a naive "read the field, pick a tier" would mis-tier every one
of them.

The tier that was applied is printed in the check-table header of every
request, so a reviewer can see which contract a payload was held to.

Why this matters: `/v3/deeplink` is exempt from the attribution-`NONE`
request skip (`BNCServerRequestOperation.m:68-75`), so a capture at level
`NONE` still posts one — with the device block correctly stripped. Applied
flat, the contract failed that payload on five fields the SDK is right to
omit, breaking any E2E run that exercises
`setConsumerProtectionAttributionLevel`.

Checks are keyed on the endpoint path, not on a `/v1/*` prefix. Prefix
scoping is what previously let `/v3/events/open`, `/v3/deeplink` and
`/v3/events/standard` — every endpoint carrying this line's attribution
traffic — pass without a single field being checked.

`/v3/deeplink` shares the open contract because it _is_ the open
payload: `BNCRequestFactory.dataForDeepLinkWithURLString:` copies
`dataForRequestOpenWithURLString:` and adds `ios_app_link_url`. That
extra key is not required — it is only set when the resolution was
driven by a URL.

An endpoint with no entry in `REQUIRED_PER_ENDPOINT` (e.g. `/v1/qr-code`,
`/v3/events/custom`) has its payload printed and is labelled as having no
contract. It does not fail the run, but it is not silent either.

Lookups tolerate `user_data` nesting so payloads using that shape are
still resolved correctly via the same code path.

## What gets printed on success

For every captured request: the full payload plus a per-field check
table showing the actual value that went over the wire. This is the
answer to the reviewer feedback on PR #1590 — silent passes are no
longer possible because every field's value is visible in the CI log.

## Adding a new required field

1. Confirm the field is present in **captured payloads**, on every
   sample of that endpoint. A field that is only sometimes there (the
   device tokens on a fresh-install open, `ios_app_link_url` on a cold
   deep-link resolution) will false-fail a healthy capture.
2. Then read the **write site in `BNCRequestFactory`** and find which
   gates it sits inside. Presence in every sample is not evidence that a
   field is unconditional: every capture we have shares one configuration,
   so a configuration-gated field looks exactly like an unconditional one.
   The source is the only thing that distinguishes them, and getting this
   backwards is what put five attribution-gated fields in the
   unconditional tier.
3. Add the field name to the tier its gate implies — `REQUIRED_COMMON` /
   `REQUIRED_V2_EVENT` when it is outside every gate, the `_NOT_NONE` or
   `_FULL` list when it is not, or a new `REQUIRED_PER_ENDPOINT[<path>]`
   entry for a new endpoint.
4. Add a fixture to `scripts/fixtures/` and a test in
   `scripts/test_validate_l1_logs.py` covering the missing-field case. If
   the field is gated, also cover the level at which it is legitimately
   absent — that test is what proves the gate, and it must fail before the
   tier is added.

## Test results report

`collect_results.py` reads the folder that a run of the test automation fills,
in a workflow job or locally: BranchSDKTests, the validator's self-tests and the
L1 wire gate's steps. It writes `results.json`, then a report as HTML and
Markdown, with only the suites the folder has outputs for. The docstring at the
top of the script lists the files it reads. The `verify` job and the L1 gate job call it in
their "Report the results" step, and `run_l1_local.sh` calls it after running
the L1 gate on a local simulator; `docs/testing.md` says where the report goes. In a GitHub Actions job it takes
the commit, branch, workflow name and run link from the job's environment, and
the pages link only to the screenshots.

```bash
python3 scripts/collect_results.py path/to/run --validator-dir path/to/tested/tree/scripts
```

`--validator-dir` names the validator whose contracts the run was checked
against, so the report states what each scenario asserted. The unit test
counts come from the `.xcresult` bundle through `xcresulttool`, and the report
links to the bundle, which opens in Xcode, instead of listing the tests.

Each scenario gets a table of the requests it sent: every check its contract
makes, with what was expected, what the capture holds and the validator's
verdict on that check, and the link fields each request carried. The
link_data of each /v3/events/open is compared with the data in the response
to the /v3/deeplink before it, which the capture logs. Link fields
and flags show their values; device identifiers, keys, addresses and
timestamps show only whether they are present. Under each table, the request
and response logs show every request's body and the response logged for it,
with device identifiers, keys, addresses and the request's own timestamps
redacted. Link data and each response's `data` show whole apart from device
identifiers, including the link's `+click_timestamp`, `+link_click_id` and
`~id`. When the run folder has
`screenshots/<scenario>.png`, the report shows it next to the table.

`results_report.py` renders one run's `results.json` as HTML and Markdown, and
`collect_results.py` calls it. The Android repo keeps an identical copy of it;
each repo's runs get their own report.

```bash
python3 scripts/results_report.py path/to/run/results.json --out path/to/report
```

## Platform parity

The Android sibling validator lives in
`android-branch-deep-linking-attribution` and uses the same architecture
with two extra fields (`wifi` and `ui_mode`) that iOS does not emit on the
wire. Cross-platform alignment of those device-context fields is tracked
under the v4 Conversion API workstream, not this gate.
