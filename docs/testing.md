# Testing and CI (4.0.0-beta)

## Where tests live

Unit tests are a first-class `BranchSDKTests/` target inside `BranchSDK.xcodeproj`, with its own
`BranchSDKTests/BranchSDKTests.xctestplan`. This is the main structural difference from `master`,
where tests are hosted under `Branch-TestBed/`.

**A test added to `Branch-TestBed/Branch-SDK-Tests/` will not run in CI on this line.** Put new
unit tests in `BranchSDKTests/`.

`Branch-TestBed/` still exists and holds the keyless wire-validation harness
(`Branch-TestBed/TestBed-GPTDriverTests/`). The L1 gate drives it through the scheme with
`-only-testing`, one class per run.

## Running them

```bash
./scripts/getSimulator
xcodebuild test -project BranchSDK.xcodeproj -scheme BranchSDKTests \
  -destination "platform=iOS Simulator,name=$(cat ./iphoneSim),OS=latest" \
  -testPlan BranchSDKTests
```

A single class:

```bash
xcodebuild test ... -only-testing:BranchSDKTests/BNCRequestFactoryTests
```

There is no fastlane and no `Gemfile` on this branch, and no style linter.

## Which CI gates are real

| Workflow | State |
| --- | --- |
| `verify.yml` | **works.** Runs the `xcodebuild test` above on `macos-15`. The `push:` trigger has no branch filter, so it fires for any pushed branch |
| `verify.yml` → `verify-xcode27` job | **works, non-blocking preview.** Same `xcodebuild test` invocation, plus a build of `BranchSDK` (iOS Simulator, iOS device) and `BranchSDK-tvOS` (tvOS Simulator), all on the `xcode-27` runner label pinned to Xcode 27.0. `xcode-27` is a GitHub-documented preview image (`actions/runner-images#14404`); the job runs `continue-on-error` so a preview-image failure does not fail this workflow's own run. Manual dispatch can choose the runner and Xcode version |
| `layer1-logger-tests.yml` | **works.** The L1 wire gate, ported to this line so it exists in the PR merge tree. Triggers on a push to `4.0.0-beta.*`, on any non-draft PR, and on manual dispatch |
| `layer1-logger-tests.yml` → `validate-wire-logs-xcode27` job | **works, non-blocking preview.** Same three scenarios as the Xcode 16.x job (`install`, `cold_firstInstall`, `cold_https`), on the `xcode-27` runner label pinned to Xcode 27.0. Same preview caveat and `continue-on-error` as above. Runs on the same events as the job it mirrors; manual dispatch can choose the runner and Xcode version |
| `version-bump.yml` | **manual, no checks.** Runs `scripts/version.sh` and pushes the bump. Not a test gate |
| `release.yml` | **manual, release only.** Validates the version with `scripts/validate_version.sh` and builds the XCFrameworks; it runs no tests. Use `dry_run=true` to stop before publishing. See `docs/releasing.md` |
| `integration-tests.yml` | **dead.** Shells out to `bundle exec fastlane`, which does not exist here |

`integration-tests.yml` does not verify anything on this branch until it is rewritten for it. A
passing run from it is not a signal.

`scripts/test_version.sh` tests `version.sh` and `validate_version.sh` against temporary copies of
the files they manage. No workflow runs it; run it locally after touching either script.

## Layer 1 wire validation

Builds the TestBed, runs the wire test, captures `branchlogs.txt`, and asserts that required
device and SDK fields are actually on the wire.

```bash
python3 scripts/validate_l1_logs.py path/to/branchlogs.txt
python3 -m unittest scripts.test_validate_l1_logs -v   # validator self-tests
```

The validator's self-test runs **before** the real validation on purpose: a broken validator
would otherwise show up as a false PASS.

## Test results report

