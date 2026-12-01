#!/usr/bin/env python3
"""Renders one run's test results file as an HTML page and a Markdown page.

The iOS and Android SDK repos keep identical copies of this file. Each repo's collect_results.py
reads that repo's run outputs and writes a results file in the format below, and each repo's runs
get their own report.

Usage: python3 results_report.py <results.json> --out <output base path>
Writes <output base path>.html and <output base path>.md.

Results file format, schema "branch-sdk-test-results/1":
  platform     "iOS" or "Android"
  title        the page title
  generated    when the results file was written, ISO 8601
  base_dir     absolute folder that every "href" below is relative to
  summary      one paragraph: what ran, where, and on which code
  code         {"tree", "parts": [{"label", "ref", "state"}]}: the code the run tested
  environment  list of strings: toolchain, devices, OS versions
  run          {"started", "finished"}: ISO 8601, UTC
  suites       list of {"name", "kind", "result", "passed", "failed", "skipped", "seconds", "detail", "note",
               "report": {"label", "href"}, "gate"}; "gate": false keeps a suite that does not gate a
               merge out of the overall result
  scenarios    list of {"id", "names", "result", "where", "source", "requests": [{"label", "counts"}],
               "asserts", "checks", "failures", "note", "evidence": [{"label", "href"}]}
  tables       list of {"title", "note", "rows": [{"name", "result", "requests", "failures", "note"}]}
  notes        list of strings
  steps        list of {"name", "rc", "seconds", "log"}: every step of the run, in order
  attachments  list of {"title", "text"}: text shown as is, such as a workflow's own job summary
A result is "pass", "fail" or "not run".
"""
import argparse
import html
import json
import os
import sys
from datetime import datetime

SCHEMA = "branch-sdk-test-results/1"

# The beta test plan's scenarios: ID, launch state, scenario, entry surface, expected requests.
TEST_PLAN = [
    ("C1", "Cold", "cold_https", "Universal Link or App Link (https)",
     "1 /v3/deeplink carrying the link, then 1 /v3/events/open"),
    ("C2", "Cold", "cold_uriScheme", "URI scheme", "Same as C1, with the scheme URI"),
    ("C3", "Cold", "cold_firstInstall", "First install opened by a link",
     "The install, then /v3/deeplink and /v3/events/open in order"),
    ("W1", "Warm", "warm_https_onNewIntent", "https into the backgrounded app",
     "1 /v3/deeplink and exactly 1 /v3/events/open, no install"),
    ("W2", "Warm", "warm_uriScheme", "URI scheme into the backgrounded app", "Same as W1"),
    ("H1", "Hot", "hot_https_foreground", "https into the app in front",
     "1 /v3/deeplink and exactly 1 /v3/events/open"),
    ("H2", "Hot", "hot_uriScheme", "URI scheme into the app in front", "Same as H1"),
    ("N1", "Negative", "organic_open", "Opened with no link",
     "1 /v3/events/open with no link data, no /v3/deeplink"),
    ("N2", "Negative", "no_stickiness", "A link, then a later open with no link",
     "The later /v3/events/open carries no earlier link"),
    ("N3", "Negative", "attribution_none", "A link at attribution level NONE",
     "No /v3/events/open, identifiers cleared"),
    ("N4", "Guard", "late_userActivity", "A link arriving after the launch's /v3/events/open",
     "/v3/events/open counted exactly once per link"),
]
LEGEND = ("CI gate: the pull request workflow runs it. Local only: it runs on a local simulator or emulator, "
          "not in the workflow. Open PR: the scenario's change is in a pull request that has not merged.")
GROUPS = [("Cold", "C1–C3"), ("Warm", "W1–W2"), ("Hot", "H1–H2"), ("Negative and guards", "N1–N4")]
POSITION_WORDS = {0: "the first", 1: "the second", 2: "the third", -1: "the last", -2: "the second-to-last"}

