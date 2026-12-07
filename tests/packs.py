#!/usr/bin/env python3
"""Verify every observ-viz pack renders end-to-end to a valid v2 Dashboard."""
import json
import os
import re
import sys

import _jsonnet

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

PACKS = [
    "databases.kv.etcd", "databases.kv.memcached", "databases.kv.redis",
    "databases.sql.mysql", "databases.sql.postgres",
    "databases.document.mongodb", "databases.search.elasticsearch",
    "monitoring.prometheus", "monitoring.mimir", "monitoring.loki", "monitoring.grafana",
    "monitoring.tempo", "monitoring.pyroscope", "monitoring.alertmanager", "monitoring.alertHandler", "monitoring.opencost", "monitoring.anomalyExporter",
    "monitoring.blackboxExporter", "monitoring.pushgateway", "monitoring.statsdExporter", "monitoring.kubeStateMetrics",
    "collector.alloy",
    "system.linux", "system.docker", "system.windows", "system.systemd", "system.processExporter", "system.windowsService", "system.proxmox",
    "networking.ingressNginx", "networking.nginxIngress", "networking.kong", "networking.traefik", "networking.envoy",
    "kubernetes.pod", "kubernetes.cadvisor", "kubernetes.coredns", "kubernetes.certManager",
    "runtimes.golang", "runtimes.jvm", "runtimes.python", "runtimes.dotnet", "runtimes.nodejs", "runtimes.process", "runtimes.rust", "runtimes.php", "runtimes.ruby", "runtimes.beam",
    "services.alloy", "services.k8sMonitoring", "services.grafana", "services.grafanaTest", "services.mimir", "services.loki", "services.tempo", "services.pyroscope", "services.prometheus", "services.redisTest", "services.demoGo", "services.demoPython", "services.demoJvm", "services.backstage", "services.alertmanager", "services.alertHandler", "services.opencost", "services.anomalyExporter", "services.argocd",
    "alerts",
    "backstage", "instrumentation.httpServer", "instrumentation.httpClient", "instrumentation.rpc", "instrumentation.messaging", "instrumentation.otelSdk",
    "webservers.nginx", "webservers.caddy", "webservers.apache", "frameworks.django", "frameworks.rails", "frameworks.wagtail", "frameworks.wordpress",
    "cicd.argocd", "cicd.backstage", "cicd.vault",
    "analysis.red", "analysis.use", "analysis.anomaly", "analysis.golden", "analysis.burnRate", "analysis.capacity", "analysis.capacityPlan",
    "applications.valheim", "applications.minecraft", "applications.minio", "applications.syncthing",
    "networking.pangolin",
    "demos.demoApp",
    "overview.monitoring", "overview.kubernetes",
    "logs",
    "sentry",
    "messageBus.strimzi.kafka", "messageBus.strimzi.kraft", "messageBus.strimzi.consumerLag", "messageBus.strimzi.operators",
]

# Packs whose Overview Instances table still shows one of several series per
# row (a column grouped by a label beyond the row labels). Each needs its own
# per-row overview signals, as kubernetes.cadvisor has; a pack fixed here must
# leave this list, or the run fails.
KNOWN_ROW_CLASHES = {
    "databases.sql.postgres",
    "monitoring.grafana", "monitoring.alertmanager", "monitoring.alertHandler", "monitoring.anomalyExporter",
    "system.docker", "system.systemd", "system.processExporter",
    "services.grafana", "services.grafanaTest", "services.backstage", "services.alertmanager", "services.alertHandler",
    "services.opencost", "services.anomalyExporter", "services.argocd",
    "instrumentation.httpServer", "instrumentation.httpClient", "instrumentation.rpc", "instrumentation.messaging",
    "webservers.caddy", "frameworks.django", "frameworks.rails",
    "cicd.argocd",
}

# Packs where two groups still use one element name for different panels, so
# one tab shows the other tab's panel: proxmox's Overview "Memory used" stat,
# minio's "Bucket traffic", demoApp's Overview "Error ratio" and "Active
# requests" stats. A pack fixed here must leave this list, or the run fails.
KNOWN_ELEMENT_CLASHES = {"system.proxmox", "applications.minio", "demos.demoApp"}


AGG_BY = re.compile(r"\b(?:sum|max|min|avg|count|stddev|stdvar|group)\s*by\s*\(([^)]*)\)\s*\(")
ROW_JOIN = re.compile(r'^label_join\((.*), "__row__", "/", (.*)\)$', re.S)


def outer_by_labels(expr):
    """Label sets of the `by` aggregations not nested inside another one."""
    spans, found = [], []
    for m in AGG_BY.finditer(expr):
        if any(start <= m.start() < end for start, end in spans):
            continue
        depth, end = 1, m.end()
        while end < len(expr) and depth:
            depth += {"(": 1, ")": -1}.get(expr[end], 0)
            end += 1
        spans.append((m.start(), end))
        found.append({label.strip() for label in m.group(1).split(",") if label.strip()})
    return found


