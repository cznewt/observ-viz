# system-overview-lib

One board per system, to see at a glance what is wrong and how much flows
through it.

**Status tab**

- **Summary**: the critical / high and the warning alerts firing, the components
  down or broken, degraded and without data. Green at zero; the alert counts
  open the Alerts tab.
- **Map**, when the components name what they depend on: a node per component
  in its tile's colour with its status inside, and an arrow to each component
  it needs; a click opens the component's board ([Map](#map)).
- **Components**: a block each, with
  - a **status tile** that opens the component's own board:

    | Status | When |
    |---|---|
    | down (dark red) | it reports, but every target is unhealthy |
    | broken (red) | a critical or high alert fires |
    | degraded (yellow) | a warning fires, or some targets are unhealthy |
    | ok (green) | healthy, nothing firing |
    | no data (grey) | nothing reports for it |

    The worst one that applies wins.
  - what it **takes in** (↓, blue) and **puts out or holds** (↑, purple), each
    with a sparkline.
- the preset's own **rows** (`rows`), then the **status over time** of every
  component and the Pods, Resources and Logs rows (`podrows`) of the components
  picked in the Component filter.

A preset's own **tabs** follow Status (`overview.monitoring`: Metrics, Logs,
Events, Traces).

**Alerts tab**: what fires per component and since when, and the alert history;
only the count shows while nothing fires.

| Library | Board | Components |
|---|---|---|
| `overview.monitoring` | Platform / Monitoring / Monitoring overview | Alloy, Mimir, Loki, Tempo, Alerting (Mimir ruler + Alertmanager), Grafana, monitor-tools; a map of what each needs, which a site extends with its own parts; a Telemetry flow row; Metrics, Logs, Events and Traces tabs |
| `overview.kubernetes` | Platform / Kubernetes / Kubernetes system overview | API server, etcd, scheduler, controller manager, CoreDNS, kubelets, kube-proxy; a map of what each talks to, which a site extends with its own parts |
| `overview.system` | your own | `components: [...]` (required), see `main.libsonnet` |

```jsonnet
g.libs.overview.monitoring.new({ defaultCluster: 'prod' })   // the cluster the stack runs in
g.libs.overview.kubernetes.new({ defaultCluster: 'prod' })
```

Without `defaultCluster` the board opens on All clusters, which mixes them in one
status; with it, the Cluster variable is a single choice.

The boards carry the tag `system-overview`, and their **System overviews** menu
lists every board with it. The Home dashboard (`base.home`) has the same menu
unless its `systemOverviews` is false.

## Telemetry flow (`overview.monitoring`)

How much telemetry arrives, whichever cluster is picked:

- one row per sending cluster: the age of its last sample (it grows when the
  cluster goes silent), the share of its Alloy collectors that are ready, targets
  up and down, samples per second scraped, log lines per second;
- what the stores reject (samples, log lines, spans);
- metrics per second by cluster against what Mimir receives, log lines per second
  into Loki, spans per second into Tempo;
- the jobs that return the most samples and the services that log the most lines.

With the telemetry tabs, a figure of a cluster's row opens the Metrics or Logs
tab on that cluster, a job of the ranking the Metrics tab on that job, and a
service its lines in Logs Drilldown.

Two things shape its queries:

- **Logs per cluster and service are the last 5 minutes only.** A LogQL range
  query reads every line of the time range on each refresh.
- **Store counters are deduplicated per pod** (`max without (container)`): an
  annotation scrape of a pod with a sidecar reads the same endpoint once per
  container, which doubles every sum.

Needs the Mimir, Loki, Tempo and Grafana self-metrics and kube-state-metrics.
`namespaces` and `boards` name where the parts run and which boards the tiles
open; a config may name only the keys it changes. `telemetry: false` drops the
row, `stackCluster` (a regex) limits it to the stores of one cluster.

## Telemetry tabs (`overview.monitoring`)

Four tabs between Status and Alerts count the telemetry and drill into it. Each
opens on what the picked cluster sends:

