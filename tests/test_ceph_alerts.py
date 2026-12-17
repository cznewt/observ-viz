#!/usr/bin/env python3
"""The Ceph pack's alerts (libs/ceph-observ-lib): Ceph's ceph-mixin alerts, unchanged but for two joins.

- the pack's alerting rules are alerts.json's (ceph-mixin's prometheus_alerts.yml as Ceph renders
  it): the same groups in the same order, every rule's fields equal, observ-viz adding only
  runbook_url (and dashboard_url, with a base URL configured), and joining the alerts of JOINS on
  the cluster;
- tests/ceph_multi_cluster_test.yml: those alerts with two Ceph clusters;
- Ceph's own promtool unit tests (tests/test_alerts.yml, from ceph-mixin's tests_alerts) run
  against the pack's rules, with what observ-viz adds taken out again: every case passes but the
  known failures below, and each known one still fails. They need promtool on PATH, or PROMTOOL
  naming it; without it the step is skipped, unless REQUIRE_PROMTOOL is set (CI).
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
LIB = os.path.join(ROOT, "libs", "ceph-observ-lib")
ADDED = {"runbook_url", "dashboard_url"}
# the alerts whose join observ-viz changes (main.libsonnet multiClusterJoins): Ceph's, then the pack's
JOINS = {
    "CephMonDownQuorumAtRisk": ("on() group_right(cluster)", "on(cluster) group_right()"),
    "CephObjectMissing": ("on() group_right(cluster)", "on(cluster) group_right()"),
}
FAILS = []

# Ceph's test cases that fail with promtool 3 (checked 2026-12-09, promtool 3.5.0, ceph-mixin tentacle
# 88037ca). Ceph's tests were written for Prometheus 2. Since Prometheus 3.0 range selectors and the
# lookback window leave out the sample at their start ("left-open"), and Ceph's tests put samples on
# those boundaries. One case is a fault of Ceph's test file. A case that passes again must leave
# these lists, or the run fails; a case failing that isn't here fails it too.
LEFT_OPEN = "left-open: Prometheus 3 leaves the boundary sample out"
KNOWN_ALERTS = {
    "CephNodeNetworkPacketDrops": LEFT_OPEN + " (rate over [1m] of samples a minute apart)",
    "CephNodeNetworkPacketErrors": LEFT_OPEN + " (rate over [1m] of samples a minute apart)",
    "NVMeoFHighGatewayCPU": LEFT_OPEN + " (rate over [1m] of samples a minute apart)",
    "NVMeoFHighHostCPU": LEFT_OPEN + " (rate over [5m])",
    "CephPoolGrowthWarning": LEFT_OPEN + " (predict_linear over [2d] of samples 12h apart)",
    "CephNodeNetworkBondDegraded": LEFT_OPEN + " (its only sample is exactly 5m old)",
    "CephPGImbalance": LEFT_OPEN + " (its last sample is exactly 5m old at the check)",
    "NVMeoFGatewayOpenSecurity": "Ceph's test file: it expects allow_any_host=\"true\", its input and the rule have \"yes\"",
}
# promtool's expression cases, by a piece of their query
KNOWN_EXPRS = {
    "rate(ceph_osd_up[5m])": LEFT_OPEN + " (12.1 instead of 12.2)",
    "node_network_receive_drop_total": LEFT_OPEN,
    "node_network_receive_errs_total": LEFT_OPEN,
    "node_bonding_slaves - node_bonding_active": LEFT_OPEN,
    "rate(ceph_rbd_mirror_journal_replay_bytes[5m])": LEFT_OPEN + " (0.3333 instead of 0.33)",
    "ceph_nvmeof_reactor_seconds_total": LEFT_OPEN,
}


def check(cond, what):
    print("  %s  %s" % ("OK  " if cond else "FAIL", what))
    if not cond:
        FAILS.append(what)


def without_added(rule):
    rule = dict(rule)
    if rule.get("alert") in JOINS:
        rule["expr"] = rule["expr"].replace(JOINS[rule["alert"]][1], JOINS[rule["alert"]][0])
    if "annotations" in rule:
        rule["annotations"] = {k: v for k, v in rule["annotations"].items() if k not in ADDED}
    return rule


def main():
    print("== the pack's alerts are Ceph's")
    rendered = json.loads(_jsonnet.evaluate_snippet(
        "t", "(import 'g.libsonnet').libs.storage.ceph.new({}).asMonitoringMixin().prometheusAlerts", jpathdir=[ROOT]))
    with open(os.path.join(LIB, "alerts.json"), encoding="utf-8") as f:
        upstream = json.load(f)
    names = [g["name"] for g in rendered["groups"]]
    check(names == [g["name"] for g in upstream["groups"]], "the same %d groups, in Ceph's order" % len(names))
    rules = [r for g in rendered["groups"] for r in g["rules"]]
    up_rules = [r for g in upstream["groups"] for r in g["rules"]]
    check(len(rules) == len(up_rules) == 99, "99 alerts (got %d)" % len(rules))
    differ = [u.get("alert") for r, u in zip(rules, up_rules) if without_added(r) != u]
    check(not differ, "every rule's fields equal Ceph's, but for the links and joins observ-viz adds%s" % (": " + ", ".join(differ[:5]) if differ else ""))
    joined = {r["alert"]: r["expr"] for r in rules if r.get("alert") in JOINS}
    check(all(JOINS[a][1] in e and JOINS[a][0] not in e for a, e in joined.items()) and len(joined) == len(JOINS),
          "%s join on(cluster)" % " and ".join(sorted(JOINS)))
    check(all(r.get("annotations", {}).get("runbook_url") for r in rules), "every alert has a runbook_url")
    check(not [u for u in up_rules if ADDED & set(u.get("annotations", {}))], "Ceph's alerts set none of the annotations observ-viz adds")
    check(all("interval" not in g for g in rendered["groups"]), "the groups keep Ceph's evaluation interval (none set)")

    print("== Ceph's own tests on them (promtool)")
    promtool = os.environ.get("PROMTOOL") or shutil.which("promtool")
    if not promtool:
        if os.environ.get("REQUIRE_PROMTOOL"):
            check(False, "promtool is on PATH (REQUIRE_PROMTOOL is set)")
        else:
            print("  SKIP promtool isn't on PATH: set PROMTOOL, or install Prometheus's promtool")
    else:
        with open(os.path.join(LIB, "tests", "test_alerts.yml"), encoding="utf-8") as f:
            tests = yaml.safe_load(f)
        work = tempfile.mkdtemp()
        try:
            stripped = {"groups": [dict(g, rules=[without_added(r) for r in g["rules"]]) for g in rendered["groups"]]}
            with open(os.path.join(work, "rules.yml"), "w", encoding="utf-8") as f:
                yaml.safe_dump(stripped, f, sort_keys=False, allow_unicode=True)
            tests["rule_files"] = ["rules.yml"]
            with open(os.path.join(work, "test_alerts.yml"), "w", encoding="utf-8") as f:
                yaml.safe_dump(tests, f, sort_keys=False, allow_unicode=True)
            run = subprocess.run([promtool, "test", "rules", "test_alerts.yml"], cwd=work, capture_output=True, text=True)
            out = (run.stdout + run.stderr).splitlines()
            alerts = set(re.findall(r"^\s*alertname: (\w+), time:", "\n".join(out), re.M))
            exprs = re.findall(r'^\s*expr: "(.*)", time:', "\n".join(out), re.M)
            expr_keys = set()
            unknown_exprs = []
            for e in exprs:
                key = next((k for k in KNOWN_EXPRS if k in e.replace("\\n", " ")), None)
                (expr_keys.add(key) if key else unknown_exprs.append(e[:80]))
            new = sorted(alerts - set(KNOWN_ALERTS))
            fixed = sorted(set(KNOWN_ALERTS) - alerts) + sorted(set(KNOWN_EXPRS) - expr_keys)
            if new or unknown_exprs:
                print("\n".join("      " + line for line in out[-40:]))
            check(not new and not unknown_exprs, "Ceph's %d test cases pass, but the known failures%s"
                  % (len(tests.get("tests", [])), ": new " + ", ".join(new + unknown_exprs) if new or unknown_exprs else ""))
            check(not fixed, "every known failure still fails%s" % (": now passing " + ", ".join(fixed) if fixed else ""))
            # observ-viz's own case: the joined alerts with two Ceph clusters
            shutil.copy(os.path.join(ROOT, "tests", "ceph_multi_cluster_test.yml"), work)
            only = [dict({k: v for k, v in r.items() if k != "annotations"}) for g in rendered["groups"] for r in g["rules"] if r.get("alert") in JOINS]
            with open(os.path.join(work, "joined.yml"), "w", encoding="utf-8") as f:
                yaml.safe_dump({"groups": [{"name": "joined", "rules": only}]}, f, sort_keys=False, allow_unicode=True)
            run = subprocess.run([promtool, "test", "rules", "ceph_multi_cluster_test.yml"], cwd=work, capture_output=True, text=True)
            if run.returncode:
                print("\n".join("      " + line for line in (run.stdout + run.stderr).splitlines()[-30:]))
            check(run.returncode == 0, "with two Ceph clusters, the joined alerts evaluate and fire for the right one")
            for name in sorted(alerts & set(KNOWN_ALERTS)):
                print("        known: %s: %s" % (name, KNOWN_ALERTS[name]))
            for key in sorted(expr_keys):
                print("        known: expression %s: %s" % (key, KNOWN_EXPRS[key]))
        finally:
            shutil.rmtree(work)

    print("\n%d check(s) failed." % len(FAILS) if FAILS else "\nall Ceph alert checks passed.")
    sys.exit(1 if FAILS else 0)


if __name__ == "__main__":
    main()