def instance_row_clashes(dashboard):
    """The Overview's Instances table joins its columns on __row__, so a column
    query may return only one series per row: an outer aggregation that keeps
    labels beyond the row labels (le aside) leaves one value standing for many."""
    table = dashboard["spec"]["elements"].get("__instances")
    if not table:
        return []
    clashes = []
    for query in table["spec"]["data"]["spec"]["queries"]:
        m = ROW_JOIN.match(query["spec"]["query"]["spec"]["expr"])
        if not m:
            continue
        rows = set(re.findall(r'"([^"]+)"', m.group(2)))
        for labels in outer_by_labels(m.group(1)):
            extra = labels - rows - {"le"}
            if extra:
                clashes.append(f"{query['spec'].get('refId')} keeps {', '.join(sorted(extra))}")
    return clashes


def slug(s):
    """scripts/gen-board-pages.py slug(): the alert pages' file names."""
    return re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")


def main():
    fail = 0
    docs = json.loads(_jsonnet.evaluate_snippet("t", "(import 'libs/common-lib/alert/runbook.libsonnet').docsBase", jpathdir=[ROOT]))
    for p in PACKS:
        # the board, and every alerting rule's name + runbook_url
        snippet = (f"local l = (import 'g.libsonnet').libs.{p}.new({{}}); local rb = import 'libs/common-lib/alert/runbook.libsonnet';"
                   " { dashboard: l.grafana.dashboard.toResource(),"
                   "   runbooks: [[r.alert, rb.ann(r, 'runbook_url')] for g in (if std.objectHas(l, 'prometheus') then l.prometheus.alerts else [])"
                   "              for r in g.rules if std.objectHas(r, 'alert')],"
                   "   exprs: [r.expr for k in ['alerts', 'rules'] if std.objectHas(l, 'prometheus') && std.objectHas(l.prometheus, k)"
                   "           for g in l.prometheus[k] for r in g.rules],"
                   "   clash: local gs = [g for g in std.get(l.grafana, 'groups', []) if std.objectHas(g, 'elements')];"
                   "          local keys = std.flattenArrays([std.objectFields(g.elements) for g in gs]);"
                   "          [k for k in std.set(keys) if std.length(std.set([std.manifestJsonMinified(g.elements[k]) for g in gs if std.objectHas(g.elements, k)])) > 1] }")
        try:
            out = json.loads(_jsonnet.evaluate_snippet("t", snippet, jpathdir=[ROOT]))
            d = out["dashboard"]
            # every alert links a runbook: a written one, or its page on the docs site
            # (scripts/gen-board-pages.py writes runbooks/<slug>.md for each name)
            missing = sorted({n for n, u in out["runbooks"] if not u})
            assert not missing, "alerts without a runbook_url: " + ", ".join(missing[:5])
            stray = sorted({u for n, u in out["runbooks"] if u.startswith(docs) and u != f"{docs}runbooks/{slug(n)}/"})
            assert not stray, "runbook_url off the alert's docs page: " + ", ".join(stray[:3])
            # `{, x="y"}` is a parse error, and nothing here runs a rule through promtool
            commas = [e for e in out["exprs"] if re.search(r"\{\s*,", e)]
            assert not commas, "a rule with a comma after an empty selector: " + commas[0][:80]
            # the groups' elements merge into one map: a name two groups use for
            # different panels keeps only one of them, and the other tab shows it
            if p in KNOWN_ELEMENT_CLASHES:
                assert out["clash"], "element names are unique now; drop it from KNOWN_ELEMENT_CLASHES"
            else:
                assert not out["clash"], "element names used by two groups for different panels: " + ", ".join(out["clash"][:5])
            assert d["kind"] == "Dashboard"
            assert d["spec"]["elements"], "no elements"
            clashes = instance_row_clashes(d)
            if p in KNOWN_ROW_CLASHES:
                assert clashes, "Instances rows are unique now; drop it from KNOWN_ROW_CLASHES"
            else:
                assert not clashes, "Instances rows not unique: " + "; ".join(clashes)
            known = (" (known Instances row clash)" if clashes else "") + (" (known element name clash)" if out["clash"] else "")
            print(f"  OK   {p}: {len(d['spec']['elements'])} elements{known}")
        except Exception as exc:  # noqa: BLE001
            fail += 1
            print(f"  FAIL {p}: {str(exc).splitlines()[0]}")
    print(f"\n{len(PACKS) - fail}/{len(PACKS)} packs OK")
    if fail:
        sys.exit(1)


if __name__ == "__main__":
    main()
