#!/usr/bin/env python3
"""The Sentry datasource (grafana-sentry-datasource): query builders, variable
helpers and the g.libs.sentry board.

A Sentry query is one flat object whose fields depend on its queryType, and the
plugin ignores a field it does not know: a misspelt `eventStatsYAxis` renders,
validates against the dashboard schema (DataQuery.spec is free-form) and leaves
the panel plotting the default aggregate. So this test holds the builders to the
plugin's own query model, field by field, and checks what the board sends.

The plugin's model: grafana/sentry-datasource src/types.ts (SentryQuery,
SentryVariableQuery) and pkg/query/model.go.

Run:  python3 tests/test_sentry.py
"""
import json
import os
import sys

import _jsonnet

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLUGIN = "grafana-sentry-datasource"

QUERY_TYPES = ["issues", "events", "spans", "eventsStats", "spansStats", "metrics", "statsV2"]
# every field of the plugin's SentryQuery, and the JSON type it takes
PLUGIN_FIELDS = {
    "queryType": "string", "projectIds": "array", "environments": "array",
    "issuesQuery": "string", "issuesSort": "string", "issuesLimit": "integer",
    "eventsQuery": "string", "eventsFields": "array", "eventsSort": "string",
    "eventsSortDirection": "string", "eventsLimit": "integer",
    "eventsStatsQuery": "string", "eventsStatsYAxis": "array", "eventsStatsGroups": "array",
    "eventsStatsSort": "string", "eventsStatsLimit": "integer",
    "metricsField": "string", "metricsQuery": "string", "metricsGroupBy": "string",
    "metricsSort": "string", "metricsOrder": "string", "metricsLimit": "integer",
    "statsCategory": "array", "statsFields": "array", "statsGroupBy": "array",
    "statsInterval": "string", "statsOutcome": "array", "statsReason": "array",
}
SAMPLE = {"string": "x", "array": ["x"], "integer": 7}

FAILS = []


def ev(snippet):
    return json.loads(_jsonnet.evaluate_snippet("t", "local g = import 'g.libsonnet'; " + snippet, jpathdir=[ROOT]))


def check(name, cond, detail=""):
    print("  %s %s%s" % ("OK  " if cond else "FAIL", name, "" if cond else ": " + detail))
    if not cond:
        FAILS.append(name)


def data_query(panel_query):
    return panel_query["spec"]["query"]


def test_setters():
    """Every plugin field has a setter that writes exactly that field, and nothing else does."""
    setters = ev("std.objectFields(g.query.sentry)")
    expected = sorted("with" + f[0].upper() + f[1:] for f in PLUGIN_FIELDS)
    typed = sorted(s for s in setters if s not in ("withRefId", "withHidden", "withDatasource", "withDatasourceFromVariable")
                   and s.startswith("with"))
    check("a setter per plugin field", typed == expected,
          "missing %s, extra %s" % (sorted(set(expected) - set(typed)), sorted(set(typed) - set(expected))))
    for field, kind in PLUGIN_FIELDS.items():
        setter = "with" + field[0].upper() + field[1:]
        if setter not in setters:
            continue
        spec = ev("g.query.sentry.%s(%s)" % (setter, json.dumps(SAMPLE[kind])))["spec"]["query"]["spec"]
        if spec != {field: SAMPLE[kind]}:
            check(setter + " writes " + field, False, json.dumps(spec))
    check("each setter writes its own field", not [f for f in FAILS if " writes " in f])
    enums = ev("g.query.sentry['#withQueryType']['function'].args[0].enums")
    check("queryType enum = the plugin's query types", enums == QUERY_TYPES, json.dumps(enums))
    check("pluginId", ev("g.query.sentry.pluginId") == PLUGIN)


