#!/usr/bin/env python3
"""Renders one run's test results file as an HTML page and a Markdown page.

The iOS and Android SDK repos keep identical copies of this file. Each repo's collect_results.py
reads that repo's run outputs and writes a results file in the format below, and each repo's runs
get their own report. collect_results.py also calls wire_rows() for each scenario's request table, and
deeplink_responses() for the data each /v3/deeplink response returned.

Usage: python3 results_report.py <results.json> --out <output base path>
Writes <output base path>.html and <output base path>.md.

Results file format, schema "branch-sdk-test-results/1":
  platform     "iOS" or "Android"
  title        the page title
  generated    when the results file was written, ISO 8601
  base_dir     absolute folder that every "href" below is relative to
  code         {"commit", "ref", "tree"}: the commit and branch or tag the run tested, and the tree of a
               local run's index; any may be ""
  environment  list of strings: toolchain, devices, OS versions
  run          {"started", "finished", "url"}: ISO 8601, UTC, and the workflow run's page, or ""
  suites       list of {"name", "kind", "result", "passed", "failed", "skipped", "seconds", "detail",
               "failures", "report": {"label", "href"}, "gate"}; "gate": false keeps a suite that does not gate a
               merge out of the overall result
  scenarios    list of {"id", "names", "result", "reason", "requests": [{"label", "counts"}], "asserts", "checks",
               "failures", "evidence": [{"label", "href"}],
               "wire": [{"label", "rows": [{"request", "check", "expected", "actual", "result"}],
                         "logs": [{"request", "url", "attempts", "sent", "status", "received"}]}],
               "screenshots": [{"label", "href"}]}; "reason" says why a scenario that did not run did not run,
               or is ""; empty when the run has no test plan scenarios
  tables       list of {"title", "rows": [{"name", "result", "requests", "failures"}]}
  steps        list of {"name", "rc", "seconds", "log"}: every step of the run, in order; kept for tools, not shown
A result is "pass", "fail" or "not run". A "wire" row's result is "pass", "fail", "warn" for link_data
that differs from its /v3/deeplink response while the SDK does what its contract says, or "" for a value
shown without a check.
"""
import argparse
import contextlib
import html
import io
import json
import os
import re
import sys
from datetime import datetime
from urllib.parse import urlparse

SCHEMA = "branch-sdk-test-results/1"

# The beta test plan's scenarios, in order. "title" is a string, or a string per platform.
TEST_PLAN = [
    {"id": "C1", "group": "Cold start", "name": "cold_https", "title": "Cold start from an https link"},
    {"id": "C2", "group": "Cold start", "name": "cold_uriScheme", "title": "Cold start from a URI scheme link"},
    {"id": "C3", "group": "Cold start", "name": "cold_firstInstall", "title": "First launch after install, from a link"},
    {"id": "W1", "group": "Warm start", "name": "warm_https_onNewIntent", "title": "Warm start from an https link"},
    {"id": "W2", "group": "Warm start", "name": "warm_uriScheme", "title": "Warm start from a URI scheme link"},
    {"id": "H1", "group": "Hot start", "name": "hot_https_foreground", "title": "Hot start from an https link"},
    {"id": "H2", "group": "Hot start", "name": "hot_uriScheme", "title": "Hot start from a URI scheme link"},
    {"id": "N1", "group": "Organic opens", "name": "organic_open", "title": "Organic open"},
    {"id": "N2", "group": "Organic opens", "name": "no_stickiness", "title": "Organic return after a link open"},
    {"id": "N3", "group": "Organic opens", "name": "attribution_none", "title": "Link open at attribution level NONE"},
    {"id": "N4", "group": "Organic opens", "name": "late_userActivity",
     "title": {"iOS": "Link that arrives after an organic launch", "Android": "The same link intent, delivered again"}},
]
GROUPS = [("Cold start", "C1–C3"), ("Warm start", "W1–W2"), ("Hot start", "H1–H2"), ("Organic opens", "N1–N4")]
POSITION_WORDS = {0: "the first", 1: "the second", 2: "the third", -1: "the last", -2: "the second-to-last"}

# Request fields whose values a report shows. Every other field shows only whether it is present, so device
# identifiers, keys, addresses and timestamps stay out of a report that may be uploaded (EMT-4364).
SHOWN_FIELDS = {"universal_link_url", "external_intent_uri", "android_app_link_url", "link_identifier", "link_click_id",
                "spotlight_identifier", "tracking_disabled", "update", "is_hardware_id_real", "hardware_id_type",
                "opted_in_status", "first_opt_in", "app_store", "is_meta_ct", "debug", "environment"}
# A request table longer than this many rows starts folded.
FOLD_ROWS = 60
# Fields that carry a link, shown for each request that has them even when no check names them.
LINK_FIELDS = ["universal_link_url", "external_intent_uri", "android_app_link_url", "link_identifier", "link_click_id",
               "spotlight_identifier", "link_data"]
# Request and response fields whose values a log shows. Every other value shows as REDACTED, so device
# identifiers, keys, addresses and the request's own timestamps stay out of a report that may be uploaded
# (EMT-4364). Link data (link_data, a response's data) and instrumentation show whole, except IDENTIFIER_FIELDS,
# so a link's own values such as +click_timestamp, +link_click_id and ~id show.
LOG_FIELDS = SHOWN_FIELDS | set(LINK_FIELDS) | {
    "ios_app_link_url", "os", "os_version", "os_version_android", "brand", "model", "sdk", "app_version", "build",
    "ios_bundle_id", "language", "country", "locale", "connection_type", "cpu_type", "screen_width", "screen_height",
    "screen_dpi", "ui_mode", "wifi", "uri_scheme", "cpp_level", "lat_val", "unidentified_device", "skan_postback_index",
    "name", "invoke_register_app"}
WHOLE_FIELDS = {"link_data", "data", "instrumentation"}
IDENTIFIER_FIELDS = {"randomized_bundle_token", "randomized_device_token", "session_id", "identity_id",
                     "device_fingerprint_id", "hardware_id", "idfa", "idfv", "ios_vendor_id", "google_advertising_id",
                     "anon_id", "local_ip", "branch_key", "link"}
