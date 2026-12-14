#!/usr/bin/env python3
"""The alerts the libs add only when a scope is configured (off by default, so tests/packs.py
never renders them): the critical workload scopes in kubernetes.cluster, Vault's pod readiness,
the Postgres operator and Galera groups, systemd's required units, cert-manager's severity, and
the always-on KubeStateMetricsDown, MysqlExporterDown, NodeExporterDown and the HAProxy pack.

It renders those libs with the configs below, checks the rules with `promtool check rules`, and
runs tests/scoped_alerts_test.yml on them (`RUNBOOK(<alert>)` there stands for the rendered
runbook_url). They need promtool on PATH, or PROMTOOL naming it; without it the step is skipped,
unless REQUIRE_PROMTOOL is set (CI).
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
LIBS = {
    "kubernetes.cluster": "{criticalCrashLooping: 'namespace=\"crit\"', criticalPodNotReady: 'namespace=\"crit\"',"
                          " criticalDeploymentReplicas: 'namespace=\"crit\"', criticalStatefulSetReplicas: 'namespace=\"crit\"'}",
    "monitoring.kubeStateMetrics": "{}",
    "cicd.vault": "{podSelector: 'namespace=\"vault\"'}",
    "kubernetes.certManager": "{certExpiryDays: 7, certExpirySeverity: 'critical'}",
    "databases.sql.postgres": "{operatorNamespace: 'db', operatorCluster: 'pg'}",
    "databases.sql.mysql": "{galeraSize: 3}",
    "system.systemd": "{requiredUnits: 'haproxy.service'}",
    "system.linux": "{}",
    "networking.haproxy": "{backends: 'web'}",
}


def main():
    groups = []
    for lib, cfg in LIBS.items():
        snippet = f"(import 'g.libsonnet').libs.{lib}.new({cfg}).prometheus.alerts"
        groups += json.loads(_jsonnet.evaluate_snippet("t", snippet, jpathdir=[ROOT]))
    runbooks = {r["alert"]: r["annotations"]["runbook_url"] for g in groups for r in g["rules"] if "alert" in r}
    promtool = os.environ.get("PROMTOOL") or shutil.which("promtool")
    if not promtool:
        if os.environ.get("REQUIRE_PROMTOOL"):
            print("FAIL promtool is not on PATH (REQUIRE_PROMTOOL is set)")
            return 1
        print("SKIP promtool isn't on PATH: set PROMTOOL, or install Prometheus's promtool")
        return 0
    with open(os.path.join(ROOT, "tests", "scoped_alerts_test.yml")) as f:
        tests = re.sub(r"RUNBOOK\((\w+)\)", lambda m: runbooks[m.group(1)], f.read())
    fail = 0
    with tempfile.TemporaryDirectory() as work:
        with open(os.path.join(work, "rules.yml"), "w") as f:
            yaml.safe_dump({"groups": groups}, f, sort_keys=False)
        with open(os.path.join(work, "test.yml"), "w") as f:
            f.write(tests)
        for what, cmd in [("promtool check rules", [promtool, "check", "rules", "rules.yml"]),
                          ("promtool test rules", [promtool, "test", "rules", "test.yml"])]:
            run = subprocess.run(cmd, cwd=work, capture_output=True, text=True)
            print("  %s  %s" % ("OK  " if run.returncode == 0 else "FAIL", what))
            if run.returncode:
                print(run.stdout[-4000:], run.stderr[-4000:])
                fail = 1
    print("scoped alerts: %s (%d groups)" % ("FAILED" if fail else "passed", len(groups)))
    return fail


if __name__ == "__main__":
    sys.exit(main())
