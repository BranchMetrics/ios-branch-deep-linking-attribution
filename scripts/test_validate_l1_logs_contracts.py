"""Scenario contract tests for the iOS L1 wire validator, run against
scrubbed captures from the TestBed.

Run from the repo root:

    python -m unittest discover -s scripts -p "test_*.py"
"""

import copy
import io
import os
import shutil
import sys
import tempfile
import unittest
from contextlib import redirect_stdout

THIS_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, THIS_DIR)

import validate_l1_logs as v  # noqa: E402

FIXTURE_DIR = os.path.join(THIS_DIR, "fixtures")


REPO_ROOT = os.path.dirname(THIS_DIR)
# The URL the hot_uriScheme fixture was captured with.
FIXTURE_URL = "branchtest://probe?run=D1"
# The link late_userActivity delivers, and another link of the same TestBed domain.
LATE_URL = "https://bnctestbed.app.link/7HTLJ2jXi3b"
OTHER_LINK = "https://bnctestbed.app.link/other"


def _validate(fixture_name, scenario, drop=None):
    entries = v.parse_branch_logs(os.path.join(FIXTURE_DIR, fixture_name))
    if drop is not None:
        uri, field = drop
        for entry in entries:
            if entry["uri"] == uri:
                entry["request"].pop(field, None)
    with redirect_stdout(io.StringIO()):
        return v.validate_entries(entries, v.contract_for(scenario))


class HotUriSchemeContractTests(unittest.TestCase):
    """hot_uriScheme: one resolve, then exactly one open."""

    def test_the_hot_capture_passes(self):
        # Delivery delta of a scheme URL opened into a foregrounded TestBed.
        self.assertEqual(_validate("hot_uriScheme.txt", "hot_uriScheme"), [])

    def test_a_second_open_fails(self):
        # Cold link launch after reinstall: the chained open plus a plain one.
        errors = _validate("hot_uriScheme_duplicate_open.txt", "hot_uriScheme")
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("captured 2", errors[0])

    def test_a_resolve_without_external_intent_uri_fails(self):
        errors = _validate(
            "hot_uriScheme.txt", "hot_uriScheme", drop=("/v3/deeplink", "external_intent_uri")
        )
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("'/v3/deeplink' request(s) to carry 'external_intent_uri'", errors[0])

    def test_an_open_without_link_data_fails(self):
        errors = _validate(
            "hot_uriScheme.txt", "hot_uriScheme", drop=("/v3/events/open", "link_data")
        )
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("'/v3/events/open' request(s) to carry 'link_data'", errors[0])


# The URL the warm_uriScheme fixture was captured with.
WARM_URL = "branchtest://open?scenario=W2"
OPEN = "/v3/events/open"


def _warm_entries():
    # Resolve, the link-carrying open, then the plain duplicate open.
    return v.parse_branch_logs(os.path.join(FIXTURE_DIR, "warm_uriScheme.txt"))


def _validate_w2(entries):
    with redirect_stdout(io.StringIO()):
        return v.validate_entries(entries, v.contract_for("warm_uriScheme"))


class WarmUriSchemeContractTests(unittest.TestCase):
    """warm_uriScheme: one resolve, one link-carrying open, at most two opens,
    no install."""

    def test_the_warm_wire_capture_passes(self):
        # Two opens: the known warm duplicate, which an exact open count would fail.
        self.assertEqual(_validate_w2(_warm_entries()), [])

    def test_one_open_also_passes(self):
        self.assertEqual(_validate_w2(_warm_entries()[:-1]), [])

    def test_a_second_link_carrying_open_fails(self):
        entries = _warm_entries()
        entries[2]["request"]["link_data"] = {}
        self.assertEqual(
            _validate_w2(entries),
            ["Expected 1 of the '/v3/events/open' request(s) to carry 'link_data', but 2 of 2 did."],
        )

    def test_an_install_shaped_open_fails(self):
        entries = _warm_entries()
        entries[2]["request"].pop("randomized_bundle_token")
        self.assertEqual(
            _validate_w2(entries),
            ["Every '/v3/events/open' request must carry 'randomized_bundle_token', but 1 of 2 did not."],
        )

    def test_a_third_open_fails(self):
        entries = _warm_entries()
        entries.append(copy.deepcopy(entries[2]))
        self.assertEqual(_validate_w2(entries), ["Expected at most 2 '/v3/events/open' request(s), captured 3."])

    def test_new_rule_kinds_cannot_pass_vacuously(self):
        warm = v.SCENARIO_CONTRACTS["warm_uriScheme"]
        self.assertTrue({"carrying", "carried_by_all", "max_counts"} <= set(warm))
        for name, contract in v.SCENARIO_CONTRACTS.items():
            counts = contract["counts"]
            carrying = contract.get("carrying", {})
            bounds = contract.get("max_counts", {})
            for endpoint, fields in carrying.items():
                for field, count in fields.items():
                    self.assertGreaterEqual(count, 1, f"{name}:{endpoint}:{field}")
                    if endpoint in bounds:
                        self.assertLessEqual(count, bounds[endpoint], f"{name}:{endpoint}:{field}")
            for endpoint in contract.get("carried_by_all", {}):
                self.assertTrue(counts.get(endpoint, 0) >= 1 or endpoint in carrying, f"{name}:{endpoint}")
            for endpoint, bound in bounds.items():
                self.assertGreaterEqual(bound, 1, f"{name}:{endpoint}")
                self.assertNotIn(endpoint, counts, f"{name}:{endpoint}")