REDACTED = "<redacted>"
# The iOS SDK's "[BranchLog] Got Response for request" dump, and its data line.
IOS_RESPONSE = re.compile(r"\[BranchLog\] Got Response for request \((?P<url>[^)]*)\): \{\s*$")
IOS_DATA = re.compile(r'^\s*data = "(?P<value>.*)";\s*$')
# The Android SDK's "URL:" line before a request's result, and its "Server returned:" line.
ANDROID_URL = re.compile(r"^URL: (?P<url>\S+)\s*$")
# The iOS SDK's "[BranchLog] Got <url> Request:" line, and a "key = value;" line of a response dump.
IOS_REQUEST = re.compile(r"\[BranchLog\] Got (?P<url>https?://\S+) Request: (?P<body>\{.*\})\s*$")
IOS_FIELD = re.compile(r'^\s*"?(?P<key>[^"=]+?)"?\s*=\s*(?P<value>.*);\s*$')
# The Android SDK's request lines.
ANDROID_POSTING, ANDROID_POST_VALUE = "posting to ", "Post value = "
ANDROID_RESPONSE = re.compile(r"^Server returned: \[[^\]]*\] Status: \[(?P<status>\d+)\]; Data: (?P<body>.*)$")

CSS = """
:root{--ok:#1a7f37;--bad:#cf222e;--na:#6e7781;--loc:#9a6700;--pr:#8250df;--ci:#0969da;--line:#d0d7de;--soft:#f6f8fa;--ink:#1f2328;--muted:#59636e}
*{box-sizing:border-box} body{font:14px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;color:var(--ink);margin:0;background:#fff}
main{max-width:1180px;margin:0 auto;padding:28px 20px 60px}
h1{font-size:26px;margin:0} h2{font-size:18px;margin:34px 0 10px;padding-bottom:6px;border-bottom:1px solid var(--line)}
h3{font-size:15px;margin:22px 0 8px} h4{font-size:13px;margin:12px 0 4px}
.meta{color:var(--muted);font-size:13px;margin-top:4px}
.context{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:4px 24px;background:var(--soft);border:1px solid var(--line);border-radius:8px;padding:4px 14px 8px;margin:14px 0}
.context h3{margin:8px 0 2px;font-size:12px;text-transform:uppercase;letter-spacing:.04em;color:var(--muted)} .context ul{font-size:12.5px;margin:2px 0}
.headline{font-size:17px;font-weight:600;margin:14px 0 4px}
.tiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(205px,1fr));gap:12px;margin:14px 0}
.tile{border:1px solid var(--line);border-left:6px solid var(--na);border-radius:8px;padding:10px 12px}
.tile.pass{border-left-color:var(--ok)} .tile.fail{border-left-color:var(--bad)}
.tile .k{font-size:11.5px;text-transform:uppercase;letter-spacing:.04em;color:var(--muted)} .tile .n{font-size:15px;font-weight:600;margin:2px 0}
.tile .big{font-size:24px;font-weight:700;margin:4px 0} .tile .d{font-size:12.5px;color:var(--muted)}
.pill{display:inline-block;font-size:11px;font-weight:700;letter-spacing:.03em;padding:2px 8px;border-radius:999px;color:#fff;white-space:nowrap}
.pill.pass{background:var(--ok)} .pill.fail{background:var(--bad)} .pill.notrun{background:var(--na)}
table{border-collapse:collapse;width:100%;margin:8px 0} th,td{border:1px solid var(--line);padding:7px 9px;text-align:left;vertical-align:top}
th{background:var(--soft);font-size:12.5px} td.id{font-weight:700;white-space:nowrap} tr.group td{background:#eef1f4;font-weight:700;font-size:12.5px}
code{font:12px ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;background:var(--soft);padding:1px 4px;border-radius:4px}
.req code{display:inline-block;margin:1px 0} .small{font-size:12.5px;color:var(--muted)} .fail-text{color:var(--bad);font-size:12.5px}
details{margin:6px 0} summary{cursor:pointer;color:var(--ci);font-size:12.5px} details ul{margin:4px 0 0 0;padding-left:18px;font-size:12.5px}
ul.plain{padding-left:18px;margin:6px 0} a{color:var(--ci)}
.scen{border:1px solid var(--line);border-radius:10px;padding:12px 16px;margin:16px 0;scroll-margin-top:12px}
.scen h3{margin:0 0 4px;font-size:16px} .scen .sid{color:var(--muted);margin-right:4px}
.scen-body{display:grid;grid-template-columns:230px minmax(0,1fr);gap:18px;margin-top:10px} .scen-body.noshot{grid-template-columns:minmax(0,1fr)}
figure{margin:0 0 12px} figure img{width:100%;border:1px solid var(--line);border-radius:14px;display:block}
figcaption{font-size:12px;color:var(--muted);margin-top:4px}
table.wire{margin:4px 0 10px;table-layout:fixed} table.wire th,table.wire td{font-size:12.5px;padding:5px 8px;overflow-wrap:anywhere}
table.wire th:nth-child(1){width:23%} table.wire th:nth-child(2){width:35%} table.wire th:nth-child(4){width:56px} table.wire td.v{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:11.5px;word-break:break-all}
table.wire td.r{text-align:center;width:44px} .ok{color:var(--ok);font-weight:700} .bad{color:var(--bad);font-weight:700}
.warn{color:var(--loc);font-weight:700} .warn-text{color:var(--loc);font-size:12.5px}
.logs{display:grid;grid-template-columns:repeat(auto-fit,minmax(300px,1fr));gap:10px;margin:4px 0 12px}
pre{font:11px/1.45 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;background:var(--soft);border:1px solid var(--line);border-radius:6px;padding:8px;margin:2px 0 0;max-height:440px;overflow:auto;white-space:pre-wrap;word-break:break-all}
@media print{details{display:none} main{padding:0}}
"""


def load(path):
    with open(path) as f:
        results = json.load(f)
    if results.get("schema") != SCHEMA:
        sys.exit(f"{path}: not a {SCHEMA} results file")
    return results


def plan_row(sid):
    return next(row for row in TEST_PLAN if row["id"] == sid)


def plan_text(sid, key, platform):
    """A test plan entry's text for one platform."""
    value = plan_row(sid)[key]
    return value.get(platform, next(iter(value.values()))) if isinstance(value, dict) else value


def group_of(sid):
    return plan_row(sid)["group"]


def position_word(position):
    return POSITION_WORDS.get(position, f"no. {position + 1}" if position >= 0 else f"no. {position} from the end")


def field_key_order(key):
    """Sorts "/v3/x" before "/v3/x[0]" before "/v3/x[1]" before "/v3/x[-1]"."""
    endpoint, _, rest = key.partition("[")
    if not rest:
        return endpoint, 0, 0
    position = int(rest.rstrip("]"))
    return endpoint, 1 if position >= 0 else 2, position


def none_of(fields):
    if len(fields) == 1:
        return f"no {fields[0]}"
    if len(fields) == 2:
        return f"neither {fields[0]} nor {fields[1]}"
    return f"none of {', '.join(fields)}"