def test_constructors():
    """Each constructor makes a Sentry DataQuery of its type, scoped to every project."""
    cases = {
        "new": ("g.query.sentry.new('ds')", "issues"),
        "issues": ("g.query.sentry.issues('ds')", "issues"),
        "events": ("g.query.sentry.events('ds')", "events"),
        "spans": ("g.query.sentry.spans('ds')", "spans"),
        "eventsStats": ("g.query.sentry.eventsStats('ds')", "eventsStats"),
        "spansStats": ("g.query.sentry.spansStats('ds')", "spansStats"),
        "metrics": ("g.query.sentry.metrics('ds')", "metrics"),
        "statsV2": ("g.query.sentry.statsV2('ds')", "statsV2"),
    }
    for name, (snippet, qtype) in cases.items():
        q = ev(snippet)
        dq = data_query(q)
        problems = []
        if q["kind"] != "PanelQuery":
            problems.append("kind " + q["kind"])
        if (dq["kind"], dq["group"], dq["version"]) != ("DataQuery", PLUGIN, "v0"):
            problems.append("DataQuery %s/%s/%s" % (dq["kind"], dq["group"], dq["version"]))
        if dq["datasource"] != {"name": "ds"}:
            problems.append("datasource " + json.dumps(dq["datasource"]))
        if dq["spec"].get("queryType") != qtype:
            problems.append("queryType " + str(dq["spec"].get("queryType")))
        if dq["spec"].get("projectIds") != []:
            problems.append("projectIds " + json.dumps(dq["spec"].get("projectIds")))
        # statsV2 has no environments in the plugin's model
        if qtype == "statsV2":
            if "environments" in dq["spec"]:
                problems.append("statsV2 carries environments")
        elif dq["spec"].get("environments") != []:
            problems.append("environments " + json.dumps(dq["spec"].get("environments")))
        unknown = sorted(set(dq["spec"]) - set(PLUGIN_FIELDS))
        if unknown:
            problems.append("fields the plugin does not read: " + ", ".join(unknown))
        check("constructor " + name, not problems, "; ".join(problems))

    q = data_query(ev("g.query.sentry.eventsStats('ds', 'event.type:error', ['count()', 'p95()'], ['release'])"
                      " + g.query.sentry.withProjectIds(['$project']) + g.query.sentry.withEventsStatsLimit(5)"))["spec"]
    check("constructor arguments + setters compose",
          q == {"queryType": "eventsStats", "projectIds": ["$project"], "environments": [],
                "eventsStatsQuery": "event.type:error", "eventsStatsYAxis": ["count()", "p95()"],
                "eventsStatsGroups": ["release"], "eventsStatsLimit": 5}, json.dumps(q))
    q = ev("g.panel.table.new('t') + g.panel.table.withTargets([g.query.sentry.issues('ds'), g.query.sentry.events('ds')])")
    refs = [x["spec"]["refId"] for x in q["spec"]["data"]["spec"]["queries"]]
    check("refIds assigned in a panel", refs == ["A", "B"], json.dumps(refs))


def test_variables():
    """The variable helpers ask the Sentry datasource variable for projects / environments / teams."""
    cases = {
        "projects": ("g.variable.query.withSentryProjects()", {"type": "projects", "refId": "A"}),
        "team projects": ("g.variable.query.withSentryProjects('sre')", {"type": "projects", "teamSlug": "sre", "refId": "A"}),
        "environments": ("g.variable.query.withSentryEnvironments()", {"type": "environments", "projectIds": [], "refId": "A"}),
        "environments of projects": ("g.variable.query.withSentryEnvironments(['1', '2'])", {"type": "environments", "projectIds": ["1", "2"], "refId": "A"}),
        "teams": ("g.variable.query.withSentryTeams('sentry')", {"type": "teams", "refId": "A"}),
    }
    for name, (snippet, spec) in cases.items():
        v = ev("g.variable.query.new('v') + " + snippet)
        dq = v["spec"]["query"]
        ds = "${sentry}" if "'sentry'" in snippet else "${sentry_datasource}"
        ok = (v["kind"] == "QueryVariable" and dq["group"] == PLUGIN and dq["kind"] == "DataQuery"
              and dq["datasource"] == {"name": ds} and dq["spec"] == spec)
        check("variable " + name, ok, json.dumps(dq))


def board(config):
    return ev("g.libs.sentry.new(%s).grafana.dashboard.toResource()" % json.dumps(config))


def board_queries(spec):
    for name, el in spec["elements"].items():
        for q in el["spec"]["data"]["spec"]["queries"]:
            yield name, data_query(q)


