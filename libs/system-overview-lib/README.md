# system-overview-lib

One board per system, to see at a glance what is wrong and how much flows
through it.

**Status tab**

- **Summary**: the critical / high and the warning alerts firing, the components
  down or broken, degraded and without data. Green at zero; the alert counts
  open the Alerts tab.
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

**Alerts tab**: what fires per component and since when, and the alert history;
only the count shows while nothing fires.

| Library | Board | Components |
|---|---|---|
| `overview.monitoring` | Platform / Monitoring / Monitoring overview | Alloy, Mimir, Loki, Tempo, Alerting (Mimir ruler + Alertmanager), Grafana, monitor-tools; a Telemetry flow row |
| `overview.kubernetes` | Platform / Kubernetes / Kubernetes system overview | API server, etcd, scheduler, controller manager, CoreDNS, kubelets, kube-proxy |
| `overview.system` | your own | `components: [...]` (required), see `main.libsonnet` |

```jsonnet
g.libs.overview.monitoring.new({ defaultCluster: 'prod' })   // the cluster the stack runs in
g.libs.overview.kubernetes.new({ defaultCluster: 'prod' })
```

Without `defaultCluster` the board opens on All clusters, which mixes them in one
status; with it, the Cluster variable is a single choice.

## Telemetry flow (`overview.monitoring`)

How much telemetry arrives, whichever cluster is picked:

- one row per sending cluster: the age of its last sample (it grows when the
  cluster goes silent), the share of its Alloy collectors that are ready, targets
  up and down, samples per second scraped, log lines per second;
- what the stores reject (samples, log lines, spans);
- metrics per second by cluster against what Mimir receives, log lines per second
  into Loki, spans per second into Tempo;
- the jobs that return the most samples and the services that log the most lines.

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

## Control-plane health (`overview.kubernetes`)

The API server, CoreDNS and the kubelets are healthy while their scrape target
answers (`up`). etcd, the scheduler, the controller manager and kube-proxy are
healthy while their pods are Ready (kube-state-metrics): kubeadm binds their
metrics to 127.0.0.1, so a scrape fails on a healthy cluster. Their figures come
from kube-state-metrics and the API server. A control plane that runs no pods
(managed Kubernetes, k3s) reads "no data" for them.

## A component

```jsonnet
{
  key: 'mimir', title: 'Mimir',
  health: 'up{cluster=~"$cluster", namespace="infra-mimir"}',   // 1 healthy / 0 not, per target
  alerts: ['alertname=~"Mimir.*"', 'namespace="infra-mimir", alertname=~"Kube.*"'],  // OR-ed ALERTS selectors
  consumes: [{ title: 'Samples/s', expr: '...', unit: 'short' }],
  produces: [{ title: 'Active series', expr: '...', unit: 'short' }],
  link: 'observ-viz-svc-mimir',   // board uid; linkTab / linkParams open a tab or set variables
  pods: 'mimir',                  // pod-name substring for the pod rows
}
```

Alerts without a `cluster` label count for every cluster. Severities `critical`
and `high` mean broken, `warning` means degraded, anything else only shows on the
Alerts tab.