def describe_contract(contract):
    """Plain sentences for a wire contract: counts, max_counts, order, fields, carrying, carried_by_all.

    A `fields` value is how many of the matching requests must carry the field; 0 means none may.
    A key such as "/v3/events/open[-1]" names one request by position."""
    lines = []
    for endpoint, n in sorted(contract.get("counts", {}).items()):
        lines.append(f"no {endpoint}" if n == 0 else f"exactly {n} {endpoint}")
    for endpoint, n in sorted(contract.get("max_counts", {}).items()):
        lines.append(f"at most {n} {endpoint}")
    for earlier, later in contract.get("order", []):
        lines.append(f"a {later} after a {earlier}")
    for key, fields in sorted(contract.get("fields", {}).items(), key=lambda item: field_key_order(item[0])):
        endpoint, _, rest = key.partition("[")
        if rest:
            subject = f"{position_word(int(rest.rstrip(']')))} {endpoint}"
            carried = sorted(f for f, n in fields.items() if n)
            absent = sorted(f for f, n in fields.items() if not n)
            if carried:
                lines.append(f"{subject} carries {' and '.join(carried)}")
            if absent:
                lines.append(f"{subject} carries {none_of(absent)}")
            continue
        absent = sorted(f for f, n in fields.items() if n == 0)
        if len(absent) > 3:
            lines.append(f"no {endpoint} carries any of these {len(absent)} fields: {', '.join(absent)}")
        else:
            lines += [f"no {endpoint} carries {f}" for f in absent]
        for field, n in sorted((f, n) for f, n in fields.items() if n):
            lines.append(f"{n} {endpoint} {'carries' if n == 1 else 'carry'} {field}")
    for endpoint, fields in sorted(contract.get("carrying", {}).items()):
        for field, n in sorted(fields.items()):
            lines.append(f"exactly {n} {endpoint} {'carries' if n == 1 else 'carry'} {field}")
    for endpoint, fields in sorted(contract.get("carried_by_all", {}).items()):
        lines += [f"every {endpoint} carries {field}" for field in fields]
    return lines


def shown_value(field, value):
    """What a report shows for a request field's value: the value of a link field or flag, the referring link
    and size of link_data, and for anything else only that it is present."""
    if value is None or value == "":
        return "absent"
    if field == "link_data":
        data = value
        if isinstance(value, str):
            try:
                data = json.loads(value)
            except ValueError:
                data = None
        if isinstance(data, dict):
            link = data.get("~referring_link") or data.get("+non_branch_link")
            return f"link data, {len(data)} keys" + (f": {link}" if isinstance(link, str) else "")
        return "present"
    if field in SHOWN_FIELDS and isinstance(value, (str, int, float, bool)):
        text = json.dumps(value) if isinstance(value, bool) else str(value)
        return text if len(text) <= 160 else text[:157] + "..."
    return "present (value not shown)"


def link_data_value(value):
    """link_data, or a response's data, as a dict: {} when it is missing or empty, None when it cannot be read."""
    if value is None or value == "":
        return {}
    if isinstance(value, dict):
        return value
    if isinstance(value, str):
        try:
            parsed = json.loads(value)
        except ValueError:
            return None
        return parsed if isinstance(parsed, dict) else None
    return None


def branch_link(data):
    """True for a /v3/deeplink response's data that describes a clicked Branch link."""
    return bool(data) and (data.get("+clicked_branch_link") is True or bool(data.get("~referring_link")))


def describe_data(data):
    link = data.get("~referring_link") or data.get("+non_branch_link")
    return f"{len(data)} keys" + (f", {link}" if isinstance(link, str) else "")


def deeplink_responses(text):
    """The data of each successful /v3/deeplink response a capture's text logs, in order, as link_data_value()
    returns it. Reads the iOS SDK's "[BranchLog] Got Response for request" dumps and the Android SDK's "URL:"
    and "Server returned:" lines."""
    out, url, lines = [], None, text.splitlines()
    for i, line in enumerate(lines):
        ios = IOS_RESPONSE.search(line)
        if ios:
            if urlparse(ios["url"]).path == "/v3/deeplink":
                data = {}
                for follow in lines[i + 1:]:
                    if follow.startswith("}"):
                        break
                    match = IOS_DATA.match(follow)
                    if match:
                        try:
                            data = link_data_value(json.loads('"' + match["value"].replace("\\U", "\\u") + '"'))
                        except ValueError:
                            data = None
                out.append(data)
            continue
        android_url = ANDROID_URL.match(line)
        if android_url:
            url = android_url["url"]
            continue
        android = ANDROID_RESPONSE.match(line)
        if android and url:
            if urlparse(url).path == "/v3/deeplink" and android["status"] == "200":
                try:
                    body = json.loads(android["body"])
                except ValueError:
                    body = None
                out.append(link_data_value(body.get("data")) if isinstance(body, dict) else None)
            url = None
    return out


def redacted(value, key=None, whole=False):
    """value as a log shows it: the fields LOG_FIELDS names and those under WHOLE_FIELDS with their values, every
    other value, and IDENTIFIER_FIELDS everywhere, as REDACTED."""
    if key in IDENTIFIER_FIELDS:
        return REDACTED
    whole = whole or key in WHOLE_FIELDS
    if isinstance(value, dict):
        return {k: redacted(v, k, whole) for k, v in value.items()}
    if isinstance(value, list):
        return [redacted(v, key, whole) for v in value]
    return value if whole or key in LOG_FIELDS else REDACTED


def ios_response(lines):
    """The fields of an iOS "[BranchLog] Got Response for request" dump, from the lines that follow its first."""
    out = {}
    for line in lines:
        if line.startswith("}"):
            break
        field = IOS_FIELD.match(line)
        if not field:
            continue
        value = field["value"].strip()
        if value.startswith('"') and value.endswith('"'):
            try:
                value = json.loads(value.replace("\\U", "\\u"))
            except ValueError:
                value = value[1:-1]
        elif re.fullmatch(r"-?\d+", value):
            value = int(value)
        if field["key"] == "data" and isinstance(value, str):
            try:
                value = json.loads(value)
            except ValueError:
                pass
        out[field["key"]] = value
    return out