class DeliveredUrlTests(unittest.TestCase):
    """`--url` ties the resolve and the open to the URL the driver delivered."""

    def _entries(self):
        return v.parse_branch_logs(os.path.join(FIXTURE_DIR, "hot_uriScheme.txt"))

    def test_an_open_without_link_data_is_not_checked_for_the_url(self):
        self.assertEqual(v.assert_delivered_url(_warm_entries(), WARM_URL), [])

    def test_a_link_carrying_open_with_another_url_fails(self):
        entries = _warm_entries()
        entries[1]["request"]["link_data"]["+non_branch_link"] = "branchtest://open?scenario=H2"
        errors = v.assert_delivered_url(entries, WARM_URL)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn(f"'{OPEN}'", errors[0])

    def test_the_delivered_url_passes(self):
        self.assertEqual(v.assert_delivered_url(self._entries(), FIXTURE_URL), [])

    def test_a_different_url_fails_on_both_requests(self):
        errors = v.assert_delivered_url(self._entries(), "branchtest://open?scenario=H2")
        self.assertEqual(len(errors), 2, errors)
        self.assertIn("'/v3/deeplink'", errors[0])
        self.assertIn("'/v3/events/open'", errors[1])

    def _late_entries(self):
        return v.parse_branch_logs(os.path.join(FIXTURE_DIR, "late_userActivity.txt"))

    def test_a_late_universal_link_passes_and_the_launch_resolve_is_not_checked(self):
        # The launch's /v3/deeplink carries no link; the late one carries it as universal_link_url,
        # and the late open's link_data as ~referring_link.
        self.assertEqual(v.assert_delivered_url(self._late_entries(), LATE_URL), [])

    def test_a_late_open_crediting_another_link_fails(self):
        entries = self._late_entries()
        [e for e in entries if e["uri"] == OPEN][-1]["request"]["link_data"]["~referring_link"] = OTHER_LINK
        errors = v.assert_delivered_url(entries, LATE_URL)
        self.assertEqual(
            errors, [f"Expected '{OPEN}' to carry the delivered URL {LATE_URL}, got {OTHER_LINK!r}."]
        )

    def test_a_late_resolve_of_another_link_fails(self):
        entries = self._late_entries()
        [e for e in entries if e["uri"] == "/v3/deeplink"][-1]["request"]["universal_link_url"] = OTHER_LINK
        errors = v.assert_delivered_url(entries, LATE_URL)
        self.assertEqual(
            errors, [f"Expected '/v3/deeplink' to carry the delivered URL {LATE_URL}, got {OTHER_LINK!r}."]
        )

    def test_no_resolve_carrying_a_link_fails(self):
        entries = self._late_entries()
        [e for e in entries if e["uri"] == "/v3/deeplink"][-1]["request"].pop("universal_link_url")
        errors = v.assert_delivered_url(entries, LATE_URL)
        self.assertEqual(
            errors[0], f"Expected a '/v3/deeplink' to carry the delivered URL {LATE_URL}, but none carried a link."
        )