| Tab | Counts | A click on |
|---|---|---|
| **Metrics** | series, what the targets expose per scrape, samples per second, targets up and down; per cluster, job, namespace, metric name and target; series per job over time | a cluster, job or namespace filters the tab; a metric name opens Metrics Drilldown |
| **Logs** | lines and bytes per second, streams, services, warnings and errors; per cluster, namespace, service and level; the newest errors | a cluster or namespace filters the tab; a service opens its lines in Logs Drilldown |
| **Events** | Kubernetes events and warnings, per cluster, namespace and reason and over time; the newest events | a cluster or namespace filters the tab |
| **Traces** | spans received, refused and discarded, traces started, spans per receiver; the newest traces | a trace ID opens the trace |

The filters are the Cluster variable and **Job** and **Namespace** in the
controls menu (the button after the links). The panel titles say what is picked,
and the link on each tab's first panel resets them. Namespace filters Metrics,
Logs and Events alike. With the tabs, the Cluster menu lists every cluster that
sends metrics, not only the ones the stack runs in.

Under the counts, the store's **in and out**: Mimir on Metrics, Loki on Logs,
Tempo on Traces, totals over the time range.

- **Written**: what arrives (samples, lines, spans), its bytes as the writers
  send them (compressed), what the store keeps (Loki's chunks, Tempo's blocks)
  and what its pods write to disk.
- **Read**: the queries, split into the rules, Grafana (the requests of its data
  sources) and the other clients; what the store reads to answer them (Mimir:
  from memory and from the stored blocks; Loki: lines from memory, chunk bytes
  from the cache and storage) and what its API returns.
- Bytes in and out per second, the queries by kind, what the store rejected and
  why.
- **Disk**: its volumes' use, their size, and when they fill up at the pace of
  the last 7 days. Volumes that share a disk (local-path) each report the whole
  disk.

What the queries cost:

- **The Metrics tab counts the series** (`count by (job) ({__name__!="", ...})`):
  about a second per 100k series, a few seconds for the tab. The scrapes' own
  statistics (`scrape_samples_*`) cost nothing and give the samples per second,
  what a target exposes and the trend, but a collector with a metric allowlist
  may drop them (the k8s-monitoring chart's cAdvisor job): such a job has series
  and no samples per second.
- **Logs are counted over the last 5 minutes** (`logsWindow`) and the newest
  errors come from the last 15; the events, being few, over the whole time range.
- Only the open tab queries.

Needs the store and Grafana self-metrics, kube-state-metrics, kubelet volume
stats and cAdvisor; Loki 3 (`service_name` and `detected_level` on every
stream); the Kubernetes events in Loki (`eventsSelector`, `eventsWarning`); the
Metrics and Logs Drilldown apps for those links. `errorLevels` and
`warningLevels` are the detected levels that count as errors and warnings;
`telemetryTabs: false` drops the tabs.

## The stack's map and namespaces (`overview.monitoring`)

Its map draws what each component needs: Alloy sends to Mimir, Loki and Tempo,
Grafana reads them, the alerting evaluates in Mimir, and monitor-tools applies
the boards to Grafana and the rules to the ruler. A site adds its own parts and
arrows as on the Kubernetes overview, e.g. the Kafka Mimir writes through and the
object storage:

```jsonnet
g.libs.overview.monitoring.new({
  extraComponents: [
    { key: 'kafka', title: 'Kafka', health: 'kube_pod_status_ready{namespace="$stack_namespace", pod=~"kafka-.*", condition="true"}' },
    { key: 'buckets', title: 'Object storage' },
  ],
  extraDependsOn: { mimir: ['kafka', 'buckets'], loki: ['buckets'], tempo: ['buckets'] },
})
```

The preset assumes each component in a namespace of its own (`namespaces`). A
stack from one chart, all in one namespace, sets **`podScoped: true`**: each
component's health and Kubernetes alerts then keep to its pods, by the regexes in
`pods`, each matching part of their names (`mimir`, `loki`, `tempo`, `grafana`,
`alloy`, `mimir-(ruler|alertmanager)` for the alerting, `monitor-tools`). Where
names share a word, spell the workloads out: `loki` also takes the pods of a
`log-router-loki`, `mimir` those of `mimir-kafka`, e.g.
`loki-(compactor|distributor|ingester|querier|query-frontend|ruler)`.

**`stackNamespaceFrom`** names a series whose `namespace` label is the stack's,
e.g. `up{job=~".+/distributor"}`. The board gets a variable `stack_namespace`
listing them, in its controls menu, and every namespace the config doesn't give
becomes `$stack_namespace`. Two stacks in one cluster, a dev and a prod one, each
scraping only its own namespace, then each show their own on the same board:
kube-state-metrics, which covers every namespace, is read for the picked one only.

## Control-plane health (`overview.kubernetes`)

The API server, CoreDNS and the kubelets are healthy while their scrape target
answers (`up`). etcd, the scheduler, the controller manager and kube-proxy are
healthy while their pods are Ready (kube-state-metrics): kubeadm binds their
metrics to 127.0.0.1, so a scrape fails on a healthy cluster. Their figures come
from kube-state-metrics and the API server. A control plane that runs no pods
(managed Kubernetes, k3s) reads "no data" for them.

Its map draws what each part talks to: the scheduler, the controller manager,
CoreDNS, the kubelets and kube-proxy talk to the API server, which stores in
etcd. A site adds its own parts with `extraComponents`, whose `dependsOn` may
name the preset's keys, and arrows from the preset's parts with
`extraDependsOn`, e.g. the hypervisors the nodes run on:

```jsonnet
g.libs.overview.kubernetes.new({
  extraComponents: [{ key: 'hypervisors', title: 'Hypervisors', health: 'up{job="node", cluster="hv"}' }],
  extraDependsOn: { kubelet: ['hypervisors'] },
})
```

## Map

A component that lists the keys of the components it needs (`dependsOn`) puts
a **Map** row under the summary: Grafana's node graph in layers, an arrow from
each component to every one it depends on.

- A node has its tile's status: the colour (green ok, yellow degraded, red
  broken, dark red down, grey no data) and the name inside. The legend says
  what the colours mean.