def request_logs(text, collapse=False):
    """Each request a capture's text logs, in order, with the response logged for it, values passed through
    redacted(): [{"request": "<n> · <endpoint>", "url", "attempts", "sent", "status", "received"}]. A request
    pairs with the next response logged for the same endpoint. With collapse, attempts that re-send one
    branch_sdk_request_unique_id count as one request, with the last attempt's response. Reads the iOS SDK's
    "[BranchLog] Got <url> Request:" lines and response dumps, and the Android SDK's "posting to", "Post value =",
    "URL:" and "Server returned:" lines."""
    sent, received, lines = [], {}, text.splitlines()
    posting = url = None
    for i, line in enumerate(lines):
        ios_request = IOS_REQUEST.search(line)
        ios = IOS_RESPONSE.search(line)
        android_url = ANDROID_URL.match(line)
        android = ANDROID_RESPONSE.match(line)
        if ios_request:
            try:
                body = json.loads(ios_request["body"])
            except ValueError:
                body = ios_request["body"]
            sent.append((ios_request["url"], body))
        elif ios:
            received.setdefault(urlparse(ios["url"]).path, []).append((None, ios_response(lines[i + 1:])))
        elif line.startswith(ANDROID_POSTING):
            posting = line[len(ANDROID_POSTING):].strip()
        elif line.startswith(ANDROID_POST_VALUE) and posting:
            try:
                body = json.loads(line[len(ANDROID_POST_VALUE):].strip())
            except ValueError:
                body = line[len(ANDROID_POST_VALUE):].strip()
            sent.append((posting, body))
            posting = None
        elif android_url:
            url = android_url["url"]
        elif android and url:
            try:
                body = json.loads(android["body"])
            except ValueError:
                body = android["body"]
            if isinstance(body, dict) and isinstance(body.get("data"), str):
                try:
                    body["data"] = json.loads(body["data"])
                except ValueError:
                    pass
            received.setdefault(urlparse(url).path, []).append((android["status"], body))
            url = None
    out, first = [], {}
    for request_url, body in sent:
        path = urlparse(request_url).path
        status, response = received[path].pop(0) if received.get(path) else (None, None)
        shown = None if response is None else redacted(response)
        request_id = body.get("branch_sdk_request_unique_id") if collapse and isinstance(body, dict) else None
        if request_id in first:
            item = out[first[request_id]]
            item.update(attempts=item["attempts"] + 1, status=status, received=shown)
            continue
        if request_id:
            first[request_id] = len(out)
        out.append({"request": f"{len(out) + 1} · {path}", "url": request_url, "attempts": 1,
                    "sent": redacted(body), "status": status, "received": shown})
    return out


def log_json(value):
    return json.dumps(value, indent=2, ensure_ascii=False) if not isinstance(value, str) else value


