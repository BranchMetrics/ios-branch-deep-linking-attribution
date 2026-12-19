#!/usr/bin/env python3
"""Collects one run of the iOS SDK's test automation into a results file and report pages.

Reads a run folder, writes <run dir>/results.json in the format results_report.py describes, and
renders it as <out>.html and <out>.md. A workflow job fills the folder with what it ran and calls this
once at the end; a local run fills it the same way. Only the suites the folder has outputs for are
reported. In a GitHub Actions job, the commit, branch, workflow name and run page come from the
job's environment.

The run folder holds any of:
  SUMMARY.txt              a header of "key: value" lines (HEAD, tree under test, xcode, unit sim, L1 sim,
                           started, job status), then one line per step, "<name>  rc=<exit code>  <seconds>s
                           <output file>", then "finished: <time>". SUMMARY-*.txt files add steps run later.
                           "job status" is the workflow job's status when the report step ran.
  unit.xcresult            the BranchSDKTests result bundle, read with xcresulttool
  unit-tests.txt           the xcodebuild output, read only when there is no result bundle
  validator-tests.txt      the output of python3 -m unittest discover -s scripts -p "test_*.py"
  validate-<scenario>.txt  the output of validate_l1_logs.py for that scenario
  markers-<scenario>.txt   the output of check_foreground_markers.py for that scenario
  <id>-driver.txt          the output of a scenario's capture step, such as ns-driver.txt
  not-run-<scenario>.txt   why the workflow did not run that scenario
  wire-*.txt, <id>/wire-*  the captures, named as .github/workflows/layer1-logger-tests.yml names them
  screenshots/<name>.png   the simulator's screen at the end of the scenario named <name>
  urls.txt                 "<scenario> <url>" lines, the URL a run of scripts/run_l1_bls.sh delivered to each
  known-failure-<name>.txt the ticket that scenario's failure is known for, in a run of scripts/run_l1_bls.sh

In a GitHub Actions job, every step and scenario of the L1 wire gate must run or have a not-run-<scenario>.txt,
or the gate fails. Elsewhere only the gate's setup steps must run.

Usage: python3 scripts/collect_results.py <run dir> [--validator-dir DIR] [--l1-simulator NAME] [--app APP]
                                         [--out BASE]
  --validator-dir  scripts folder of the tested tree, whose validate_l1_logs.py holds the contracts the
                   run was checked against (default: this folder)
  --l1-simulator   name of the simulator the L1 steps used; the environment then lists the first available
                   one with that name and the one on each runtime a driver output names, instead of
                   SUMMARY.txt's "L1 sim" line
  --app            testbed (default), or bls for a run of scripts/run_l1_bls.sh against Branch Link Simulator
  --out            output base path (default: <run dir>/report)
"""
import argparse
import contextlib
import importlib.util
import io
import json
import os
import re
import subprocess
import sys
import tempfile
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import results_report  # noqa: E402

STEP = re.compile(r"^(?P<name>\S.*?)\s+rc=(?P<rc>\S+)\s+(?P<secs>\d+)s\s+(?P<log>\S+)\s*$")
VERDICT = re.compile(r"^--- VALIDATION (PASSED|FAILED)(?: \((\d+)/(\d+) requests valid\))? ---", re.M)
WARM = ["before the delivery, the TestBed's last lifecycle transition was applicationDidEnterBackground",
        "after it, exactly one {marker}, then exactly one applicationDidBecomeActive, and no "
        "applicationWillResignActive or applicationDidEnterBackground", "the TestBed's process ID did not change"]
HOT = ["before the delivery, the TestBed had become active",
       "after it, exactly one {marker} and no applicationWillResignActive, applicationDidEnterBackground "
       "or applicationDidBecomeActive", "the TestBed's process ID did not change"]