CSS = """
:root{--ok:#1a7f37;--bad:#cf222e;--na:#6e7781;--loc:#9a6700;--pr:#8250df;--ci:#0969da;--line:#d0d7de;--soft:#f6f8fa;--ink:#1f2328;--muted:#59636e}
*{box-sizing:border-box} body{font:14px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;color:var(--ink);margin:0;background:#fff}
main{max-width:1180px;margin:0 auto;padding:28px 20px 60px}
h1{font-size:26px;margin:0} h2{font-size:18px;margin:34px 0 10px;padding-bottom:6px;border-bottom:1px solid var(--line)}
h3{font-size:15px;margin:22px 0 8px}
.meta{color:var(--muted);font-size:13px;margin-top:4px} .summary{background:var(--soft);border:1px solid var(--line);border-radius:8px;padding:10px 14px;margin:16px 0}
.headline{font-size:17px;font-weight:600;margin:14px 0 4px}
.tiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(205px,1fr));gap:12px;margin:14px 0}
.tile{border:1px solid var(--line);border-left:6px solid var(--na);border-radius:8px;padding:10px 12px}
.tile.pass{border-left-color:var(--ok)} .tile.fail{border-left-color:var(--bad)}
.tile .k{font-size:11.5px;text-transform:uppercase;letter-spacing:.04em;color:var(--muted)} .tile .n{font-size:15px;font-weight:600;margin:2px 0}
.tile .big{font-size:24px;font-weight:700;margin:4px 0} .tile .d{font-size:12.5px;color:var(--muted)}
.pill{display:inline-block;font-size:11px;font-weight:700;letter-spacing:.03em;padding:2px 8px;border-radius:999px;color:#fff;white-space:nowrap}
.pill.pass{background:var(--ok)} .pill.fail{background:var(--bad)} .pill.notrun{background:var(--na)}
.chip{display:inline-block;font-size:11px;font-weight:600;padding:1px 7px;border-radius:999px;border:1px solid;white-space:nowrap;margin:2px 2px 0 0}
.chip.ci{color:var(--ci);border-color:#54aeff} .chip.loc{color:var(--loc);border-color:#d4a72c} .chip.pr{color:var(--pr);border-color:#c297ff}
table{border-collapse:collapse;width:100%;margin:8px 0} th,td{border:1px solid var(--line);padding:7px 9px;text-align:left;vertical-align:top}
th{background:var(--soft);font-size:12.5px} td.id{font-weight:700;white-space:nowrap} tr.group td{background:#eef1f4;font-weight:700;font-size:12.5px}
code{font:12px ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;background:var(--soft);padding:1px 4px;border-radius:4px}
.req code{display:inline-block;margin:1px 0} .small{font-size:12.5px;color:var(--muted)} .fail-text{color:var(--bad);font-size:12.5px}
details{margin:6px 0} summary{cursor:pointer;color:var(--ci);font-size:12.5px} details ul{margin:4px 0 0 0;padding-left:18px;font-size:12.5px}
pre{background:var(--soft);border:1px solid var(--line);border-radius:6px;padding:10px;overflow:auto;font-size:12px;white-space:pre-wrap}
ul.plain{padding-left:18px;margin:6px 0} a{color:var(--ci)}
@media print{details{display:none} main{padding:0}}
"""


def load(path):
    with open(path) as f:
        results = json.load(f)
    if results.get("schema") != SCHEMA:
        sys.exit(f"{path}: not a {SCHEMA} results file")
    return results


def plan_row(sid):
    return next(row for row in TEST_PLAN if row[0] == sid)


def group_of(sid):
    state = plan_row(sid)[1]
    return "Negative and guards" if state in ("Negative", "Guard") else state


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


def headline(results):
    p, f, n = tally(results["scenarios"])
    pending = sum(1 for s in results["scenarios"] if s.get("source"))
    parts = [f"{p} of {len(results['scenarios'])} test plan scenarios pass" + (f", {f} fail" if f else "")
             + (f", {n} not run" if n else "") + (f" ({pending} from open PRs)" if pending else "")]
    for s in results["suites"]:
        if s.get("passed") is not None:
            gate = "" if s.get("gate", True) else " (not a merge gate)"
            parts.append(f"{s['name']}: {s['passed']}/{s['passed'] + (s.get('failed') or 0) + (s.get('skipped') or 0)}{gate}")
    return " · ".join(parts)


