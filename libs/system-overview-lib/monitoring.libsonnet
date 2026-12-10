// System overview preset: the monitoring stack. Alloy collects, Mimir, Loki
// and Tempo store, the Mimir ruler + Alertmanager alert, Grafana shows, and
// monitor-tools provisions the boards and rules. Each block shows what the
// component takes in and puts out, and links to its observ-viz board. The
// Telemetry flow row shows how much arrives: per sending cluster, per signal
// (metrics, logs, traces), from which sources, and what the stores reject. The
// Metrics, Logs, Events and Traces tabs (telemetry.libsonnet) count it per
// cluster, job, namespace and service, drill into it, and show what each store
// writes and what is read out of it.
//
// Built for the k8s-monitoring chart's Alloy and the single-binary
// (monolith) Mimir / Loki / Tempo, each in its own namespace; override
// `namespaces` for another layout, or `components` for another stack. The
// cluster variable picks the cluster whose components the blocks show and the
// tabs drill into (it lists every cluster that sends metrics); the telemetry
// flow covers every cluster that sends, whichever is picked.
//   g.libs.overview.monitoring.new({ defaultCluster: 'prod' })
// Its map draws what each component needs: Alloy and Grafana the stores, the
// alerting Mimir, monitor-tools Grafana and the ruler. extraComponents /
// extraDependsOn add a site's own parts and arrows (Kafka, the object storage).
// A stack whose components share one namespace (one chart) sets podScoped: each
// component's health and Kubernetes alerts keep to its pods (pods: regexes that
// match part of their names). stackNamespaceFrom names a series whose namespace label is the
// stack's: a variable lists it, and every namespace not given defaults to it, so
// a dev and a prod stack in one cluster each find their own.
//   g.libs.overview.monitoring.new({ podScoped: true, stackNamespaceFrom: 'up{job=~".+/distributor"}' })
local layout = import 'custom/layout.libsonnet';
local panel = import 'custom/panel.libsonnet';
local query = import 'custom/query.libsonnet';
local style = import 'libs/common-lib/signal/style.libsonnet';
local main = import 'libs/system-overview-lib/main.libsonnet';
local lib = main.lib;
local variable = import 'custom/variable.libsonnet';

