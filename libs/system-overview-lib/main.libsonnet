// observ-viz system overview (hand-written).
// One board for a system made of components. The Status tab, from the top:
//   Summary     the firing alerts, the components down or broken, degraded and
//               silent: green at zero
//   Map         when components name what they depend on (`dependsOn`): a node
//               graph, a node per component in its tile's colour, an arrow to
//               each component it needs; a click opens the component's board
//   Components  a block per component: its status tile (from its firing alerts
//               and the health of its targets, see lib.libsonnet) and, under
//               it, what it takes in and puts out as small stats with
//               sparklines; the tile links to the component's own board
//   rows        rows a preset adds (the monitoring preset's Telemetry flow)
//   Status over time, then the pods of the selected components (podrows: Pods,
//               Resources, Logs)
// A preset's own tabs (`tabs`) follow Status; the Alerts tab, last, lists what
// fires, per component and since when.
//
// Usage:
//   g.libs.overview.system.new({ uid, dashboardTitle, components: [...] })
// A component:
//   key       element-name-safe id ('mimir')
//   title     tile title ('Mimir')
//   health    expression, one sample per target, 1 healthy / 0 not (up{...});
//             '' or left out: nothing measures it yet, "no data" unless an
//             alert of it fires
//   alerts    [matchers]: ALERTS selectors OR-ed, e.g. ['alertname=~"Mimir.*"']
//   consumes  [{ title, expr, unit, description? }]: what flows in
//   produces  [{ title, expr, unit, description? }]: what it puts out or holds
//   link      uid of the component's board (optional)
//   linkTab, linkParams  the tab of that board (slug) and URL parameters (optional)
//   pods      substring of its pod names for the pod rows (optional)
//   description  tile tooltip (optional)
//   dependsOn [keys] of the components it needs: the map's arrows (optional)
//   group     a word under its name on the map, e.g. the layer (optional)
//   clusterScoped  false for a part outside the board's cluster: the Cluster
//             variable leaves its alerts alone (its own name their cluster)
// The presets monitoring.libsonnet and kubernetes.libsonnet build the
// monitoring stack and the Kubernetes control plane from it.
local dashboard = (import 'gen/observ-viz-v2beta1/dashboard.libsonnet') + (import 'custom/dashboard.libsonnet');
local layout = import 'custom/layout.libsonnet';
local panel = import 'custom/panel.libsonnet';
local query = import 'custom/query.libsonnet';
local variable = import 'custom/variable.libsonnet';
local annotations = import 'libs/common-lib/annotations/main.libsonnet';
local podrows = import 'libs/common-lib/podrows.libsonnet';
local grid = import 'custom/util/grid.libsonnet';
local lib = import 'libs/system-overview-lib/lib.libsonnet';

local get = lib.get;