def counts_text(counts):
    if counts is None:
        return "no capture"
    if not counts:
        return "no requests"
    return ", ".join(f"{n} {endpoint}" for endpoint, n in sorted(counts.items()))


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
    def chips(item):
        out = []
        where = item.get("where")
        if where:
            out.append(f"<span class='chip {'loc' if where == 'local only' else 'ci'}'>{html.escape(where)}</span>")
        if item.get("source"):
            out.append(f"<span class='chip pr'>{html.escape(item['source'])}</span>")
        return "".join(out)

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
                                 s.get("note"), s.get("gate", True)))
        out.append("</div>")
        return "".join(out)

    def tile(self, kind, name, result, big, detail, report, results, note=None, gate=True):
        link = f"<div class='d'>{self.link(results, report)}</div>" if report else ""
        if note:
            link += f"<div class='d'>{html.escape(note)}</div>"
        if not gate:
            kind += " · not a merge gate"
        status = "" if big.startswith("<span class='pill") else self.pill(result) + " "
        return (f"<div class='tile {result.replace(' ', '')}'><div class='k'>{html.escape(kind)}</div>"
                f"<div class='n'>{html.escape(name)}</div><div class='big'>{big}</div>"
                f"<div class='d'>{status}{html.escape(detail)}</div>{link}</div>")

    def scenario_cell(self, results, item):
        out = [f"{self.pill(item['result'])} {self.chips(item)}", self.requests(item)]
        labels = {req.get("label") for req in item.get("requests", [])}
        if item.get("names") and item["names"] != [plan_row(item["id"])[2]] and not set(item["names"]) <= labels:
            out.append("<div class='small'>" + ", ".join(f"<code>{html.escape(n)}</code>" for n in item["names"]) + "</div>")
        for failure in item.get("failures", [])[:4]:
            out.append(f"<div class='fail-text'>{html.escape(failure)}</div>")
        if item.get("note"):
            out.append(f"<div class='small'>{html.escape(item['note'])}</div>")
        detail = [f"<li>{html.escape(a)}</li>" for a in item.get("asserts", [])]
        detail += [f"<li>{html.escape(c)}</li>" for c in item.get("checks", [])]
        if detail:
            out.append(f"<details><summary>What the gate asserted</summary><ul>{''.join(detail)}</ul></details>")
        if item.get("evidence"):
            out.append("<div class='small'>" + " · ".join(self.link(results, e) for e in item["evidence"]) + "</div>")
        return "".join(out)

    def plan_table(self, results):
        by_id = {s["id"]: s for s in results["scenarios"]}
        out = ["<table><tr><th>ID</th><th>Scenario</th><th>Expected (test plan)</th><th>Result</th></tr>"]
        current = None
        for sid, state, name, entry, expected in TEST_PLAN:
            if group_of(sid) != current:
                current = group_of(sid)
                out.append(f"<tr class='group'><td colspan='4'>{html.escape(current)}</td></tr>")
            cell = self.scenario_cell(results, by_id[sid]) if sid in by_id else self.pill("not run")
            out.append(f"<tr><td class='id'>{sid}</td><td>{html.escape(entry)}<div class='small'>{html.escape(state)}"
                       f" · <code>{html.escape(name)}</code></div></td><td class='small'>{html.escape(expected)}</td>"
                       f"<td>{cell}</td></tr>")
        out.append("</table>")
        return "".join(out)

    def group_table(self, results):
        out = ["<table><tr><th>Scenario group</th><th>Result</th></tr>"]
        for group, ids in GROUPS:
            p, f, n = tally([s for s in results["scenarios"] if group_of(s["id"]) == group])
            result = "fail" if f else ("pass" if p else "not run")
            extra = (f", {f} fail" if f else "") + (f", {n} not run" if n else "")
            out.append(f"<tr><td><b>{group}</b> <span class='small'>{ids}</span></td>"
                       f"<td>{self.pill(result)} {p}/{p + f + n} pass{extra}</td></tr>")
        out.append("</table>")
        return "".join(out)

    def extra_tables(self, results):
        out = []
        for table in results.get("tables", []):
            out.append(f"<h3>{html.escape(table['title'])}</h3><table><tr><th>Scenario</th><th>Result</th><th>Requests sent</th></tr>")
            for row in table["rows"]:
                fails = "".join(f"<div class='fail-text'>{html.escape(x)}</div>" for x in row.get("failures", [])[:3])
                if row.get("note"):
                    fails += f"<div class='small'>{html.escape(row['note'])}</div>"
                name = html.escape(row["name"]) if " " in row["name"] else f"<code>{html.escape(row['name'])}</code>"
                out.append(f"<tr><td>{name}</td><td>{self.pill(row['result'])}{fails}</td>"
                           f"<td>{self.requests(row)}</td></tr>")
            out.append("</table>")
            if table.get("note"):
                out.append(f"<div class='small'>{html.escape(table['note'])}</div>")
        return "".join(out)

    def background(self, results):
        out = ["<h3>Code tested</h3><ul class='plain'>"]
        for part in results["code"].get("parts", []):
            ref = f" <code>{html.escape(part['ref'])}</code>" if part.get("ref") else ""
            out.append(f"<li><b>{html.escape(part['label'])}</b>{ref}: {html.escape(part.get('state', ''))}</li>")
        tree = results["code"].get("tree")
        if tree:
            out.append(f"<li>Tree under test <code>{html.escape(tree[:8])}</code></li>")
        out.append("</ul><h3>Environment</h3><ul class='plain'>")
        out += [f"<li>{html.escape(line)}</li>" for line in results.get("environment", [])]
        out.append("</ul>")
        if results.get("notes"):
            out.append("<h3>Notes</h3><ul class='plain'>" + "".join(f"<li>{html.escape(n)}</li>" for n in results["notes"]) + "</ul>")
        if results.get("steps"):
            out.append("<details><summary>Every step of the run, with its exit code and time</summary><table>"
                       "<tr><th>Step</th><th>Exit</th><th>Time</th><th>Output</th></tr>")
            for step in results["steps"]:
                ok = "pass" if str(step["rc"]) == "0" else "fail"
                log = self.link(results, {"label": step["log"], "href": step["log"]}) if step.get("log") else ""
                out.append(f"<tr><td>{html.escape(step['name'])}</td><td><span class='pill {ok}'>{html.escape(str(step['rc']))}</span></td>"
                           f"<td>{html.escape(str(step['seconds']) + 's' if step.get('seconds') not in (None, '') else '')}</td>"
                           f"<td class='small'>{log}</td></tr>")
            out.append("</table></details>")
        for att in results.get("attachments", []):
            out.append(f"<details><summary>{html.escape(att['title'])}</summary><pre>{html.escape(att['text'])}</pre></details>")
        return "".join(out)

    def meta(self, results):
        mins = minutes(results.get("run", {}))
        took = f" ({mins} min)" if mins is not None else ""
        tree = results["code"].get("tree", "")
        return (f"Run {html.escape(local_time(results.get('run', {}).get('started')))}{took}"
                f" · tree <code>{html.escape(tree[:8])}</code> · results collected {html.escape(local_time(results['generated']))}")

    def render(self, results):
        e = html.escape
        return "".join([
            f"<!doctype html><html><head><meta charset='utf-8'><title>{e(results['title'])}</title><style>{CSS}</style></head><body><main>",
            f"<h1>{e(results['title'])}</h1><div class='meta'>{self.meta(results)}</div>",
            f"<div class='headline'>{self.pill(overall(results))} {e(headline(results))}</div>",
            f"<div class='summary'>{e(results['summary'])}</div>",
            self.tiles(results),
            "<h2>Scenario groups</h2>", self.group_table(results),
            "<h2>Test plan scenarios</h2>", f"<div class='small'>{e(LEGEND)}</div>", self.plan_table(results),
            self.extra_tables(results),
            "<h2>What ran</h2>", self.background(results),
            "</main></body></html>"])


