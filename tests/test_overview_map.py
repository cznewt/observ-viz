#!/usr/bin/env python3
"""The system overview's map (libs/system-overview-lib): a node graph of the
components and what each depends on.

- components that name what they depend on (`dependsOn`) get a Map row under
  the summary: a nodes query with a node per component, an edges query with an
  arrow per dependency, the fields the node graph reads, and a link per node;
- a board without dependencies has no map, and `map` forces it either way;
- a dependency that names no component is an error;
- a component without `health` reads "no data" unless an alert of it fires,
  and one with `health` keeps the status expression it had before the map;
- the Kubernetes preset draws its control plane, and a site's
  extraComponents / extraDependsOn add nodes and arrows;
- the Monitoring preset draws what its components need; with podScoped each
  component's health and Kubernetes alerts keep to its pods, and with
  stackNamespaceFrom its namespaces are a variable's;
- the boards are schema-valid (v2beta1).
"""
import json
import os
import re
import sys

import _jsonnet

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_schema import VALIDATOR  # noqa: E402

COMPONENTS = """[
  { key: 'hosts', title: 'Hosts', group: 'Bare metal', health: 'up{job="node"}', link: 'node-board', linkTab: 'nodes' },
  { key: 'store', title: 'Store', health: 'up{job="store"}', alerts: ['alertname=~"Store.*"'], dependsOn: ['hosts'] },
  { key: 'app', title: 'App', dependsOn: ['store', 'hosts'] },
]"""


def ev(expr):
    return json.loads(_jsonnet.evaluate_snippet("t", "local g=import 'g.libsonnet'; " + expr, jpathdir=[ROOT]))


def system(extra="", components=COMPONENTS):
    return ev("g.libs.overview.system.new({ uid: 'test-map', dashboardTitle: 'Test map', clusterLabel: null, components: %s %s }).grafana.dashboard.toResource().spec" % (components, extra))


def status_rows(spec):
    return [r["spec"]["title"] for r in spec["layout"]["spec"]["tabs"][0]["spec"]["layout"]["spec"]["rows"]]


def queries(panel):
    return {q["spec"]["refId"]: q["spec"]["query"]["spec"] for q in panel["spec"]["data"]["spec"]["queries"]}


FAILS = []


def check(cond, what):
    print("  %s  %s" % ("OK  " if cond else "FAIL", what))
    if not cond:
        FAILS.append(what)


def schema_ok(name, spec):
    errs = [e for e in VALIDATOR.iter_errors(spec) if e.validator != "required"]
    for e in errs[:4]:
        print("      %s: %s" % ("/".join(str(x) for x in e.absolute_path), str(e.message)[:100]))
    check(not errs, "%s is schema-valid" % name)