class HotUriSchemeWiringTests(unittest.TestCase):
    """These checks protect nothing unless the workflow and the TestBed run them."""

    def _read(self, *parts):
        with open(os.path.join(REPO_ROOT, *parts)) as f:
            return f.read()

    def _step(self, workflow, name):
        # Both validate steps now bind the capture path the same way, so an
        # assertion against the whole file no longer says which one it matched.
        return workflow.split(f"- name: {name}\n", 1)[-1].split("\n      - name: ", 1)[0]

    def test_the_workflow_runs_both_checkers_on_the_delta(self):
        workflow = self._read(".github", "workflows", "layer1-logger-tests.yml")
        step = self._step(workflow, "Validate hot_uriScheme")
        self.assertIn('post="$OUTPUT_DIR/wire-hot_uriScheme.post.txt"', step)
        self.assertIn('pre="$OUTPUT_DIR/wire-hot_uriScheme.pre.txt"', step)
        self.assertIn('validate_l1_logs.py "$post" --scenario hot_uriScheme', step)
        self.assertIn('--pre "$pre" --url "$H2_URL"', step)
        self.assertIn('check_foreground_markers.py "$post" --pre "$pre"', step)
        self.assertEqual(workflow.count("H2_URL: branchtest://open?scenario=H2"), 2)

    def test_the_workflow_runs_both_checkers_on_the_warm_delta(self):
        workflow = self._read(".github", "workflows", "layer1-logger-tests.yml")
        step = self._step(workflow, "Validate warm_uriScheme")
        self.assertIn('post="$OUTPUT_DIR/wire-warm_uriScheme.post.txt"', step)
        self.assertIn('pre="$OUTPUT_DIR/wire-warm_uriScheme.pre.txt"', step)
        self.assertIn('validate_l1_logs.py "$post" --scenario warm_uriScheme', step)
        self.assertIn('--pre "$pre" --url "$H2_URL"', step)
        self.assertIn('--scenario warm_uriScheme > /tmp/w2-markers.txt', step)
        self.assertIn("HOT_SCENARIO: warm_uriScheme", self._step(workflow, "Capture warm_uriScheme"))
        # Without the capture-outcome check a relaunch caught by the driver would still be validated.
        self.assertIn("steps.w2capture.outcome", step)

    def test_the_testbed_delivers_urls_only_through_the_marked_scene_delegate_method(self):
        # Under the scene life cycle a scheme URL arrives at the scene delegate; any
        # second entry point, or one in the app delegate, would bypass the openURL marker.
        testbed = ("Branch-TestBed", "Branch-TestBed")
        self.assertIn("UIApplicationSceneManifest", self._read(*testbed, "Branch-TestBed-Info.plist"))
        app_delegate = self._read(*testbed, "AppDelegate.m")
        self.assertEqual(app_delegate.count("openURL:(NSURL *)"), 0)
        self.assertEqual(app_delegate.count('logLifecycleMarker:@"openURL"'), 0)
        scene_delegate = self._read(*testbed, "SceneDelegate.m")
        self.assertEqual(scene_delegate.count("openURLContexts:(NSSet<UIOpenURLContext *> *)"), 1)
        self.assertEqual(scene_delegate.count('logLifecycleMarker:@"openURL"'), 2)
        # hot_https_foreground's delivery marker; the app delegate's copy is not called under scenes.
        self.assertEqual(scene_delegate.count('logLifecycleMarker:@"continueUserActivity"'), 1)


class HotHttpsForegroundContractTests(unittest.TestCase):
    """hot_https_foreground: one resolve, then exactly one open."""

    def test_the_hot_capture_passes(self):
        # Delivery delta of a Universal Link opened into a foregrounded TestBed.
        self.assertEqual(_validate("hot_https_foreground.txt", "hot_https_foreground"), [])

    def test_an_extra_open_fails(self):
        # A launch open ahead of the resolution's attributed open is one open
        # too many. The wire alone cannot tell a cold Universal Link from a hot
        # one since a cold launch also sends one resolve and one open; the
        # lifecycle markers (check_foreground_markers.py) separate those.
        errors = _validate("hot_https_foreground_extra_open.txt", "hot_https_foreground")
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("captured 2", errors[0])


# The URL the cold_uriScheme fixtures were captured with.
COLD_SCHEME_URL = "branchtest://open?l1_scenario=cold_uriScheme"


class ColdUriSchemeContractTests(unittest.TestCase):
    """cold_uriScheme: a scheme URL that starts the TestBed sends one /v3/deeplink, then one open."""

    def test_the_cold_capture_passes(self):
        # A scheme URL opened with simctl openurl into a TestBed whose process had ended.
        self.assertEqual(_validate("cold_uriScheme.txt", "cold_uriScheme"), [])

    def test_both_requests_carry_the_delivered_url(self):
        entries = v.parse_branch_logs(os.path.join(FIXTURE_DIR, "cold_uriScheme.txt"))
        self.assertEqual(v.assert_delivered_url(entries, COLD_SCHEME_URL), [])

    def test_two_launch_calls_fail(self):
        # The TestBed before EMT-4387: the app delegate's launch call sent a /v3/deeplink with
        # no URL and an open, then the scene delegate's sent the URL's /v3/deeplink and open.
        errors = _validate("cold_uriScheme_two_launch_calls.txt", "cold_uriScheme")
        self.assertIn("Expected 1 '/v3/deeplink' request(s), captured 2.", errors)
        self.assertIn("Expected 1 '/v3/events/open' request(s), captured 2.", errors)

    def test_a_deeplink_without_external_intent_uri_fails(self):
        errors = _validate(
            "cold_uriScheme.txt", "cold_uriScheme", drop=("/v3/deeplink", "external_intent_uri")
        )
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("'/v3/deeplink' request(s) to carry 'external_intent_uri'", errors[0])

    def test_a_deeplink_carrying_a_universal_link_fails(self):
        entries = v.parse_branch_logs(os.path.join(FIXTURE_DIR, "cold_uriScheme.txt"))
        entries[0]["request"]["universal_link_url"] = "https://bnctestbed.app.link/7HTLJ2jXi3b"
        with redirect_stdout(io.StringIO()):
            errors = v.validate_entries(entries, v.contract_for("cold_uriScheme"))
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("No '/v3/deeplink' request may carry 'universal_link_url'", errors[0])

    def test_an_open_without_link_data_fails(self):
        errors = _validate(
            "cold_uriScheme.txt", "cold_uriScheme", drop=("/v3/events/open", "link_data")
        )
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("'/v3/events/open' request(s) to carry 'link_data'", errors[0])

    def test_an_install_shaped_open_fails(self):
        # The driver launches the TestBed once before the URL, so the cold open carries the token.
        errors = _validate(
            "cold_uriScheme.txt", "cold_uriScheme", drop=("/v3/events/open", "randomized_bundle_token")
        )
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("to carry 'randomized_bundle_token'", errors[0])


