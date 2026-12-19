"""Tests for the test results report: results_report.py's redaction and verdict, and the gate result
collect_results.py writes for a run folder.

Run from the repo root:

    python -m unittest discover -s scripts -p "test_*.py"
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

THIS_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, THIS_DIR)

import results_report as rr  # noqa: E402

REPO_ROOT = os.path.dirname(THIS_DIR)
COLLECT = os.path.join(THIS_DIR, "collect_results.py")
PASSED = "--- VALIDATION PASSED (2/2 requests valid) ---\n"
SETUP = [("L1: vendor guard (git grep)", "vendor-guard.txt"), ("L1: build TestBed for testing", "build.txt"),
         ("L1: associated-domains entitlement", "entitlement.txt"), ("L1: [TestHook] literal in binary", "testhook.txt")]
# The scenarios the workflow may skip with a reason.
SKIPPABLE = ["cold_uriScheme", "organic_open", "attribution_none", "late_userActivity", "hot_uriScheme",
             "warm_uriScheme", "no_stickiness"]
NO_RUNTIME = "the runner has no simulator on the runtime COLD_EXPECT_RUNTIME pins"


class RedactedTests(unittest.TestCase):

    def test_identifier_fields_are_redacted_at_any_depth(self):
        out = rr.redacted({"randomized_bundle_token": "1", "link_data": {"identity_id": "2", "x": {"session_id": 3}},
                           "instrumentation": {"hardware_id": "4"}})
        self.assertEqual(out["randomized_bundle_token"], rr.REDACTED)
        self.assertEqual(out["link_data"]["identity_id"], rr.REDACTED)
        self.assertEqual(out["link_data"]["x"]["session_id"], rr.REDACTED)
        self.assertEqual(out["instrumentation"]["hardware_id"], rr.REDACTED)

    def test_a_field_the_report_does_not_name_is_redacted(self):
        out = rr.redacted({"latest_install_time": 1700000000000, "advertising_ids": {"aaid": "5"}, "brand": "Apple",
                           "os": "iOS"})
        self.assertEqual(out["latest_install_time"], rr.REDACTED)
        self.assertEqual(out["advertising_ids"], {"aaid": rr.REDACTED})
        self.assertEqual((out["brand"], out["os"]), ("Apple", "iOS"))

    def test_link_data_shows_whole_apart_from_identifiers(self):
        data = {"+click_timestamp": 1700000000, "+link_click_id": "6", "~id": "7", "identity_id": "8"}
        out = rr.redacted({"link_data": data, "data": dict(data)})
        for key in ("link_data", "data"):
            self.assertEqual(out[key], {"+click_timestamp": 1700000000, "+link_click_id": "6", "~id": "7",
                                        "identity_id": rr.REDACTED})

    def test_request_logs_redact_the_request_and_its_response(self):
        text = "\n".join([
            '[BranchLog] Got https://api3.branch.io/v3/deeplink Request: {"randomized_device_token": "9", '
            '"os": "iOS", "local_ip": "10.0.0.2"}',
            "[BranchLog] Got Response for request (https://api3.branch.io/v3/deeplink): {",
            '    "session_id" = 12345;',
            '    data = "{\\"+clicked_branch_link\\":true,\\"identity_id\\":\\"10\\"}";',
            "}"])
        [log] = rr.request_logs(text)
        self.assertEqual(log["sent"], {"randomized_device_token": rr.REDACTED, "os": "iOS", "local_ip": rr.REDACTED})
        self.assertEqual(log["received"]["session_id"], rr.REDACTED)
        self.assertEqual(log["received"]["data"], {"+clicked_branch_link": True, "identity_id": rr.REDACTED})


class OverallTests(unittest.TestCase):

    def _results(self, suites=(), scenarios=(), rows=()):
        return {"suites": list(suites), "scenarios": list(scenarios), "tables": [{"title": "t", "rows": list(rows)}]}

    def test_nothing_that_ran_is_not_run(self):
        self.assertEqual(rr.overall(self._results(scenarios=[{"result": "not run"}])), "not run")

    def test_a_failure_anywhere_fails(self):
        self.assertEqual(rr.overall(self._results(suites=[{"result": "pass"}], rows=[{"result": "fail"}])), "fail")

    def test_a_suite_outside_the_gate_is_not_counted(self):
        results = self._results(suites=[{"result": "pass"}, {"result": "fail", "gate": False}])
        self.assertEqual(rr.overall(results), "pass")

    def test_the_reason_shows_only_for_a_scenario_that_did_not_run(self):
        self.assertEqual(rr.result_text({"result": "not run", "reason": "why"}), "not run: why")
        self.assertEqual(rr.result_text({"result": "pass", "reason": "why"}), "pass")


class MarkdownTests(unittest.TestCase):

    def test_the_run_summary_names_each_failing_table_row_and_its_failure(self):
        failed = "FAILED: Expected 1 '/v3/events/open', got 0"
        counts = {"/v3/deeplink": 1}
        results = {
            "title": "t", "scenarios": [],
            "suites": [{"name": "Install-referrer scenarios", "result": "fail", "passed": 1, "failed": 1,
                        "skipped": 0}],
            "tables": [{"title": "Install-referrer scenarios at attribution level NONE", "rows": [
                {"name": "none_referrer_install", "result": "fail", "failures": [failed],
                 "requests": [{"label": "", "counts": counts}]},
                {"name": "none_organic_install", "result": "pass", "failures": [],
                 "requests": [{"label": "", "counts": counts}]}]}],
        }
        md = rr.markdown(results)
        self.assertIn("| `none_referrer_install` | fail | 1 /v3/deeplink |", md)
        self.assertIn("| `none_organic_install` | pass | 1 /v3/deeplink |", md)
        self.assertIn(f"- `none_referrer_install`: {failed}", md)
        # The table is not counted again as a row of the Suites table.
        self.assertEqual(md.count("| Install-referrer scenarios"), 1)


class CollectResultsTests(unittest.TestCase):
    """collect_results.py on a run folder with a SUMMARY.txt and the outputs the gate reads."""

    def _collect(self, header, steps, files=(), actions=True, validator_dir=None, app=None):
        run_dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, run_dir)
        lines = [f"{key}: {value}" for key, value in header.items()]
        lines += [f"{name}  rc={rc}  0s  {log}" for name, rc, log in steps]
        with open(os.path.join(run_dir, "SUMMARY.txt"), "w") as f:
            f.write("\n".join(lines) + "\n")
        for name, text in dict(files).items():
            os.makedirs(os.path.dirname(os.path.join(run_dir, name)), exist_ok=True)
            with open(os.path.join(run_dir, name), "w") as f:
                f.write(text)
        env = {k: v for k, v in os.environ.items() if not k.startswith("GITHUB_")}
        if actions:
            env["GITHUB_ACTIONS"] = "true"
        args = ["--validator-dir", validator_dir] if validator_dir else []
        args += ["--app", app] if app else []
        subprocess.run([sys.executable, COLLECT, run_dir, "--out", os.path.join(run_dir, "report")] + args, env=env,
                       check=True, capture_output=True)
        with open(os.path.join(run_dir, "results.json")) as f:
            results = json.load(f)
        with open(os.path.join(run_dir, "report.md")) as f:
            return results, f.read()

    @staticmethod
    def _gate_run(job="success"):
        """A workflow run whose gate ran every step it must run, and skipped the others with a reason."""
        steps = [(name, 0, log) for name, log in SETUP]
        steps += [("L1: capture install", 0, "capture-install.log"),
                  ("L1: capture cold_firstInstall", 0, "capture-cold_firstInstall.log"),
                  ("L1: capture cold_https", 0, "capture-cold_https.log"),
                  ("L1: validator self-tests", 0, "validator-tests.txt")]
        files = {f"validate-{name}.txt": PASSED for name in ("install", "cold_firstInstall", "cold_https")}
        files.update({f"not-run-{name}.txt": NO_RUNTIME + "\n" for name in SKIPPABLE})
        return {"xcode": "Xcode 16.4", "job status": job}, steps, files

    @staticmethod
    def _suite(results, name):
        return next(s for s in results["suites"] if s["name"] == name)

    def test_a_workflow_run_passes_with_the_reason_each_skipped_scenario_did_not_run(self):
        results, md = self._collect(*self._gate_run())
        self.assertEqual(rr.overall(results), "pass")
        self.assertEqual(self._suite(results, "L1 wire gate")["result"], "pass")
        self.assertIn(f"| C2 | Cold start from a URI scheme link | not run: {NO_RUNTIME} |", md)
        self.assertIn("EMT-4446", next(s for s in results["scenarios"] if s["id"] == "W1")["reason"])

    def test_a_workflow_run_fails_when_a_scenario_did_not_run_and_has_no_reason(self):
        header, steps, files = self._gate_run()
        del files["not-run-cold_uriScheme.txt"]
        results, _ = self._collect(header, steps, files)
        gate = self._suite(results, "L1 wire gate")
        self.assertEqual(gate["result"], "fail")
        self.assertEqual(gate["failures"], ["These did not run: C2 cold_uriScheme"])

    def test_a_local_run_may_leave_scenarios_out(self):
        header, steps, files = self._gate_run()
        del header["job status"]
        files = {name: text for name, text in files.items() if not name.startswith("not-run-")}
        results, _ = self._collect(header, steps, files, actions=False)
        self.assertEqual(self._suite(results, "L1 wire gate")["result"], "pass")
        self.assertEqual(next(s for s in results["scenarios"] if s["id"] == "W1")["reason"], "")

    def test_a_workflow_run_where_only_the_vendor_guard_ran_fails(self):
        results, md = self._collect({"xcode": "Xcode 16.4"}, [(SETUP[0][0], 0, SETUP[0][1])])
        self.assertTrue(md.startswith("# iOS SDK test results\n\n**FAIL**."), md[:120])
        [failure] = self._suite(results, "L1 wire gate")["failures"]
        self.assertTrue(failure.startswith("These did not run: build TestBed for testing, "), failure)

    def test_the_setup_steps_must_run_in_a_local_run_too(self):
        results, _ = self._collect({"xcode": "Xcode 16.4"}, [(SETUP[0][0], 0, SETUP[0][1])], actions=False)
        self.assertEqual(self._suite(results, "L1 wire gate")["failures"],
                         ["These did not run: build TestBed for testing, associated-domains entitlement, "
                          "[TestHook] literal in binary"])

    def test_a_cancelled_job_says_it_was_cancelled(self):
        steps = [(name, 0, log) for name, log in SETUP]
        results, _ = self._collect({"xcode": "Xcode 16.4", "job status": "cancelled"}, steps)
        [failure] = self._suite(results, "L1 wire gate")["failures"]
        self.assertTrue(failure.startswith("The job was cancelled, and these did not run: install, C1 cold_https"),
                        failure)

    def test_a_job_that_failed_outside_the_report_never_reports_pass(self):
        results, md = self._collect(*self._gate_run(job="failure"))
        self.assertEqual(rr.overall(results), "fail")
        self.assertEqual(self._suite(results, "Workflow job")["failures"],
                         ["A step this report does not cover failed; see the job's log."])
        self.assertIn("**FAIL**.", md)

    def test_a_validate_step_that_failed_fails_its_scenario_even_with_a_passed_verdict(self):
        # check_foreground_markers.py crashed: no FAILED line anywhere the report reads, only the step's exit code.
        header, steps, files = self._gate_run()
        del files["not-run-hot_uriScheme.txt"]
        steps += [("L1: capture hot_uriScheme", 0, "h2-driver.txt"),
                  ("L1: validate hot_uriScheme", 1, "validate-hot_uriScheme.txt")]
        files.update({"h2-driver.txt": "RUNTIME=iOS-18-2\n", "validate-hot_uriScheme.txt": PASSED,
                      "markers-hot_uriScheme.txt": "Traceback (most recent call last):\n  ...\nKeyError: 'x'\n"})
        results, md = self._collect(header, steps, files)
        h2 = next(s for s in results["scenarios"] if s["id"] == "H2")
        self.assertEqual(h2["result"], "fail")
        self.assertIn('step "L1: validate hot_uriScheme" exited 1', h2["failures"])
        self.assertIn("**FAIL**.", md)

    def _raising_validator(self, capture):
        """A folder holding a validate_l1_logs.py that is the real one, except that parse_branch_logs raises for
        the capture named capture."""
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder)
        with open(os.path.join(folder, "validate_l1_logs.py"), "w") as f:
            f.write(f"""import importlib.util