def wire_rows(validator, entries, contract=None, deeplink_data=None):
    """A scenario's request table, from its capture: each check its contract makes, with what was expected,
    what the capture holds and the validator's verdict on that check, then each request's required fields
    and the link fields it carries.

    validator: the tested tree's validate_l1_logs module. entries: its parsed capture, with retries collapsed
    as its contract check collapses them. contract: the scenario's contract, or None. deeplink_data: what
    deeplink_responses() read from the same capture, one item per /v3/deeplink request, or None.

    Each /v3/events/open gets one link_data row. It pairs with the oldest /v3/deeplink that no earlier open
    paired with. Its link_data must equal that response's data when the data holds a Branch link, may equal it
    or be empty when the data holds only a link that is not a Branch link (+non_branch_link), and must be
    empty otherwise. A contract rule on that request's link_data decides the case of a link that is not a
    Branch link.
    The row fails when the contract's check of link_data on that request fails, and warns when only the
    comparison with the response does.

    Returns [{"request", "check", "expected", "actual", "result"}], where "request" is "All requests" or
    "<n> · <endpoint>", in capture order."""
    contract = contract or {}
    rows = []

    def row(request, check, expected, actual, result=""):
        rows.append({"request": request, "check": check, "expected": expected, "actual": actual, "result": result})

    def judged(**part):
        """The validator's verdict on a contract that holds only `part`."""
        whole = {"counts": {}, "max_counts": {}, "order": [], "fields": {}, "carrying": {}, "carried_by_all": {}}
        whole.update(part)
        return "fail" if validator.assert_contract(entries, whole) else "pass"

    def carries(entry, field):
        return validator.is_present(validator.lookup_field(entry["request"], field))

    uris = [e["uri"] for e in entries]
    for endpoint, n in sorted(contract.get("counts", {}).items()):
        row("All requests", f"Number of {endpoint}", "none" if n == 0 else str(n), str(uris.count(endpoint)),
            judged(counts={endpoint: n}))
    for endpoint, n in sorted(contract.get("max_counts", {}).items()):
        row("All requests", f"Number of {endpoint}", f"at most {n}", str(uris.count(endpoint)),
            judged(max_counts={endpoint: n}))
    for earlier, later in contract.get("order", []):
        result = judged(order=[[earlier, later]])
        row("All requests", "Order", f"a {later} after a {earlier}", "yes" if result == "pass" else "no", result)

    by_endpoint = {}
    for entry in entries:
        by_endpoint.setdefault(entry["uri"], []).append(entry)
    checks = {id(entry): [] for entry in entries}  # (field, expected, result) on each request

    def some_of(endpoint, field, n, **part):
        """A check that n of the endpoint's requests carry field: on each request when that means all or none
        of them, otherwise once for all requests."""
        matching = by_endpoint.get(endpoint, [])
        if matching and n in (0, len(matching)):
            for entry in matching:
                ok = carries(entry, field) == bool(n)
                checks[id(entry)].append((field, "carries it" if n else "does not carry it", "pass" if ok else "fail"))
            return
        carried = sum(1 for entry in matching if carries(entry, field))
        row("All requests", f"{field} on {endpoint}", f"carried by {n}", f"carried by {carried} of {len(matching)}",
            judged(**part))
        for entry in matching:
            checks[id(entry)].append((field, f"{n} of the {len(matching)} carry it", ""))

    for key, fields in sorted(contract.get("fields", {}).items(), key=lambda item: field_key_order(item[0])):
        endpoint, _, rest = key.partition("[")
        if not rest:
            for field, n in sorted(fields.items()):
                some_of(endpoint, field, n, fields={key: {field: n}})
            continue
        matching = by_endpoint.get(endpoint, [])
        position = int(rest.rstrip("]"))
        if not -len(matching) <= position < len(matching):
            row("All requests", f"{position_word(position)} {endpoint}", "captured",
                f"{len(matching)} {endpoint} captured", judged(fields={key: fields}))
            continue
        target = matching[position]
        for field, n in sorted(fields.items()):
            checks[id(target)].append((field, "carries it" if n else "does not carry it",
                                       judged(fields={key: {field: n}})))
    for endpoint, fields in sorted(contract.get("carrying", {}).items()):
        for field, n in sorted(fields.items()):
            some_of(endpoint, field, n, carrying={endpoint: {field: n}})
    for endpoint, fields in sorted(contract.get("carried_by_all", {}).items()):
        for field in fields:
            for entry in by_endpoint.get(endpoint, []):
                checks[id(entry)].append((field, "carries it", "pass" if carries(entry, field) else "fail"))

    number = {id(entry): n for n, entry in enumerate(entries, start=1)}
    deeplinks = by_endpoint.get("/v3/deeplink", [])
    response_of = ({id(e): data for e, data in zip(deeplinks, deeplink_data)}
                   if deeplink_data is not None and len(deeplink_data) == len(deeplinks) else {})
    paired, waiting = {}, []
    for entry in entries:
        if entry["uri"] == "/v3/deeplink":
            waiting.append(entry)
        elif entry["uri"] == "/v3/events/open":
            paired[id(entry)] = waiting.pop(0) if waiting else None

    def link_data_row(label, entry, rules):
        """The open's link_data against its /v3/deeplink response, and against the contract's rules on it."""
        actual = link_data_value(validator.lookup_field(entry["request"], "link_data"))
        source = paired.get(id(entry))
        optional = None  # data that link_data may equal instead of being empty
        if source is None:
            expected, want = "empty: no /v3/deeplink before it", {}
        elif id(source) not in response_of or response_of[id(source)] is None:
            expected, want = (f"the data in {number[id(source)]} · /v3/deeplink's response, which the capture "
                              "does not show"), None
        elif branch_link(response_of[id(source)]):
            want = response_of[id(source)]
            expected = f"the data in {number[id(source)]} · /v3/deeplink's response: {describe_data(want)}"
        elif response_of[id(source)].get("+non_branch_link"):
            want, optional = {}, response_of[id(source)]
            expected = (f"empty, or the data in {number[id(source)]} · /v3/deeplink's response, which holds no "
                        f"Branch link: {describe_data(optional)}")
        else:
            expected, want = f"empty: {number[id(source)]} · /v3/deeplink's response holds no link", {}
        rule = next((wanted for _, wanted, result in rules if result in ("pass", "fail")), None)
        if optional and rule == "carries it":
            want, optional = optional, None
            expected = (f"the data in {number[id(source)]} · /v3/deeplink's response, as the contract requires: "
                        f"{describe_data(want)}")
        elif optional and rule == "does not carry it":
            optional = None
            expected = (f"empty, as the contract requires: {number[id(source)]} · /v3/deeplink's response holds no "
                        "Branch link")
        reference = want or optional
        if not actual:
            shown = "absent" if actual == {} else "present, not readable"
        elif reference and actual == reference:
            shown = f"the same {len(actual)} keys"
        elif reference:
            differ = sorted(k for k in set(actual) | set(reference) if actual.get(k) != reference.get(k))
            shown = f"{len(actual)} keys; differs from the response in {', '.join(differ[:6])}"
        else:
            shown = f"link data, {describe_data(actual)}"
        same = None if want is None else (actual == want or (bool(optional) and actual == optional))
        verdicts = [result for _, _, result in rules if result in ("pass", "fail")]
        if "fail" in verdicts:
            result = "fail"
        elif same is None:
            result = verdicts[0] if verdicts else ""
        elif same:
            result = "pass"
        elif verdicts:
            result = "warn"
            shown += f"; the contract expects {'it' if rules[0][1] == 'carries it' else 'none'}"
        else:
            result = "fail"
        row(label, "link_data", expected, shown, result)

    for n, entry in enumerate(entries, start=1):
        label = f"{n} · {entry['uri']}"
        request = entry["request"]
        row(label, "Fields sent", "", f"{len(request)} fields")
        level = validator.attribution_level(request) if hasattr(validator, "attribution_level") else None
        if level:
            row(label, "Attribution level", "", str(level))
        named = set()
        if entry["uri"] == "/v3/events/open":
            link_data_row(label, entry, [c for c in checks[id(entry)] if c[0] == "link_data"])
            named.add("link_data")
        for field, expected, result in checks[id(entry)]:
            if field in named:
                continue
            row(label, field, expected, shown_value(field, validator.lookup_field(request, field)), result)
            named.add(field)
        try:
            required = list(validator.required_fields_for(entry["uri"], request))
        except Exception:  # a validator without per-request required fields
            required = []
        if required:
            with contextlib.redirect_stdout(io.StringIO()):
                errors = validator.validate_request(entry, n, len(entries))
            missing = [field for field in required if not carries(entry, field)]
            row(label, "Required fields", f"all {len(required)} present",
                "all present" if not missing else "missing " + ", ".join(missing), "fail" if errors else "pass")
        for field in LINK_FIELDS:
            if field not in named and carries(entry, field):
                row(label, field, "", shown_value(field, validator.lookup_field(request, field)))
    return rows


def tally(items):
    passed = sum(1 for i in items if i["result"] == "pass")
    failed = sum(1 for i in items if i["result"] == "fail")
    return passed, failed, len(items) - passed - failed


def overall(results):
    """pass when every scenario and every suite that gates a merge passed, and something ran.

    A suite with "gate": false, such as one whose workflow job is off, is shown but not counted."""
    suites = [s for s in results["suites"] if s.get("gate", True)]
    items = suites + results["scenarios"] + [r for t in results.get("tables", []) for r in t["rows"]]
    passed, failed, _ = tally(items)
    return "fail" if failed else ("pass" if passed else "not run")


def local_time(stamp, fmt="%Y-%m-%d %H:%M %Z"):
    if not stamp:
        return ""
    try:
        return datetime.fromisoformat(stamp.replace("Z", "+00:00")).astimezone().strftime(fmt)
    except ValueError:
        return stamp


def minutes(run):
    try:
        start = datetime.fromisoformat(run["started"].replace("Z", "+00:00"))
        end = datetime.fromisoformat(run["finished"].replace("Z", "+00:00"))
        return round((end - start).total_seconds() / 60)
    except (KeyError, TypeError, ValueError):
        return None


def run_text(run):
    """'Run <start time> (<n> min)', or an empty string when the run has no start time."""
    started = local_time(run.get("started"))
    if not started:
        return ""
    mins = minutes(run)
    return f"Run {started}" + (f" ({mins} min)" if mins is not None else "")


def headline(results):
    parts = []
    if results["scenarios"]:
        p, f, n = tally(results["scenarios"])
        parts.append(f"{p} of {len(results['scenarios'])} test plan scenarios pass" + (f", {f} fail" if f else "")
                     + (f", {n} not run" if n else ""))
    for s in results["suites"]:
        if s.get("passed") is not None:
            gate = "" if s.get("gate", True) else " (not a merge gate)"
            parts.append(f"{s['name']}: {s['passed']}/{s['passed'] + (s.get('failed') or 0) + (s.get('skipped') or 0)}{gate}")
        else:
            parts.append(f"{s['name']}: {s['result']}")
    return " · ".join(parts) or "No test results were found in this run"