def main():
    print("== a system with dependencies")
    spec = system()
    m = spec["elements"].get("map")
    check(m is not None, "the board has a map element")
    check(m["spec"]["vizConfig"]["group"] == "nodeGraph", "the map is a node graph")
    check(status_rows(spec)[:3] == ["Summary", "Map", "Components"], "the Map row sits between Summary and Components")
    qs = queries(m)
    check(sorted(qs) == ["edges", "nodes"], "two queries, refIds nodes and edges")
    check(all(q.get("instant") and q.get("format") == "table" for q in qs.values()), "both instant, as tables")
    nodes, edges = qs["nodes"]["expr"], qs["edges"]["expr"]
    for key in ("hosts", "store", "app"):
        check('"id", "%s"' % key in nodes, "a node with id %s" % key)
    check('"subtitle", "Bare metal"' in nodes, "a component's group is its node's subtitle")
    check('"link", "node-board"' in nodes and '"tab", "nodes"' in nodes, "a node opens its component's board on its tab")
    check('"link", "test-map"' in nodes and '"tab", "alerts"' in nodes, "a component without a board opens this board's Alerts tab")
    check('"mainstat", "no data"' in nodes and '"color", "#6e7079"' in nodes, "the status is named in mainstat and coloured in color")
    for edge in ("store->hosts", "app->store", "app->hosts"):
        check('"id", "%s"' % edge in edges, "an edge %s" % edge)
    check(edges.count("vector(1)") == 3, "one sample per dependency")
    org = m["spec"]["data"]["spec"]["transformations"][0]["spec"]["options"]
    check(org["excludeByName"].get("Value #nodes") and org["excludeByName"].get("Value #edges"), "the numbers are dropped")
    check(org["renameByName"].get("title") == "Component" and org["renameByName"].get("mainstat") == "Status", "the fields show readable names")
    ov = m["spec"]["vizConfig"]["spec"]["fieldConfig"]["overrides"][0]
    link = ov["properties"][0]["value"][0]
    check(ov["matcher"]["options"] == "Component", "the link sits on the title field, by its shown name")
    check(link["url"].startswith("/d/${__data.fields.link}?") and link["url"].endswith("dtab=${__data.fields.tab}"), "the link opens the node's board and tab")
    check(link.get("targetBlank") is False, "the link opens in the same tab")
    check(m["spec"]["vizConfig"]["spec"]["options"].get("layoutAlgorithm") == "layered", "a layered layout")
    schema_ok("the system board", spec)

    print("== the map's height")
    rows = ev("g.libs.overview.system.lib.mapRows(%s)" % COMPONENTS)
    check(rows == 1, "app, store, hosts each in a column of its own: 1 row (got %s)" % rows)
    items = spec["layout"]["spec"]["tabs"][0]["spec"]["layout"]["spec"]["rows"][1]["spec"]["layout"]["spec"]["items"]
    check(items[0]["spec"]["height"] == 11, "1 row, and one for the staggered columns: an 11-unit panel (got %s)" % items[0]["spec"]["height"])
    check(system(", mapHeight: 30")["layout"]["spec"]["tabs"][0]["spec"]["layout"]["spec"]["rows"][1]["spec"]["layout"]["spec"]["items"][0]["spec"]["height"] == 30, "mapHeight sets it")

    print("== no dependencies, or map forced")
    plain = system(components="[{ key: 'a', title: 'A', health: 'up' }]")
    check("map" not in plain["elements"] and "Map" not in status_rows(plain), "no dependencies: no map")
    check("map" not in system(", map: false")["elements"], "map: false drops it")
    forced = system(", map: true", components="[{ key: 'a', title: 'A', health: 'up' }]")
    check(sorted(queries(forced["elements"]["map"])) == ["nodes"], "map: true without dependencies: the nodes query only")

    print("== a dependency on nothing")
    try:
        system(components="[{ key: 'a', title: 'A', dependsOn: ['nope'] }]")
        check(False, "dependsOn: ['nope'] fails")
    except RuntimeError as exc:
        check("dependsOn names no component: a -> nope" in str(exc), "dependsOn: ['nope'] fails and names it")

    print("== the status")
    lib = "g.libs.overview.system.lib"
    check(ev("%s.statusExpr([], '')" % lib) == "vector(-1)", "no health, no alerts: no data")
    check(ev("%s.statusExpr(['alertname=\"X\"'], '')" % lib).split("\nor\n") == [
        '(2 * max(ALERTS{alertstate="firing", severity=~"critical|high", alertname="X"}))',
        '(1 * max(ALERTS{alertstate="firing", severity="warning", alertname="X"}))',
        "vector(-1)",
    ], "no health: broken or degraded from its alerts, else no data")
    check(ev("%s.statusExpr(['alertname=\"X\"'], 'up')" % lib).split("\nor\n") == [
        "((max(up) == 0) + 3)",
        '(2 * max(ALERTS{alertstate="firing", severity=~"critical|high", alertname="X"}))',
        '(1 * max(ALERTS{alertstate="firing", severity="warning", alertname="X"}))',
        "((min(up) == 0) + 1)",
        "(0 * max(up))",
        "vector(-1)",
    ], "with health: the status expression as before")
    named = ev("%s.statusNamedExpr([], 'up')" % lib)
    check(named.count("\nor on ()\n") == 3 and '"status", "down"' in named and '"color", "#73BF69"' in named, "the named status ORs on () and names each term")
    check(ev("%s.withLabels('vector(1)', { title: 'A \"b\" $1' })" % lib) == 'label_replace(vector(1), "title", "A \\"b\\" $$1", "", "")', "label values are quoted, with $ doubled")

    print("== the Kubernetes preset")
    k8s = ev("g.libs.overview.kubernetes.new({}).grafana.dashboard.toResource().spec")
    kq = queries(k8s["elements"]["map"])
    check(kq["edges"]["expr"].count("vector(1)") == 6, "six arrows in the control plane")
    check('"id", "apiserver->etcd"' in kq["edges"]["expr"], "the API server depends on etcd")
    site = ev("""g.libs.overview.kubernetes.new({
      extraComponents: [{ key: 'hypervisors', title: 'Hypervisors', health: 'up{job="node"}' }],
      extraDependsOn: { kubelet: ['hypervisors'] },
    }).grafana.dashboard.toResource().spec""")
    sq = queries(site["elements"]["map"])
    check('"id", "hypervisors"' in sq["nodes"]["expr"] and "tile_hypervisors" in site["elements"], "an extra component is a node and a tile")
    check('"id", "kubelet->hypervisors"' in sq["edges"]["expr"] and '"id", "kubelet->apiserver"' in sq["edges"]["expr"], "extraDependsOn adds to the preset's arrows")
    check("map" not in ev("g.libs.overview.kubernetes.new({ map: false }).grafana.dashboard.toResource().spec")["elements"], "map: false drops the preset's map")
    schema_ok("the Kubernetes board with site parts", site)

    print("== the Monitoring preset")
    mon = ev("g.libs.overview.monitoring.new({}).grafana.dashboard.toResource().spec")
    mq = queries(mon["elements"]["map"])
    arrows = sorted(re.findall(r'"id", "([a-z_]+->[a-z_]+)"', mq["edges"]["expr"]))
    check(arrows == ["alerting->mimir", "alloy->loki", "alloy->mimir", "alloy->tempo", "grafana->loki", "grafana->mimir", "grafana->tempo",
                     "monitor_tools->alerting", "monitor_tools->grafana"], "Alloy and Grafana need the stores, the alerting Mimir, monitor-tools Grafana and the ruler")
    check(any('namespace="infra-mimir"}' in q["expr"] for q in queries(mon["elements"]["tile_mimir"]).values()) and "stack_namespace" not in json.dumps(mon),
          "by default the namespaces are the preset's, without the variable, and the health is the namespace's")
    scoped = ev("""g.libs.overview.monitoring.new({ podScoped: true, stackNamespaceFrom: 'up{job=~".+/distributor"}',
      pods: { alloy: 'telemetry-stack-alloy' } }).grafana.dashboard.toResource().spec""")
    text = json.dumps(scoped)
    tile = queries(scoped["elements"]["tile_mimir"])
    check(any('up{cluster=~"$cluster", namespace="$stack_namespace", pod=~".*(mimir).*"}' in q["expr"] for q in tile.values()),
          "podScoped and stackNamespaceFrom: Mimir's health is its pods' in the stack's namespace")
    check('pod=~\\".*(telemetry-stack-alloy).*\\"' in text, "pods overrides a component's pod-name regex")
    check(all('%s=~\\".*(mimir).*\\"' % label in text for label in ("pod", "deployment", "statefulset")), "the Kubernetes alerts keep to the component's pods and workloads")
    names = [v["spec"]["name"] for v in scoped["variables"]]
    check("stack_namespace" in names and names.index("stack_namespace") > names.index("cluster"), "the stack_namespace variable, after the cluster's")
    # a component's pods is a regex: the pod rows join the selected ones unescaped (${app:regex} would escape them)
    spelled = ev("""g.libs.overview.monitoring.new({ podScoped: true, pods: { loki: 'loki-(ingester|querier)' } }).grafana.dashboard.toResource().spec""")
    app = next(v["spec"] for v in spelled["variables"] if v["spec"]["name"] == "app")
    rows = json.dumps(spelled)
    check("loki-(ingester|querier)" in [o["value"] for o in app["options"]] and "${app:pipe}" in rows and "${app:regex}" not in rows,
          "pods takes a regex: the pod rows read the selected components' unescaped")
    check(any('pod=~".*(loki-(ingester|querier)).*"' in q["expr"] for q in queries(spelled["elements"]["tile_loki"]).values()),
          "and Loki's health keeps to the pods it spells out")
    schema_ok("the scoped Monitoring board", scoped)
    extra = ev("""g.libs.overview.monitoring.new({ extraComponents: [{ key: 'kafka', title: 'Kafka', health: 'up{job="kafka"}' }],
      extraDependsOn: { mimir: ['kafka'] } }).grafana.dashboard.toResource().spec""")
    eq = queries(extra["elements"]["map"])
    check('"id", "kafka"' in eq["nodes"]["expr"] and '"id", "mimir->kafka"' in eq["edges"]["expr"], "a site's part and its arrow from Mimir")
    check("map" not in ev("g.libs.overview.monitoring.new({ map: false }).grafana.dashboard.toResource().spec")["elements"], "map: false drops the preset's map")

    print("\n%d check(s) failed." % len(FAILS) if FAILS else "\nall map checks passed.")
    sys.exit(1 if FAILS else 0)


if __name__ == "__main__":
    main()