{
  lib:: lib,

  new(config={}):
    local cfg = {
      uid: 'observ-viz-system-overview',
      dashboardTitle: 'System overview',
      description: '',
      dashboardTags: ['overview', 'system-overview'],
      folderPath: (import 'libs/common-lib/folders.libsonnet').platform,
      datasource: '${datasource}',
      lokiDatasource: '${loki_datasource}',
      // the cluster variable: label, the metric its values come from, and the
      // value it opens on ('' = All). null clusterLabel = no variable.
      clusterLabel: 'cluster',
      clusterMetric: 'up',
      defaultCluster: '',
      // namespaces of the system's pods (regex), for the pod rows and restart
      // markers; '' = no pod rows
      podNamespaces: '',
      // component blocks per row
      columns: 4,
      components: [],
      // rows between the components and the status over time:
      // [{ title, elements: { name: panel }, items: [layout.grid.item(...)] }]
      rows: [],
      // links in the board header: [{ title, url }]
      links: [],
      // tabs between Status and Alerts:
      // [{ title, elements: { name: panel }, rows: [{ title, items: [layout.grid.item(...)], hideHeader? }] }]
      tabs: [],
      // board variables after the built-in ones (data sources, cluster, component)
      variables: [],
      // the Map row: null = when a component has `dependsOn`, true / false to
      // force it; its height in grid units, 0 = from the number of components
      map: null,
      mapHeight: 0,
    } + config;
    assert std.length(cfg.components) > 0 : 'system-overview-lib: config.components is required';

    local hasCluster = cfg.clusterLabel != null;
    local clusterSel = if hasCluster then '%s=~"$%s"' % [cfg.clusterLabel, cfg.clusterLabel] else '';
    // alerts without the cluster label count for every cluster
    local alertScope = if hasCluster then '%s=~"${%s:regex}|"' % [cfg.clusterLabel, cfg.clusterLabel] else '';
    local cs = cfg.components;
    local n = std.length(cs);
    local ds = cfg.datasource;

    local q(expr, legend, ref='A') = query.prometheus.new(ds, expr) + query.prometheus.withLegendFormat(legend) + query.withRefId(ref);
    // one sample at the end of the time range: tiles without a sparkline
    local now(expr, legend, ref='A') = q(expr, legend, ref) + query.prometheus.withInstant(true);
    local instant(expr, ref='A') = query.prometheus.new(ds, expr) + query.prometheus.withInstant(true) + query.prometheus.withFormat('table') + query.withRefId(ref);
    local lastValue = { calcs: ['lastNotNull'], fields: '', values: false };

    local linkTo(c) =
      if std.objectHas(c, 'link')
      then [{ title: c.title + ' board', url: lib.boardUrl(c.link, cfg.clusterLabel, get(c, 'linkTab', ''), get(c, 'linkParams', '')) }]
      else [];
    local alertsTab = [{ title: 'Alerts', url: lib.boardUrl(cfg.uid, cfg.clusterLabel, 'alerts') }];
    local status(c) = lib.statusExpr(get(c, 'alerts', []), get(c, 'health', ''), lib.scopeOf(c, alertScope));
    local statuses = lib.statusesExpr(cs, alertScope);
    local alertMatchers = std.flattenArrays([get(c, 'alerts', []) for c in cs]);

    // the summary: a count that is green at zero
    local count(title, expr, color, description, links=[]) =
      panel.base('stat', title)
      + panel.withDescription(description)
      + panel.withTargets([now(expr, title)])
      + panel.withThresholds([{ color: 'green', value: null }, { color: color, value: 1 }])
      + panel.withFieldConfigDefaults({ links: links, decimals: 0, color: { mode: 'thresholds' } })
      + panel.withOptions({ colorMode: 'background', graphMode: 'none', textMode: 'value', justifyMode: 'center', reduceOptions: lastValue });
    local firing(severity) =
      if std.length(alertMatchers) == 0 then 'vector(0)'
      else 'count(%s) or vector(0)' % lib.allAlertsExpr(cs, severity, alertScope);
    local componentsWith(cond) = 'count((%s) %s) or vector(0)' % [statuses, cond];
    local summary = {
      sum_critical: count('Critical / high alerts', firing('=~"critical|high"'), 'red', 'The critical and high alerts of the components firing now. Click through to the Alerts tab.', alertsTab),
      sum_warning: count('Warning alerts', firing('="warning"'), 'yellow', 'The warning alerts of the components firing now. Click through to the Alerts tab.', alertsTab),
      sum_down: count('Down or broken', componentsWith('>= 2'), 'red', 'Components that report but have every target unhealthy (down), or have a critical or high alert firing (broken).'),
      sum_degraded: count('Degraded', componentsWith('== 1'), 'yellow', 'Components with a warning firing or some of their targets unhealthy.'),
      sum_nodata: count('Without data', componentsWith('== -1'), lib.noDataColor, 'Components nothing reports for: not deployed here, or not scraped.'),
    };
    local summaryNames = ['sum_critical', 'sum_warning', 'sum_down', 'sum_degraded', 'sum_nodata'];

    local tile(c) =
      panel.base('stat', c.title)
      + panel.withDescription(get(c, 'description', c.title + '.') + ' Dark red: every target is down; red: a critical or high alert fires; yellow: a warning fires or some targets are down; grey: nothing reports.' + (if std.objectHas(c, 'link') then ' Click through to its board.' else ''))
      + panel.withTargets([now(status(c), c.title)])
      + panel.withMappings(lib.statusMappings)
      + panel.withThresholds(lib.statusSteps)
      + panel.withFieldConfigDefaults({ links: linkTo(c) })
      + panel.withOptions({ colorMode: 'background', graphMode: 'none', textMode: 'value', justifyMode: 'center', reduceOptions: lastValue });

    // what a component takes in (↓, blue) and puts out or holds (↑, purple):
    // one stat panel, one named value with a sparkline per figure
    local figurePanel(c, fs) =
      local ref(i) = 'F' + i;
      panel.base('stat', '')
      + panel.withDescription(std.join(' ', [
        (if fs[i].dir == 'in' then '↓ ' else '↑ ') + fs[i].f.title + ': ' + get(fs[i].f, 'description', (if fs[i].dir == 'in' then 'what ' + c.title + ' takes in.' else 'what ' + c.title + ' puts out or holds.'))
        for i in std.range(0, std.length(fs) - 1)
      ]))
      + panel.withTargets([
        q(fs[i].f.expr, (if fs[i].dir == 'in' then '↓ ' else '↑ ') + fs[i].f.title, ref(i))
        for i in std.range(0, std.length(fs) - 1)
      ])
      + panel.withFieldConfigDefaults({ links: linkTo(c), decimals: 1, noValue: '–', color: { mode: 'fixed', fixedColor: 'text' } })
      + panel.withOverrides([
        {
          matcher: { id: 'byFrameRefID', options: ref(i) },
          properties: [
            { id: 'unit', value: get(fs[i].f, 'unit', 'short') },
            { id: 'decimals', value: get(fs[i].f, 'decimals', 1) },
            { id: 'color', value: { mode: 'fixed', fixedColor: if fs[i].dir == 'in' then 'blue' else 'purple' } },
          ],
        }
        for i in std.range(0, std.length(fs) - 1)
      ])
      + panel.withOptions({ colorMode: 'value', graphMode: 'area', textMode: 'value_and_name', justifyMode: 'center', orientation: 'vertical', wideLayout: false, reduceOptions: lastValue });

    local figs(c) =
      [{ dir: 'in', f: f } for f in get(c, 'consumes', [])]
      + [{ dir: 'out', f: f } for f in get(c, 'produces', [])];

    local timeline =
      panel.base('state-timeline', 'Status over time')
      + panel.withDescription('The status of every component over the time range, as on its tile.')
      + panel.withTargets([q(status(cs[i]), cs[i].title, 'S' + i) for i in std.range(0, n - 1)])
      + panel.withMappings(lib.statusMappings)
      + panel.withThresholds(lib.statusSteps)
      + panel.withFieldConfigDefaults({ color: { mode: 'thresholds' }, custom: { fillOpacity: 80, lineWidth: 0 } })
      + panel.withOptions({ showValue: 'never', mergeValues: true, rowHeight: 0.8, legend: { showLegend: false } });

    // Alerts tab: what fires now per component, and since when
    local severityColors = { critical: 'red', high: 'red', warning: 'orange', info: 'blue' };
    local joinAlerts(f) =
      local es = std.filter(function(e) e != null, [f(c, lib.scopeOf(c, alertScope)) for c in cs]);
      if std.length(es) == 0 then 'vector(0) == 1' else std.join(' or ', es);
    local alertsCount =
      panel.base('stat', 'Firing')
      + panel.withDescription('Alerts of the system firing now, by severity.')
      + panel.withTargets([now(if std.length(alertMatchers) == 0 then 'vector(0) == 1' else 'count by (severity) (%s)' % lib.allAlertsExpr(cs, '!=""', alertScope), '{{severity}}')])
      + panel.withFieldConfigDefaults({ noValue: '0', color: { mode: 'fixed', fixedColor: 'green' } })
      + panel.withOverrides([
        { matcher: { id: 'byName', options: s }, properties: [{ id: 'color', value: { mode: 'fixed', fixedColor: severityColors[s] } }] }
        for s in std.objectFields(severityColors)
      ])
      + panel.withOptions({ colorMode: 'background', graphMode: 'none', textMode: 'value_and_name', reduceOptions: lastValue });
    local alertColumns = ['component', 'alertname', 'severity'] + (if hasCluster then [cfg.clusterLabel] else []) + ['namespace', 'pod', 'instance'];
    local column(name, props) = { matcher: { id: 'byName', options: name }, properties: props };
    local alertsTable =
      panel.base('table', 'Firing alerts')
      + panel.withDescription('Alerts firing now, with the component they belong to and how long each has been active. Alert opens its rule.')
      + panel.withTargets([instant('max by (%s) (%s)' % [std.join(', ', alertColumns), joinAlerts(lib.componentAlertAges)])])
      + panel.withTransformations([
        {
          id: 'organize',
          options: {
            excludeByName: { Time: true },
            indexByName: { [alertColumns[i]]: i for i in std.range(0, std.length(alertColumns) - 1) } + { Value: std.length(alertColumns) },
            renameByName: { component: 'Component', alertname: 'Alert', severity: 'Severity', namespace: 'Namespace', pod: 'Pod', instance: 'Instance', Value: 'Active for' }
                          + (if hasCluster then { [cfg.clusterLabel]: 'Cluster' } else {}),
          },
        },
        { id: 'sortBy', options: { sort: [{ field: 'Active for', desc: true }] } },
      ])
      + panel.withOverrides([
        column('Alert', [{ id: 'custom.width', value: 290 }, { id: 'links', value: [{ title: 'Alert rule ${__value.raw}', url: '/alerting/list?search=${__value.raw}' }] }]),
        column('Severity', [
          { id: 'custom.width', value: 90 },
          { id: 'custom.cellOptions', value: { type: 'color-text' } },
          { id: 'mappings', value: [{ type: 'value', options: { [s]: { color: severityColors[s] } for s in std.objectFields(severityColors) } }] },
        ]),
        column('Active for', [{ id: 'unit', value: 's' }, { id: 'decimals', value: 0 }, { id: 'custom.width', value: 110 }]),
      ]);
    local alertsHistory =
      panel.base('state-timeline', 'Alert history')
      + panel.withDescription('When each alert fired, per component: red while critical or high, orange otherwise.')
      + panel.withTargets([q('max by (component, alertname) (%s)' % joinAlerts(lib.componentAlerts), '{{component}} / {{alertname}}')])
      + panel.withMappings([{ type: 'value', options: { '1': { text: 'firing', color: 'orange', index: 0 }, '2': { text: 'firing, critical or high', color: 'red', index: 1 } } }])
      + panel.withFieldConfigDefaults({ custom: { fillOpacity: 80, lineWidth: 0 } })
      + panel.withOptions({ showValue: 'never', mergeValues: true, rowHeight: 0.8, legend: { showLegend: false } });

    // the map: a node per component in its tile's colour with its status
    // inside, an arrow from each component to every one it needs (dependsOn).
    // A click opens the component's board on its tab, or this board's Alerts
    // tab for a component without one. The node graph reads its fields by
    // name and applies no field config but links: the labels of the two
    // instant queries are its fields (nodesExpr / edgesExpr in lib.libsonnet).
    local mapEdges = lib.edges(cs);
    local withMap = if cfg.map == null then std.length(mapEdges) > 0 else cfg.map;
    local mapUrl =
      '/d/${__data.fields.link}?${__url_time_range}&${datasource:queryparam}'
      + (if hasCluster then '&${' + cfg.clusterLabel + ':queryparam}' else '')
      + '&${__data.fields.params}&dtab=${__data.fields.tab}';
    local mapPanel =
      panel.base('nodeGraph', 'Map')
      + panel.withDescription('The components and what each needs: an arrow points from a component to one it depends on. A node has the colour of its tile (green ok, yellow degraded, red broken, dark red down, grey no data) and its status inside. Click a node to open its board.')
      + panel.withTargets(
        [instant(lib.nodesExpr(cs, alertScope, cfg.uid), 'nodes')]
        + (if std.length(mapEdges) > 0 then [instant(lib.edgesExpr(cs), 'edges')] else [])
      )
      // the numbers go (the labels carry the status). The rename only sets
      // the names shown, in a node's menu and in the legend, where the colour
      // field's name says what the colours mean.
      + panel.withTransformations([{
        id: 'organize',
        options: {
          excludeByName: { Time: true, Value: true, 'Value #nodes': true, 'Value #edges': true },
          renameByName: {
            title: 'Component',
            subtitle: 'Group',
            mainstat: 'Status',
            color: 'Colour: green ok · yellow degraded · red broken · dark red down · grey no data',
          },
        },
      }])
      + panel.withOverrides([{
        // the title field, by the name it shows after the rename
        matcher: { id: 'byName', options: 'Component' },
        properties: [{ id: 'links', value: [{ title: 'Open the board of ${__data.fields.title}', url: mapUrl, targetBlank: false }] }],
      }])
      + panel.withOptions({ layoutAlgorithm: 'layered', zoomMode: 'cooperative' });
    // about 141 px per node in the tallest column and a node more, as the
    // layout staggers the columns; 118 px for the panel's header, legend and
    // margins. A grid unit is 30 px plus an 8 px gap.
    local mapHeight = if cfg.mapHeight > 0 then cfg.mapHeight else std.max(8, std.min(40, std.ceil(((lib.mapRows(cs) + 1) * 141 + 118 + 8) / 38)));

    // pod rows of the selected components
    local withPods = cfg.podNamespaces != '' && std.length([c for c in cs if std.objectHas(c, 'pods')]) > 0;
    local withLogs = withPods || std.length(cfg.rows) > 0 || std.length(cfg.tabs) > 0;
    local podSel = std.join(', ', std.filter(function(s) s != '', [clusterSel, 'namespace=~"%s"' % cfg.podNamespaces]));
    local podGroups = if !withPods then [] else podrows.groups({
      datasource: ds,
      lokiDatasource: cfg.lokiDatasource,
      // pipe, not regex: a component's pods is a regex itself, which regex would escape
      kubeSelector: podSel + ', pod=~".*(${app:pipe}).*"',
      // the pod is filtered behind the stream selector: it is a stream label on
      // some Loki setups and structured metadata on others, and a filter reads both
      logSelector: podSel,
      logFilter: ' | pod=~".*(${app:pipe}).*"',
      pods: true,
      logs: true,
    });
    local podRow(grp) =
      layout.rows.row(grp.title, layout.grid.new() + layout.grid.withItems(grid.wrapItems(std.objectFields(grp.elements), grp.width, grp.height)))
      + (if get(grp, 'hideHeader', false) then { spec+: { hideHeader: true } } else {});

    local elements =
      summary
      + (if withMap then { map: mapPanel } else {})
      + { ['tile_' + c.key]: tile(c) for c in cs }
      + { ['fig_' + c.key]: figurePanel(c, figs(c)) for c in cs if std.length(figs(c)) > 0 }
      + std.foldl(function(acc, r) acc + r.elements, cfg.rows, {})
      + std.foldl(function(acc, t) acc + t.elements, cfg.tabs, {})
      + {
        status_timeline: timeline,
        alerts_count: alertsCount,
        alerts_table: alertsTable,
        alerts_history: alertsHistory,
      }
      + std.foldl(function(acc, grp) acc + grp.elements, podGroups, {});

    // the summary: one line of tiles, the 24 columns shared out as evenly as they go
    local ns = std.length(summaryNames);
    local edge(i) = std.ceil(i * 24 / ns);
    local summaryItems = [
      layout.grid.item(summaryNames[i], edge(i), 0, edge(i + 1) - edge(i), 3)
      for i in std.range(0, ns - 1)
    ];

    // a block per component: the status tile, its in / out figures under it
    local cols = std.max(1, std.min(cfg.columns, n));
    local bw = std.floor(24 / cols);
    local tileHeight = 3;
    local figHeight = 3;
    local blockItems = std.flattenArrays([
      local c = cs[i];
      local x = (i % cols) * bw;
      local y = std.floor(i / cols) * (tileHeight + figHeight);
      local hasFigs = std.length(figs(c)) > 0;
      [layout.grid.item('tile_' + c.key, x, y, bw, if hasFigs then tileHeight else tileHeight + figHeight)]
      + (if hasFigs then [layout.grid.item('fig_' + c.key, x, y + tileHeight, bw, figHeight)] else [])
      for i in std.range(0, n - 1)
    ]);

    local statusRows =
      [
        layout.rows.row('Summary', layout.grid.new() + layout.grid.withItems(summaryItems)) + { spec+: { hideHeader: true } },
      ]
      + (if withMap then [layout.rows.row('Map', layout.grid.new() + layout.grid.withItems([layout.grid.item('map', 0, 0, 24, mapHeight)]))] else [])
      + [
        layout.rows.row('Components', layout.grid.new() + layout.grid.withItems(blockItems)),
      ]
      + [layout.rows.row(r.title, layout.grid.new() + layout.grid.withItems(r.items)) for r in cfg.rows]
      + [
        layout.rows.row('Status over time', layout.grid.new() + layout.grid.withItems([
          layout.grid.item('status_timeline', 0, 0, 24, 3 + n),
        ])),
      ]
      + [podRow(grp) for grp in podGroups];

    local tabRow(r) =
      layout.rows.row(r.title, layout.grid.new() + layout.grid.withItems(r.items))
      + (if get(r, 'hideHeader', false) then { spec+: { hideHeader: true } } else {});
    local tabs = [
      layout.tabs.tab('Status', layout.rows.new() + layout.rows.withRows(statusRows)),
    ] + [
      layout.tabs.tab(t.title, layout.rows.new() + layout.rows.withRows([tabRow(r) for r in t.rows]))
      for t in cfg.tabs
    ] + [
      // the table and the history show only when there are alerts (Grafana
      // offers that rule on the panels of an auto grid, not on a row)
      layout.tabs.tab('Alerts', layout.rows.new() + layout.rows.withRows([
        layout.rows.row('Firing', layout.grid.new() + layout.grid.withItems([layout.grid.item('alerts_count', 0, 0, 24, 4)])) + { spec+: { hideHeader: true } },
        layout.rows.row('Details', layout.autoGrid.new(maxColumnCount=1) + { spec+: { items: [
          layout.autoGrid.item('alerts_table') + layout.showIfData(),
          layout.autoGrid.item('alerts_history') + layout.showIfData(),
        ] } }) + { spec+: { hideHeader: true } },
      ])),
    ];

    local podComponents = [c for c in cs if std.objectHas(c, 'pods')];
    local appOptions = [{ text: c.title, value: c.pods, selected: false } for c in podComponents];
    local variables =
      [
        { kind: 'DatasourceVariable', spec: { name: 'datasource', label: 'Data source', pluginId: 'prometheus', hide: 'dontHide', refresh: 'onDashboardLoad', skipUrlSync: false, multi: false, includeAll: false, current: { text: '', value: '' }, options: [], regex: '', allowCustomValue: true } },
      ]
      + (if withLogs then [
           { kind: 'DatasourceVariable', spec: { name: 'loki_datasource', label: 'Logs', pluginId: 'loki', hide: 'dontHide', refresh: 'onDashboardLoad', skipUrlSync: false, multi: false, includeAll: false, current: { text: '', value: '' }, options: [], regex: '', allowCustomValue: true } },
         ] else [])
      + (if hasCluster then [
           variable.query.new(cfg.clusterLabel)
           + variable.query.withRangeValues(cfg.clusterLabel, cfg.clusterMetric)
           + {
             spec+: {
               label: 'Cluster',
               hide: 'dontHide',
               skipUrlSync: false,
               multi: false,
               includeAll: cfg.defaultCluster == '',
               allValue: '.*',
               current: if cfg.defaultCluster == '' then { text: 'All', value: '$__all' } else { text: cfg.defaultCluster, value: cfg.defaultCluster },
               options: [],
               sort: 'alphabeticalAsc',
               allowCustomValue: true,
             },
           },
         ] else [])
      + (if withPods then [{
           kind: 'CustomVariable',
           spec: {
             name: 'app',
             label: 'Component',
             description: 'Filters the pod rows.',
             query: std.join(', ', ['%s : %s' % [o.text, o.value] for o in appOptions]),
             current: { text: 'All', value: '$__all' },
             options: appOptions,
             multi: true,
             includeAll: true,
             allValue: '.*',
             allowCustomValue: false,
             hide: 'dontHide',
             skipUrlSync: false,
           },
         }] else [])
      + cfg.variables;

    local board =
      dashboard.new(cfg.dashboardTitle)
      + dashboard.withUid(cfg.uid)
      + dashboard.withDescription(if cfg.description != '' then cfg.description else cfg.dashboardTitle + ': a summary of what is wrong, ' + (if withMap then 'a map of the components and what each depends on, ' else '') + 'then a block per component with its status (from firing alerts and target health) and what it takes in and puts out, each linking to the component board; the status over time, the pods of the selected components and their logs; the Alerts tab lists what fires.')
      + dashboard.withTags(cfg.dashboardTags)
      + dashboard.withRefresh('1m')
      + dashboard.withVariables(variables)
      + dashboard.withLinks(
        [{ title: 'System overviews', type: 'dashboards', tags: ['system-overview'], asDropdown: true, includeVars: true, keepTime: true, icon: 'external link', tooltip: '', url: '', targetBlank: false }]
        + [l { asDropdown: false, icon: 'external link', includeVars: false, keepTime: false, tags: [], type: 'link', tooltip: '', targetBlank: true } for l in cfg.links]
      )
      + dashboard.withElements(elements)
      + dashboard.withLayout(layout.tabs.new() + layout.tabs.withTabs(tabs))
      + (if withPods then dashboard.withAnnotations([
           annotations.restart.newAt('Pod starts', annotations.restart.kubePodStart(ds, podSel), ['namespace', 'node'], '{{pod}} started on {{node}}'),
           annotations.restart.new('Container restarts', annotations.restart.kubeContainer(ds, podSel), ['namespace', 'pod', 'container'])
           + annotations.base.withTitleFormat('{{pod}} / {{container}} restarted'),
         ]) else {})
      + dashboard.withFolderPath(cfg.folderPath);

    {
      config: cfg,
      grafana: { dashboard: board, dashboards: { [cfg.uid + '.json']: board } },
      prometheus: { alerts: [], rules: [] },
      asMonitoringMixin():: {
        grafanaDashboards: { [cfg.uid + '.json']: board.toResource() },
        prometheusAlerts: { groups: [] },
        prometheusRules: { groups: [] },
      },
    },
}