class ColdUriSchemeWiringTests(unittest.TestCase):
    """The contract protects nothing unless the TestBed makes one launch call and the workflow runs C2."""

    def _read(self, *parts):
        with open(os.path.join(REPO_ROOT, *parts)) as f:
            return f.read()

    def _step(self, workflow, name):
        return workflow.split(f"- name: {name}\n", 1)[-1].split("\n      - name: ", 1)[0]

    def test_the_testbed_makes_one_launch_call_from_the_scene_delegate(self):
        testbed = ("Branch-TestBed", "Branch-TestBed")
        # A second launch call in the app delegate sends a /v3/deeplink with no URL and an open
        # ahead of the link's (cold_uriScheme_two_launch_calls.txt).
        self.assertNotIn("requestDeepLinkDataWithLaunchOptions:", self._read(*testbed, "AppDelegate.m"))
        scene_delegate = self._read(*testbed, "SceneDelegate.m")
        self.assertEqual(scene_delegate.count("requestDeepLinkDataWithSceneOptions:"), 1)
        # Made whether or not the connection options carry a link, so a launch without one
        # still sends its /v3/deeplink and open (the install contract).
        self.assertNotIn("connectionOptions.userActivities.count ||", scene_delegate)
        self.assertIn("connectionOptionsByAddingTestLink:connectionOptions", scene_delegate)

    def test_the_workflow_captures_and_validates_cold_uriScheme(self):
        workflow = self._read(".github", "workflows", "layer1-logger-tests.yml")
        capture = self._step(workflow, "Capture cold_uriScheme")
        self.assertIn("./scripts/run_cold_launch.sh", capture)
        self.assertIn("CAPTURE_NAME: wire-cold_uriScheme", capture)
        step = self._step(workflow, "Validate cold_uriScheme")
        self.assertIn(
            'validate_l1_logs.py "$OUTPUT_DIR/wire-cold_uriScheme.txt" --scenario cold_uriScheme', step
        )
        self.assertIn('--url "$COLD_URL"', step)
        # Without the capture-outcome check a failed driver would still be validated.
        self.assertIn("steps.c2capture.outcome", step)
        self.assertEqual(workflow.count(f"COLD_URL: {COLD_SCHEME_URL}"), 2)
        self.assertEqual(workflow.count('- "scripts/run_cold_launch.sh"'), 2)
        self.assertIn("if: steps.c2.outcome == 'failure'", workflow)
        self.assertIn("steps.c2capture.outcome", self._step(workflow, "Report the results"))


