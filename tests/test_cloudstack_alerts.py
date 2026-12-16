#!/usr/bin/env python3
"""The CloudStack pack's alerts (libs/cloudstack-observ-lib).

- every alerting rule has a summary, a description and a runbook_url, and waits at least 5m;
- every alert fires in at least one case of the pack's promtool tests
  (libs/cloudstack-observ-lib/tests/test_alerts.yml);
- those tests pass against the pack's rules, with the runbook annotations taken out: each
  alert quiet on a healthy cloud and firing on the condition it names, on series labelled the
  way CloudStack's exporter labels them. They need promtool on PATH, or PROMTOOL naming it;
  without it the step is skipped, unless REQUIRE_PROMTOOL is set (CI).
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

import _jsonnet
import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TESTS = os.path.join(ROOT, "libs", "cloudstack-observ-lib", "tests", "test_alerts.yml")
# what observ-viz adds to a rule, and the tests leave out: the runbook text and its links
DROP = {"runbook", "runbook_url", "dashboard_url"}
FAILS = []


def check(cond, what):
    print("  %s  %s" % ("OK  " if cond else "FAIL", what))
    if not cond:
        FAILS.append(what)


def minutes(duration):
    m = re.fullmatch(r"(\d+)([smhd])", duration)
    return int(m.group(1)) * {"s": 1 / 60, "m": 1, "h": 60, "d": 1440}[m.group(2)] if m else 0


def stripped(rule):
    rule = dict(rule)
    if "annotations" in rule:
        rule["annotations"] = {k: v for k, v in rule["annotations"].items() if k not in DROP}
    return rule


def main():
    print("== the pack's alerts")
    rendered = json.loads(_jsonnet.evaluate_snippet(
        "t", "(import 'g.libsonnet').libs.system.cloudstack.new({}).asMonitoringMixin().prometheusAlerts",
        jpathdir=[ROOT]))
    rules = [r for g in rendered["groups"] for r in g["rules"] if "alert" in r]
    names = [r["alert"] for r in rules]
    check(len(names) == len(set(names)), "%d alerts, each name once" % len(names))
    for r in rules:
        missing = [k for k in ("summary", "description", "runbook_url") if not r.get("annotations", {}).get(k)]
        check(not missing, "%s has a summary, a description and a runbook_url%s"
              % (r["alert"], ": not " + ", ".join(missing) if missing else ""))
        check(minutes(r.get("for", "0m")) >= 5, "%s waits at least 5m (for: %s)" % (r["alert"], r.get("for")))

    with open(TESTS, encoding="utf-8") as f:
        tests = yaml.safe_load(f)
    fired = {t["alertname"] for case in tests["tests"] for t in case.get("alert_rule_test", []) if t.get("exp_alerts")}
    untested = sorted(set(names) - fired)
    check(not untested, "every alert fires in a test case%s" % (": not " + ", ".join(untested) if untested else ""))
    unknown = sorted(fired - set(names))
    check(not unknown, "the test cases name only the pack's alerts%s" % (": not " + ", ".join(unknown) if unknown else ""))

    print("== the promtool tests")
    promtool = os.environ.get("PROMTOOL") or shutil.which("promtool")
    if not promtool:
        if os.environ.get("REQUIRE_PROMTOOL"):
            check(False, "promtool is on PATH (REQUIRE_PROMTOOL is set)")
        else:
            print("  SKIP promtool isn't on PATH: set PROMTOOL, or install Prometheus's promtool")
    else:
        work = tempfile.mkdtemp()
        try:
            with open(os.path.join(work, "rules.yml"), "w", encoding="utf-8") as f:
                yaml.safe_dump({"groups": [dict(g, rules=[stripped(r) for r in g["rules"]]) for g in rendered["groups"]]},
                               f, sort_keys=False, allow_unicode=True)
            tests["rule_files"] = ["rules.yml"]
            with open(os.path.join(work, "test_alerts.yml"), "w", encoding="utf-8") as f:
                yaml.safe_dump(tests, f, sort_keys=False, allow_unicode=True)
            run = subprocess.run([promtool, "test", "rules", "test_alerts.yml"], cwd=work, capture_output=True, text=True)
            if run.returncode != 0:
                print("\n".join("      " + line for line in (run.stdout + run.stderr).splitlines()[-60:]))
            check(run.returncode == 0, "the %d test cases pass" % len(tests["tests"]))
        finally:
            shutil.rmtree(work)

    print()
    if FAILS:
        print("FAILED: %d check(s)" % len(FAILS))
        sys.exit(1)
    print("OK")


if __name__ == "__main__":
    main()