# ID, scenario, capture, snapshot taken before the delivery, validator output, other check's output,
# capture step output, whether layer1-logger-tests.yml runs it ("CI gate"), what the other check asserts.
SCENARIOS = [
    ("C1", "cold_https", "wire-cold_https.txt", None, "validate-cold_https.txt", None,
     "capture-cold_https.log", "CI gate", []),
    ("C2", "cold_uriScheme", "c2/wire-cold_uriScheme.txt", None, "validate-cold_uriScheme.txt", None,
     "c2-driver.txt", "CI gate", ["/v3/deeplink carries the URL the run delivered"]),
    ("C3", "cold_firstInstall", "wire-cold_firstInstall.txt", None, "validate-cold_firstInstall.txt", None,
     "capture-cold_firstInstall.log", "CI gate", []),
    ("W1", "warm_https_onNewIntent", "w1/wire-warm_https_onNewIntent.post.txt",
     "w1/wire-warm_https_onNewIntent.pre.txt", "validate-warm_https_onNewIntent.txt", "w1-driver.txt",
     "w1-driver.txt", "local only", [w.format(marker="continueUserActivity") for w in WARM]),
    ("W2", "warm_uriScheme", "w2/wire-warm_uriScheme.post.txt", "w2/wire-warm_uriScheme.pre.txt",
     "validate-warm_uriScheme.txt", "markers-warm_uriScheme.txt", "w2-driver.txt", "CI gate",
     [w.format(marker="openURL") for w in WARM]),
    ("H1", "hot_https_foreground", "h1/wire-hot_https_foreground.post.txt",
     "h1/wire-hot_https_foreground.pre.txt", "validate-hot_https_foreground.txt", "h1-driver.txt",
     "h1-driver.txt", "local only", [h.format(marker="continueUserActivity") for h in HOT]),
    ("H2", "hot_uriScheme", "h2/wire-hot_uriScheme.post.txt", "h2/wire-hot_uriScheme.pre.txt",
     "validate-hot_uriScheme.txt", "markers-hot_uriScheme.txt", "h2-driver.txt", "CI gate",
     [h.format(marker="openURL") for h in HOT]),
    ("N1", "organic_open", "n1/wire-organic_open.txt", None, "validate-organic_open.txt", None,
     "n1-driver.txt", "CI gate", []),
    ("N2", "no_stickiness", "ns/wire-no_stickiness.post.txt", "ns/wire-no_stickiness.pre.txt", None,
     "ns-driver.txt", "ns-driver.txt", "CI gate",
     ["the link resolved: a latestReferringParams report before the return carries this run's "
      "+clicked_branch_link", "after the return, no latestReferringParams report carries ~referring_link "
      "or +clicked_branch_link", "no /v3/deeplink after the return"]),
    ("N3", "attribution_none", "n3/wire-attribution_none.txt", None, "validate-attribution_none.txt", None,
     "n3-driver.txt", "CI gate", []),
    ("N4", "late_userActivity", "n4/wire-late_userActivity.txt", None, "validate-late_userActivity.txt", None,
     "n4-driver.txt", "CI gate",
     ["the link arrives through scene:continueUserActivity: after the launch's /v3/events/open completes",
      "the capture holds exactly one continueUserActivity lifecycle marker"]),
]
# The URL each scenario delivers, which layer1-logger-tests.yml (C2, N4, H2, W2) and run_l1_local.sh (also W1 and
# H1) pass to validate_l1_logs.py as --url.
TESTBED_LINK = "https://bnctestbed.app.link/7HTLJ2jXi3b"
DELIVERED_URLS = {"cold_uriScheme": "branchtest://open?l1_scenario=cold_uriScheme",
                  "hot_uriScheme": "branchtest://open?scenario=H2", "warm_uriScheme": "branchtest://open?scenario=W2",
                  "late_userActivity": TESTBED_LINK, "warm_https_onNewIntent": TESTBED_LINK,
                  "hot_https_foreground": TESTBED_LINK}
# Steps of layer1-logger-tests.yml that set up the gate, by the name the run gave them.
GATE_SETUP = ["L1: vendor guard (git grep)", "L1: build TestBed for testing", "L1: associated-domains entitlement",
              "L1: [TestHook] literal in binary"]
# Why a GitHub Actions job does not run the scenarios marked "local only".
LOCAL_ONLY_REASON = ("a GitHub runner sends a Universal Link to Safari instead of the TestBed, so only a local run "
                     "checks it (EMT-4446)")