class OrganicOpenContractTests(unittest.TestCase):
    """organic_open: a relaunch with no link sends a /v3/deeplink with no URL, then an open with no link."""

    def test_the_relaunch_capture_passes(self):
        # The TestBed relaunched with simctl launch on a simulator that already had it installed.
        self.assertEqual(_validate("organic_open.txt", "organic_open"), [])

    def test_an_open_carrying_link_data_fails(self):
        # The regression organic_open exists to catch: a link credited to a launch it did not drive.
        entries = v.parse_branch_logs(os.path.join(FIXTURE_DIR, "organic_open.txt"))
        for entry in entries:
            if entry["uri"] == "/v3/events/open":
                entry["request"]["link_data"] = {"~referring_link": "https://bnctestbed.app.link/7HTLJ2jXi3b"}
        with redirect_stdout(io.StringIO()):
            errors = v.validate_entries(entries, v.contract_for("organic_open"))
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("No '/v3/events/open' request may carry 'link_data'", errors[0])

    def test_a_deeplink_carrying_a_url_fails(self):
        entries = v.parse_branch_logs(os.path.join(FIXTURE_DIR, "organic_open.txt"))
        for entry in entries:
            if entry["uri"] == "/v3/deeplink":
                entry["request"]["universal_link_url"] = "https://bnctestbed.app.link/7HTLJ2jXi3b"
        with redirect_stdout(io.StringIO()):
            errors = v.validate_entries(entries, v.contract_for("organic_open"))
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("No '/v3/deeplink' request may carry 'universal_link_url'", errors[0])

    def test_a_deeplink_carrying_ios_app_link_url_fails(self):
        # The SDK sets ios_app_link_url whenever a URL reaches the /v3/deeplink.
        entries = v.parse_branch_logs(os.path.join(FIXTURE_DIR, "organic_open.txt"))
        for entry in entries:
            if entry["uri"] == "/v3/deeplink":
                entry["request"]["ios_app_link_url"] = "https://bnctestbed.app.link/7HTLJ2jXi3b"
        with redirect_stdout(io.StringIO()):
            errors = v.validate_entries(entries, v.contract_for("organic_open"))
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("No '/v3/deeplink' request may carry 'ios_app_link_url'", errors[0])

    def test_the_install_run_fails(self):
        # A first launch has no token yet; organic_open is an open on an installed app.
        errors = _validate("install.txt", "organic_open")
        self.assertIn(
            "Expected 1 of the '/v3/events/open' request(s) to carry 'randomized_bundle_token', "
            "but 0 of 1 did.",
            errors,
        )

    def test_a_missing_deeplink_fails(self):
        entries = v.parse_branch_logs(os.path.join(FIXTURE_DIR, "organic_open.txt"))
        entries = [e for e in entries if e["uri"] != "/v3/deeplink"]
        with redirect_stdout(io.StringIO()):
            errors = v.validate_entries(entries, v.contract_for("organic_open"))
        self.assertIn("Expected 1 '/v3/deeplink' request(s), captured 0.", errors)


class NegativeScenarioWiringTests(unittest.TestCase):
    """organic_open and attribution_none protect nothing unless the workflow drives them."""

    def _read(self, *parts):
        with open(os.path.join(REPO_ROOT, *parts)) as f:
            return f.read()

    def _step(self, workflow, name):
        return workflow.split(f"- name: {name}\n", 1)[-1].split("\n      - name: ", 1)[0]

    def test_the_workflow_captures_and_validates_organic_open(self):
        workflow = self._read(".github", "workflows", "layer1-logger-tests.yml")
        capture = self._step(workflow, "Capture organic_open")
        self.assertIn("./scripts/run_cold_launch.sh", capture)
        self.assertIn("CAPTURE_NAME: wire-organic_open", capture)
        # No URL and no arguments: a launch with no link.
        self.assertNotIn("COLD_URL", capture)
        self.assertNotIn("COLD_LAUNCH_ARGS", capture)
        step = self._step(workflow, "Validate organic_open")
        self.assertIn('validate_l1_logs.py "$OUTPUT_DIR/wire-organic_open.txt" --scenario organic_open', step)
        self.assertIn("steps.n1capture.outcome", step)
        self.assertIn("if: steps.n1.outcome == 'failure'", workflow)

    def test_the_workflow_captures_and_validates_attribution_none(self):
        workflow = self._read(".github", "workflows", "layer1-logger-tests.yml")
        capture = self._step(workflow, "Capture attribution_none")
        self.assertIn("./scripts/run_cold_launch.sh", capture)
        self.assertIn("CAPTURE_NAME: wire-attribution_none", capture)
        self.assertIn("COLD_LAUNCH_ARGS: -testAttributionLevel NONE -testDeepLinkURL https://", capture)
        step = self._step(workflow, "Validate attribution_none")
        self.assertIn(
            'validate_l1_logs.py "$OUTPUT_DIR/wire-attribution_none.txt" --scenario attribution_none', step
        )
        self.assertIn("steps.n3capture.outcome", step)
        self.assertIn("if: steps.n3.outcome == 'failure'", workflow)
        report = self._step(workflow, "Report the results")
        self.assertIn("steps.n1capture.outcome", report)
        self.assertIn("steps.n3capture.outcome", report)

    def test_the_testbed_sets_the_level_before_the_launch_call(self):
        app_delegate = self._read("Branch-TestBed", "Branch-TestBed", "AppDelegate.m")
        launch = app_delegate.split("didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {", 1)[1]
        launch = launch.split("\n}\n", 1)[0]
        # In didFinishLaunching, so it runs before the scene delegate's launch call.
        self.assertIn("[self applyTestAttributionLevel];", launch)
        hook = app_delegate.split("- (void)applyTestAttributionLevel {", 1)[1].split("\n}\n", 1)[0]
        # The SDK compares the level by pointer, so the hook must pass the SDK's constant,
        # and no session reset, so it queues no open of its own.
        self.assertIn("BranchAttributionLevelNone: BranchAttributionLevelNone", hook)
        self.assertIn("setConsumerProtectionAttributionLevel:level resetSession:NO", hook)