{
  new(config={}):
    local defaults = {
      uid: 'observ-viz-overview-monitoring',
      dashboardTitle: 'Monitoring overview',
      dashboardTags: ['overview', 'system-overview', 'monitoring'],
      folderPath: (import 'libs/common-lib/folders.libsonnet').monitoring,
      datasource: '${datasource}',
      lokiDatasource: '${loki_datasource}',
      tempoDatasource: '${tempo_datasource}',
      clusterLabel: 'cluster',
      defaultCluster: '',
      namespaces: {
        alloy: 'infra-alloy',
        mimir: 'infra-mimir',
        loki: 'infra-loki',
        tempo: 'infra-tempo',
        grafana: 'infra-grafana',
        monitorTools: 'infra-monitor-tools',
      },
      // the boards the tiles link to
      boards: {
        alloy: 'observ-viz-svc-alloy',
        mimir: 'observ-viz-svc-mimir',
        loki: 'observ-viz-svc-loki',
        tempo: 'observ-viz-svc-tempo',
        grafana: 'observ-viz-svc-grafana',
        // the alerts of every cluster; a standalone Alertmanager has its own
        // board (observ-viz-alertmanager)
        alerting: 'base-home',
        cluster: 'cluster-detail',
        pods: 'observ-viz-kube-pod',
      },
      // regexes matching part of each component's pod names (a word is one): the
      // pod rows' filter, and with podScoped the selector of its health and
      // Kubernetes alerts. Where names share a word, spell the workloads out:
      // 'loki' also takes a log-router-loki's pods
      pods: {
        alloy: 'alloy',
        mimir: 'mimir',
        loki: 'loki',
        tempo: 'tempo',
        grafana: 'grafana',
        alerting: 'mimir-(ruler|alertmanager)',
        monitorTools: 'monitor-tools',
      },
      // the components share their namespaces (one chart): their health and
      // Kubernetes alerts keep to their own pods
      podScoped: false,
      // a series whose namespace label is the stack's, e.g.
      // 'up{job=~".+/distributor"}': a variable stack_namespace lists them, and
      // every namespace not given is $stack_namespace ('' = the namespaces above)
      stackNamespaceFrom: '',
      // the nightly monitor-tools job counts as stale after this long
      monitorToolsMaxAge: 36 * 3600,
      // the Telemetry flow row
      telemetry: true,
      // the cluster(s) whose stores it reads, a regex; '' = every cluster, as
      // one stack takes in what all of them send
      stackCluster: '',
      // sources listed in its two rankings
      topSources: 10,
      // the Metrics, Logs, Events and Traces tabs
      telemetryTabs: true,
      // how far back the Logs tab counts: a LogQL range query reads every line
      logsWindow: '5m',
      // the Kubernetes events in Loki, and the ones that are warnings
      eventsSelector: 'source="kubernetes-events"',
      eventsWarning: 'level="Warning"',
      // the levels Loki detects in a line (detected_level) that are errors and
      // warnings; services spell them differently (error, ERROR, err)
      errorLevels: '(?i)(alert|crit|critical|emerg|emergency|err|error|fatal|panic)',
      warningLevels: '(?i)(warn|warning)',
    };
    // with stackNamespaceFrom every namespace not given is the stack's, picked by a variable
    local stackFrom = lib.get(config, 'stackNamespaceFrom', '');
    local base = defaults + (if stackFrom == '' then {} else { namespaces: { [k]: '$stack_namespace' for k in std.objectFields(defaults.namespaces) } });
    // the maps merge, so a config may name only the keys it changes
    local merged(k) = base[k] + lib.get(config, k, {});
    local cfg = base + config + { [k]: merged(k) for k in ['namespaces', 'boards', 'pods'] };

    local cl = cfg.clusterLabel;
    local s = '%s=~"$%s"' % [cl, cl];
    local tel = (import 'libs/system-overview-lib/telemetry.libsonnet').new(cfg);
    local tabs = cfg.telemetryTabs;
    // into a tab of this board, on the cluster of a table row or a bar
    local toTab(tab, cluster, extra=[]) = tel.here(tab, ['var-%s=%s' % [cl, cluster]] + extra);
    local ns = cfg.namespaces;
    local boards = cfg.boards;
    local at(n) = '%s, namespace="%s"' % [s, n];
    // the stores of the Telemetry flow row, whichever cluster is picked
    local stack(n) = (if cfg.stackCluster == '' then '' else '%s=~"%s", ' % [cl, cfg.stackCluster]) + 'namespace="%s"' % n;
    // a pod scraped once per container (annotation autodiscovery without a
    // container picked) reports each series once per container: keep one
    local once(expr) = 'max without (container) (%s)' % expr;
    local rate(m, n, sel=at) = 'sum(%s)' % once('rate(%s{%s}[$__rate_interval])' % [m, sel(n)]);
    local total(m, n) = 'sum(%s)' % once('%s{%s}' % [m, at(n)]);
    // zero while the store is up: a counter appears with its first event
    local rateOrZero(m, n, sel=at) = '%s or 0 * max(up{%s})' % [rate(m, n, sel), sel(n)];
    local kube(n) = 'namespace="%s", alertname=~"Kube.*"' % n;
    // podScoped: a component's own pods, in a namespace it shares
    local own(c) = if cfg.podScoped then ', pod=~".*(%s).*"' % cfg.pods[c] else '';
    // its Kubernetes alerts: its namespace's, or with podScoped those of its pods and workloads
    // monitor-tools' CronJob, by the same substring
    local cronjob = if cfg.podScoped then ', cronjob=~".*(%s).*"' % cfg.pods.monitorTools else '';
    local kubeOf(n, c) =
      if cfg.podScoped then ['namespace="%s", alertname=~"Kube.*", %s=~".*(%s).*"' % [n, l, cfg.pods[c]] for l in ['pod', 'deployment', 'statefulset', 'daemonset', 'job_name', 'cronjob']]
      else [kube(n)];
    // samples per second a scrape returns, whatever the scrape interval: every
    // scrape leaves one sample holding how many it kept
    local scraped(by, sel) = 'sum %s(sum_over_time(scrape_samples_post_metric_relabeling{%s}[5m])) / 300' % [by, sel];

    local components = [
      {
        key: 'alloy',
        title: 'Alloy',
        description: 'The Alloy collectors: ready when their pods are. In: the scrape targets up; out: the samples per second those scrapes return.',
        health: 'kube_pod_container_status_ready{%s, container="alloy"%s}' % [at(ns.alloy), own('alloy')],
        alerts: ['alertname=~"Alloy.*"'] + kubeOf(ns.alloy, 'alloy'),
        consumes: [{ title: 'Targets up', expr: 'count(up{%s} == 1)' % s, unit: 'short', decimals: 0 }],
        produces: [{ title: 'Samples/s', expr: scraped('', s), unit: 'short' }],
        link: boards.alloy,
        pods: cfg.pods.alloy,
        dependsOn: ['mimir', 'loki', 'tempo'],
      },
      {
        key: 'mimir',
        title: 'Mimir',
        description: 'Mimir, the metrics store. In: the samples its distributor receives; out: the active series its ingesters hold.',
        health: 'up{%s%s}' % [at(ns.mimir), own('mimir')],
        alerts: ['alertname=~"Mimir.*"'] + kubeOf(ns.mimir, 'mimir'),
        consumes: [{ title: 'Samples/s', expr: rate('cortex_distributor_received_samples_total', ns.mimir), unit: 'short' }],
        produces: [{ title: 'Active series', expr: total('cortex_ingester_active_series', ns.mimir), unit: 'short' }],
        link: boards.mimir,
        pods: cfg.pods.mimir,
      },
      {
        key: 'loki',
        title: 'Loki',
        description: 'Loki, the log store. In: the log lines and bytes its distributor receives; out: the streams its ingesters hold.',
        health: 'up{%s%s}' % [at(ns.loki), own('loki')],
        alerts: ['alertname=~"Loki.*"'] + kubeOf(ns.loki, 'loki'),
        consumes: [
          { title: 'Lines/s', expr: rate('loki_distributor_lines_received_total', ns.loki), unit: 'short' },
          { title: 'Bytes/s', expr: rate('loki_distributor_bytes_received_total', ns.loki), unit: 'Bps' },
        ],
        produces: [{ title: 'Streams', expr: total('loki_ingester_memory_streams', ns.loki), unit: 'short', decimals: 0 }],
        link: boards.loki,
        pods: cfg.pods.loki,
      },
      {
        key: 'tempo',
        title: 'Tempo',
        description: 'Tempo, the trace store. In: the spans its distributor receives; out: the traces live in its ingesters.',
        health: 'up{%s%s}' % [at(ns.tempo), own('tempo')],
        alerts: ['alertname=~"Tempo.*"'] + kubeOf(ns.tempo, 'tempo'),
        consumes: [{ title: 'Spans/s', expr: rateOrZero('tempo_distributor_spans_received_total', ns.tempo), unit: 'short' }],
        produces: [{ title: 'Live traces', expr: total('tempo_ingester_live_traces', ns.tempo), unit: 'short', decimals: 0 }],
        link: boards.tempo,
        pods: cfg.pods.tempo,
      },
      {
        key: 'alerting',
        title: 'Alerting',
        description: 'The Mimir ruler and Alertmanager. In: the rule evaluations per second; out: the alerts firing now (Watchdog aside) and the notifications the ruler sends to Alertmanager.',
        health: 'up{%s%s}' % [at(ns.mimir), own('alerting')],
        alerts: ['alertname=~"Alertmanager.*"'],
        consumes: [{ title: 'Rule evals/s', expr: rate('cortex_prometheus_rule_evaluations_total', ns.mimir), unit: 'short' }],
        produces: [
          { title: 'Alerts firing', expr: 'count(ALERTS{alertstate="firing", alertname!="Watchdog"}) or vector(0)', unit: 'short', decimals: 0 },
          { title: 'Notifications/s', expr: rate('cortex_prometheus_notifications_sent_total', ns.mimir), unit: 'short', decimals: 2 },
        ],
        link: boards.alerting,
        linkTab: 'alerts',
        dependsOn: ['mimir'],
      },
      {
        key: 'grafana',
        title: 'Grafana',
        description: 'Grafana. In: the queries it sends its datasources; out: the HTTP requests it serves.',
        health: 'up{%s%s}' % [at(ns.grafana), own('grafana')],
        alerts: ['alertname=~"Grafana.*"'] + kubeOf(ns.grafana, 'grafana'),
        consumes: [{ title: 'Datasource queries/s', expr: rate('grafana_datasource_request_total', ns.grafana), unit: 'short', decimals: 2 }],
        produces: [{ title: 'HTTP requests/s', expr: rate('grafana_http_request_duration_seconds_count', ns.grafana), unit: 'reqps', decimals: 2 }],
        link: boards.grafana,
        pods: cfg.pods.grafana,
        dependsOn: ['mimir', 'loki', 'tempo'],
      },
      {
        key: 'monitor_tools',
        title: 'monitor-tools',
        description: 'The monitor-tools job that provisions the boards and rules: healthy while its last successful run is recent. Out: the time since that run.',
        health: '(time() - kube_cronjob_status_last_successful_time{%s%s}) < bool %d' % [at(ns.monitorTools), cronjob, cfg.monitorToolsMaxAge],
        alerts: kubeOf(ns.monitorTools, 'monitorTools'),
        produces: [{ title: 'Since last sync', expr: 'time() - max(kube_cronjob_status_last_successful_time{%s%s})' % [at(ns.monitorTools), cronjob], unit: 's', decimals: 0 }],
        link: boards.pods,
        linkTab: 'jobs-storage',
        linkParams: 'var-namespace=%s&var-pod=$__all' % ns.monitorTools,
        pods: cfg.pods.monitorTools,
        dependsOn: ['grafana', 'alerting'],
      },
    ];

    // --- telemetry flow -----------------------------------------------------
    local ds = cfg.datasource;
    local any = '%s!=""' % cl;
    local pq(expr, legend, ref) = query.prometheus.new(ds, expr) + query.prometheus.withLegendFormat(legend) + query.withRefId(ref);
    local pnow(expr, legend, ref) = pq(expr, legend, ref) + query.prometheus.withInstant(true);
    local ptab(expr, ref) = pnow(expr, '', ref) + query.prometheus.withFormat('table');
    // Loki is asked for the last 5 minutes only: a range query would read every
    // line of the time range on each refresh
    local lnow(expr, legend, ref) = query.loki.new(cfg.lokiDatasource, expr) + query.loki.withQueryType('instant') + query.loki.withLegendFormat(legend) + query.withRefId(ref);
    local boardLink(title, uid, tab='') = panel.withLinks(
      [{ title: title + ' board', url: lib.boardUrl(uid, cl) }]
      + (if tabs && tab != '' then [{ title: std.asciiUpper(tab[0]) + tab[1:] + ' tab', url: tel.here(tab, ['${%s:queryparam}' % cl]) }] else [])
    );
    local ov(name, props) = { matcher: { id: 'byName', options: name }, properties: props };
    local colorText(steps) = [
      { id: 'custom.cellOptions', value: { type: 'color-text' } },
      { id: 'thresholds', value: { mode: 'absolute', steps: steps } },
    ];
    local series(title, unit, description) =
      panel.base('timeseries', title)
      + panel.withDescription(description)
      + style.timeSeries(unit)
      + panel.withUnit(unit)
      + panel.withMin(0)
      + panel.withOptions({ legend: { showLegend: true, displayMode: 'table', placement: 'bottom', calcs: ['lastNotNull', 'mean', 'max'] } });
    local dashed(name) = ov(name, [
      { id: 'custom.stacking', value: { mode: 'none', group: 'A' } },
      { id: 'custom.lineStyle', value: { fill: 'dash', dash: [10, 10] } },
      { id: 'custom.fillOpacity', value: 0 },
      { id: 'color', value: { mode: 'fixed', fixedColor: 'text' } },
    ]);

    // one row per cluster that sent a metric in the time range, also when it
    // stopped since: its last sample then shows how long it has been silent
    local lastSample =
      'ceil((time() - max by (%(cl)s) (timestamp(up{%(any)s}))) or (time() - max by (%(cl)s) (max_over_time(timestamp(up{%(any)s})[$__range:5m]))))' % { cl: cl, any: any };
    local collectors = 'kube_pod_container_status_ready{namespace="%s", container="alloy"}' % ns.alloy;
    local columns = [
      { name: 'Last sample', expr: lastSample, unit: 's', steps: [{ color: 'green', value: null }, { color: 'orange', value: 300 }, { color: 'red', value: 900 }], decimals: 0 },
      { name: 'Collectors ready', expr: 'sum by (%(cl)s) (%(c)s) / count by (%(cl)s) (%(c)s)' % { cl: cl, c: collectors }, unit: 'percentunit', steps: [{ color: 'red', value: null }, { color: 'orange', value: 0.01 }, { color: 'green', value: 1 }], decimals: 0 },
      { name: 'Targets up', expr: 'count by (%s) (up{%s} == 1)' % [cl, any], unit: 'short', decimals: 0 },
      { name: 'Targets down', expr: 'count by (%s) (up{%s} == 0)' % [cl, any], unit: 'short', steps: [{ color: 'green', value: null }, { color: 'orange', value: 1 }], decimals: 0 },
      { name: 'Samples/s', expr: scraped('by (%s) ' % cl, any), unit: 'locale', decimals: 0 },
    ];
    local ref(i) = std.char(std.codepoint('A') + i);
    local lokiRef = ref(std.length(columns));
    local clustersTable =
      panel.base('table', 'What each cluster sends')
      + panel.withDescription('One row per cluster that sent metrics in the time range. Last sample: the age of its newest scrape, which grows when the cluster goes silent. Collectors ready: the share of its Alloy collectors that are ready (empty without Alloy in Kubernetes). Targets up and down, the samples per second its scrapes return, and its log lines per second over the last 5 minutes.')
      + panel.withTargets(
        [ptab(columns[i].expr, ref(i)) for i in std.range(0, std.length(columns) - 1)]
        + [lnow('sum by (%s) (rate({%s=~".+"}[5m]))' % [cl, cl], '', lokiRef)]
      )
      + panel.withTransformations([
        { id: 'labelsToFields', options: { mode: 'columns' } },
        { id: 'filterFieldsByName', options: { include: { names: [cl] + ['Value #' + ref(i) for i in std.range(0, std.length(columns))] } } },
        { id: 'seriesToColumns', options: { byField: cl } },
        { id: 'organize', options: {
          indexByName: { [cl]: 0 } + { ['Value #' + ref(i)]: i + 1 for i in std.range(0, std.length(columns)) },
          renameByName: { [cl]: 'Cluster', ['Value #' + lokiRef]: 'Log lines/s' } + { ['Value #' + ref(i)]: columns[i].name for i in std.range(0, std.length(columns) - 1) },
        } },
        { id: 'sortBy', options: { sort: [{ field: 'Cluster' }] } },
      ])
      + panel.withOverrides(
        [
          ov('Cluster', [{ id: 'links', value: [{ title: 'Cluster ${__value.raw}', url: '/d/' + boards.cluster + '?${__url_time_range}&${datasource:queryparam}&var-' + cl + '=${__value.raw}' }] }]),
          ov('Log lines/s', [{ id: 'unit', value: 'short' }, { id: 'decimals', value: 1 }]),
          ov('Targets down', [{ id: 'noValue', value: '0' }]),
        ]
        + [
          ov(c.name, [{ id: 'unit', value: c.unit }, { id: 'decimals', value: c.decimals }]
                     + (if std.objectHas(c, 'steps') then colorText(c.steps) else [])
                     + (if tabs && std.count(['Targets up', 'Targets down', 'Samples/s'], c.name) > 0
                        then [{ id: 'links', value: [{ title: 'Metrics of ${__data.fields.Cluster}', url: toTab('metrics', '${__data.fields.Cluster}', [tel.setAll('job'), tel.setAll('namespace')]) }] }]
                        else []))
          for c in columns
        ]
        + (if tabs then [ov('Log lines/s', [{ id: 'links', value: [{ title: 'Logs of ${__data.fields.Cluster}', url: toTab('logs', '${__data.fields.Cluster}', [tel.setAll('job'), tel.setAll('namespace')]) }] }])] else [])
      );

    local rejected =
      panel.base('stat', 'Rejected by the stores')
      + panel.withDescription('What the stores threw away instead of storing: samples Mimir discarded, log lines Loki discarded, spans Tempo discarded, per second (too old, out of order, over a limit). Zero is right; the reasons are on the store boards.')
      + panel.withTargets([
        pq(rateOrZero('cortex_discarded_samples_total', ns.mimir, stack), 'Samples/s', 'A'),
        pq(rateOrZero('loki_discarded_samples_total', ns.loki, stack), 'Log lines/s', 'B'),
        pq(rateOrZero('tempo_discarded_spans_total', ns.tempo, stack), 'Spans/s', 'C'),
      ])
      + panel.withThresholds([{ color: 'green', value: null }, { color: 'orange', value: 0.01 }])
      + panel.withFieldConfigDefaults({ decimals: 2, noValue: '–', color: { mode: 'thresholds' } })
      + panel.withOptions({ colorMode: 'value', graphMode: 'area', textMode: 'value_and_name', justifyMode: 'center', orientation: 'horizontal', wideLayout: true, reduceOptions: { calcs: ['lastNotNull'], fields: '', values: false } });

    local metricsFlow =
      series('Metrics: samples/s by cluster', 'short', 'The samples per second the scrapes of each cluster return (stacked), and what Mimir receives (dashed). The gap between them is what is written without a scrape, such as recording rules.')
      + panel.withTargets([
        pq(scraped('by (%s) ' % cl, any), '{{%s}}' % cl, 'A'),
        pq(rate('cortex_distributor_received_samples_total', ns.mimir, stack), 'received by Mimir', 'B'),
      ])
      + panel.withFieldConfigDefaults({ custom: { stacking: { mode: 'normal', group: 'A' }, fillOpacity: 40, gradientMode: 'none', lineWidth: 1 } })
      + panel.withOverrides([dashed('received by Mimir')])
      + boardLink('Mimir', boards.mimir, 'metrics');
    local logsFlow =
      series('Logs: lines/s', 'short', 'The log lines per second Loki receives. The table above splits them by cluster, the ranking below by service.')
      + panel.withTargets([pq(rate('loki_distributor_lines_received_total', ns.loki, stack), 'received by Loki', 'A')])
      + boardLink('Loki', boards.loki, 'logs');
    local tracesFlow =
      series('Traces: spans/s', 'short', 'The spans per second Tempo receives; zero while Tempo runs and nothing sends traces.')
      + panel.withTargets([pq(rateOrZero('tempo_distributor_spans_received_total', ns.tempo, stack), 'received by Tempo', 'A')])
      + boardLink('Tempo', boards.tempo, 'traces');

    // a ranking: one bar per source, largest first. Grafana merges an instant
    // Loki result into one table, so those bars are its rows (`rows`).
    local ranking(title, description, target, rows=false, links=[]) =
      panel.base('bargauge', title)
      + panel.withDescription(description)
      + panel.withTargets([target])
      + panel.withFieldConfigDefaults({ unit: 'short', decimals: 1, min: 0, links: if tabs then links else [], color: { mode: 'fixed', fixedColor: 'blue' } })
      + panel.withOptions({ orientation: 'horizontal', displayMode: 'basic', valueMode: 'color', showUnfilled: false, minVizHeight: 8, sizing: 'auto', namePlacement: 'left', reduceOptions: { calcs: ['lastNotNull'], fields: '', values: rows } });
    local metricSources = ranking(
      'Most metrics: samples/s by job',
      'The scrape jobs that return the most samples per second.' + (if tabs then ' A job opens it in the Metrics tab.' else ''),
      pnow('sort_desc(topk(%d, %s))' % [cfg.topSources, scraped('by (%s, job) ' % cl, any)], '{{%s}} / {{job}}' % cl, 'A'),
      links=[{ title: 'Job ${__field.labels.job} in the Metrics tab', url: toTab('metrics', '${__field.labels.%s}' % cl, ['var-job=${__field.labels.job}', tel.setAll('namespace')]) }],
    );
    local logSources = ranking(
      'Most logs: lines/s by service',
      'The services that log the most lines per second, over the last 5 minutes.' + (if tabs then ' A service opens its lines in Logs Drilldown.' else ''),
      lnow('sort_desc(topk(%d, sum by (%s, service_name) (rate({%s=~".+"}[5m]))))' % [cfg.topSources, cl, cl], '{{%s}} / {{service_name}}' % cl, 'A'),
      rows=true,
      links=[{ title: 'Open ${__data.fields.service_name} in Logs Drilldown', url: tel.logsDrilldown('${__data.fields.service_name}', '${__data.fields.%s}' % cl, '=') }],
    );

    local telemetryRow = {
      title: 'Telemetry flow',
      elements: {
        flow_clusters: clustersTable,
        flow_rejected: rejected,
        flow_metrics: metricsFlow,
        flow_logs: logsFlow,
        flow_traces: tracesFlow,
        flow_metric_sources: metricSources,
        flow_log_sources: logSources,
      },
      items: [
        layout.grid.item('flow_clusters', 0, 0, 18, 7),
        layout.grid.item('flow_rejected', 18, 0, 6, 7),
        layout.grid.item('flow_metrics', 0, 7, 8, 9),
        layout.grid.item('flow_logs', 8, 7, 8, 9),
        layout.grid.item('flow_traces', 16, 7, 8, 9),
        layout.grid.item('flow_metric_sources', 0, 16, 12, 10),
        layout.grid.item('flow_log_sources', 12, 16, 12, 10),
      ],
    };

    // what a caller gives itself wins over the preset's
    local given = { [k]: config[k] for k in ['components', 'rows', 'tabs', 'links', 'description', 'map', 'mapHeight'] if std.objectHas(config, k) };

    // a site's own parts on the map: extraComponents join the stack (their
    // dependsOn may name its keys) and extraDependsOn adds arrows from the
    // preset's components to them, e.g. { mimir: ['kafka', 'buckets'] }
    local extraDeps = lib.get(config, 'extraDependsOn', {});
    local all = [
      c + (if std.objectHas(extraDeps, c.key) then { dependsOn: lib.get(c, 'dependsOn', []) + extraDeps[c.key] } else {})
      for c in components
    ] + lib.get(config, 'extraComponents', []);

    // the stack's namespace, from the series stackNamespaceFrom names: the env's
    // own scrapes, so each board finds its own stack
    local stackVars = if stackFrom == '' then [] else [
      variable.query.new('stack_namespace')
      + variable.query.withRangeValues('namespace', stackFrom)
      + {
        spec+: {
          label: 'Stack namespace',
          description: 'The namespace of the monitoring stack this board shows.',
          hide: 'inControlsMenu',
          skipUrlSync: false,
          multi: false,
          includeAll: false,
          current: { text: '', value: '' },
          options: [],
          sort: 'alphabeticalAsc',
          allowCustomValue: true,
        },
      },
    ];

    main.new(
      {
        uid: cfg.uid,
        dashboardTitle: cfg.dashboardTitle,
        dashboardTags: cfg.dashboardTags,
        folderPath: cfg.folderPath,
        datasource: cfg.datasource,
        lokiDatasource: cfg.lokiDatasource,
        clusterLabel: cl,
        // with the tabs every cluster that sends metrics, so a click can drill
        // into any; without, every cluster a part of the stack runs in
        clusterMetric: if tabs then 'up' else 'kube_pod_info{namespace=~"%s"}' % std.join('|', std.set([ns[k] for k in std.objectFields(ns)])),
        defaultCluster: cfg.defaultCluster,
        podNamespaces: std.join('|', std.set([ns[k] for k in std.objectFields(ns)])),
        columns: 4,
        components: all,
        rows: if cfg.telemetry then [telemetryRow] else [],
        tabs: if tabs then tel.tabs else [],
        variables: stackVars + (if tabs then tel.variables else []),
        description: cfg.dashboardTitle + ': the status of the monitoring stack, a block per component (its status from firing alerts and target health, what it takes in and puts out, a link to its board), a map of the components and what each depends on, the telemetry each cluster sends, the status over time and the pods.'
                     + (if tabs then ' The Metrics, Logs, Events and Traces tabs count the telemetry per cluster, job, namespace and service (a click drills down; Job and Namespace sit in the controls menu) and show what is written into each store and read out of it, by whom, and its disk.' else '')
                     + ' The Alerts tab lists what fires.',
      }
      + given
    ),
}