# A run of scripts/run_l1_bls.sh: its setup steps, why a scenario it has no output for did not run, and what each
# scenario's other check asserts where BLS differs from the TestBed. BLS, a SwiftUI app with no scene delegate,
# gets every link through onOpenURL and logs openURL.
BLS_SETUP = ["L1: build BLS", "L1: BLS builds against this checkout"]
BLS_NOT_RUN = "this run's SCENARIOS left it out"
BLS_EXTRA = {
    "warm_https_onNewIntent": [w.format(marker="openURL").replace("the TestBed", "BLS") for w in WARM],
    "warm_uriScheme": [w.format(marker="openURL").replace("the TestBed", "BLS") for w in WARM],
    "hot_https_foreground": [h.format(marker="openURL").replace("the TestBed", "BLS") for h in HOT],
    "hot_uriScheme": [h.format(marker="openURL").replace("the TestBed", "BLS") for h in HOT],
    "late_userActivity": ["the link arrives through onOpenURL in the foregrounded app after the launch's "
                          "/v3/events/open completes",
                          "after it, exactly one openURL and no applicationWillResignActive, "
                          "applicationDidEnterBackground or applicationDidBecomeActive"],
}
# The start of the gate's failure line for steps that did not run, by the job's status.
NOT_RAN = {"cancelled": "The job was cancelled, and these did not run", "failure": "A step failed, and these did not run"}
# The failure line for a job that did not succeed when nothing in the report failed, by the job's status.
JOB_FAILED = {"cancelled": "The job was cancelled before every step ran.",
              "failure": "A step this report does not cover failed; see the job's log."}


def read(path):
    """The text of a file, or "" when it cannot be read."""
    try:
        with open(path, errors="replace") as f:
            return f.read()
    except OSError:
        return ""


def unreadable(error):
    """The failure line for a part of the run the report could not read, which fails that part."""
    return f"the report could not read this: {type(error).__name__}: {error}"


def load_validator(scripts_dir):
    """Imports validate_l1_logs.py from scripts_dir."""
    spec = importlib.util.spec_from_file_location("validate_l1_logs", os.path.join(scripts_dir, "validate_l1_logs.py"))
    module = importlib.util.module_from_spec(spec)
    sys.path.insert(0, scripts_dir)
    spec.loader.exec_module(module)
    return module


def load_steps(run_dir):
    """(steps, header): every step line of the run's SUMMARY files, and SUMMARY.txt's "key: value" header."""
    steps, header = [], {}
    names = sorted(n for n in os.listdir(run_dir) if n.startswith("SUMMARY") and n.endswith(".txt"))
    names.sort(key=lambda n: n != "SUMMARY.txt")
    for name in names:
        for line in read(os.path.join(run_dir, name)).splitlines():
            m = STEP.match(line)
            if m:
                steps.append({"name": m["name"], "rc": m["rc"], "seconds": int(m["secs"]), "log": m["log"]})
            elif name == "SUMMARY.txt" and ":" in line and not line.startswith(" "):
                key, _, value = line.partition(":")
                header.setdefault(key.strip(), value.strip())
    return steps, header


def l1_simulators(run_dir, name):
    """"<name> <UDID> <runtime>" for the first available simulator named name, and for the one on each runtime
    that a driver output's RUNTIME= line names."""
    out = subprocess.run(["xcrun", "simctl", "list", "devices", "available", "-j"], capture_output=True, text=True)
    try:
        devices = json.loads(out.stdout)["devices"]
    except (ValueError, KeyError):
        return []
    named = [(runtime.rsplit(".", 1)[-1], d["udid"]) for runtime, items in devices.items() for d in items
             if d.get("name") == name]
    wanted = [named[0][0]] if named else []
    for log in sorted(n for n in os.listdir(run_dir) if n.endswith("-driver.txt")):
        wanted += re.findall(r"^RUNTIME=(\S+)\s*$", read(os.path.join(run_dir, log)), re.M)
    found = []
    for runtime in dict.fromkeys(wanted):
        found += [f"{name} {udid} {runtime}" for r, udid in named if r == runtime][:1]
    return found


def parsed(validator, run_dir, capture, pre):
    """The requests of a capture as the validator parses them, or of what it gained after the snapshot when
    there is one; None when the capture is missing."""
    path = os.path.join(run_dir, capture)
    if not os.path.exists(path):
        return None
    with contextlib.redirect_stdout(io.StringIO()):
        if not pre:
            return validator.parse_branch_logs(path) or []
        try:
            delta = validator.capture_delta(os.path.join(run_dir, pre), path)
        except (OSError, ValueError):
            return None
        with tempfile.NamedTemporaryFile("wb", suffix=".txt", delete=False) as f:
            f.write(delta if isinstance(delta, bytes) else delta.encode())
        try:
            return validator.parse_branch_logs(f.name) or []
        finally:
            os.unlink(f.name)


