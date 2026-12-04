// The telemetry tabs of the Monitoring overview (hand-written): Metrics, Logs,
// Events and Traces, between Status and Alerts. Each counts what arrives and
// where it comes from, and drills down: a click on a cluster, a job or a
// namespace filters the tab (the Cluster variable, Job and Namespace in the
// controls menu), a click on a metric name or a service opens it in Metrics or
// Logs Drilldown. Under the counts, each store's "in and out": what is written
// into Mimir, Loki and Tempo, what is read out of it and by whom, and its disk.
//
// monitoring.libsonnet builds it: new(cfg) = { tabs, variables, here }, cfg
// being the preset's merged config.
//
// What shapes the queries:
// - Logs are counted over the last `logsWindow` (5m) only: a LogQL range query
//   reads every line of its range on each refresh. Events are few, so they are
//   counted over the whole time range.
// - Series are counted exactly (`count by (job) ({__name__!="", ...})`): about
//   a second per 100k series, so the Metrics tab takes a few seconds. The
//   scrapes' own statistics (scrape_samples_*) are cheap but miss the jobs
//   whose collector keeps an allowlist that drops them (the k8s-monitoring
//   chart's cAdvisor and resources jobs); they give the samples per second,
//   what a target exposes, and the trend.
// - Store counters are deduplicated per pod (`max without (container)`): an
//   annotation scrape of a pod with a sidecar reads the same endpoint once per
//   container.
// - No regex alternation in PromQL matchers (Mimir 2.10 drops some of their
//   values): a set of routes is OR-ed series selectors.
local layout = import 'custom/layout.libsonnet';
local panel = import 'custom/panel.libsonnet';
local query = import 'custom/query.libsonnet';
local variable = import 'custom/variable.libsonnet';
local style = import 'libs/common-lib/signal/style.libsonnet';
local lib = import 'libs/system-overview-lib/lib.libsonnet';

local get = lib.get;

