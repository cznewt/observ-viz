# Packs (mixins)

A **pack** is an observ-lib-style mixin built from signals. The `packs/` tree
mirrors the [alloy-resources](https://github.com/cznewt/alloy-resources)
module catalog — one Alloy module ≈ one observ-viz pack.

```jsonnet
g.packs.system.linux.new({ selector: 'job="node"' })
```

returns:

```
{
  signals,                                  // the signal map
  grafana: { elements, layout, dashboard, groups },
  prometheus: { alerts },
  asMonitoringMixin(),                      // { grafanaDashboards+, prometheusAlerts+ }
}
```

`new(config)` accepts `{ uid, dashboardTitle, dashboardTags, datasource,
selector, varMetric }` and produces a self-contained dashboard (with
`datasource` + `job` variables).

Optional, on every pack built through `libs/common-lib/filters.libsonnet`:

| key | effect |
| --- | --- |
| `varLabels` | cascading filter variables, e.g. `['namespace', 'pod']`; each one is a `label_values()` query scoped by `job` and the variables before it, and each is appended to the query selector |
| `legendLabels` | series legend built from labels, e.g. `['namespace', 'pod']` -> `{{namespace}} / {{pod}}` |
| `overviewSignals` | the signals a reference board shows as columns of its instances table. Each must return one series per row, so write them as plain aggregations (`sum(...)`, which the table groups by the row labels); a signal grouped by finer labels (`by (pod)`, `by (code)`) shows one of its series per row. `kubernetes.cadvisor`'s `ov_` signals are the pattern, and `tests/packs.py` checks it |
| `description`, `references` | the dashboard description, and on a tabbed board one link-bar link per reference (`{title, url, description?}`, the description as its tooltip) |
| `tabbed` | lay the board out as tabs (see the board spec below) instead of one row per signal group |
| `rowLabels`, `instanceLabel` | what one row of the instances table is, e.g. `['namespace', 'pod']` |
| `overviewLeadGroups`, `overviewExtraGroups` | a composer's own rows at the top / bottom of the Overview tab: `[{title, width, height, elements, hideHeader?, when?}]`; `when` names a hidden presence variable (`has_kubernetes`) the row waits for. `overviewInstancesTitle` titles the instances row under lead rows |
| `overviewPods` | on a tabbed board scoped by `job` (default `true`): the shared pod rows of `libs/common-lib/podrows.libsonnet` (Pods table, Resources, Logs) for the pods behind the selected job - hidden `job_cluster` / `job_namespace` / `job_pod` variables off `varMetric{job=~"$job", pod!=""}`, every row gated on `has_pods`. `false` drops them (the cluster and pod boards); a composer passing `overviewLeadGroups` replaces them |
| `podMetric` | the pods for the pod rows on a tabbed board that is not scoped by `job` (`groupVar: 'cluster'`, a workload board built on kube-state-metrics): a series selector whose `pod` label lists them, e.g. `kube_pod_container_status_ready{cluster=~"$cluster", namespace=~"$namespace", container=~"$server"}`. It replaces `varMetric{job=~"$job", pod!=""}` in the hidden variables above (Valheim, Minecraft, Pangolin, WordPress) |
| `folderPath` | where the board is filed, as an ancestor chain: `[{uid, title}, ...]` ending in the folder itself |
| `runbookBaseUrl` | where an alerting rule without a `runbook_url` of its own links (default `https://cznewt.github.io/observ-viz/`). Every rule the pack renders (`prometheus.alerts`, `asMonitoringMixin()`) carries `runbook_url` = `<base>runbooks/<alert>/`, the alert's page on the docs site, so Alertmanager, Grafana and notifications show a runbook link. A rule written with its own `runbook_url` keeps it. `''` renders no link. A library outside observ-viz sets it to its own docs site or to `''`: the observ-viz site only has pages for observ-viz's alerts |
| `grafanaUrl` | the Grafana the pack's board is in, e.g. `https://observ.example`. With it, every alerting rule without a `dashboard_url` of its own gets one: `<grafanaUrl>/d/<uid>`, plus `var-<label>=<value>` for each label the firing alert has among the board's variables (`cluster`, `namespace`, `job`, `pod`, `ingress`, `instance`), filled in by the ruler. Unset (the default), the rules carry no board link. |

## The board

A pack renders one board, and the same board everywhere, so a reader who knows
one knows them all.

**Header.** `datasource` and `job` variables, then one cascading filter variable
per `varLabels` entry - each a `label_values()` query scoped by `job` and the
variables before it, and each appended to every query's selector.

**Tabs** (`config.tabbed`, the default for component packs):

| Tab | Holds |
| --- | --- |
| Overview | the pod rows (Pods, Resources, Logs) for the pods behind the selected job, where there are any - or a composer's own lead rows (`overviewLeadGroups`) - then an instances table: one row per `rowLabels` identity, a column per `overviewSignals` entry, each an instant query joined on that identity. A signal group the pack itself calls "Overview" folds in below, then `overviewExtraGroups`. What the board is and its references are no panels: they are the dashboard description and links in the link bar. |
| one per signal group | that group's signal table (name, unit, description, and the query as written, with the filter variables left as `...`), then the group's panels |
| Runbooks | the pack's alerting rules and their runbook links, when `docTabs` is on |

Without `tabbed` the same content is one `RowsLayout` row per signal group.

### Optional sections

Not every target has every exporter: a Kubernetes service has cAdvisor and
kubelet series, the same service on a host has neither, and logs only exist
where a logs datasource is wired up. Those sections are **optional tabs**, and a
pack declares them next to its groups:

```jsonnet
pack.build(cfg, signals, groups, alerts, rules, [
  {
    title: 'Containers',
    presence: { label: 'pod', query: 'container_cpu_usage_seconds_total{%(selector)s}' },
    width: 12, height: 7,
    elements: { ... },
  },
])
```

Each entry is gated one of three ways:

* **`presence`** - the pack adds a hidden `has_<tab>` variable holding
  `label_values(<query>, <label>)`, and the tab renders only when it is not
  empty. Use this when the tab's own panels would look empty rather than absent
  (a marker metric decides).
* **nothing** - the tab gets `showIfData()`, Grafana's conditional rendering:
  it appears only when its own queries return data.
* **`alwaysShow: true`** - no gate.

An entry carries either `elements` (one grid) or `groups` (rows inside the tab).
`libs/service-observ-lib` is the worked example: one board per service with
Kubernetes / Containers / Docker / systemd / Host process / Go runtime /
Windows / Logs tabs, each gated this way, so the same pack covers a service in
Kubernetes and the same service on a host.

## System overviews

`libs/system-overview-lib` is not a pack of signals but a board per system: a
summary of what is wrong, then a tile per component with its status (from its
firing alerts and the health of its targets), what it takes in and puts out, and
a link to the component's own board; the status over time, the pods and their
logs below, and an Alerts tab. When the components name what they depend on
(`dependsOn`), a map under the summary draws them as a node graph, each node in
its tile's colour, with an arrow to every component it needs.

| Library | System |
| --- | --- |
| `overview.monitoring` | the monitoring stack: Alloy, Mimir, Loki, Tempo, alerting, Grafana, monitor-tools, with a map of what each needs (a site adds its own parts; `podScoped` and `stackNamespaceFrom` for a stack in one namespace, or two stacks in one cluster), and a Telemetry flow row (what each cluster sends, metrics / logs / traces into the stores, what they reject, the largest sources); Metrics, Logs, Events and Traces tabs count the telemetry per cluster, job, namespace and service, drill into it (Job and Namespace filters, Metrics and Logs Drilldown) and show what each store writes, what is read out of it and by whom, and its disk |
| `overview.kubernetes` | the Kubernetes control plane: API server, etcd, scheduler, controller manager, CoreDNS, kubelets, kube-proxy; its map shows what each talks to, and `extraComponents` / `extraDependsOn` add a site's own parts (the hypervisors, the storage) |
| `overview.system` | your own: `components: [...]` is required (the library's README documents a component) |

Every board has a **System overviews** menu that lists the others, and so does
the Home dashboard (`base.home`, unless `systemOverviews: false`).

They render no alerting rules: a component's status reads the alerts the other
packs define.

## Analysis methods

`libs/analysis-observ-lib` holds the methods that own no metrics and read
someone else's. Each takes a *source profile*, so one board covers any
instrumentation with the right shape:

| Method | Profile says | Boards |
| --- | --- | --- |
| `analysis.red` | request counter, how failures are marked, latency histogram, the dimension to group by | OpenTelemetry HTTP, Prometheus client, ingress-nginx, F5 NGINX Ingress Controller, Django, Grafana, API server, Tempo service graph |
| `analysis.use` | the four resources and how each is measured | node_exporter, cAdvisor |
| `analysis.anomaly` | the series to watch | process, requests |
| `analysis.golden` | the four signals and where each comes from | Kubernetes API server, Linux node, ingress-nginx, F5 NGINX Ingress Controller, container |
| `analysis.burnRate` | recorded burn-rate windows, or an availability and its objective | Kubernetes API server (the `kubernetes.cluster` or kubernetes-mixin burn-rate rules), Pyrra |
| `analysis.capacity` | one quantity that shrinks, or used against total | filesystems, free node memory, certificates; cluster and node CPU and memory, workload memory |
| `analysis.capacityPlan` | what a row is, and the resources it is measured in | clusters, nodes, applications |

Golden signals is RED plus the one RED leaves out: saturation, the leading
signal that latency and errors follow. Burn rate answers whether an SLO is
worth waking someone for, with the Google SRE workbook's four
multi-window pairs (14.4 / 6 / 3 / 1, each long window confirmed by a short
one). Capacity answers two questions, chosen by the source's `kind`. An
`exhaustion` source is one quantity that shrinks, and its "time left" carries a
trailing `> 0`, a filter rather than a comparison, so a quantity that is flat or
growing drops out instead of reading as infinite. A `utilisation` source is used
against total, and the board says how full it is, how full it was `past` ago and
where the line through the two puts it in `ahead` - the capacity planning
question, ported from the service catalog's capacity-mixin. That mixin's future
column repeated the present rather than predicting it. Here it is a straight line,
blank where there is no past to draw it from, and the alert reads the same
expression: over the band, unless the line takes it back under.

Capacity plan is the same conversation for the whole fleet at one moment: one
table of clusters, nodes or applications per resource, under three counts of how
many are under 30 percent, between 30 and 70, and over 70. Aggregation, interval,
past and future are board variables. Now is the aggregation of the hourly value
over the interval, Past the same window `past` ago, and Future the straight line
through the two, carried `future` ahead. Future is deliberately not
`predict_linear`: a regression over sparse data is wild, where the line leaves
the cell blank when there is no past to draw it from. An application is measured
against its request and limit, and one without a request has no percentage and is
in none of the three counts. Links from a row lead to the `analysis.capacity`
board with that row's history.

The same idea appears inside a pack where one thing reports two ways:
`networking.kong` takes `implementation: 'prometheus' | 'prometheus2' |
'opentelemetry'`. The signals are the same either way; the ones an
implementation cannot answer (Kong's own shared dictionaries, its datastore,
the gateway-versus-upstream latency split) are left out rather than left blank.

RED and anomaly each have three entry points, because a service usually wants a
fragment rather than a board of its own:

```jsonnet
local red = g.libs.analysis.red;
local cfg = { source: g.libs.analysis.sources.red.ingressNginx, service: 'ingress',
              ruleSelector: 'job=~".*ingress.*"', errorRatio: 0.02, latency: 0.5 };

red.new(cfg)                  // a board: the three numbers, then a row per route
red.elements(cfg, 'red_')     // a fragment: rate, errors, duration
red.alerts(cfg)               // the rule group: failures, latency, traffic gone
```

The board's per-route tab is one row repeated over the source's first dimension
(`http_route`, `ingress`, `view`, ...), so selecting three routes in the
variable gives three rows of the same three panels. `perRoute: false` drops it.

The anomaly method takes the same shape:

```jsonnet
local anomaly = g.libs.analysis.anomaly;
local cfg = {
  service: 'redis',
  selector: 'namespace="global-monitor-redis"',
  ruleSelector: 'namespace="global-monitor-redis"',   // rules cannot use $vars
  baseline: '1d', z: 3, 'for': '15m',
  series: [{ key: 'clients', title: 'Connected clients', unit: 'short',
             expr: 'sum by (pod) (redis_connected_clients{%(queriesSelector)s})' }],
};

anomaly.new(cfg)                 // a board: a tab per series
anomaly.elements(cfg, 'anom_')   // a fragment: the element map for someone else's board
anomaly.alerts(cfg)              // the rule group: one alert per series
```

Each series is compared with its own past: the baseline is the rolling mean
over `baseline`, the band is that mean plus or minus `z` standard deviations,
and the alert fires when the z-score stays outside it for `for`. Nothing is
compared with a fixed threshold, so the same config works for a service doing
five requests a second and one doing five thousand.

## Catalog

| Group | Packs |
|-------|-------|
| `databases.kv` | `etcd`, `memcached`, `redis` |
| `databases.sql` | `mysql`, `postgres` |
| `databases.timeseries` | `loki`, `mimir`, `tempo`, `pyroscope` (the LGTM stack) |
| `collector` | `alloy` |
| `system` | `linux` (node-exporter), `docker` (cAdvisor), `windows`, `cloudstack` (cloudstack-observ-lib) — Apache CloudStack clouds, from the management server's exporter: hosts, primary and secondary storage, addresses and VLANs, VMs, domains; 9 alerts with promtool tests |
| `kubernetes` | `pod`, `cadvisor` |
| `runtimes` | `golang`, `jvm`, `python`, `dotnet`, `nodejs` |
| `infra` | `prometheus` |
| `messageBus` | `strimzi.kafka`, `strimzi.kraft`, `strimzi.consumerLag`, `strimzi.operators` (strimzi-observ-lib) — Kafka run by Strimzi: brokers, the KRaft quorum, consumer lag, the operators |
| `storage` | `ceph` (ceph-observ-lib, under Ceph's LGPL-2.1 or LGPL-3: a port of Ceph's ceph-mixin) — Ceph clusters by their cluster label: health, monitors, managers, OSDs and their latency, placement groups, pools, hosts; Ceph's 99 alerts unchanged but for two joins on the cluster |
| _cross-cutting_ | `alerts` (alerts-observ-lib), `logs` (logs-lib) — signals + annotations + reusable panels, built on common-lib |
| _Sentry_ | `sentry` (sentry-lib) — errors, issues, events, performance, release health and usage from the Sentry datasource |

## Alerts behind Grafana Alloy

Alloy runs most exporters inside itself (`prometheus.exporter.unix`, `.mysql`,
`.elasticsearch`, `.cadvisor`, `.blackbox`, ...). Then `up` belongs to the scrape of
Alloy's own endpoint and stays 1 when the service or the exporter is broken, and a
pushing Alloy that stops leaves no `up` at all. The packs' alerts take that into account,
and their promtool tests (`libs/<pack>/tests/test_alerts*.yml`, run by
`just lib-alerts`) use series labelled the way Alloy's integrations label them.

- **`alloyEmbedded: true`** (`system.docker`, `monitoring.blackboxExporter`): leaves out
  `CadvisorDown` and `BlackboxConfigReloadFailed`, which can't work inside Alloy. A broken
  component shows as `collector.alloy`'s `AlloyComponentUnhealthy` instead.
- **`ElasticsearchDown`** fires on the exporter's failed health query
  (`elasticsearch_cluster_health_up == 0`) as well as on its own target down.
- **`NodeStoppedReporting`** (`system.linux`): a host that sent node metrics during
  `stoppedReportingWindow` (1d) and sends none now.

Parameters, with their defaults:

| Pack | Parameters |
|---|---|
| `system.linux` | `fsFillingUpWarningPercent` 40, `fsFillingUpCriticalPercent` 20, `fsAlmostOutOfSpaceWarningPercent` 5, `fsAlmostOutOfSpaceCriticalPercent` 3, `fsExcludeMountpoints` '' (a regex of mountpoints the four filesystem space alerts leave out); `swapWarningPercent` 95, `swapCriticalPercent` 99, `memoryCriticalPercent` 99, `conntrackCriticalPercent` 85; `auditLogMountpoint` '/var/log/audit', `auditLogWarningFreePercent` 55, `auditLogCriticalFreePercent` 50; `linkFlapExcludeDevices` (container, bridge and guest interfaces); `stoppedReportingWindow` '1d' |
| `databases.sql.mysql` | `connectionsWarningRatio` 0.8, `connectionsCriticalRatio` 0.9, `replicationLagWarningSeconds` 300, `replicationLagCriticalSeconds` 900 |
| `databases.sql.postgres` | `replicationLagWarningSeconds` 300, `replicationLagCriticalSeconds` 900 |
| `databases.search.elasticsearch` | `snapshotMaxAgeHours` 26, `unassignedShardsFor` '30m' |
| `system.windows` | `diskFreeWarningPercent` 10, `diskFreeCriticalPercent` 5, `diskExcludeVolumes` 'HarddiskVolume.+' |
| `system.docker`, `monitoring.blackboxExporter` | `alloyEmbedded` false |

The alerts they drive:

| Pack | Alerts |
|---|---|
| `system.linux` | `NodeSwapHighUtilization`, `NodeMemoryCriticalUtilization`, `NodeFilesystemBecameReadOnly`, `NodeAuditLogFilesystemSpaceLow` (CIS-hardened hosts), `NodeNetworkLinkFlapping`, `NodeConntrackTableCritical`, `NodeStoppedReporting` |
| `collector.alloy` | `AlloyComponentUnhealthy` |
| `databases.sql.mysql` | `MysqlConnectionsNearLimit`, `MysqlReplicationNotRunning`, `MysqlReplicationLag` (both the `slave_` and the `replica_` names), `MysqlGaleraNotPrimary`, `MysqlGaleraNotReady`, `MysqlGaleraNotSynced`, `MysqlGaleraClusterShrank` |
| `databases.sql.postgres` | `PostgresReplicationLag` |
| `databases.document.mongodb` | `MongodbReplicaSetWithoutPrimary` |
| `databases.search.elasticsearch` | `ElasticsearchSnapshotTooOld`, `ElasticsearchUnassignedShards` |
| `system.windows` | `WindowsDiskAlmostFull`, `WindowsClusterNodeDown`, `WindowsClusterResourceFailed`, `WindowsClusterGroupNotOnline` (collector `mscluster`), `IisAppPoolNotRunning` (collector `iis`) |

## Adding a pack

A pack is ~60 lines: define signals, group them, call `pack.build`:

```jsonnet
local pack = import 'packs/_pack.libsonnet';
local signal = import 'signal/main.libsonnet';
{
  new(config={}):
    local cfg = { uid: 'observ-viz-foo', dashboardTitle: 'Foo',
                  dashboardTags: ['foo'], datasource: '${datasource}',
                  selector: 'job=~"$job"', varMetric: 'foo_up' } + config;
    local sig(name, expr, unit) =
      signal.new(name, 'prometheus', cfg.datasource, expr, unit).filteringSelector(cfg.selector);
    local signals = {
      qps: sig('Requests', 'sum(rate(foo_requests_total{%(queriesSelector)s}[$__rate_interval]))', 'reqps'),
    };
    pack.build(cfg, signals, [
      { title: 'Traffic', width: 12, height: 8, elements: {
        qps: signals.qps.asTimeSeries('Requests/s') } },
    ]),
}
```

Generic `g.query.base(kind, spec)` means a pack can target any datasource, and
`g.panel.base(kind, title)` any panel — no library change needed.