_spec = importlib.util.spec_from_file_location("real_validator", {os.path.join(THIS_DIR, "validate_l1_logs.py")!r})
_real = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_real)
globals().update({{k: v for k, v in vars(_real).items() if not k.startswith("__")}})


def parse_branch_logs(path):
    if path.endswith({capture!r}):
        raise ValueError("a truncated log line")
    return _real.parse_branch_logs(path)
""")
        return folder

    def test_a_scenario_the_report_cannot_read_fails_and_the_rest_of_the_report_still_builds(self):
        header, steps, files = self._gate_run()
        for name in ("organic_open", "attribution_none"):
            del files[f"not-run-{name}.txt"]
        steps += [("L1: capture organic_open", 0, "n1-driver.txt"), ("L1: validate organic_open", 0, "validate-organic_open.txt"),
                  ("L1: capture attribution_none", 0, "n3-driver.txt"),
                  ("L1: validate attribution_none", 0, "validate-attribution_none.txt")]
        files.update({"n1-driver.txt": "", "n3-driver.txt": "", "validate-organic_open.txt": PASSED,
                      "validate-attribution_none.txt": PASSED, "n1/wire-organic_open.txt": "",
                      "n3/wire-attribution_none.txt": ""})
        results, md = self._collect(header, steps, files,
                                    validator_dir=self._raising_validator("wire-organic_open.txt"))
        by_id = {s["id"]: s for s in results["scenarios"]}
        self.assertEqual(len(by_id), 11)
        self.assertEqual(by_id["N1"]["result"], "fail")
        self.assertEqual(by_id["N1"]["failures"], ["the report could not read this: ValueError: a truncated log line"])
        self.assertEqual(by_id["N3"]["result"], "pass")
        self.assertTrue(md.startswith("# iOS SDK test results\n\n**FAIL**."), md[:120])
        self.assertIn("a truncated log line", md)

    def test_an_install_capture_the_report_cannot_read_fails_the_gate(self):
        header, steps, files = self._gate_run()
        files["wire-install.txt"] = ""
        results, _ = self._collect(header, steps, files, validator_dir=self._raising_validator("wire-install.txt"))
        self.assertEqual(self._suite(results, "L1 wire gate")["result"], "fail")

    def test_unit_tests_that_left_no_result_bundle_fail(self):
        results, md = self._collect({"xcode": "Xcode 16.4", "job status": "failure"},
                                    [("Unit tests: xcodebuild test", 1, "unit-tests.txt")])
        self.assertEqual(self._suite(results, "BranchSDKTests")["result"], "fail")
        self.assertNotIn("Workflow job", [s["name"] for s in results["suites"]])
        self.assertIn("**FAIL**. BranchSDKTests: fail.", md)

    def test_a_run_with_no_results_says_so(self):
        _, md = self._collect({"xcode": "Xcode 16.4"}, [], actions=False)
        self.assertIn("**NOT RUN**. No test results were found in this run.", md)
        self.assertNotIn("## Suites", md)


class BlsCollectResultsTests(unittest.TestCase):
    """collect_results.py --app bls on a run folder scripts/run_l1_bls.sh writes."""

    _collect = CollectResultsTests._collect
    _suite = staticmethod(CollectResultsTests._suite)
    URL = "branchtest://open?l1_scenario=cold_uriScheme"

    def _bls_run(self):
        """A run of install, organic_open and cold_uriScheme, whose cold_uriScheme failed as known for EMT-6481."""
        steps = [("L1: build BLS", 0, "build.txt"), ("L1: BLS builds against this checkout", 0, "package.txt"),
                 ("L1: capture install", 0, "capture-install.log"), ("L1: capture organic_open", 0, "n1-driver.txt"),
                 ("L1: capture cold_uriScheme", 0, "c2-driver.txt"), ("L1: validator self-tests", 0, "validator-tests.txt"),
                 ("L1: validate install", 0, "validate-install.txt"),
                 ("L1: validate organic_open", 0, "validate-organic_open.txt"),
                 ("L1: validate cold_uriScheme", 1, "validate-cold_uriScheme.txt")]
        with open(os.path.join(THIS_DIR, "fixtures", "cold_uriScheme_two_launch_calls.txt")) as f:
            two_pairs = f.read()
        files = {"validate-install.txt": PASSED, "validate-organic_open.txt": PASSED,
                 "validate-cold_uriScheme.txt": "--- VALIDATION FAILED ---\n"
                                                "FAILED: Expected 1 '/v3/deeplink' request(s), captured 2.\n",
                 "c2/wire-cold_uriScheme.txt": two_pairs, "known-failure-cold_uriScheme.txt": "EMT-6481\n",
                 "urls.txt": f"cold_uriScheme {self.URL}\n"}
        return {"xcode": "Xcode 26.3", "BLS": "8df24f2" + "0" * 33}, steps, files

    def _scenario(self, results, sid):
        return next(s for s in results["scenarios"] if s["id"] == sid)

    def test_a_bls_run_reports_its_own_setup_steps_and_title(self):
        results, _ = self._collect(*self._bls_run(), actions=False, app="bls")
        self.assertEqual(results["title"], "iOS SDK on Branch Link Simulator")
        self.assertEqual([row["name"] for row in results["tables"][0]["rows"]],
                         ["build BLS", "BLS builds against this checkout",
                          "install: a launch with no link on a fresh install"])
        self.assertIn("Branch Link Simulator 8df24f200000", results["environment"])
        self.assertEqual(self._suite(results, "L1 wire contracts on BLS")["detail"], "scripts/run_l1_bls.sh")

    def test_a_known_failure_names_its_ticket(self):
        results, _ = self._collect(*self._bls_run(), actions=False, app="bls")
        c2 = self._scenario(results, "C2")
        self.assertEqual(c2["result"], "fail")
        self.assertEqual(c2["failures"][0], "known failure, EMT-6481: it does not fail the run")

    def test_the_delivered_url_comes_from_the_run(self):
        results, _ = self._collect(*self._bls_run(), actions=False, app="bls")
        row = self._scenario(results, "C2")["wire"][0]["rows"][0]
        self.assertEqual((row["request"], row["expected"]), ("All requests", self.URL))

    def test_a_scenario_left_out_of_the_run_says_so(self):
        results, _ = self._collect(*self._bls_run(), actions=False, app="bls")
        w1 = self._scenario(results, "W1")
        self.assertEqual((w1["result"], w1["reason"]), ("not run", "this run's SCENARIOS left it out"))

    def test_a_universal_link_is_checked_against_openurl(self):
        results, _ = self._collect(*self._bls_run(), actions=False, app="bls")
        w1 = self._scenario(results, "W1")
        self.assertIn("exactly one openURL", w1["asserts"][-2])
        self.assertTrue(any("BLS's last lifecycle transition" in a for a in w1["asserts"]), w1["asserts"])


class ReportStepWiringTests(unittest.TestCase):
    """The report steps must say how the job ended, without changing how it ends."""

    def _read(self, *parts):
        with open(os.path.join(REPO_ROOT, *parts)) as f:
            return f.read()

    def _step(self, workflow, name):
        return workflow.split(f"- name: {name}\n", 1)[-1].split("\n      - name: ", 1)[0]

    def test_each_report_step_writes_the_job_status_and_cannot_fail_the_job(self):
        for name in ("verify.yml", "layer1-logger-tests.yml"):
            step = self._step(self._read(".github", "workflows", name), "Report the results")
            self.assertIn('echo "job status: ${{ job.status }}"', step, name)
            self.assertIn("continue-on-error: true", step, name)
            upload = self._step(self._read(".github", "workflows", name), "Upload the report")
            self.assertIn("continue-on-error: true", upload, name)

    def test_a_report_step_that_failed_still_leaves_a_line_in_the_run_summary(self):
        for name in ("verify.yml", "layer1-logger-tests.yml"):
            step = self._step(self._read(".github", "workflows", name),
                              'Write to the run summary that "Report the results" failed')
            self.assertIn("steps.report.outcome == 'failure'", step, name)
            self.assertIn('>> "$GITHUB_STEP_SUMMARY"', step, name)

    def test_each_delivered_url_is_the_one_the_validator_is_given(self):
        import collect_results
        urls = collect_results.DELIVERED_URLS
        workflow = self._read(".github", "workflows", "layer1-logger-tests.yml")
        for name, var in (("cold_uriScheme", "COLD_URL"), ("late_userActivity", "LATE_URL"),
                          ("hot_uriScheme", "H2_URL"), ("warm_uriScheme", "H2_URL")):
            step = self._step(workflow, f"Validate {name}")
            self.assertIn(f"{var}: {urls[name]}\n", step, name)
            self.assertIn(f'--url "${var}"', step, name)
        local = self._read("scripts", "run_l1_local.sh")
        self.assertIn(f'LINK="{collect_results.TESTBED_LINK}"', local)
        for name in ("warm_https_onNewIntent", "hot_https_foreground"):
            self.assertEqual(urls[name], collect_results.TESTBED_LINK, name)

    def test_no_command_in_the_l1_report_step_can_end_it_before_the_report(self):
        step = self._step(self._read(".github", "workflows", "layer1-logger-tests.yml"), "Report the results")
        before = step.split("python3 scripts/collect_results.py", 1)[0]
        # Each cp or sed anywhere on a line, such as in an if's body, up to the next ";".
        commands = [m[1] for m in re.finditer(r"(?:^|[;&|(]|\bthen|\bdo)\s*((?:cp|sed) [^;\n]*)", before, re.M)]
        self.assertTrue(any(c.startswith("cp -R") for c in commands), commands)
        for command in commands:
            self.assertTrue(command.rstrip().endswith("|| true"), command)

    def test_the_l1_report_records_each_validate_steps_outcome(self):
        step = self._step(self._read(".github", "workflows", "layer1-logger-tests.yml"), "Report the results")
        for id_, name in (("c2", "cold_uriScheme"), ("n1", "organic_open"), ("n3", "attribution_none"),
                          ("n4", "late_userActivity"), ("h2", "hot_uriScheme"), ("w2", "warm_uriScheme")):
            self.assertIn(f'"${{{{ steps.{id_}.outcome }}}}" validate-{name}.txt', step, id_)

    def test_the_l1_job_starts_without_the_files_an_earlier_run_left_in_tmp(self):
        workflow = self._read(".github", "workflows", "layer1-logger-tests.yml")
        read = set(re.search(r"for d in ([a-z0-9 ]+); do", self._step(workflow, "Report the results"))[1].split())
        cleared = set(re.search(r"for id in ([a-z0-9 ]+); do", self._step(workflow, "Start the results folder"))[1]
                      .split())
        self.assertTrue(read and read <= cleared, (read, cleared))

    def test_the_l1_report_upload_skips_a_fork_pull_request(self):
        step = self._step(self._read(".github", "workflows", "layer1-logger-tests.yml"), "Upload the report")
        self.assertIn("github.event.pull_request.head.repo.full_name == github.repository", step)


if __name__ == "__main__":
    unittest.main()