- Under its name, the component's `group` (a layer, a site) when it has one.
- A click opens the component's board on its tab (`link`, `linkTab`,
  `linkParams`) in the same browser tab; a component without a board opens
  this board's Alerts tab.
- `map: false` drops the row, `map: true` shows it without arrows, and
  `mapHeight` sets its height. By default the height follows the tallest
  column of the layout, as the node graph draws at its natural size and does
  not zoom to fit.

The node graph reads its fields by their names and applies no field config but
links, so its two instant queries carry everything as labels: per component
its status name (`mainstat`) and colour (`color`), `id`, `title`, `subtitle`
and the board to open; per arrow `id`, `source` and `target`. The nodes query
evaluates each component's status once, as the tiles do.

A component nothing measures yet leaves out `health`: it reads "no data" until
one of its alerts fires.

## A component

```jsonnet
{
  key: 'mimir', title: 'Mimir',
  health: 'up{cluster=~"$cluster", namespace="infra-mimir"}',   // 1 healthy / 0 not, per target; left out: no data
  alerts: ['alertname=~"Mimir.*"', 'namespace="infra-mimir", alertname=~"Kube.*"'],  // OR-ed ALERTS selectors
  consumes: [{ title: 'Samples/s', expr: '...', unit: 'short' }],
  produces: [{ title: 'Active series', expr: '...', unit: 'short' }],
  link: 'observ-viz-svc-mimir',   // board uid; linkTab / linkParams open a tab or set variables
  pods: 'mimir',                  // a regex matching part of its pod names: the pod rows' filter
  dependsOn: ['storage'],         // keys of the components it needs: the map's arrows
  group: 'Stores',                // a word under its name on the map
}
```

Alerts without a `cluster` label count for every cluster. Severities `critical`
and `high` mean broken, `warning` means degraded, anything else only shows on the
Alerts tab.

A system's own tabs go between Status and Alerts, `tabs: [{ title, elements: {
name: panel }, rows: [{ title, items: [layout.grid.item(...)], hideHeader? }]
}]`, and the board variables they read in `variables`.