def _late_entries():
    return v.parse_branch_logs(os.path.join(FIXTURE_DIR, "late_userActivity.txt"))


def _validate_n4(entries):
    with redirect_stdout(io.StringIO()):
        return v.validate_entries(entries, v.contract_for("late_userActivity"))


def _opens(entries):
    return [e for e in entries if e["uri"] == "/v3/events/open"]


class PositionedFieldsTests(unittest.TestCase):
    """A `fields` key such as /v3/events/open[0] holds one request to the rule."""

    CONTRACT = {
        "counts": {},
        "order": (),
        "fields": {"/v3/events/open[0]": {"link_data": 0}, "/v3/events/open[-1]": {"link_data": 1}},
    }

    def test_each_position_is_judged_alone(self):
        # Two opens, only the last carrying link_data: a count of 1 of 2 on the whole
        # endpoint could not say which one did.
        self.assertEqual(v.assert_contract(_late_entries(), self.CONTRACT), [])

    def test_a_missing_position_fails(self):
        contract = {"counts": {}, "order": (), "fields": {"/v3/events/open[2]": {"link_data": 0}}}
        errors = v.assert_contract(_late_entries(), contract)
        self.assertEqual(
            errors, ["Expected a '/v3/events/open[2]' request, but 2 '/v3/events/open' request(s) were captured."]
        )

    def test_the_error_names_the_position(self):
        entries = _late_entries()
        _opens(entries)[0]["request"]["link_data"] = {"~referring_link": "https://bnctestbed.app.link/x"}
        errors = v.assert_contract(entries, self.CONTRACT)
        self.assertEqual(errors, ["No '/v3/events/open[0]' request may carry 'link_data', but 1 of 1 did."])


class LateUserActivityContractTests(unittest.TestCase):
    """late_userActivity: the link arrives after the launch's open and is credited once, on its own open."""

    def test_the_late_delivery_capture_passes(self):
        # Launch with no link, then -testLateDeepLinkURL through scene:continueUserActivity:.
        self.assertEqual(_validate("late_userActivity.txt", "late_userActivity"), [])

    def test_a_second_attributed_open_fails(self):
        # The defect N4 exists for: the launch's open, already reported, credited to the link too.
        entries = _late_entries()
        _opens(entries)[0]["request"]["link_data"] = _opens(entries)[-1]["request"]["link_data"]
        errors = _validate_n4(entries)
        self.assertEqual(errors, ["No '/v3/events/open[0]' request may carry 'link_data', but 1 of 1 did."])

    def test_a_link_credited_to_the_launch_instead_fails(self):
        entries = _late_entries()
        _opens(entries)[0]["request"]["link_data"] = _opens(entries)[-1]["request"].pop("link_data")
        errors = _validate_n4(entries)
        self.assertIn("No '/v3/events/open[0]' request may carry 'link_data', but 1 of 1 did.", errors)
        self.assertIn("Expected 1 of the '/v3/events/open[-1]' request(s) to carry 'link_data', but 0 of 1 did.", errors)

    def test_a_late_deeplink_without_the_link_fails(self):
        entries = _late_entries()
        [e for e in entries if e["uri"] == "/v3/deeplink"][-1]["request"].pop("universal_link_url")
        errors = _validate_n4(entries)
        self.assertEqual(
            errors, ["Expected 1 of the '/v3/deeplink[-1]' request(s) to carry 'universal_link_url', but 0 of 1 did."]
        )

    def test_two_launch_calls_are_not_a_late_delivery(self):
        # Both /v3/deeplink requests ahead of both opens is two launch calls, not a link that
        # arrived after the launch's open; the order rule tells them apart.
        errors = _validate("cold_uriScheme_two_launch_calls.txt", "late_userActivity")
        self.assertIn("Expected a '/v3/deeplink' request after a '/v3/events/open' one.", errors)


