// System overview helpers (hand-written): the status of a component from its
// firing alerts and the health of its targets, as one number a stat tile maps
// to a colour. Pure Jsonnet, no std.get / std.member (C++ binding).
//
// Status values, worst wins:
//    3  down      it reports, but every target is unhealthy
//    2  broken    a critical or high alert fires
//    1  degraded  a warning fires, or some of its targets are unhealthy
//    0  ok        healthy, nothing firing
//   -1  no data   nothing reports for the component
local get(o, k, d) = if std.objectHas(o, k) then o[k] else d;
local comma(scope) = if scope == '' then '' else ', ' + scope;

{
  get:: get,

  // a link to another board that carries the time range, the data source and
  // the cluster; `tab` opens one of its tabs (the slug of the tab's title)
  boardUrl(uid, clusterLabel=null, tab='', params='')::
    '/d/' + uid + '?${__url_time_range}&${datasource:queryparam}'
    + (if clusterLabel != null then '&${' + clusterLabel + ':queryparam}' else '')
    + (if params != '' then '&' + params else '')
    + (if tab != '' then '&dtab=' + tab else ''),

  // the colour of "no data": a grey that stays readable as a tile background
  noDataColor:: '#6e7079',

  statusMappings:: [{
    type: 'value',
    options: {
      '-1': { text: 'no data', color: $.noDataColor, index: 0 },
      '0': { text: 'ok', color: 'green', index: 1 },
      '1': { text: 'degraded', color: 'yellow', index: 2 },
      '2': { text: 'broken', color: 'red', index: 3 },
      '3': { text: 'down', color: 'dark-red', index: 4 },
    },
  }],
  statusSteps:: [
    { color: $.noDataColor, value: null },
    { color: 'green', value: 0 },
    { color: 'yellow', value: 1 },
    { color: 'red', value: 2 },
    { color: 'dark-red', value: 3 },
  ],

  // The firing alerts of a component: `alerts` is a list of matcher strings,
  // each one ALERTS selector, OR-ed (e.g. 'alertname=~"Mimir.*"' and
  // 'namespace="infra-mimir", alertname=~"Kube.*"'). `scope` is a matcher
  // every selector gets too (e.g. 'cluster=~"${cluster:regex}|"': alerts that
  // carry no cluster label count for every cluster).
  alertsExpr(alerts, severity, scope='')::
    std.join(' or ', [
      'ALERTS{alertstate="firing", severity%s, %s%s}' % [severity, a, comma(scope)]
      for a in alerts
    ]),

  // The scope a component's alerts get: the board's (its cluster), unless the
  // component lives outside the board's cluster (clusterScoped: false), as a
  // site's own part on a cluster's board, whose health and alerts name theirs.
  scopeOf(c, scope=''):: if get(c, 'clusterScoped', true) then scope else '',

  // The alerts of every component of a severity, OR-ed, each in its scope.
  allAlertsExpr(components, severity, scope='')::
    std.join(' or ', [
      $.alertsExpr(get(c, 'alerts', []), severity, $.scopeOf(c, scope))
      for c in components
      if std.length(get(c, 'alerts', [])) > 0
    ]),

  // The terms of a status, from the worst down, each with its name:
  // [[expression, name], ...]. `health`: an expression with one sample per
  // target, 1 healthy and 0 not (default up{...}); '' for a component nothing
  // measures yet, which reads "no data" unless one of its alerts fires. With no
  // alerts the alert terms drop out.
  statusTerms(alerts, health, scope='')::
    local hasAlerts = std.length(alerts) > 0;
    local hasHealth = health != null && health != '';
    // a comparison keeps the sample's own value (0), so add the status to it
    (if hasHealth then [['((max(%s) == 0) + 3)' % health, 'down']] else [])
    + (if hasAlerts then [
         ['(2 * max(%s))' % $.alertsExpr(alerts, '=~"critical|high"', scope), 'broken'],
         ['(1 * max(%s))' % $.alertsExpr(alerts, '="warning"', scope), 'degraded'],
       ] else [])
    + (if hasHealth then [
         ['((min(%s) == 0) + 1)' % health, 'degraded'],
         ['(0 * max(%s))' % health, 'ok'],
       ] else [])
    + [['vector(-1)', 'no data']],

  // The status as one number: the terms OR-ed, so the first one that answers
  // wins.
  statusExpr(alerts, health, scope='')::
    std.join('\nor\n', [t[0] for t in $.statusTerms(alerts, health, scope)]),

  // The colour of each status as a CSS colour (Grafana's dark red, red,
  // yellow and green): the node graph takes a node's colour as it is, without
  // the field config a stat panel maps a value through.
  statusColors:: { down: '#C4162A', broken: '#F2495C', degraded: '#FADE2A', ok: '#73BF69', 'no data': $.noDataColor },

  // The same status with its name in the label `nameLabel` (down, broken,
  // degraded, ok, no data) and its colour in `colorLabel`. The terms are OR-ed
  // `on ()`: their labels differ, and the first one that answers still wins.
  statusNamedExpr(alerts, health, scope='', nameLabel='status', colorLabel='color')::
    std.join('\nor on ()\n', [
      'label_replace(label_replace(%s, "%s", "%s", "", ""), "%s", "%s", "", "")' % [t[0], nameLabel, t[1], colorLabel, $.statusColors[t[1]]]
      for t in $.statusTerms(alerts, health, scope)
    ]),

  // Every component's status as one vector with a `component` label, to count
  // them: 'count((%s) >= 2) or vector(0)'.
  statusesExpr(components, scope='')::
    std.join('\nor\n', [
      'label_replace(%s, "component", "%s", "", "")' % [$.statusExpr(get(c, 'alerts', []), get(c, 'health', ''), $.scopeOf(c, scope)), c.title]
      for c in components
    ]),

  // A PromQL string for a label_replace replacement: quoted and escaped, and
  // `$` doubled, as the replacement reads $1 as a capture group.
  promString(s):: std.escapeStringJson(std.strReplace(s, '$', '$$')),

  // `expr` with the labels of `labels` ({ name: value }) added.
  withLabels(expr, labels)::
    std.foldl(function(e, k) 'label_replace(%s, "%s", %s, "", "")' % [e, k, $.promString(labels[k])], std.objectFields(labels), expr),

  // The dependencies of the components as [[from, to], ...]: `dependsOn` lists
  // the keys of the components a component needs. A key that names no
  // component is an error.
  edges(components)::
    local keys = [c.key for c in components];
    local edges = std.flattenArrays([[[c.key, d] for d in get(c, 'dependsOn', [])] for c in components]);
    local unknown = [e for e in edges if std.count(keys, e[1]) == 0];
    assert std.length(unknown) == 0 : 'system-overview-lib: dependsOn names no component: ' + std.join(', ', [e[0] + ' -> ' + e[1] for e in unknown]);
    edges,

  // The map's nodes for the node graph, which reads its fields by their names
  // (a transformation's rename only changes how a field is shown): a sample
  // per component with its status named in the label mainstat, the text in the
  // node, and its colour in color (statusNamedExpr), and the labels id (the
  // key), title, subtitle (`group`), and the board a click opens: link (a
  // uid), tab (a tab slug) and params (URL parameters). A component without a
  // board of its own opens `fallbackUid` on `fallbackTab`.
  nodesExpr(components, scope='', fallbackUid='', fallbackTab='alerts')::
    std.join('\nor\n', [
      $.withLabels($.statusNamedExpr(get(c, 'alerts', []), get(c, 'health', ''), $.scopeOf(c, scope), 'mainstat'), {
        id: c.key,
        title: c.title,
        subtitle: get(c, 'group', ''),
        link: get(c, 'link', fallbackUid),
        tab: if std.objectHas(c, 'link') then get(c, 'linkTab', '') else fallbackTab,
        params: if std.objectHas(c, 'link') then get(c, 'linkParams', '') else '',
      })
      for c in components
    ]),

  // How many nodes the map stacks in its tallest column. The node graph's
  // layered layout puts a component one column left of the furthest one it
  // depends on (the ones that depend on nothing line up on the right) and
  // routes the arrows between the nodes. It draws at its natural size, so the
  // panel's height follows.
  mapRows(components)::
    local keys = [c.key for c in components];
    local edges = $.edges(components);
    local n = std.length(keys);
    // a component's column, counted from the right
    local col = std.foldl(
      function(cols, i) { [k]: std.foldl(function(m, e) if e[0] == k then std.max(m, cols[e[1]] + 1) else m, edges, 0) for k in keys },
      std.range(1, n),
      { [k]: 0 for k in keys }
    );
    local depth = std.foldl(function(m, k) std.max(m, col[k]), keys, 0);
    std.foldl(function(m, j) std.max(m, std.length([k for k in keys if col[k] == j])), std.range(0, depth), 0),

  // The map's edges: a sample per dependency, from the component that depends
  // (source) to the one it needs (target), with the label id.
  edgesExpr(components)::
    std.join('\nor\n', [
      $.withLabels('vector(1)', { id: e[0] + '->' + e[1], source: e[0], target: e[1] })
      for e in $.edges(components)
    ]),

  // The component's firing alerts as rows with a `component` label
  // (label_replace adds the component's title): 2 critical or high, 1 the rest.
  componentAlerts(c, scope='')::
    local alerts = get(c, 'alerts', []);
    local severe(op) = $.alertsExpr(alerts, op + '"critical|high"', scope);
    if std.length(alerts) == 0 then null
    else 'label_replace(2 * (%s) or (%s), "component", "%s", "", "")' % [severe('=~'), severe('!~'), c.title],

  // The same rows, the value the seconds each alert has been active.
  componentAlertAges(c, scope='')::
    local alerts = get(c, 'alerts', []);
    local age(a) =
      '(time() - (ALERTS_FOR_STATE{%(a)s%(s)s} and ignoring (alertstate) ALERTS{alertstate="firing", %(a)s%(s)s}))' % { a: a, s: comma(scope) };
    if std.length(alerts) == 0 then null
    else 'label_replace(%s, "component", "%s", "", "")' % [std.join(' or ', [age(a) for a in alerts]), c.title],
}
