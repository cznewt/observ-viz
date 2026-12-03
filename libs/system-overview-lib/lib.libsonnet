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

  // `health`: an expression with one sample per target, 1 healthy and 0 not
  // (default up{...}). With no alerts the alert terms drop out. The terms go
  // from the worst status down, so the first one that answers wins.
  statusExpr(alerts, health, scope='')::
    local hasAlerts = std.length(alerts) > 0;
    std.join('\nor\n', (
      // a comparison keeps the sample's own value (0), so add the status to it
      ['((max(%s) == 0) + 3)' % health]
      + (if hasAlerts then [
           '(2 * max(%s))' % $.alertsExpr(alerts, '=~"critical|high"', scope),
           '(1 * max(%s))' % $.alertsExpr(alerts, '="warning"', scope),
         ] else [])
      + [
        '((min(%s) == 0) + 1)' % health,
        '(0 * max(%s))' % health,
        'vector(-1)',
      ]
    )),

  // Every component's status as one vector with a `component` label, to count
  // them: 'count((%s) >= 2) or vector(0)'.
  statusesExpr(components, scope='')::
    std.join('\nor\n', [
      'label_replace(%s, "component", "%s", "", "")' % [$.statusExpr(get(c, 'alerts', []), c.health, scope), c.title]
      for c in components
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