class LateUserActivityWiringTests(unittest.TestCase):
    """The contract protects nothing unless the TestBed delivers late and the workflow runs N4."""

    def _read(self, *parts):
        with open(os.path.join(REPO_ROOT, *parts)) as f:
            return f.read()

    def _step(self, workflow, name):
        return workflow.split(f"- name: {name}\n", 1)[-1].split("\n      - name: ", 1)[0]

    def test_the_workflow_captures_and_validates_late_userActivity(self):
        workflow = self._read(".github", "workflows", "layer1-logger-tests.yml")
        capture = self._step(workflow, "Capture late_userActivity")
        self.assertIn("./scripts/run_cold_launch.sh", capture)
        self.assertIn("COLD_LAUNCH_ARGS: -testLateDeepLinkURL https://", capture)
        self.assertIn("COLD_EXPECT_MARKER: continueUserActivity", capture)
        step = self._step(workflow, "Validate late_userActivity")
        self.assertIn(
            'validate_l1_logs.py "$OUTPUT_DIR/wire-late_userActivity.txt" --scenario late_userActivity', step
        )
        self.assertIn("steps.n4capture.outcome", step)
        # The link the capture delivers is the one the validation expects on the wire.
        self.assertIn(f"LATE_URL: {LATE_URL}", step)
        self.assertIn('--url "$LATE_URL"', step)
        self.assertIn(f"-testLateDeepLinkURL {LATE_URL}", capture)
        self.assertIn("if: steps.n4.outcome == 'failure'", workflow)
        self.assertIn("steps.n4capture.outcome", self._step(workflow, "Report the results"))

    def test_the_testbed_delivers_the_late_link_after_an_open_completes(self):
        testbed = ("Branch-TestBed", "Branch-TestBed")
        app_delegate = self._read(*testbed, "AppDelegate.m")
        launch = app_delegate.split("didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {", 1)[1]
        launch = launch.split("\n}\n", 1)[0]
        self.assertIn("[TestBedDeepLinkTestHook installLateDeliveryIfRequested];", launch)
        hook = self._read(*testbed, "TestBedDeepLinkTestHook.m")
        late = hook.split("+ (void)installLateDeliveryIfRequested {", 1)[1].split("\n}\n", 1)[0]
        # Gated on the notification the SDK posts when an open completes, with no timed
        # fallback, so the delivery is late by construction and never races the launch.
        self.assertIn("[self deliverAfterSessionStart:^{", late)
        self.assertIn("} fallbackAfter:0];", late)
        self.assertIn("[sceneDelegate scene:scene continueUserActivity:activity]", late)
        helper = hook.split(
            "+ (void)deliverAfterSessionStart:(dispatch_block_t)deliver fallbackAfter:(NSTimeInterval)fallback {", 1
        )[1].split("\n}\n", 1)[0]
        self.assertIn("addObserverForName:BranchDidStartSessionNotification", helper)
        self.assertIn("if (fallback > 0) {", helper)



W1_URL = "https://bnctestbed.app.link/7HTLJ2jXi3b"


def _w1_entries():
    return v.parse_branch_logs(os.path.join(FIXTURE_DIR, "warm_https_onNewIntent.txt"))


def _validate_w1(entries):
    with redirect_stdout(io.StringIO()):
        return v.validate_entries(entries, v.contract_for("warm_https_onNewIntent"))


class WarmHttpsOnNewIntentContractTests(unittest.TestCase):
    """warm_https_onNewIntent: one /v3/deeplink with the link, one open carrying it, at most two opens."""

    def test_the_warm_link_capture_passes(self):
        # Delivery delta of a Universal Link opened into the backgrounded TestBed: the link's
        # /v3/deeplink and open, then a plain open from the return to the foreground.
        self.assertEqual(_validate_w1(_w1_entries()), [])

    def test_one_open_also_passes(self):
        entries = [e for e in _w1_entries() if not (e["uri"] == OPEN and "link_data" not in e["request"])]
        self.assertEqual(len([e for e in entries if e["uri"] == OPEN]), 1)
        self.assertEqual(_validate_w1(entries), [])

    def test_a_second_link_carrying_open_fails(self):
        entries = _w1_entries()
        opens = [e for e in entries if e["uri"] == OPEN]
        opens[-1]["request"]["link_data"] = opens[0]["request"]["link_data"]
        errors = _validate_w1(entries)
        self.assertEqual(
            errors, ["Expected 1 of the '/v3/events/open' request(s) to carry 'link_data', but 2 of 2 did."]
        )

    def test_a_deeplink_without_the_link_fails(self):
        entries = _w1_entries()
        entries[0]["request"].pop("universal_link_url")
        self.assertEqual(
            _validate_w1(entries),
            ["Expected 1 of the '/v3/deeplink' request(s) to carry 'universal_link_url', but 0 of 1 did."],
        )

    def test_a_scheme_deeplink_fails(self):
        entries = _w1_entries()
        entries[0]["request"]["external_intent_uri"] = "branchtest://open?scenario=W2"
        self.assertEqual(
            _validate_w1(entries), ["No '/v3/deeplink' request may carry 'external_intent_uri', but 1 of 1 did."]
        )

    def test_an_install_shaped_open_fails(self):
        entries = _w1_entries()
        [e for e in entries if e["uri"] == OPEN][-1]["request"].pop("randomized_bundle_token")
        errors = _validate_w1(entries)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("must carry 'randomized_bundle_token'", errors[0])

    def test_the_delivered_link_passes_the_url_check(self):
        # --url reads the resolve's universal_link_url and the open's ~referring_link.
        self.assertEqual(v.assert_delivered_url(_w1_entries(), W1_URL), [])

    def test_another_delivered_link_fails_the_url_check(self):
        # The resolve and the link-carrying open each fail; the open without link_data is not checked.
        errors = v.assert_delivered_url(_w1_entries(), OTHER_LINK)
        self.assertEqual(
            errors,
            [
                f"Expected '/v3/deeplink' to carry the delivered URL {OTHER_LINK}, got {W1_URL!r}.",
                f"Expected '{OPEN}' to carry the delivered URL {OTHER_LINK}, got {W1_URL!r}.",
            ],
        )