def capture_text(validator, run_dir, capture, pre):
    """The text of a capture, or of what it gained after the snapshot when there is one; None when it is
    missing or the snapshot does not lead it."""
    path = os.path.join(run_dir, capture)
    if not os.path.exists(path):
        return None
    if not pre:
        with open(path, "rb") as f:
            return f.read().decode("utf-8", "replace")
    try:
        delta = validator.capture_delta(os.path.join(run_dir, pre), path)
    except (OSError, ValueError):
        return None
    return (delta if isinstance(delta, bytes) else delta.encode()).decode("utf-8", "replace")


def request_counts(entries):
    """Requests per endpoint, or None when there is no capture."""
    if entries is None:
        return None
    counts = {}
    for entry in entries:
        counts[entry["uri"]] = counts.get(entry["uri"], 0) + 1
    return counts


def wire(validator, entries, contract, url, label, text):
    """The scenario's request table, with the delivered URL's check when the workflow makes one."""
    if entries is None:
        return []
    rows = results_report.wire_rows(validator, entries, contract,
                                    results_report.deeplink_responses(text) if text is not None else None)
    if url and entries:
        errors = validator.assert_delivered_url(entries, url)
        rows.insert(0, {"request": "All requests", "check": "The delivered URL, on each /v3/deeplink and on each "
                        "/v3/events/open with link_data", "expected": url,
                        "actual": "carried" if not errors else errors[0], "result": "fail" if errors else "pass"})
    return [{"label": label, "rows": rows, "logs": results_report.request_logs(text) if text is not None else []}]


def judge(run_dir, steps_by_log, validate, other, capture_step):
    """(result, checks, failures) for one scenario, from its steps' exit codes and its outputs."""
    checks, failures, ran = [], [], False
    for log in dict.fromkeys(x for x in (capture_step, validate, other) if x):
        step = steps_by_log.get(log)
        if step:
            ran = True
            if step["rc"] != "0":
                failures.append(f"step \"{step['name']}\" exited {step['rc']}")
    if validate:
        text = read(os.path.join(run_dir, validate))
        verdict = VERDICT.search(text)
        if text:
            ran = True
        if verdict and verdict.group(1) == "PASSED":
            checks.append(f"validate_l1_logs.py: {verdict.group(2)} of {verdict.group(3)} requests valid"
                          if verdict.group(2) else "validate_l1_logs.py passed")
        elif text or ran:
            failures += [line for line in text.splitlines() if line.startswith("FAILED")][:4] or \
                ["validate_l1_logs.py gave no verdict"]
    if other:
        text = read(os.path.join(run_dir, other))
        if text:
            ran = True
        if "FAILED" in text:
            failures += [line for line in text.splitlines() if "FAILED" in line][:3]
        passed_line = re.search(r"^PASSED: .*$", text, re.M)
        if passed_line:
            checks.append(passed_line.group(0)[len("PASSED: "):])
        elif other.startswith("markers-") and text and "FAILED" not in text:
            checks.append("check_foreground_markers.py passed")
        elif other == capture_step and text and "FAILED" not in text and "delta:" in text:
            checks.append("check_foreground_markers.py passed, in the capture step")
    if not ran:
        return "not run", checks, failures
    return ("fail" if failures else "pass"), checks, failures