def result_text(item):
    """A scenario's result, with the reason when it did not run and the run gave one."""
    return item["result"] + (f": {item['reason']}" if item["result"] == "not run" and item.get("reason") else "")


def counts_text(counts):
    if counts is None:
        return "no capture"
    if not counts:
        return "no requests"
    return ", ".join(f"{n} {endpoint}" for endpoint, n in sorted(counts.items()))


def row_notes(item):
    """(warnings, failures): lines on the scenario's request-table rows that warn, and on rows that fail while
    the gate passed the scenario."""
    rows = [r for block in item.get("wire", []) for r in block["rows"]]
    warned = sum(1 for r in rows if r.get("result") == "warn")
    failed = sum(1 for r in rows if r.get("result") == "fail")
    warnings = [f"⚠ link_data on {warned} /v3/events/open differs from its /v3/deeplink response"] if warned else []
    failures = [f"{failed} request-table row{'s' if failed > 1 else ''} fail{'' if failed > 1 else 's'}; "
                "the gate passed this scenario"] if failed and item["result"] == "pass" else []
    return warnings, failures


MARKS = {"pass": "✓", "fail": "✗", "warn": "⚠"}


def group_result(results, group):
    p, f, n = tally([s for s in results["scenarios"] if group_of(s["id"]) == group])
    result = "fail" if f else ("pass" if p else "not run")
    return result, f"{p}/{p + f + n} pass" + (f", {f} fail" if f else "") + (f", {n} not run" if n else "")


def code_text(results):
    """The commit and branch the run tested, as plain text."""
    code = results.get("code", {})
    parts = [f"commit {code['commit'][:8]}" if code.get("commit") else "",
             f"on {code['ref']}" if code.get("ref") and code.get("commit") else "",
             f"tree {code['tree'][:8]}" if code.get("tree") and not code.get("commit") else ""]
    return " ".join(p for p in parts if p)