class WarmHttpsWiringTests(unittest.TestCase):
    """W1 is checked locally; the workflow does not run it, and docs/testing.md says why."""

    def _read(self, *parts):
        with open(os.path.join(REPO_ROOT, *parts)) as f:
            return f.read()

    def test_the_workflow_does_not_capture_w1_and_the_docs_say_why(self):
        workflow = self._read(".github", "workflows", "layer1-logger-tests.yml")
        self.assertNotIn("HOT_SCENARIO: warm_https_onNewIntent", workflow)
        self.assertNotIn("warm_https_onNewIntent not implemented", workflow)
        self.assertIn("(EMT-4446), so the workflow does not run them", self._read("docs", "testing.md"))

    def test_the_driver_runs_w1_warm_and_gates_on_markers(self):
        driver = self._read("scripts", "run_h2_hot.sh")
        # A warm_ scenario sets WARM itself, and WARM=1 cannot turn a hot https delivery warm.
        self.assertIn("warm_uriScheme|warm_https_onNewIntent) WARM=1 ;;", driver)
        self.assertIn('hot_https_foreground) [ "$WARM" != "1" ] || fail', driver)
        # Only the Universal Link scenarios gate on the markers inside the driver.
        self.assertIn("    hot_https_foreground|warm_https_onNewIntent)\n        python3", driver)
        # Only the scheme scenarios reinstall; W1 keeps the install, so the associated domain stays fetched.
        self.assertIn("    hot_uriScheme|warm_uriScheme) xcrun simctl uninstall", driver)

def _fixture_bytes(name):
    with open(os.path.join(FIXTURE_DIR, name), "rb") as f:
        return f.read()


class CaptureDeltaTests(unittest.TestCase):
    """`--pre` validates only what the delivery appended to the capture."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)

    def _write(self, name, data):
        path = os.path.join(self.tmp, name)
        with open(path, "wb") as f:
            f.write(data)
        return path

    def _main(self, post, pre, url=None):
        saved_argv = sys.argv
        sys.argv = [
            "validate_l1_logs.py", post, "--scenario", "hot_uriScheme", "--pre", pre
        ]
        if url is not None:
            sys.argv += ["--url", url]
        out = io.StringIO()
        try:
            with redirect_stdout(out):
                with self.assertRaises(SystemExit) as ctx:
                    v.main()
        finally:
            sys.argv = saved_argv
        return ctx.exception.code, out.getvalue()

    def test_launch_traffic_before_the_snapshot_is_not_counted(self):
        # The launch open sits in the snapshot; counted, it is a second open.
        pre_bytes = _fixture_bytes("hot_uriScheme_launch_pre.txt")
        pre = self._write("pre.txt", pre_bytes)
        post = self._write("post.txt", pre_bytes + _fixture_bytes("hot_uriScheme.txt"))
        code, output = self._main(post, pre)
        self.assertEqual(code, 0, output)
        self.assertIn("--- VALIDATION PASSED (2/2 requests valid) ---", output)

    def test_a_delta_for_another_url_fails(self):
        pre_bytes = _fixture_bytes("hot_uriScheme_launch_pre.txt")
        pre = self._write("pre.txt", pre_bytes)
        post = self._write("post.txt", pre_bytes + _fixture_bytes("hot_uriScheme.txt"))
        self.assertEqual(self._main(post, pre, url=FIXTURE_URL)[0], 0)
        code, output = self._main(post, pre, url="branchtest://open?scenario=H2")
        self.assertEqual(code, 1)
        self.assertIn("to carry the delivered URL branchtest://open?scenario=H2", output)

    def test_a_snapshot_that_is_not_a_prefix_fails(self):
        # A relaunch deletes and restarts the log, so the snapshot no longer leads it.
        pre = self._write("pre.txt", _fixture_bytes("hot_uriScheme_launch_pre.txt"))
        post = self._write("post.txt", _fixture_bytes("hot_uriScheme.txt"))
        code, output = self._main(post, pre)
        self.assertEqual(code, 1)
        self.assertIn("FAILED: --pre capture is not a byte prefix of the capture", output)

    def test_an_empty_snapshot_fails(self):
        pre = self._write("pre.txt", b"")
        post = self._write("post.txt", _fixture_bytes("hot_uriScheme.txt"))
        code, output = self._main(post, pre)
        self.assertEqual(code, 1)
        self.assertIn("FAILED: --pre capture is empty", output)


if __name__ == "__main__":
    unittest.main()