def unit_suite(run_dir, steps_by_log):
    """BranchSDKTests' counts, from the result bundle or else from the xcodebuild output."""
    step = steps_by_log.get("unit-tests.txt")
    suite = {"name": "BranchSDKTests", "kind": "Unit tests", "seconds": step["seconds"] if step else None}
    bundle = os.path.join(run_dir, "unit.xcresult")
    summary = None
    if os.path.isdir(bundle):
        out = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle],
                             capture_output=True, text=True)
        try:
            summary = json.loads(out.stdout) if out.returncode == 0 else None
        except ValueError:
            summary = None
    if summary:
        device = (summary.get("devicesAndConfigurations") or [{}])[0].get("device", {})
        suite.update(passed=summary["passedTests"], failed=summary["failedTests"], skipped=summary["skippedTests"],
                     result="pass" if summary.get("result") == "Passed" else "fail",
                     detail=f"verify.yml · {device.get('modelName', '?')} simulator, iOS {device.get('osVersion', '?')}",
                     report={"label": "unit.xcresult, for Xcode", "href": "unit.xcresult"},
                     failures=[f"{t.get('testIdentifierString') or t.get('testName')}: {t.get('failureText', '')}"
                               for t in summary.get("testFailures", [])][:10])
        suite["_device"] = device
        suite["_times"] = [datetime.fromtimestamp(summary[k], timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
                           for k in ("startTime", "finishTime") if summary.get(k)]
        return suite
    executed = re.findall(r"Executed (\d+) tests?, with (\d+) failures", read(os.path.join(run_dir, "unit-tests.txt")))
    if not executed and step and step["rc"] != "0":
        suite.update(result="fail", passed=None,
                     failures=[f"xcodebuild test exited {step['rc']} and left no result bundle; see the job's log"])
        return suite
    if not executed:
        suite.update(result="not run", passed=None)
        return suite
    total, failed = int(executed[-1][0]), int(executed[-1][1])
    suite.update(passed=total - failed, failed=failed, skipped=0, result="fail" if failed else "pass",
                 detail="verify.yml · from the xcodebuild output", report={"label": "xcodebuild output", "href": "unit-tests.txt"})
    return suite


def unittest_suite(run_dir, log, name, kind, where="layer1-logger-tests.yml"):
    """Counts from the output of python3 -m unittest in the file named log; where names what ran it."""
    text = read(os.path.join(run_dir, log))
    ran = re.search(r"^Ran (\d+) tests?", text, re.M)
    if not ran:
        return {"name": name, "kind": kind, "result": "not run", "passed": None}
    total = int(ran.group(1))
    bad = re.search(r"^FAILED \((.*)\)", text, re.M)
    failed = sum(int(n) for n in re.findall(r"(?:failures|errors)=(\d+)", bad.group(1))) if bad else 0
    skipped = sum(int(n) for n in re.findall(r"skipped=(\d+)", text))
    return {"name": name, "kind": kind, "result": "fail" if bad or failed else "pass", "passed": total - failed - skipped,
            "failed": failed, "skipped": skipped, "detail": f"{where} · python3 -m unittest discover -s scripts",
            "report": {"label": "unittest output", "href": log}}


def scenario(validator, contracts, run_dir, steps_by_log, in_actions, sid, name, capture, pre, validate, other,
             capture_step, where, extra, urls=DELIVERED_URLS, not_run=""):
    """One test plan scenario's entry in results.json. urls holds the URL each scenario delivered, and not_run
    says why a scenario with no outputs did not run."""
    result, checks, failures = judge(run_dir, steps_by_log, validate, other, capture_step)
    ticket = read(os.path.join(run_dir, f"known-failure-{name}.txt")).strip()
    if ticket and result == "fail":
        failures.insert(0, f"known failure, {ticket}: it does not fail the run")
    reason = read(os.path.join(run_dir, f"not-run-{name}.txt")).strip() or not_run or \
        (LOCAL_ONLY_REASON if in_actions and where == "local only" else "")
    evidence = [{"label": label, "href": path} for label, path in
                (("capture", capture), ("snapshot before the delivery", pre), ("validator output", validate),
                 ("check output", other if other != capture_step else None), ("capture step output", capture_step))
                if path and os.path.exists(os.path.join(run_dir, path))]
    entries = parsed(validator, run_dir, capture, pre)
    label = ("after the return" if name == "no_stickiness" else "after the delivery") if pre else ""
    shot = os.path.join("screenshots", f"{name}.png")
    return {
        "id": sid, "names": [name], "result": result, "where": where,
        "reason": reason if result == "not run" else "",
        "requests": [{"label": label, "counts": request_counts(entries)}],
        "asserts": (results_report.describe_contract(contracts[name]) if name in contracts else []) + extra,
        "checks": checks, "failures": failures, "evidence": evidence,
        "wire": wire(validator, entries, contracts.get(name), urls.get(name),
                     f"Requests {label}" if label else "", capture_text(validator, run_dir, capture, pre)),
        "screenshots": [{"label": "The simulator at the end of the scenario", "href": shot}]
        if os.path.exists(os.path.join(run_dir, shot)) else []}


def main():
    parser = argparse.ArgumentParser(description="Collect a run of the iOS SDK's test automation.")
    parser.add_argument("run_dir")
    parser.add_argument("--validator-dir", default=HERE)
    parser.add_argument("--l1-simulator")
    parser.add_argument("--app", choices=("testbed", "bls"), default="testbed")
    parser.add_argument("--out")
    args = parser.parse_args()
    bls = args.app == "bls"
    run_dir = os.path.abspath(args.run_dir)
    validator = load_validator(os.path.abspath(args.validator_dir))
    contracts = getattr(validator, "SCENARIO_CONTRACTS", {})
    steps, header = load_steps(run_dir)
    steps_by_log = {s["log"]: s for s in steps}
    files = os.listdir(run_dir)
    ran_l1 = any(n.startswith(("validate-", "wire-", "markers-")) or n.endswith("-driver.txt") for n in files) or \
        any(s["name"].startswith("L1: ") for s in steps)
    env = os.environ
    in_actions = env.get("GITHUB_ACTIONS") == "true"
    job = header.get("job status", "")

    urls = DELIVERED_URLS
    if bls:
        urls = dict(line.split(None, 1) for line in read(os.path.join(run_dir, "urls.txt")).splitlines()
                    if len(line.split(None, 1)) == 2)
    scenarios = []
    for sid, name, capture, pre, validate, other, capture_step, where, extra in SCENARIOS:
        if bls:
            where, extra = "CI gate", BLS_EXTRA.get(name, extra)
        try:
            scenarios.append(scenario(validator, contracts, run_dir, steps_by_log, in_actions, sid, name, capture,
                                      pre, validate, other, capture_step, where, extra, urls,
                                      BLS_NOT_RUN if bls else ""))
        except Exception as error:  # one unreadable scenario fails, and the rest of the report still builds
            scenarios.append({"id": sid, "names": [name], "result": "fail", "where": where, "reason": "",
                              "requests": [{"label": "", "counts": None}], "asserts": extra, "checks": [],
                              "failures": [unreadable(error)], "evidence": [], "wire": [], "screenshots": []})

    gate_rows = []
    for step_name in BLS_SETUP if bls else GATE_SETUP:
        step = next((s for s in steps if s["name"] == step_name), None)
        gate_rows.append({"name": step_name[len("L1: "):], "result": "not run" if not step else
                          ("pass" if step["rc"] == "0" else "fail"), "requests": []})
    install_result, _, install_failures = judge(run_dir, steps_by_log, "validate-install.txt", None,
                                                "capture-install.log")
    try:
        install_counts = request_counts(parsed(validator, run_dir, "wire-install.txt", None))
    except Exception as error:  # the install row fails, and the rest of the report still builds
        install_counts, install_result, install_failures = None, "fail", install_failures + [unreadable(error)]
    if bls and install_result == "not run":
        install_failures = []
    gate_rows.append({"name": "install: a launch with no link on a fresh install", "result": install_result,
                      "failures": install_failures, "requests": [{"label": "", "counts": install_counts}]})
    in_workflow = [s for s in scenarios if s.pop("where") == "CI gate"]
    self_tests = [s for s in steps if s["name"].startswith("L1: validator self-tests")]
    self_test_result = ("fail" if any(s["rc"] != "0" for s in self_tests) else "pass") if self_tests else "not run"
    # (label, item, whether it must run in every run) for each item of the gate, in the workflow's order.
    labelled = [(row["name"], row, True) for row in gate_rows[:-1]] + [("install", gate_rows[-1], False)] + \
        [(f"{s['id']} {s['names'][0]}", s, False) for s in in_workflow] + \
        [("validator self-tests", {"result": self_test_result}, False)]
    gate_items = [item for _, item, _ in labelled]
    _, gate_failed, gate_not_run = results_report.tally(gate_items)
    missing = [label for label, item, always in labelled if item["result"] == "not run" and not item.get("reason")
               and (in_actions or always)]
    suites = []
    if os.path.isdir(os.path.join(run_dir, "unit.xcresult")) or "unit-tests.txt" in files or \
            "unit-tests.txt" in steps_by_log:
        try:
            suites.append(unit_suite(run_dir, steps_by_log))
        except Exception as error:  # the suite fails, and the rest of the report still builds
            suites.append({"name": "BranchSDKTests", "kind": "Unit tests", "result": "fail", "passed": None,
                           "failures": [unreadable(error)]})
    if ran_l1:
        suites.append({"name": "L1 wire contracts on BLS" if bls else "L1 wire gate",
                       "kind": "Local run" if bls else "CI gate", "passed": None,
                       "result": "fail" if gate_failed or missing else
                       ("not run" if gate_not_run == len(gate_items) else "pass"),
                       "failures": [f"{NOT_RAN.get(job, 'These did not run')}: {', '.join(missing)}"] if missing else [],
                       "detail": "scripts/run_l1_bls.sh" if bls else "layer1-logger-tests.yml"})
    if "validator-tests.txt" in files:
        suites.append(unittest_suite(run_dir, "validator-tests.txt", "L1 validator self-tests", "Self-tests",
                                     "scripts/run_l1_bls.sh" if bls else "layer1-logger-tests.yml"))

    environment = [f"Xcode {header['xcode'].replace('Xcode ', '').strip()}"] if header.get("xcode") else []
    if bls and header.get("BLS"):
        environment.append(f"Branch Link Simulator {header['BLS'][:12]}")
    unit = next((s for s in suites if s["name"] == "BranchSDKTests"), {})
    device, times = unit.pop("_device", None), unit.pop("_times", [])
    sims = [("BranchSDKTests", header.get("unit sim", ""))]
    if device and not header.get("unit sim"):
        environment.append(f"BranchSDKTests: simulator \"{device.get('deviceName', '?')}\", iOS {device.get('osVersion', '?')}")
    l1 = l1_simulators(run_dir, args.l1_simulator) if args.l1_simulator else [header.get("L1 sim", "")]
    sims += [("The L1 scenarios", line) for line in l1] if ran_l1 else []
    for label, line in sims:
        sim = re.match(r"^(?P<name>.+?) [0-9A-F-]{36} iOS-(?P<os>[0-9-]+)$", line)
        if sim:
            environment.append(f"{label}: simulator \"{sim['name']}\", iOS {sim['os'].replace('-', '.')}")
    tree = re.search(r"[0-9a-f]{40}", header.get("tree under test (git write-tree of the index)", "") or "")
    finished = re.search(r"^finished:\s*(\S+)", read(os.path.join(run_dir, "SUMMARY.txt")), re.M)
    commit = env.get("GITHUB_SHA", "") if in_actions else (re.findall(r"^[0-9a-f]{40}", header.get("HEAD", "")) or [""])[0]
    ref = (env.get("GITHUB_HEAD_REF") or env.get("GITHUB_REF_NAME", "")) if in_actions else ""
    url = (f"{env['GITHUB_SERVER_URL']}/{env['GITHUB_REPOSITORY']}/actions/runs/{env['GITHUB_RUN_ID']}"
           if in_actions and all(env.get(k) for k in ("GITHUB_SERVER_URL", "GITHUB_REPOSITORY", "GITHUB_RUN_ID")) else "")

    if in_actions:
        # The job uploads only the pages and the screenshots.
        for item in scenarios:
            item["evidence"] = []
        for suite in suites:
            suite.pop("report", None)

    results = {
        "schema": results_report.SCHEMA, "platform": "iOS",
        "title": "iOS SDK on Branch Link Simulator" if bls else
        f"iOS SDK · {env['GITHUB_WORKFLOW']}" if in_actions and env.get("GITHUB_WORKFLOW") else "iOS SDK test results",
        "generated": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "base_dir": run_dir,
        "code": {"commit": commit, "ref": ref, "tree": tree.group(0) if tree else ""}, "environment": environment,
        "run": {"started": header.get("started") or (times[0] if times else ""),
                "finished": finished.group(1) if finished else (times[-1] if len(times) > 1 else ""), "url": url},
        "suites": suites, "scenarios": scenarios if ran_l1 else [],
        "tables": [{"title": "Also in this run" if bls else "Also in the L1 wire gate", "rows": gate_rows}]
        if ran_l1 else [],
        "steps": steps,
    }
    if job and job != "success" and results_report.overall(results) != "fail":
        suites.append({"name": "Workflow job", "kind": "CI job", "result": "fail", "passed": None,
                       "detail": f"job status: {job}", "failures": [JOB_FAILED.get(job, f"The job's status was {job}.")]})
    with open(os.path.join(run_dir, "results.json"), "w") as f:
        json.dump(results, f, indent=2)
    out = args.out or os.path.join(run_dir, "report")
    sys.argv = ["results_report.py", os.path.join(run_dir, "results.json"), "--out", out]
    results_report.main()


if __name__ == "__main__":
    main()