class Page:
    """Turns results into HTML, with every link made relative to the folder the page is written to."""

    def __init__(self, out_dir):
        self.out_dir = out_dir

    def href(self, results, href):
        return os.path.relpath(os.path.join(results["base_dir"], href), self.out_dir)

    def link(self, results, ref):
        return f"<a href='{html.escape(self.href(results, ref['href']))}'>{html.escape(ref['label'])}</a>"

    @staticmethod
    def pill(result):
        label = {"pass": "PASS", "fail": "FAIL"}.get(result, "NOT RUN")
        return f"<span class='pill {result.replace(' ', '')}'>{label}</span>"

    @staticmethod
    def requests(item):
        parts = []
        for req in item.get("requests", []):
            label = f"<span class='small'>{html.escape(req['label'])}:</span> " if req.get("label") else ""
            parts.append(f"<div class='req'>{label}<code>{html.escape(counts_text(req.get('counts')))}</code></div>")
        return "".join(parts)

    def tiles(self, results):
        out = ["<div class='tiles'>"]
        scen = results["scenarios"]
        p, f, n = tally(scen)
        if scen:
            out.append(self.tile("Test plan", "Scenarios C1–N4", "fail" if f else ("pass" if p else "not run"),
                                 f"{p}/{len(scen)}", f"{f} fail, {n} not run" if f or n else "all pass", None, results))
        for s in results["suites"]:
            total = (s.get("passed") or 0) + (s.get("failed") or 0) + (s.get("skipped") or 0)
            big = f"{s['passed']}/{total}" if s.get("passed") is not None else self.pill(s["result"])
            out.append(self.tile(s["kind"], s["name"], s["result"], big, s.get("detail", ""), s.get("report"), results,
                                 s.get("gate", True), s.get("failures", [])))
        out.append("</div>")
        return "".join(out)

    def tile(self, kind, name, result, big, detail, report, results, gate=True, failures=()):
        link = f"<div class='d'>{self.link(results, report)}</div>" if report else ""
        link += "".join(f"<div class='fail-text'>{html.escape(f)}</div>" for f in list(failures)[:5])
        if not gate:
            kind += " · not a merge gate"
        status = "" if big.startswith("<span class='pill") else self.pill(result) + " "
        return (f"<div class='tile {result.replace(' ', '')}'><div class='k'>{html.escape(kind)}</div>"
                f"<div class='n'>{html.escape(name)}</div><div class='big'>{big}</div>"
                f"<div class='d'>{status}{html.escape(detail)}</div>{link}</div>")

    def scenario_cell(self, item):
        out = [self.pill(item["result"]), self.requests(item)]
        if item["result"] == "not run" and item.get("reason"):
            out.append(f"<div class='small'>{html.escape(item['reason'])}</div>")
        labels = {req.get("label") for req in item.get("requests", [])}
        if item.get("names") and item["names"] != [plan_row(item["id"])["name"]] and not set(item["names"]) <= labels:
            out.append("<div class='small'>" + ", ".join(f"<code>{html.escape(n)}</code>" for n in item["names"]) + "</div>")
        for failure in item.get("failures", [])[:4]:
            out.append(f"<div class='fail-text'>{html.escape(failure)}</div>")
        warnings, failures = row_notes(item)
        out += [f"<div class='warn-text'>{html.escape(w)}</div>" for w in warnings]
        out += [f"<div class='fail-text'>{html.escape(f)}</div>" for f in failures]
        return "".join(out)

    def plan_table(self, results):
        platform = results.get("platform", "")
        by_id = {s["id"]: s for s in results["scenarios"]}
        out = ["<table><tr><th>ID</th><th>Scenario</th><th>Result</th></tr>"]
        current = None
        for entry in TEST_PLAN:
            sid = entry["id"]
            if entry["group"] != current:
                current = entry["group"]
                out.append(f"<tr class='group'><td colspan='3'>{html.escape(current)}</td></tr>")
            cell = self.scenario_cell(by_id[sid]) if sid in by_id else self.pill("not run")
            anchor = f"<a href='#{sid}'>{sid}</a>" if sid in by_id else sid
            out.append(f"<tr><td class='id'>{anchor}</td><td><b>{html.escape(plan_text(sid, 'title', platform))}</b>"
                       f"<div class='small'><code>{html.escape(entry['name'])}</code></div></td><td>{cell}</td></tr>")
        out.append("</table>")
        return "".join(out)

    def group_table(self, results):
        out = ["<table><tr><th>Scenario group</th><th>Result</th></tr>"]
        for group, ids in GROUPS:
            result, text = group_result(results, group)
            out.append(f"<tr><td><b>{group}</b> <span class='small'>{ids}</span></td>"
                       f"<td>{self.pill(result)} {text}</td></tr>")
        out.append("</table>")
        return "".join(out)

    @staticmethod
    def wire_table(rows):
        out = ["<table class='wire'><tr><th>Check</th><th>Expected</th><th>Actual</th><th class='r'>Result</th></tr>"]
        current = None
        for r in rows:
            if r["request"] != current:
                current = r["request"]
                out.append(f"<tr class='group'><td colspan='4'>{html.escape(current)}</td></tr>")
            mark = {"pass": "<span class='ok'>✓</span>", "fail": "<span class='bad'>✗</span>",
                    "warn": "<span class='warn'>⚠</span>"}.get(r.get("result"), "")
            out.append(f"<tr><td>{html.escape(r['check'])}</td><td>{html.escape(r['expected'])}</td>"
                       f"<td class='v'>{html.escape(r['actual'])}</td><td class='r'>{mark}</td></tr>")
        out.append("</table>")
        return "".join(out)

    def details(self, results):
        platform = results.get("platform", "")
        by_id = {s["id"]: s for s in results["scenarios"]}
        out = []
        for entry in TEST_PLAN:
            item = by_id.get(entry["id"])
            if item is None:
                continue
            sid = entry["id"]
            shots = "".join(
                f"<figure><a href='{html.escape(self.href(results, s['href']))}'><img loading='lazy' "
                f"src='{html.escape(self.href(results, s['href']))}' alt='{html.escape(s['label'])}'></a>"
                f"<figcaption>{html.escape(s['label'])}</figcaption></figure>" for s in item.get("screenshots", []))
            body = [f"<div class='small'>Not run: {html.escape(item['reason'])}</div>"] \
                if item["result"] == "not run" and item.get("reason") else []
            for block in item.get("wire", []):
                if block.get("label"):
                    body.append(f"<h4>{html.escape(block['label'])}</h4>")
                rows = block["rows"]
                if not rows:
                    body.append("<div class='small'>No requests captured.</div>")
                elif len(rows) > FOLD_ROWS:
                    sent = len(dict.fromkeys(r["request"] for r in rows if r["request"] != "All requests"))
                    failed = sum(1 for r in rows if r.get("result") == "fail")
                    warned = sum(1 for r in rows if r.get("result") == "warn")
                    body.append(f"<details><summary>Show all {len(rows)} rows: {sent} requests, "
                                f"{failed or 'no'} failing check{'' if failed == 1 else 's'}"
                                f"{f', {warned} ⚠' if warned else ''}</summary>{self.wire_table(rows)}</details>")
                else:
                    body.append(self.wire_table(rows))
                if block.get("logs"):
                    body.append(f"<details><summary>Request and response logs ({len(block['logs'])})</summary>"
                                + "".join(self.log_entry(log) for log in block["logs"]) + "</details>")
            for failure in item.get("failures", []):
                body.append(f"<div class='fail-text'>{html.escape(failure)}</div>")
            warnings, failures = row_notes(item)
            body += [f"<div class='warn-text'>{html.escape(w)}</div>" for w in warnings]
            body += [f"<div class='fail-text'>{html.escape(f)}</div>" for f in failures]
            said = [f"<li>{html.escape(a)}</li>" for a in item.get("asserts", [])]
            said += [f"<li>{html.escape(c)}</li>" for c in item.get("checks", [])]
            if said:
                body.append(f"<details><summary>Assertions</summary><ul>{''.join(said)}</ul></details>")
            if item.get("evidence"):
                body.append("<div class='small'>" + " · ".join(self.link(results, e) for e in item["evidence"]) + "</div>")
            names = ", ".join(f"<code>{html.escape(n)}</code>" for n in item.get("names", []))
            out.append(f"<section class='scen' id='{sid}'><h3><span class='sid'>{sid}</span> "
                       f"{html.escape(plan_text(sid, 'title', platform))} {self.pill(item['result'])}</h3>"
                       f"<div class='small'>{names}</div>"
                       f"<div class='scen-body{'' if shots else ' noshot'}'>"
                       f"{f'<div>{shots}</div>' if shots else ''}<div>{''.join(body)}</div></div></section>")
        return "".join(out)

    @staticmethod
    def log_entry(log):
        extra = [log["url"]] + ([f"{log['attempts']} attempts"] if log.get("attempts", 1) > 1 else [])
        status = f", status {log['status']}" if log.get("status") else ""
        response = log_json(log["received"]) if log.get("received") is not None else "No response logged."
        return (f"<h4>{html.escape(log['request'])} <span class='small'>{html.escape(' · '.join(extra))}</span></h4>"
                f"<div class='logs'><div><div class='small'>Request</div><pre>{html.escape(log_json(log['sent']))}</pre></div>"
                f"<div><div class='small'>Response{html.escape(status)}</div><pre>{html.escape(response)}</pre></div></div>")

    def extra_tables(self, results):
        out = []
        for table in results.get("tables", []):
            out.append(f"<h3>{html.escape(table['title'])}</h3><table><tr><th>Step</th><th>Result</th><th>Requests sent</th></tr>")
            for row in table["rows"]:
                fails = "".join(f"<div class='fail-text'>{html.escape(x)}</div>" for x in row.get("failures", [])[:3])
                name = html.escape(row["name"]) if " " in row["name"] else f"<code>{html.escape(row['name'])}</code>"
                out.append(f"<tr><td>{name}</td><td>{self.pill(row['result'])}{fails}</td>"
                           f"<td>{self.requests(row)}</td></tr>")
            out.append("</table>")
        return "".join(out)

    @staticmethod
    def context(results):
        """The run's environment."""
        items = results.get("environment", [])
        if not items:
            return ""
        return ("<div class='context'><div><h3>Environment</h3><ul class='plain'>"
                + "".join(f"<li>{html.escape(i)}</li>" for i in items) + "</ul></div></div>")

    def meta(self, results):
        run = results.get("run", {})
        parts = [html.escape(run_text(run))] if run_text(run) else []
        code = code_text(results)
        if code:
            parts.append(html.escape(code))
        if run.get("url"):
            parts.append(f"<a href='{html.escape(run['url'])}'>workflow run</a>")
        parts.append(f"results collected {html.escape(local_time(results['generated']))}")
        return " · ".join(parts)

    def render(self, results):
        e = html.escape
        scenario_parts = ["<h2>Scenario groups</h2>", self.group_table(results),
                          "<h2>Test plan scenarios</h2>", self.plan_table(results),
                          "<h2>Scenario details</h2>", self.details(results)] if results["scenarios"] else []
        return "".join([
            f"<!doctype html><html><head><meta charset='utf-8'><title>{e(results['title'])}</title><style>{CSS}</style></head><body><main>",
            f"<h1>{e(results['title'])}</h1><div class='meta'>{self.meta(results)}</div>",
            f"<div class='headline'>{self.pill(overall(results))} {e(headline(results))}</div>",
            self.context(results),
            self.tiles(results),
            *scenario_parts,
            self.extra_tables(results),
            "</main></body></html>"])