{
  new(cfg)::
    local cl = cfg.clusterLabel;
    local ns = cfg.namespaces;
    local ds = cfg.datasource;
    local top = cfg.topSources;
    local win = cfg.logsWindow;

    // --- links ----------------------------------------------------------------
    // into this board: the time range and the data sources ride along, `params`
    // sets the filters, `tab` opens a tab (the slug of its title)
    local here(tab, params) = lib.boardUrl(cfg.uid, null, tab, std.join('&', ['${loki_datasource:queryparam}', '${tempo_datasource:queryparam}'] + params));
    // the All value, its $ escaped from Grafana's interpolation
    local setAll(v) = 'var-%s=%%24__all' % v;
    local keep(v) = '${%s:queryparam}' % v;
    local setTo(v, value) = 'var-%s=%s' % [v, value];
    // a filter of the drilldown apps: label|operator|value
    local drill(label, op, value) = 'var-filters=%s%%7C%s%%7C%s' % [label, std.strReplace(op, '=', '%3D'), value];
    local selectionFilters = [drill(cl, '=~', '${%s:regex}' % cl), drill('job', '=~', '${job:regex}'), drill('namespace', '=~', '${namespace:regex}')];
    local metricsDrilldown(metric) =
      '/a/grafana-metricsdrilldown-app/drilldown?${__url_time_range}&var-ds=${datasource}&metric=%s&%s' % [metric, std.join('&', selectionFilters)];
    // a service's lines in Logs Drilldown: in the picked cluster, or in the one a
    // row names (`cluster`, `op` '=')
    local logsDrilldown(service, cluster='${%s:regex}' % cl, op='=~') =
      '/a/grafana-lokiexplore-app/explore/service/%s/logs?${__url_time_range}&var-ds=${loki_datasource}&%s' % [
        service,
        std.join('&', [drill('service_name', '=', service), drill(cl, op, cluster), drill('namespace', '=~', '${namespace:regex}')]),
      ];

    // --- selectors ------------------------------------------------------------
    local pick = '%s=~"$%s"' % [cl, cl];  // the picked cluster
    local any = '%s!=""' % cl;  // every cluster that sends
    local jobSel = 'job=~"$job"';
    local nsSel = 'namespace=~"$namespace"';
    local msel = std.join(', ', [pick, jobSel, nsSel]);
    // the stores' own counters, whichever cluster is picked
    local stack(n) = (if cfg.stackCluster == '' then '' else '%s=~"%s", ' % [cl, cfg.stackCluster]) + 'namespace="%s"' % n;
    local mi = stack(ns.mimir);
    local lo = stack(ns.loki);
    local te = stack(ns.tempo);
    local gr(type) = '%s, datasource_type="%s"' % [stack(ns.grafana), type];
    // a Loki selector needs a matcher no empty value passes: every stream of
    // Loki 3 has a service_name, which stands in while Cluster and Namespace are All
    local lsel = '{%s, %s, service_name=~".+"}' % [pick, nsSel];
    local lpick = '{%s, service_name=~".+"}' % pick;
    local lany = '{%s=~".+"}' % cl;
    local errors = ' | detected_level=~"%s"' % cfg.errorLevels;
    local warnings = ' | detected_level=~"%s"' % cfg.warningLevels;
    local events(extra) = '{%s%s}' % [cfg.eventsSelector, extra];
    local esel = events(', %s, %s' % [pick, nsSel]);
    local ewarn = events(', %s, %s, %s' % [pick, nsSel, cfg.eventsWarning]);

    // --- queries --------------------------------------------------------------
    local pq(expr, legend, ref) = query.prometheus.new(ds, expr) + query.prometheus.withLegendFormat(legend) + query.withRefId(ref);
    local pnow(expr, legend, ref) = pq(expr, legend, ref) + query.prometheus.withInstant(true);
    local ptab(expr, ref) = pnow(expr, '', ref) + query.prometheus.withFormat('table');
    local lq(expr, legend, ref) = query.loki.new(cfg.lokiDatasource, expr) + query.loki.withLegendFormat(legend) + query.withRefId(ref);
    local lnow(expr, legend, ref) = lq(expr, legend, ref) + query.loki.withQueryType('instant');
    local lrange(expr, legend, ref) = lq(expr, legend, ref) + query.loki.withQueryType('range');
    local refOf(i) = std.char(std.codepoint('A') + i);

    local once(e) = 'max without (container) (%s)' % e;
    // a counter's total over the time range, and its rate
    local inRange(m, sel) = 'sum(%s)' % once('increase(%s{%s}[$__range])' % [m, sel]);
    local perSec(m, sel) = 'sum(%s)' % once('rate(%s{%s}[$__rate_interval])' % [m, sel]);
    // the same over a set of routes
    local routes(fn, w, m, sel, rs) = 'sum(%s)' % once(std.join(' or ', ['%s(%s{%s, route="%s"}[%s])' % [fn, m, sel, r, w] for r in rs]));
    local avg(expr) = '(%s) / $__range_s' % expr;
    // zero while the store is up: a counter appears with its first event
    local orZero(expr, n) = '(%s) or 0 * max(up{%s})' % [expr, stack(n)];
    local diskWrites(fn, w, sel) = 'sum(%s(container_fs_writes_bytes_total{%s, container!=""}[%s]))' % [fn, sel, w];
    // the samples per second a scrape returns: every scrape leaves one sample
    // holding how many it kept
    local scraped(by, sel) = 'sum %s(sum_over_time(scrape_samples_post_metric_relabeling{%s}[5m])) / 300' % [by, sel];

    // --- panels ---------------------------------------------------------------
    // a count per key that is 0, not missing, for the keys that have none: the
    // table keeps its column when nothing is down or failing
    local orNone(expr, all) = '%s or 0 * %s' % [expr, all];
    local ov(name, props) = { matcher: { id: 'byName', options: name }, properties: props };
    local thresholds(steps) = [{ id: 'color', value: { mode: 'thresholds' } }, { id: 'thresholds', value: { mode: 'absolute', steps: steps } }];
    local orange = [{ color: 'text', value: null }, { color: 'orange', value: 0.001 }];
    local red = [{ color: 'text', value: null }, { color: 'red', value: 0.001 }];

    // named figures in one stat panel, each its own query, unit and colour:
    // fs = [{ title, expr, unit?, decimals?, loki?, steps? }]
    local figures(title, description, fs, links=[]) =
      local n = std.length(fs);
      panel.base('stat', title)
      + panel.withDescription(description)
      + panel.withLinks(links)
      + panel.withTargets([
        if get(fs[i], 'loki', false) then lnow(fs[i].expr, fs[i].title, refOf(i)) else pnow(fs[i].expr, fs[i].title, refOf(i))
        for i in std.range(0, n - 1)
      ])
      + panel.withFieldConfigDefaults({ decimals: 1, noValue: '–', color: { mode: 'fixed', fixedColor: 'text' } })
      + panel.withOverrides([
        {
          matcher: { id: 'byFrameRefID', options: refOf(i) },
          properties: [
            { id: 'displayName', value: fs[i].title },
            { id: 'unit', value: get(fs[i], 'unit', 'short') },
            { id: 'decimals', value: get(fs[i], 'decimals', 1) },
          ] + (if std.objectHas(fs[i], 'steps') then thresholds(fs[i].steps) else []),
        }
        for i in std.range(0, n - 1)
      ])
      + panel.withOptions({ colorMode: 'value', graphMode: 'none', textMode: 'value_and_name', justifyMode: 'center', orientation: 'vertical', wideLayout: true, showPercentChange: false, reduceOptions: { calcs: ['lastNotNull'], fields: '', values: false } });

    // a table keyed by one label (`key`, shown as `keyName`), a column per query
    // joined on it; `keyLinks` on the key column. cols = [{ name, expr, unit?,
    // decimals?, steps?, loki?, noValue? }]. The first column sorts it.
    local keyed(title, description, key, keyName, cols, keyLinks=[], join='outer', keyWidth=220) =
      local n = std.length(cols);
      local val(i) = 'Value #' + refOf(i);
      panel.base('table', title)
      + panel.withDescription(description)
      + panel.withTargets([
        if get(cols[i], 'loki', false) then lnow(cols[i].expr, '', refOf(i)) else ptab(cols[i].expr, refOf(i))
        for i in std.range(0, n - 1)
      ])
      + panel.withTransformations([
        { id: 'labelsToFields', options: { mode: 'columns' } },
        { id: 'filterFieldsByName', options: { include: { names: [key] + [val(i) for i in std.range(0, n - 1)] } } },
        { id: 'seriesToColumns', options: { byField: key, mode: join } },
        { id: 'organize', options: {
          indexByName: { [key]: 0 } + { [val(i)]: i + 1 for i in std.range(0, n - 1) },
          renameByName: { [key]: keyName } + { [val(i)]: cols[i].name for i in std.range(0, n - 1) },
        } },
        { id: 'sortBy', options: { sort: [{ field: cols[0].name, desc: true }] } },
      ])
      + panel.withOverrides(
        [ov(keyName, [{ id: 'links', value: keyLinks }, { id: 'custom.minWidth', value: keyWidth }])]
        + [
          ov(c.name, [
            { id: 'unit', value: get(c, 'unit', 'short') },
            { id: 'decimals', value: get(c, 'decimals', 1) },
            { id: 'noValue', value: get(c, 'noValue', '–') },
          ] + (if std.objectHas(c, 'steps') then [{ id: 'custom.cellOptions', value: { type: 'color-text' } }] + thresholds(c.steps) else []))
          for c in cols
        ]
      );

    // one bar per series, largest first. Grafana merges an instant Loki result
    // into one table, so its bars are that table's rows (`rows`).
    local bars(title, description, targets, unit='short', decimals=1, rows=false, links=[]) =
      panel.base('bargauge', title)
      + panel.withDescription(description)
      + panel.withTargets(targets)
      + panel.withFieldConfigDefaults({ unit: unit, decimals: decimals, min: 0, noValue: 'none', links: links, color: { mode: 'fixed', fixedColor: 'blue' } })
      + panel.withOptions({ orientation: 'horizontal', displayMode: 'basic', valueMode: 'color', showUnfilled: false, sizing: 'manual', minVizHeight: 16, maxVizHeight: 24, namePlacement: 'left', reduceOptions: { calcs: ['lastNotNull'], fields: '', values: rows } });

    local series(title, unit, description, targets) =
      panel.base('timeseries', title)
      + panel.withDescription(description)
      + style.timeSeries(unit)
      + panel.withUnit(unit)
      + panel.withMin(0)
      + panel.withTargets(targets)
      + panel.withOptions({ legend: { showLegend: true, displayMode: 'table', placement: 'bottom', calcs: ['lastNotNull', 'mean', 'max'] }, tooltip: { mode: 'multi', sort: 'desc' } });

    local logLines(title, description, expr, timeFrom=null) =
      panel.base('logs', title)
      + panel.withDescription(description)
      + panel.withTargets([lrange(expr, '', 'A') + query.loki.withMaxLines(100)])
      + (if timeFrom != null then panel.withQueryOptions({ timeFrom: timeFrom }) else {})
      + panel.withOptions({ showTime: true, showLabels: false, showCommonLabels: false, wrapLogMessage: true, prettifyLogMessage: false, enableLogDetails: true, dedupStrategy: 'none', sortOrder: 'Descending' });

    // a store's volumes: space used, their size, and when they fill up at the
    // pace of the last 7 days
    local disk(n, title) =
      local vol(m, off='') = 'sum(max by (persistentvolumeclaim) (%s{%s}%s))' % [m, stack(n), off];
      local used = vol('kubelet_volume_stats_used_bytes');
      local size = vol('kubelet_volume_stats_capacity_bytes');
      figures(title + ': disk', 'The volumes of %s (kubelet volume stats): the space used, their size, and how long until they are full at the pace of the last 7 days (– while they do not grow). Volumes that share a disk (local-path) each report the whole disk.' % title, [
        { title: 'Used', expr: used, unit: 'decbytes' },
        { title: 'Size', expr: size, unit: 'decbytes' },
        { title: 'Full in', expr: '(%s - %s) / ((%s - %s) / 604800) > 0' % [size, used, used, vol('kubelet_volume_stats_used_bytes', ' offset 7d')], unit: 'dtdurations', decimals: 0 },
      ]);

    local row(title, items, hideHeader=false) = { title: title, items: items, hideHeader: hideHeader };
    local item = layout.grid.item;

    // --- Metrics ----------------------------------------------------------------
    local mimirReads = mi + ', route=~"prometheus_api_v1_.*"';
    // the targets that expose the most, one `target` label each (job instance)
    local asTarget(m) = 'label_join(%s{%s}, "target", " ", "job", "instance")' % [m, msel];
    local topTargets = 'topk(%d, %s)' % [2 * top, asTarget('scrape_samples_scraped')];
    local ofTopTargets(m) = '%s and on (target) %s' % [asTarget(m), topTargets];
    local pushRoutes = ['api_v1_push', 'otlp_v1_metrics'];
    local metricsTab = {
      title: 'Metrics',
      elements: {
        met_selection: figures(
          'Scraped: $%s, job $job, namespace $namespace' % cl,
          'The metrics of the picked cluster, job and namespace now: the series stored, what their targets expose per scrape (more than the series where the collector drops some), the samples per second the scrapes keep, and the targets up and down. Pick a job or a namespace with a click in the tables below; the link resets both.',
          [
            { title: 'Series', expr: 'count({__name__!="", %s})' % msel, decimals: 0 },
            { title: 'Scraped', expr: 'sum(scrape_samples_scraped{%s})' % msel, decimals: 0 },
            { title: 'Samples/s', expr: scraped('', msel), decimals: 0 },
            { title: 'Targets up', expr: 'count(up{%s} == 1) or vector(0)' % msel, decimals: 0 },
            { title: 'Targets down', expr: 'count(up{%s} == 0) or vector(0)' % msel, decimals: 0, steps: orange },
          ],
          [{ title: 'All jobs and namespaces', url: here('metrics', [keep(cl), setAll('job'), setAll('namespace')]) }],
        ),
        met_store: figures('Mimir now', 'The whole store: the series its ingesters hold (counted once per replica), the series it creates per second, and the samples per second it rejects (too old, out of order, over a limit; the reasons are under Mimir: in and out).', [
          { title: 'Active series', expr: 'sum(%s)' % once('cortex_ingester_active_series{%s}' % mi), decimals: 0 },
          { title: 'New series/s', expr: orZero(perSec('cortex_ingester_memory_series_created_total', mi), ns.mimir), decimals: 1 },
          { title: 'Rejected/s', expr: orZero(perSec('cortex_discarded_samples_total', mi), ns.mimir), decimals: 2, steps: orange },
        ]),
        met_by_cluster: keyed(
          'Clusters',
          'Every cluster that sends metrics: its series, what its targets expose per scrape, samples per second, targets up and down, its scrape jobs and its slowest scrape. A cluster opens this tab on it.',
          cl,
          'Cluster',
          [
            { name: 'Series', expr: 'count by (%s) ({__name__!="", %s})' % [cl, any], decimals: 0 },
            { name: 'Scraped', expr: 'sum by (%s) (scrape_samples_scraped{%s})' % [cl, any], decimals: 0 },
            { name: 'Samples/s', expr: scraped('by (%s) ' % cl, any), decimals: 0 },
            { name: 'Targets up', expr: orNone('count by (%s) (up{%s} == 1)' % [cl, any], 'count by (%s) (up{%s})' % [cl, any]), decimals: 0 },
            { name: 'Targets down', expr: orNone('count by (%s) (up{%s} == 0)' % [cl, any], 'count by (%s) (up{%s})' % [cl, any]), decimals: 0, steps: orange },
            { name: 'Jobs', expr: 'count by (%s) (count by (%s, job) (up{%s}))' % [cl, cl, any], decimals: 0 },
            { name: 'Slowest scrape', expr: 'max by (%s) (scrape_duration_seconds{%s})' % [cl, any], unit: 's', decimals: 2 },
          ],
          [{ title: 'Metrics of ${__value.raw}', url: here('metrics', [setTo(cl, '${__value.raw}'), setAll('job'), setAll('namespace')]) }],
        ),
        met_by_job: keyed(
          'Jobs: $%s, namespace $namespace' % cl,
          'The scrape jobs of the picked cluster and namespace: their series, what their targets expose per scrape, samples per second, targets up and down, and the slowest scrape. Series without a job (recording rules) are the empty row. A job picks it for this tab.',
          'job',
          'Job',
          [
            { name: 'Series', expr: 'count by (job) ({__name__!="", %s, %s})' % [pick, nsSel], decimals: 0 },
            { name: 'Scraped', expr: 'sum by (job) (scrape_samples_scraped{%s, %s})' % [pick, nsSel], decimals: 0 },
            { name: 'Samples/s', expr: scraped('by (job) ', '%s, %s' % [pick, nsSel]), decimals: 1 },
            { name: 'Targets up', expr: orNone('count by (job) (up{%s, %s} == 1)' % [pick, nsSel], 'count by (job) (up{%s, %s})' % [pick, nsSel]), decimals: 0 },
            { name: 'Targets down', expr: orNone('count by (job) (up{%s, %s} == 0)' % [pick, nsSel], 'count by (job) (up{%s, %s})' % [pick, nsSel]), decimals: 0, steps: orange },
            { name: 'Slowest scrape', expr: 'max by (job) (scrape_duration_seconds{%s, %s})' % [pick, nsSel], unit: 's', decimals: 2 },
          ],
          [{ title: 'Job ${__value.raw}', url: here('metrics', [keep(cl), setTo('job', '${__value.raw}'), keep('namespace')]) }],
          keyWidth=340,
        ),
        met_by_namespace: keyed(
          'Namespaces: $%s, job $job' % cl,
          'The namespaces of the picked cluster and job: their series, samples per second, targets and jobs. Series without a namespace (hosts, remote writers) are the empty row. A namespace picks it for this tab and the Logs and Events tabs.',
          'namespace',
          'Namespace',
          [
            { name: 'Series', expr: 'count by (namespace) ({__name__!="", %s, %s})' % [pick, jobSel], decimals: 0 },
            { name: 'Samples/s', expr: scraped('by (namespace) ', '%s, %s' % [pick, jobSel]), decimals: 1 },
            { name: 'Targets', expr: 'count by (namespace) (up{%s, %s})' % [pick, jobSel], decimals: 0 },
            { name: 'Jobs', expr: 'count by (namespace) (count by (namespace, job) (up{%s, %s}))' % [pick, jobSel], decimals: 0 },
          ],
          [{ title: 'Namespace ${__value.raw}', url: here('metrics', [keep(cl), keep('job'), setTo('namespace', '${__value.raw}')]) }],
        ),
        met_by_name: bars(
          'Metric names: $%s, job $job, namespace $namespace' % cl,
          'The metric names with the most series in the picked cluster, job and namespace (every series counted, recording rules too). A name opens it in Metrics Drilldown with the same filters.',
          [pnow('sort_desc(topk(%d, count by (__name__) ({__name__!="", %s})))' % [2 * top, msel], '{{__name__}}', 'A')],
          decimals=0,
          links=[{ title: 'Open ${__field.labels.__name__} in Metrics Drilldown', url: metricsDrilldown('${__field.labels.__name__}'), targetBlank: false }],
        ),
        met_targets: keyed(
          'Largest targets: $%s, job $job, namespace $namespace' % cl,
          'The scrape targets that expose the most samples per scrape in the picked cluster, job and namespace: what they expose, what the scrape keeps after relabeling (– where the collector drops that statistic), how long a scrape takes, and whether the target is up (1) or down (0).',
          'target',
          'Target (job instance)',
          [
            { name: 'Scraped', expr: topTargets, decimals: 0 },
            { name: 'Kept', expr: ofTopTargets('scrape_samples_post_metric_relabeling'), decimals: 0 },
            { name: 'Scrape time', expr: ofTopTargets('scrape_duration_seconds'), unit: 's', decimals: 2 },
            { name: 'Up', expr: ofTopTargets('up'), decimals: 0, steps: [{ color: 'red', value: null }, { color: 'text', value: 1 }] },
          ],
          keyWidth=480,
        ),
        met_trend: series(
          'Series by job: $%s, job $job, namespace $namespace' % cl,
          'short',
          "The series the scrapes keep, for the %d largest jobs of the picked cluster, job and namespace: a jump is a new label value multiplying them. From the scrapes' own statistics, so a job whose collector drops them (cAdvisor in the k8s-monitoring chart) is missing." % top,
          [pq('topk(%d, sum by (job) (scrape_samples_post_metric_relabeling{%s}))' % [top, msel], '{{job}}', 'A')],
        ),
        mim_written: figures('Written into Mimir', 'What Mimir took in over the time range: the samples its distributors received, the bytes the writers sent (remote write and OTLP request bodies, compressed), what its pods wrote to disk (write-ahead log, blocks, compaction), and the blocks its ingesters uploaded to storage.', [
          { title: 'Samples', expr: orZero(inRange('cortex_distributor_received_samples_total', mi), ns.mimir), decimals: 0 },
          { title: 'Sent', expr: orZero(routes('increase', '$__range', 'cortex_request_message_bytes_sum', mi, pushRoutes), ns.mimir), unit: 'decbytes' },
          { title: 'To disk', expr: diskWrites('increase', '$__range', mi), unit: 'decbytes' },
          { title: 'Blocks uploaded', expr: orZero(inRange('cortex_ingester_shipper_uploads_total', mi), ns.mimir), decimals: 0 },
        ]),
        mim_read: figures('Read out of Mimir', 'What was read out of Mimir over the time range: the queries of the alert and recording rules, the API requests (queries, labels, series; Grafana and other clients) and how many of them Grafana sent; the bytes its ingesters handed out from memory and its store-gateways from the stored blocks to answer them (uncompressed), and the bytes the API returned.', [
          { title: 'Rule queries', expr: orZero(inRange('cortex_ruler_queries_total', mi), ns.mimir), decimals: 0 },
          { title: 'API requests', expr: orZero(inRange('cortex_request_duration_seconds_count', mimirReads), ns.mimir), decimals: 0 },
          { title: 'From Grafana', expr: orZero(inRange('grafana_datasource_request_total', gr('prometheus')), ns.grafana), decimals: 0 },
          { title: 'From memory', expr: orZero(inRange('cortex_response_message_bytes_sum', mi + ', route="/cortex.Ingester/QueryStream"'), ns.mimir), unit: 'decbytes' },
          { title: 'From blocks', expr: orZero(inRange('cortex_response_message_bytes_sum', mi + ', route="/gatewaypb.StoreGateway/Series"'), ns.mimir), unit: 'decbytes' },
          { title: 'Returned', expr: orZero(inRange('cortex_response_message_bytes_sum', mimirReads), ns.mimir), unit: 'decbytes' },
        ]),
        mim_readers: bars(
          'Who reads Mimir',
          'Requests per second, averaged over the time range: the queries of the alert and recording rules, the requests of Grafana (all its Prometheus data sources), and the other clients (the API requests Grafana did not send: scripts, other tools).',
          [
            pnow(avg(inRange('cortex_ruler_queries_total', mi)), 'Rules', 'A'),
            pnow(avg(inRange('grafana_datasource_request_total', gr('prometheus'))), 'Grafana', 'B'),
            pnow('clamp_min(%s, 0)' % avg('%s - (%s or vector(0))' % [inRange('cortex_request_duration_seconds_count', mimirReads), inRange('grafana_datasource_request_total', gr('prometheus'))]), 'Other clients', 'C'),
          ],
          unit='reqps',
          decimals=2,
        ),
        mim_kinds: bars(
          'Mimir API requests by kind',
          'The API requests over the time range, by endpoint: query (instant), query_range, labels, series, and the rest.',
          [pnow('sort_desc(0 < sum by (kind) (label_replace(%s, "kind", "$1", "route", "prometheus_api_v1_(.*)")))' % once('increase(cortex_request_duration_seconds_count{%s}[$__range])' % mimirReads), '{{kind}}', 'A')],
          decimals=0,
        ),
        mim_disk: disk(ns.mimir, 'Mimir'),
        mim_flow: series('Mimir: bytes in and out', 'Bps', 'Bytes per second: what the writers send (compressed) and what Mimir writes to disk; what its ingesters (memory) and store-gateways (blocks) hand out to the rules and queries, uncompressed, and what the API returns.', [
          pq(routes('rate', '$__rate_interval', 'cortex_request_message_bytes_sum', mi, pushRoutes), 'in: sent by writers', 'A'),
          pq(diskWrites('rate', '$__rate_interval', mi), 'in: written to disk', 'B'),
          pq(perSec('cortex_response_message_bytes_sum', mi + ', route="/cortex.Ingester/QueryStream"'), 'out: from memory', 'C'),
          pq(perSec('cortex_response_message_bytes_sum', mi + ', route="/gatewaypb.StoreGateway/Series"'), 'out: from blocks', 'D'),
          pq(perSec('cortex_response_message_bytes_sum', mimirReads), 'out: returned by the API', 'E'),
        ]),
        mim_rejected: bars(
          'Samples Mimir rejected',
          'The samples Mimir discarded over the time range, by reason (too old, out of order, a limit).',
          [pnow('sort_desc(0 < sum by (reason) (%s))' % once('increase(cortex_discarded_samples_total{%s}[$__range])' % mi), '{{reason}}', 'A')],
          decimals=0,
        ),
      },
      rows: [
        row('Metrics', [item('met_selection', 0, 0, 16, 4), item('met_store', 16, 0, 8, 4)], hideHeader=true),
        row('Where the metrics come from', [
          item('met_by_cluster', 0, 0, 24, 6),
          item('met_by_job', 0, 6, 24, 10),
          item('met_by_namespace', 0, 16, 12, 12),
          item('met_by_name', 12, 16, 12, 12),
          item('met_targets', 0, 28, 24, 10),
          item('met_trend', 0, 38, 24, 9),
        ]),
        row('Mimir: in and out', [
          item('mim_written', 0, 0, 10, 4),
          item('mim_read', 10, 0, 14, 4),
          item('mim_readers', 0, 4, 8, 6),
          item('mim_kinds', 8, 4, 8, 6),
          item('mim_disk', 16, 4, 8, 6),
          item('mim_flow', 0, 10, 16, 9),
          item('mim_rejected', 16, 10, 8, 9),
        ]),
      ],
    };

    // --- Logs -------------------------------------------------------------------
    local lokiReads = lo + ', route=~"loki_api_v1_.*", route!="loki_api_v1_push"';
    local lokiPush = ['loki_api_v1_push', 'otlp_v1_logs'];
    local lokiQueries = inRange('loki_logql_querystats_latency_seconds_count', lo);
    local logsTab = {
      title: 'Logs',
      elements: {
        log_selection: figures(
          'Last %s: $%s, namespace $namespace' % [win, cl],
          'The logs of the picked cluster and namespace over the last %s: lines and bytes per second, the streams and services that logged, and the warnings and errors per second (by the level Loki detects). A longer window would read every line of it.' % win,
          [
            { title: 'Lines/s', expr: 'sum(rate(%s[%s]))' % [lsel, win], loki: true },
            { title: 'Bytes/s', expr: 'sum(bytes_rate(%s[%s]))' % [lsel, win], loki: true, unit: 'Bps' },
            { title: 'Streams', expr: 'count(count_over_time(%s[%s]))' % [lsel, win], loki: true, decimals: 0 },
            { title: 'Services', expr: 'count(sum by (service_name) (count_over_time(%s[%s])))' % [lsel, win], loki: true, decimals: 0 },
            { title: 'Warnings/s', expr: 'sum(rate(%s%s [%s])) or vector(0)' % [lsel, warnings, win], loki: true, decimals: 2, steps: orange },
            { title: 'Errors/s', expr: 'sum(rate(%s%s [%s])) or vector(0)' % [lsel, errors, win], loki: true, decimals: 2, steps: red },
          ],
          [{ title: 'All namespaces', url: here('logs', [keep(cl), keep('job'), setAll('namespace')]) }],
        ),
        log_store: figures('Loki now', 'The whole store: the streams its ingesters hold, and the log lines per second it rejects (too old, a rate or stream limit; the reasons are under Loki: in and out).', [
          { title: 'Streams', expr: 'sum(%s)' % once('loki_ingester_memory_streams{%s}' % lo), decimals: 0 },
          { title: 'Rejected lines/s', expr: orZero(perSec('loki_discarded_samples_total', lo), ns.loki), decimals: 2, steps: orange },
        ]),
        log_by_cluster: keyed(
          'Clusters',
          'Every cluster that sends logs, over the last %s: lines and bytes per second, streams, and errors per second. A cluster opens this tab on it.' % win,
          cl,
          'Cluster',
          [
            { name: 'Lines/s', expr: 'sum by (%s) (rate(%s[%s]))' % [cl, lany, win], loki: true },
            { name: 'Bytes/s', expr: 'sum by (%s) (bytes_rate(%s[%s]))' % [cl, lany, win], loki: true, unit: 'Bps' },
            { name: 'Streams', expr: 'count by (%s) (count_over_time(%s[%s]))' % [cl, lany, win], loki: true, decimals: 0 },
            { name: 'Errors/s', expr: orNone('sum by (%s) (rate(%s%s [%s]))' % [cl, lany, errors, win], 'sum by (%s) (rate(%s[%s]))' % [cl, lany, win]), loki: true, decimals: 2, steps: red },
          ],
          [{ title: 'Logs of ${__value.raw}', url: here('logs', [setTo(cl, '${__value.raw}'), setAll('job'), setAll('namespace')]) }],
        ),
        log_by_namespace: keyed(
          'Namespaces: $%s' % cl,
          'The namespaces of the picked cluster, over the last %s: lines and bytes per second, the services that logged, and errors per second. Logs without a namespace (hosts, the journal) are the empty row. A namespace picks it for this tab and the Metrics and Events tabs.' % win,
          'namespace',
          'Namespace',
          [
            { name: 'Lines/s', expr: 'sum by (namespace) (rate(%s[%s]))' % [lpick, win], loki: true },
            { name: 'Bytes/s', expr: 'sum by (namespace) (bytes_rate(%s[%s]))' % [lpick, win], loki: true, unit: 'Bps' },
            { name: 'Services', expr: 'count by (namespace) (sum by (namespace, service_name) (count_over_time(%s[%s])))' % [lpick, win], loki: true, decimals: 0 },
            { name: 'Errors/s', expr: orNone('sum by (namespace) (rate(%s%s [%s]))' % [lpick, errors, win], 'sum by (namespace) (rate(%s[%s]))' % [lpick, win]), loki: true, decimals: 2, steps: red },
          ],
          [{ title: 'Namespace ${__value.raw}', url: here('logs', [keep(cl), keep('job'), setTo('namespace', '${__value.raw}')]) }],
        ),
        log_by_service: keyed(
          'Services: $%s, namespace $namespace' % cl,
          'The services of the picked cluster and namespace, over the last %s: lines and bytes per second, streams, warnings and errors per second. A service opens its lines in Logs Drilldown.' % win,
          'service_name',
          'Service',
          [
            { name: 'Lines/s', expr: 'sum by (service_name) (rate(%s[%s]))' % [lsel, win], loki: true },
            { name: 'Bytes/s', expr: 'sum by (service_name) (bytes_rate(%s[%s]))' % [lsel, win], loki: true, unit: 'Bps' },
            { name: 'Streams', expr: 'count by (service_name) (count_over_time(%s[%s]))' % [lsel, win], loki: true, decimals: 0 },
            { name: 'Warnings/s', expr: orNone('sum by (service_name) (rate(%s%s [%s]))' % [lsel, warnings, win], 'sum by (service_name) (rate(%s[%s]))' % [lsel, win]), loki: true, decimals: 2, steps: orange },
            { name: 'Errors/s', expr: orNone('sum by (service_name) (rate(%s%s [%s]))' % [lsel, errors, win], 'sum by (service_name) (rate(%s[%s]))' % [lsel, win]), loki: true, decimals: 2, steps: red },
          ],
          [{ title: 'Open ${__value.raw} in Logs Drilldown', url: logsDrilldown('${__value.raw}') }],
          keyWidth=260,
        ),
        log_by_level: bars(
          'Levels: $%s, namespace $namespace' % cl,
          'Lines per second by the level Loki detects in them, over the last %s; "unknown" when a line names none. Services write the same level in different spellings (error, ERROR).' % win,
          [lnow('sort_desc(sum by (detected_level) (rate(%s[%s])))' % [lsel, win], '{{detected_level}}', 'A')],
          decimals=2,
          rows=true,
        ),
        log_errors: logLines(
          'Newest errors: $%s, namespace $namespace' % cl,
          'The newest error lines of the picked cluster and namespace, from the last 15 minutes whatever the time range (a longer search would read every line of it).',
          '%s%s' % [lsel, errors],
          timeFrom='15m',
        ),
        lok_written: figures('Written into Loki', 'What Loki took in over the time range: the log lines and their bytes, the bytes the writers sent (push and OTLP request bodies, compressed), the bytes it stored as compressed chunks, and what its pods wrote to disk (write-ahead log, chunks, index).', [
          { title: 'Lines', expr: orZero(inRange('loki_distributor_lines_received_total', lo), ns.loki), decimals: 0 },
          { title: 'Log bytes', expr: orZero(inRange('loki_distributor_bytes_received_total', lo), ns.loki), unit: 'decbytes' },
          { title: 'Sent', expr: orZero(routes('increase', '$__range', 'loki_request_message_bytes_sum', lo, lokiPush), ns.loki), unit: 'decbytes' },
          { title: 'Stored', expr: orZero(inRange('loki_ingester_chunk_stored_bytes_total', lo), ns.loki), unit: 'decbytes' },
          { title: 'To disk', expr: diskWrites('increase', '$__range', lo), unit: 'decbytes' },
        ]),
        lok_read: figures('Read out of Loki', 'What was read out of Loki over the time range: the queries it ran (log and metric queries, labels, stats; the rules and Grafana among them) and how many Grafana sent; the lines its ingesters handed out from memory, the chunk bytes read from the cache and storage, and the bytes the API returned.', [
          { title: 'Queries', expr: orZero(lokiQueries, ns.loki), decimals: 0 },
          { title: 'From Grafana', expr: orZero(inRange('grafana_datasource_request_total', gr('loki')), ns.grafana), decimals: 0 },
          { title: 'Lines from memory', expr: orZero(inRange('loki_logql_querystats_ingester_sent_lines_total', lo), ns.loki), decimals: 0 },
          { title: 'Chunks read', expr: orZero(inRange('loki_chunk_fetcher_fetched_size_bytes_sum', lo), ns.loki), unit: 'decbytes' },
          { title: 'Returned', expr: orZero(inRange('loki_response_message_bytes_sum', lokiReads), ns.loki), unit: 'decbytes' },
        ]),
        lok_readers: bars(
          'Who reads Loki',
          'Queries per second, averaged over the time range: the evaluations of the Loki rules, the requests of Grafana (all its Loki data sources), and the other clients (the queries neither of them sent).',
          [
            pnow(avg(inRange('loki_prometheus_rule_evaluations_total', lo)), 'Rules', 'A'),
            pnow(avg(inRange('grafana_datasource_request_total', gr('loki'))), 'Grafana', 'B'),
            pnow('clamp_min(%s, 0)' % avg('%s - (%s or vector(0)) - (%s or vector(0))' % [lokiQueries, inRange('loki_prometheus_rule_evaluations_total', lo), inRange('grafana_datasource_request_total', gr('loki'))]), 'Other clients', 'C'),
          ],
          unit='reqps',
          decimals=2,
        ),
        lok_kinds: bars(
          'Loki queries by kind',
          'The queries over the time range, by type (metric, filter, limited: log lines; labels, series, stats, volume) and range (instant or range).',
          [pnow('sort_desc(0 < sum by (type, range) (%s))' % once('increase(loki_logql_querystats_latency_seconds_count{%s}[$__range])' % lo), '{{type}} {{range}}', 'A')],
          decimals=0,
        ),
        lok_disk: disk(ns.loki, 'Loki'),
        lok_flow: series('Loki: bytes in and out', 'Bps', 'Bytes per second: the log text Loki receives, what the writers send (compressed), what it stores as chunks and writes to disk; the chunk bytes its queries read (cache and storage) and what the API returns.', [
          pq(perSec('loki_distributor_bytes_received_total', lo), 'in: log text', 'A'),
          pq(routes('rate', '$__rate_interval', 'loki_request_message_bytes_sum', lo, lokiPush), 'in: sent by writers', 'B'),
          pq(perSec('loki_ingester_chunk_stored_bytes_total', lo), 'in: stored as chunks', 'C'),
          pq(diskWrites('rate', '$__rate_interval', lo), 'in: written to disk', 'D'),
          pq(perSec('loki_chunk_fetcher_fetched_size_bytes_sum', lo), 'out: chunks read', 'E'),
          pq(perSec('loki_response_message_bytes_sum', lokiReads), 'out: returned by the API', 'F'),
        ]),
        lok_rejected: bars(
          'Lines Loki rejected',
          'The log lines Loki discarded over the time range, by reason (too old, a rate or stream limit, a line too long).',
          [pnow('sort_desc(0 < sum by (reason) (%s))' % once('increase(loki_discarded_samples_total{%s}[$__range])' % lo), '{{reason}}', 'A')],
          decimals=0,
        ),
      },
      rows: [
        row('Logs', [item('log_selection', 0, 0, 16, 4), item('log_store', 16, 0, 8, 4)], hideHeader=true),
        row('Where the logs come from', [
          item('log_by_cluster', 0, 0, 24, 6),
          item('log_by_namespace', 0, 6, 12, 10),
          item('log_by_service', 12, 6, 12, 10),
          item('log_by_level', 0, 16, 8, 10),
          item('log_errors', 8, 16, 16, 10),
        ]),
        row('Loki: in and out', [
          item('lok_written', 0, 0, 12, 4),
          item('lok_read', 12, 0, 12, 4),
          item('lok_readers', 0, 4, 8, 6),
          item('lok_kinds', 8, 4, 8, 6),
          item('lok_disk', 16, 4, 8, 6),
          item('lok_flow', 0, 10, 16, 9),
          item('lok_rejected', 16, 10, 8, 9),
        ]),
      ],
    };

    // --- Events -----------------------------------------------------------------
    local count(by, sel) = 'sum %s(count_over_time(%s[$__range]))' % [by, sel];
    local eventsTab = {
      title: 'Events',
      elements: {
        evt_figures: figures(
          'Events: $%s, namespace $namespace' % cl,
          'The Kubernetes events of the picked cluster and namespace over the time range: all of them, the warnings, and how many reasons and namespaces they span.',
          [
            { title: 'Events', expr: count('', esel) + ' or vector(0)', loki: true, decimals: 0 },
            { title: 'Warnings', expr: count('', ewarn) + ' or vector(0)', loki: true, decimals: 0, steps: orange },
            { title: 'Reasons', expr: 'count(%s)' % count('by (reason) ', esel), loki: true, decimals: 0 },
            { title: 'Namespaces', expr: 'count(%s)' % count('by (namespace) ', esel), loki: true, decimals: 0 },
          ],
          [{ title: 'All namespaces', url: here('events', [keep(cl), keep('job'), setAll('namespace')]) }],
        ),
        evt_trend: series(
          'Events over time: $%s, namespace $namespace' % cl,
          'short',
          'The Kubernetes events of the picked cluster and namespace, by type.',
          [lrange('sum by (level) (count_over_time(%s[$__auto]))' % esel, '{{level}}', 'A')],
        ),
        evt_by_cluster: keyed(
          'Clusters',
          'Every cluster that sends Kubernetes events: events and warnings over the time range. A cluster opens this tab on it.',
          cl,
          'Cluster',
          [
            { name: 'Events', expr: count('by (%s) ' % cl, events(', %s=~".+"' % cl)), loki: true, decimals: 0 },
            { name: 'Warnings', expr: orNone(count('by (%s) ' % cl, events(', %s=~".+", %s' % [cl, cfg.eventsWarning])), count('by (%s) ' % cl, events(', %s=~".+"' % cl))), loki: true, decimals: 0, steps: orange },
          ],
          [{ title: 'Events of ${__value.raw}', url: here('events', [setTo(cl, '${__value.raw}'), setAll('job'), setAll('namespace')]) }],
        ),
        evt_by_namespace: keyed(
          'Namespaces: $%s' % cl,
          'The namespaces of the picked cluster: events and warnings over the time range. A namespace picks it for this tab and the Metrics and Logs tabs.',
          'namespace',
          'Namespace',
          [
            { name: 'Events', expr: count('by (namespace) ', events(', ' + pick)), loki: true, decimals: 0 },
            { name: 'Warnings', expr: orNone(count('by (namespace) ', events(', %s, %s' % [pick, cfg.eventsWarning])), count('by (namespace) ', events(', ' + pick))), loki: true, decimals: 0, steps: orange },
          ],
          [{ title: 'Namespace ${__value.raw}', url: here('events', [keep(cl), keep('job'), setTo('namespace', '${__value.raw}')]) }],
        ),
        evt_by_reason: keyed(
          'Reasons: $%s, namespace $namespace' % cl,
          'Why the events of the picked cluster and namespace happened: events and warnings per reason over the time range.',
          'reason',
          'Reason',
          [
            { name: 'Events', expr: count('by (reason) ', esel), loki: true, decimals: 0 },
            { name: 'Warnings', expr: orNone(count('by (reason) ', ewarn), count('by (reason) ', esel)), loki: true, decimals: 0, steps: orange },
          ],
        ),
        evt_newest: logLines(
          'Newest events: $%s, namespace $namespace' % cl,
          'The newest Kubernetes events of the picked cluster and namespace.',
          esel,
        ),
      },
      rows: [
        row('Events', [item('evt_figures', 0, 0, 8, 8), item('evt_trend', 8, 0, 16, 8)], hideHeader=true),
        row('Where the events come from', [
          item('evt_by_cluster', 0, 0, 8, 9),
          item('evt_by_namespace', 8, 0, 8, 9),
          item('evt_by_reason', 16, 0, 8, 9),
          item('evt_newest', 0, 9, 24, 12),
        ]),
      ],
    };

    // --- Traces -----------------------------------------------------------------
    local tempoReads = te + ', route=~"api_.*"';
    local recentTraces =
      panel.base('table', 'Recent traces')
      + panel.withDescription('The newest traces Tempo holds (TraceQL `{}`), whichever cluster sent them. A trace ID opens the trace.')
      + panel.withTargets([
        query.base('tempo', { queryType: 'traceql', query: '{}', limit: 20, tableType: 'traces', filters: [] })
        + query.withDatasource(cfg.tempoDatasource)
        + query.withRefId('A'),
      ]);
    local tracesTab = {
      title: 'Traces',
      elements: {
        trc_figures: figures('Spans in the time range', 'The spans Tempo received over the time range, the traces it started, and the spans it refused (the receiver could not take them) or discarded (a limit, too late). Every cluster that sends counts.', [
          { title: 'Received', expr: orZero(inRange('tempo_distributor_spans_received_total', te), ns.tempo), decimals: 0 },
          { title: 'Traces', expr: orZero(inRange('tempo_ingester_traces_created_total', te), ns.tempo), decimals: 0 },
          { title: 'Refused', expr: orZero(inRange('tempo_receiver_refused_spans', te), ns.tempo), decimals: 0, steps: orange },
          { title: 'Discarded', expr: orZero(inRange('tempo_discarded_spans_total', te), ns.tempo), decimals: 0, steps: orange },
        ]),
        trc_store: figures('Tempo now', 'The whole store: the traces its ingesters hold in memory, the blocks in its blocklist, and the bytes and objects in its storage.', [
          { title: 'Live traces', expr: 'sum(%s)' % once('tempo_ingester_live_traces{%s}' % te), decimals: 0 },
          { title: 'Blocks', expr: 'sum(max by (tenant) (tempodb_blocklist_length{%s}))' % te, decimals: 0 },
          { title: 'Stored', expr: 'sum(max by (tenant) (tempodb_backend_bytes_total{%s}))' % te, unit: 'decbytes' },
          { title: 'Objects', expr: 'sum(max by (tenant) (tempodb_backend_objects_total{%s}))' % te, decimals: 0 },
        ]),
        trc_by_receiver: bars(
          'Spans by receiver',
          'The spans Tempo accepted over the time range, by receiver and transport (OTLP gRPC or HTTP, Jaeger, Zipkin).',
          [pnow('sort_desc(0 < sum by (receiver, transport) (%s))' % once('increase(tempo_receiver_accepted_spans{%s}[$__range])' % te), '{{receiver}} / {{transport}}', 'A')],
          decimals=0,
        ),
        trc_spans: series('Spans per second', 'short', 'The spans Tempo receives, refuses and discards per second; zero while Tempo runs and nothing sends traces.', [
          pq(orZero(perSec('tempo_distributor_spans_received_total', te), ns.tempo), 'received', 'A'),
          pq(orZero(perSec('tempo_receiver_refused_spans', te), ns.tempo), 'refused', 'B'),
          pq(orZero(perSec('tempo_discarded_spans_total', te), ns.tempo), 'discarded', 'C'),
        ]),
        trc_recent: recentTraces,
        tmp_written: figures('Written into Tempo', 'What Tempo took in over the time range: the bytes of the spans its distributors received, what its ingesters flushed to blocks, and what compaction wrote.', [
          { title: 'Received', expr: orZero(inRange('tempo_distributor_bytes_received_total', te), ns.tempo), unit: 'decbytes' },
          { title: 'Flushed', expr: orZero(inRange('tempo_ingester_flush_size_bytes_sum', te), ns.tempo), unit: 'decbytes' },
          { title: 'Compacted', expr: orZero(inRange('tempodb_compaction_bytes_written_total', te), ns.tempo), unit: 'decbytes' },
          { title: 'To disk', expr: diskWrites('increase', '$__range', te), unit: 'decbytes' },
        ]),
        tmp_read: figures('Read out of Tempo', 'What was read out of Tempo over the time range: the queries its frontend ran (trace lookups, searches, metrics), the requests Grafana sent, and the bytes the API returned.', [
          { title: 'Queries', expr: orZero(inRange('tempo_query_frontend_queries_total', te), ns.tempo), decimals: 0 },
          { title: 'From Grafana', expr: orZero(inRange('grafana_datasource_request_total', gr('tempo')), ns.grafana), decimals: 0 },
          { title: 'Returned', expr: orZero(inRange('tempo_response_message_bytes_sum', tempoReads), ns.tempo), unit: 'decbytes' },
        ]),
        tmp_kinds: bars(
          'Tempo queries by kind',
          'The queries over the time range, by kind (traces: a lookup by ID; search; metrics).',
          [pnow('sort_desc(0 < sum by (op) (%s))' % once('increase(tempo_query_frontend_queries_total{%s}[$__range])' % te), '{{op}}', 'A')],
          decimals=0,
        ),
        tmp_disk: disk(ns.tempo, 'Tempo'),
        tmp_flow: series('Tempo: bytes in and out', 'Bps', 'Bytes per second: the spans Tempo receives, what its ingesters flush to blocks, and what the API returns.', [
          pq(orZero(perSec('tempo_distributor_bytes_received_total', te), ns.tempo), 'in: received', 'A'),
          pq(orZero(perSec('tempo_ingester_flush_size_bytes_sum', te), ns.tempo), 'in: flushed to blocks', 'B'),
          pq(orZero(perSec('tempo_response_message_bytes_sum', tempoReads), ns.tempo), 'out: returned by the API', 'C'),
        ]),
      },
      rows: [
        row('Traces', [item('trc_figures', 0, 0, 14, 4), item('trc_store', 14, 0, 10, 4)], hideHeader=true),
        row('Where the traces come from', [
          item('trc_by_receiver', 0, 0, 8, 8),
          item('trc_spans', 8, 0, 16, 8),
          item('trc_recent', 0, 8, 24, 8),
        ]),
        row('Tempo: in and out', [
          item('tmp_written', 0, 0, 14, 4),
          item('tmp_read', 14, 0, 10, 4),
          item('tmp_kinds', 0, 4, 8, 7),
          item('tmp_flow', 8, 4, 8, 7),
          item('tmp_disk', 16, 4, 8, 7),
        ]),
      ],
    };

    // --- variables --------------------------------------------------------------
    // the drill filters sit in the controls menu, so the top bar stays short;
    // the panel titles say what is picked
    local filter(name, label, description, expr) =
      variable.query.new(name)
      + variable.query.withRangeQuery(expr, name)
      + {
        spec+: {
          label: label,
          description: description,
          hide: 'inControlsMenu',
          skipUrlSync: false,
          multi: false,
          includeAll: true,
          allValue: '.*',
          current: { text: 'All', value: '$__all' },
          options: [],
          sort: 'alphabeticalAsc',
          allowCustomValue: true,
        },
      };
    local variables = [
      filter('job', 'Job', 'The scrape job the Metrics tab shows; a click on a job in its tables picks one.', 'count by (job) (count_over_time(scrape_samples_post_metric_relabeling{%s, %s}[$__range]))' % [pick, nsSel]),
      filter('namespace', 'Namespace', 'The namespace the Metrics, Logs and Events tabs show; a click on a namespace in their tables picks one.', 'count by (namespace) (count_over_time(kube_pod_info{%s}[$__range]))' % pick),
      { kind: 'DatasourceVariable', spec: { name: 'tempo_datasource', label: 'Traces', pluginId: 'tempo', hide: 'inControlsMenu', refresh: 'onDashboardLoad', skipUrlSync: false, multi: false, includeAll: false, current: { text: '', value: '' }, options: [], regex: '', allowCustomValue: true } },
    ];

    {
      tabs: [metricsTab, logsTab, eventsTab, tracesTab],
      variables: variables,
      here:: here,
      setAll:: setAll,
      logsDrilldown:: logsDrilldown,
    },
}