def test_board():
    """The g.libs.sentry board: its variables, rows, and what every query sends."""
    spec = board({})["spec"]
    names = [v["spec"]["name"] for v in spec["variables"]]
    check("board variables", names == ["sentry_datasource", "project", "environment"], json.dumps(names))
    dsvar = spec["variables"][0]
    check("Sentry datasource variable", dsvar["kind"] == "DatasourceVariable" and dsvar["spec"]["pluginId"] == PLUGIN,
          json.dumps(dsvar))
    rows = [r["spec"]["title"] for r in spec["layout"]["spec"]["rows"]]
    check("board rows", rows == ["Errors", "Issues", "Events", "Performance", "Release health", "Usage"], json.dumps(rows))
    problems = []
    types = set()
    for name, dq in board_queries(spec):
        types.add(dq["spec"]["queryType"])
        if dq["group"] != PLUGIN or dq["datasource"] != {"name": "${sentry_datasource}"}:
            problems.append(name + " not on ${sentry_datasource}")
        if dq["spec"].get("projectIds") != ["$project"]:
            problems.append(name + " projectIds " + json.dumps(dq["spec"].get("projectIds")))
        want_env = None if dq["spec"]["queryType"] == "statsV2" else ["$environment"]
        if dq["spec"].get("environments") != want_env:
            problems.append(name + " environments " + json.dumps(dq["spec"].get("environments")))
        unknown = sorted(set(dq["spec"]) - set(PLUGIN_FIELDS))
        if unknown:
            problems.append(name + " sends " + ", ".join(unknown))
        # an events sort has to be one of the requested columns, or Sentry rejects the query
        if "eventsSort" in dq["spec"] and dq["spec"]["eventsSort"] not in dq["spec"].get("eventsFields", []):
            problems.append(name + " sorts on a column it does not request")
    check("every board query is a scoped Sentry query", not problems, "; ".join(problems[:4]))
    check("board covers issues, events, stats, metrics and usage",
          types == {"issues", "events", "eventsStats", "metrics", "statsV2"}, json.dumps(sorted(types)))
    # the plugin fills $project into a variable query unsplit ('{1,2}' matches no
    # project), so the environment variable must not depend on a multi-value one
    env = spec["variables"][2]["spec"]["query"]["spec"]
    check("environment variable lists every project's environments", env.get("projectIds") == [], json.dumps(env))
    spec = board({"projectIds": ["42", "43"]})["spec"]
    env = [v for v in spec["variables"] if v["spec"]["name"] == "environment"][0]["spec"]["query"]["spec"]
    check("environment variable follows fixed projects", env.get("projectIds") == ["42", "43"], json.dumps(env))

    # fixed scope: no project / environment variables, and the optional rows go
    spec = board({"projectIds": ["42"], "environments": [], "performance": False,
                  "releaseHealth": False, "usage": False})["spec"]
    names = [v["spec"]["name"] for v in spec["variables"]]
    check("fixed scope declares no project/environment variable", names == ["sentry_datasource"], json.dumps(names))
    rows = [r["spec"]["title"] for r in spec["layout"]["spec"]["rows"]]
    check("optional rows off", rows == ["Errors", "Issues", "Events"], json.dumps(rows))
    check("elements follow the rows", sorted(spec["elements"]) == ["errors", "errorsByGroup", "issues", "latestErrors"],
          json.dumps(sorted(spec["elements"])))
    scopes = {json.dumps([dq["spec"].get("projectIds"), dq["spec"].get("environments")]) for _, dq in board_queries(spec)}
    check("fixed scope reaches every query", scopes == {json.dumps([["42"], []])}, ", ".join(sorted(scopes)))

    mixin = ev("std.objectFields(g.libs.sentry.new({}).asMonitoringMixin().grafanaDashboards)")
    check("monitoring mixin", mixin == ["observ-viz-sentry.json"], json.dumps(mixin))


def main():
    for t in (test_setters, test_constructors, test_variables, test_board):
        print(t.__doc__.splitlines()[0] if t.__doc__ else t.__name__)
        t()
    print("\n%s" % ("all Sentry checks passed" if not FAILS else "%d Sentry check(s) failed" % len(FAILS)))
    if FAILS:
        sys.exit(1)


if __name__ == "__main__":
    main()