def markdown(results):
    mins = minutes(results.get("run", {}))
    out = [f"# {results['title']}", "",
           f"**{overall(results).upper()}**. {headline(results)}. Run {local_time(results.get('run', {}).get('started'))}"
           f"{f' ({mins} min)' if mins is not None else ''}, tree `{results['code'].get('tree', '')[:8]}`.", "",
           results["summary"], "", "## Scenario groups", "", "| Scenario group | Result |", "| --- | --- |"]
    for group, ids in GROUPS:
        p, f, n = tally([s for s in results["scenarios"] if group_of(s["id"]) == group])
        out.append(f"| {group} ({ids}) | {p}/{p + f + n} pass" + (f", {f} fail" if f else "") + (f", {n} not run" if n else "") + " |")
    out += ["", "## Test plan scenarios", "", LEGEND, "", "| ID | Scenario | Result | Requests sent |", "| --- | --- | --- | --- |"]
    by_id = {s["id"]: s for s in results["scenarios"]}
    for sid, state, name, entry, expected in TEST_PLAN:
        s = by_id.get(sid)
        if s is None:
            out.append(f"| {sid} | {entry} (`{name}`) | not run | |")
            continue
        tags = [t for t in (s.get("where"), s.get("source")) if t and t != "CI gate"]
        reqs = "; ".join((f"{q['label']}: " if q.get("label") else "") + counts_text(q.get("counts"))
                         for q in s.get("requests", []))
        out.append(f"| {sid} | {entry} (`{name}`) | {s['result']}{' (' + ', '.join(tags) + ')' if tags else ''} | {reqs} |")
    out += ["", "## Suites", "", "| Suite | Result | Tests |", "| --- | --- | --- |"]
    for s in results["suites"]:
        count = f"{s['passed']}/{s['passed'] + (s.get('failed') or 0) + (s.get('skipped') or 0)}" if s.get("passed") is not None else ""
        gate = "" if s.get("gate", True) else " (not a merge gate)"
        out.append(f"| {s['name']}{gate} | {s['result']} | {count} |")
    for table in results.get("tables", []):
        p, f, n = tally(table["rows"])
        out.append(f"| {table['title']} | {'fail' if f else ('pass' if p else 'not run')} | {p}/{len(table['rows'])} |")
    out.append("")
    if results.get("notes"):
        out += ["Notes:", ""] + [f"- {n}" for n in results["notes"]] + [""]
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