The `verify` job in `verify.yml` and the `validate-wire-logs` job in `layer1-logger-tests.yml` each
end with a "Report the results" step. It writes the job's report into the run summary, on the run's
page, and uploads it as an artifact: `unit-test-report` from `verify`, `l1-report` from the L1 gate.
The artifact holds `report.html`, `report.md` (the same text as the run summary) and `results.json`,
and the L1 gate's also holds a screenshot of each scenario. A pull request from a fork gets the L1 run
summary but not `l1-report`, as with the job's other uploads. The Xcode 27 preview jobs write no report.

Each L1 scenario gets a table of the requests it sent, with each check its contract makes, and under
it the request and response logs. Device identifiers, keys, addresses and the request's own timestamps
show as `<redacted>`. Link data and each response's `data` show whole apart from device identifiers, so
a link's `+click_timestamp`, `+link_click_id` and `~id` show. The raw captures and the validator output
stay on the runner.

A job that failed or was cancelled never reports PASS. In a workflow run, a step or scenario of the L1
gate that did not run fails the gate, unless the workflow wrote why: a runner with no simulator on the
pinned runtime, or a no_stickiness process the runner killed. The report shows that reason next to the
scenario.

W1 and H1 show as not run in a workflow run: a GitHub runner sends a Universal Link to Safari instead
of the TestBed (EMT-4446), so the workflow does not run them. They run locally.

### Running the L1 gate locally

`scripts/run_l1_local.sh` runs the L1 job's steps on a local simulator, plus W1 and H1, and writes the
report. Run it from the repository root; the folder must be named `ios-branch-deep-linking-attribution`,
because the TestBed finds the SDK package at `../../ios-branch-deep-linking-attribution`.

```bash
scripts/run_l1_local.sh l1-run        # then open l1-run/report.html
```

It runs on a simulator named "Branch L1 iPhone 16" on iOS 18.5, the runtime the workflow pins, and
creates it when it is missing. Set `SIM_NAME` and `SIM_RUNTIME` to use another one; the name must
belong to one simulator only. `ONLY="cold_https hot_uriScheme"` runs just those scenarios. The
script's header lists every option.

For BranchSDKTests, save the result bundle into a folder and build the report from it:

```bash
xcodebuild test ... -resultBundlePath run/unit.xcresult
python3 scripts/collect_results.py run --out run/report
```

### Running a job locally with act

[act](https://github.com/nektos/act) can run either job on a Mac, without Docker, on the Mac itself:

```bash
act workflow_dispatch -W .github/workflows/layer1-logger-tests.yml -j validate-wire-logs \
  -P macos-15=-self-hosted --artifact-server-path /path/to/artifacts --artifact-server-addr 127.0.0.1
```

act prints the run summary in its log after "Summary -", and its artifact server saves the
artifact as a zip under `--artifact-server-path`. On a Mac host, act:

- runs every action on the Mac, outside any sandbox. `maxim-lobanov/setup-xcode` switches the Xcode
  the whole Mac uses, so skip it, and `actions/setup-python`, with `if: ${{ !env.ACT }}`.
- copies the checkout into a folder with another name, which breaks the TestBed's relative package
  path (`../../ios-branch-deep-linking-attribution` in `Branch-TestBed.xcodeproj`). Run from a
  throwaway copy with that path changed to `..`.
- needs the simulator runtime the steps pin (`iOS-18-5`) or a copy with the pins changed, and
  `xcpretty` on `PATH` for `verify`.
- serves artifacts on the Mac's outbound address unless `--artifact-server-addr 127.0.0.1` is given.

## Writing tests here

- **Assert on the server interface, not on enqueue.** Attribution level `NONE` drops a request
  inside `BNCServerRequestOperation` before the network layer, so an enqueue that "succeeds"
  proves nothing about what was sent.
- **Never assert on session state or a session ID.** Neither exists. The portable definition of
  "session established" is both randomized tokens persisted plus the open callback fired.
- **Pin `BNCURLFilter`'s pattern list** in any test that asserts on URL filtering. It self-updates
  from the server after init.
- **A link-resolving open is two requests**, `/v3/deeplink` then `/v3/events/open`. A test that
  expects one will pass or fail for the wrong reason.
- Justify a new test in the PR body: name the failure it catches that no existing test catches.