def md_cell(text):
    return str(text).replace("|", "\\|").replace("\n", " ")


def md_name(name):
    """A table row's name: as code when it is one word, such as a scenario name."""
    return md_cell(name if " " in name else f"`{name}`")


def requests_text(item):
    """The requests a scenario or table row sent, as plain text."""
    return md_cell("; ".join((f"{q['label']}: " if q.get("label") else "") + counts_text(q.get("counts"))
                             for q in item.get("requests", [])))


def markdown(results):
    platform = results.get("platform", "")
    run = results.get("run", {})
    meta = [run_text(run)] if run_text(run) else []
    code = results.get("code", {})
    if code.get("commit"):
        meta.append(f"commit `{code['commit'][:8]}`" + (f" on `{code['ref']}`" if code.get("ref") else ""))
    elif code.get("tree"):
        meta.append(f"tree `{code['tree'][:8]}`")
    if run.get("url"):
        meta.append(f"[workflow run]({run['url']})")
    out = [f"# {results['title']}", "", f"**{overall(results).upper()}**. {headline(results)}.", ""] + \
        ([" · ".join(meta), ""] if meta else [])
    if results.get("environment"):
        out += ["**Environment**", ""] + [f"- {item}" for item in results["environment"]] + [""]
    by_id = {s["id"]: s for s in results["scenarios"]}
    if results["scenarios"]:
        out += ["## Scenario groups", "", "| Scenario group | Result |", "| --- | --- |"]
        for group, ids in GROUPS:
            out.append(f"| {group} ({ids}) | {group_result(results, group)[1]} |")
        out += ["", "## Test plan scenarios", "", "| ID | Scenario | Result | Requests sent |", "| --- | --- | --- | --- |"]
        for entry in TEST_PLAN:
            sid, title = entry["id"], plan_text(entry["id"], "title", platform)
            s = by_id.get(sid)
            if s is None:
                out.append(f"| {sid} | {title} | not run | |")
                continue
            out.append(f"| {sid} | {title} | {md_cell(result_text(s))} | {requests_text(s)} |")
    if results["suites"]:
        out += ([""] if out[-1] else []) + ["## Suites", "", "| Suite | Result | Tests |", "| --- | --- | --- |"]
    for s in results["suites"]:
        count = f"{s['passed']}/{s['passed'] + (s.get('failed') or 0) + (s.get('skipped') or 0)}" if s.get("passed") is not None else ""
        gate = "" if s.get("gate", True) else " (not a merge gate)"
        out.append(f"| {s['name']}{gate} | {s['result']} | {count} |")
    failing = [(s["name"], f) for s in results["suites"] for f in s.get("failures", [])[:10]]
    if failing:
        out += ["", "**Failures**", ""] + [f"- {name}: {md_cell(f)}" for name, f in failing]
    # Each row of a table, with its first failure lines, as Page.extra_tables shows it.
    for table in results.get("tables", []):
        out += ([""] if out[-1] else []) + [f"## {table['title']}", "", "| Step | Result | Requests sent |",
                                            "| --- | --- | --- |"]
        for row in table["rows"]:
            out.append(f"| {md_name(row['name'])} | {md_cell(row['result'])} | {requests_text(row)} |")
        fails = [(row["name"], f) for row in table["rows"] for f in row.get("failures", [])[:3]]
        if fails:
            out += [""] + [f"- {md_name(name)}: {md_cell(f)}" for name, f in fails]
    if results["scenarios"]:
        out += ["", "## Scenario details", ""]
    for entry in TEST_PLAN:
        s = by_id.get(entry["id"])
        if s is None or not (s.get("wire") or s.get("failures")):
            continue
        sid = entry["id"]
        out += [f"<details><summary><b>{sid} · {html.escape(plan_text(sid, 'title', platform))}</b>: {s['result']}</summary>", ""]
        for block in s["wire"]:
            if block.get("label"):
                out += [f"**{block['label']}**", ""]
            out += ["| Request | Check | Expected | Actual | Result |", "| --- | --- | --- | --- | --- |"]
            current = None
            for r in block["rows"]:
                shown = r["request"] if r["request"] != current else ""
                current = r["request"]
                mark = MARKS.get(r.get("result"), "")
                out.append(f"| {md_cell(shown)} | {md_cell(r['check'])} | {md_cell(r['expected'])} | "
                           f"{md_cell(r['actual'])} | {mark} |")
            out.append("")
            if block.get("logs"):
                out += [f"<details><summary>Request and response logs ({len(block['logs'])})</summary>", ""]
                for log in block["logs"]:
                    extra = [log["url"]] + ([f"{log['attempts']} attempts"] if log.get("attempts", 1) > 1 else [])
                    status = f", status {log['status']}" if log.get("status") else ""
                    response = log_json(log["received"]) if log.get("received") is not None else "No response logged."
                    out += [f"**{log['request']}** ({' · '.join(extra)})", "", "Request:", "", "```json",
                            log_json(log["sent"]), "```", "", f"Response{status}:", "", "```json", response, "```", ""]
                out += ["</details>", ""]
        for line in s.get("failures", []) + [x for pair in row_notes(s) for x in pair]:
            out += [f"- {line}"]
        out += ["</details>", ""]
    return "\n".join(out)


def main():
    parser = argparse.ArgumentParser(description="Render one run's test results file as HTML and Markdown.")
    parser.add_argument("results", help="the results.json of one run")
    parser.add_argument("--out", required=True, help="output base path; .html and .md are added")
    args = parser.parse_args()
    results = load(args.results)
    out_dir = os.path.dirname(os.path.abspath(args.out))
    os.makedirs(out_dir, exist_ok=True)
    with open(args.out + ".html", "w") as f:
        f.write(Page(out_dir).render(results))
    with open(args.out + ".md", "w") as f:
        f.write(markdown(results))
    print(f"wrote {args.out}.html and {args.out}.md")


if __name__ == "__main__":
    main()
