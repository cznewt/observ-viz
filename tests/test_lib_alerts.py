#!/usr/bin/env python3
"""Alerts of the host, database and collector packs, with promtool tests.

For each pack below:
- every alerting rule has a summary;
- every alert the table names fires in at least one case of the pack's promtool tests
  (libs/<pack>/tests/test_alerts*.yml);
- those tests pass against the pack's rules, rendered with the test's config. The rules
  keep only their summary: descriptions and runbook links aren't part of the tests. Each
  alert is quiet on healthy series and fires on the condition it names, on series
  labelled the way Grafana Alloy's integrations label them. They need promtool on PATH,
  or PROMTOOL naming it; without it the step is skipped, unless REQUIRE_PROMTOOL is set (CI).

And the switches: `alloyEmbedded: true` leaves out the alerts that can't work when the
exporter runs inside Alloy (system.docker's CadvisorDown, monitoring.blackboxExporter's
BlackboxConfigReloadFailed); the default keeps them.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

import _jsonnet
import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FAILS = []

# pack, its directory, the config the tests render it with, the test file, and the
# alerts that file must fire
PACKS = [
    ("system.linux", "linux-observ-lib", "{}", "test_alerts.yml", [
        "NodeSwapHighUtilization", "NodeMemoryCriticalUtilization", "NodeFilesystemBecameReadOnly",
        "NodeAuditLogFilesystemSpaceLow", "NodeNetworkLinkFlapping", "NodeConntrackTableCritical",
        "NodeStoppedReporting"]),
    ("system.linux", "linux-observ-lib", "{ fsExcludeMountpoints: '/storage', fsAlmostOutOfSpaceWarningPercent: 6 }",
     "test_alerts_params.yml", ["NodeFilesystemAlmostOutOfSpace"]),
    ("collector.alloy", "alloy-observ-lib", "{}", "test_alerts.yml", ["AlloyComponentUnhealthy"]),
    ("databases.sql.mysql", "mysql-observ-lib", "{}", "test_alerts.yml", [
        "MysqlConnectionsNearLimit", "MysqlReplicationNotRunning", "MysqlReplicationLag",
        "MysqlGaleraNotPrimary", "MysqlGaleraNotReady", "MysqlGaleraNotSynced", "MysqlGaleraClusterShrank"]),
    ("databases.sql.postgres", "postgres-observ-lib", "{}", "test_alerts.yml", ["PostgresReplicationLag"]),
    ("databases.document.mongodb", "mongodb-observ-lib", "{}", "test_alerts.yml", ["MongodbReplicaSetWithoutPrimary"]),
    ("databases.search.elasticsearch", "elasticsearch-observ-lib", "{}", "test_alerts.yml", [
        "ElasticsearchDown", "ElasticsearchSnapshotTooOld", "ElasticsearchUnassignedShards"]),
    ("system.windows", "windows-observ-lib", "{}", "test_alerts.yml", [
        "WindowsDiskAlmostFull", "WindowsClusterNodeDown", "WindowsClusterResourceFailed",
        "WindowsClusterGroupNotOnline", "IisAppPoolNotRunning"]),
]

# pack, the alert alloyEmbedded leaves out
SWITCHES = [
    ("system.docker", "CadvisorDown"),
    ("monitoring.blackboxExporter", "BlackboxConfigReloadFailed"),
]


def check(cond, what):
    print("  %s  %s" % ("OK  " if cond else "FAIL", what))
    if not cond:
        FAILS.append(what)


def render(pack, cfg):
    return json.loads(_jsonnet.evaluate_snippet(
        "t", "(import 'g.libsonnet').libs.%s.new(%s).asMonitoringMixin().prometheusAlerts" % (pack, cfg),
        jpathdir=[ROOT]))


def alerts(rendered):
    return [r for g in rendered["groups"] for r in g["rules"] if "alert" in r]


def summary_only(rule):
    rule = dict(rule)
    if "annotations" in rule:
        rule["annotations"] = {k: v for k, v in rule["annotations"].items() if k == "summary"}
    return rule


def main():
    promtool = os.environ.get("PROMTOOL") or shutil.which("promtool")
    for pack, libdir, cfg, testfile, names in PACKS:
        print("== %s %s (%s)" % (pack, cfg, testfile))
        rendered = render(pack, cfg)
        rules = alerts(rendered)
        have = {r["alert"] for r in rules}
        for r in rules:
            check(bool(r.get("annotations", {}).get("summary")), "%s (%s) has a summary" % (r["alert"], r["labels"]["severity"]))
        missing = sorted(set(names) - have)
        check(not missing, "the pack has %s%s" % (", ".join(names), ": not " + ", ".join(missing) if missing else ""))

        path = os.path.join(ROOT, "libs", libdir, "tests", testfile)
        with open(path, encoding="utf-8") as f:
            tests = yaml.safe_load(f)
        fired = {t["alertname"] for case in tests["tests"] for t in case.get("alert_rule_test", []) if t.get("exp_alerts")}
        untested = sorted(set(names) - fired)
        check(not untested, "each fires in a test case%s" % (": not " + ", ".join(untested) if untested else ""))
        unknown = sorted({t["alertname"] for case in tests["tests"] for t in case.get("alert_rule_test", [])} - have)
        check(not unknown, "the test cases name only the pack's alerts%s" % (": not " + ", ".join(unknown) if unknown else ""))

        if not promtool:
            if os.environ.get("REQUIRE_PROMTOOL"):
                check(False, "promtool is on PATH (REQUIRE_PROMTOOL is set)")
            else:
                print("  SKIP promtool isn't on PATH: set PROMTOOL, or install Prometheus's promtool")
            continue
        work = tempfile.mkdtemp()
        try:
            with open(os.path.join(work, "rules.yml"), "w", encoding="utf-8") as f:
                yaml.safe_dump({"groups": [dict(g, rules=[summary_only(r) for r in g["rules"]]) for g in rendered["groups"]]},
                               f, sort_keys=False, allow_unicode=True)
            tests["rule_files"] = ["rules.yml"]
            with open(os.path.join(work, "test_alerts.yml"), "w", encoding="utf-8") as f:
                yaml.safe_dump(tests, f, sort_keys=False, allow_unicode=True)
            run = subprocess.run([promtool, "check", "rules", "rules.yml"], cwd=work, capture_output=True, text=True)
            if run.returncode != 0:
                print("\n".join("      " + line for line in (run.stdout + run.stderr).splitlines()[-30:]))
            check(run.returncode == 0, "promtool check rules passes")
            run = subprocess.run([promtool, "test", "rules", "test_alerts.yml"], cwd=work, capture_output=True, text=True)
            if run.returncode != 0:
                print("\n".join("      " + line for line in (run.stdout + run.stderr).splitlines()[-60:]))
            check(run.returncode == 0, "the %d test cases pass" % len(tests["tests"]))
        finally:
            shutil.rmtree(work)

    print("== alloyEmbedded")
    for pack, name in SWITCHES:
        default = {r["alert"] for r in alerts(render(pack, "{}"))}
        embedded = {r["alert"] for r in alerts(render(pack, "{ alloyEmbedded: true }"))}
        check(name in default, "%s has %s by default" % (pack, name))
        check(embedded == default - {name}, "%s with alloyEmbedded leaves out %s, and only it" % (pack, name))

    print()
    if FAILS:
        print("FAILED: %d check(s)" % len(FAILS))
        sys.exit(1)
    print("OK")


if __name__ == "__main__":
    main()
