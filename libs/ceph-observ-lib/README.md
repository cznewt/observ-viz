# ceph-observ-lib

`storage.ceph`: a board and the alerts for Ceph clusters, filed in Platform / Infrastructure / Storage. A port of Ceph's own mixin (`monitoring/ceph-mixin`, branch `tentacle`); it keeps Ceph's licence, LGPL-2.1 or LGPL-3 ([NOTICE.md](NOTICE.md)).

```jsonnet
g.libs.storage.ceph.new({ defaultCluster: 'cloudstack-kvm-hosts' })
```

## What it reads

| Source | Port | What | Where |
|---|---|---|---|
| ceph-mgr's `prometheus` module | 9283, on every manager; only the active one answers with data | health, the monitors and managers, the OSDs' state and capacity, placement groups, pools | `ceph mgr module enable prometheus`; cephadm turns it on with its monitoring stack |
| ceph-exporter | 9926, on every host with Ceph daemons | the daemons' performance counters: the OSDs' latencies and ops | cephadm deploys it since Reef. Since then the module leaves the counters out (`mgr/prometheus/exclude_perf_counters`, default true) |

The `cluster` label tells Ceph clusters apart: put the same value on everything one cluster's hosts send. The alerts keep it in every aggregation (ceph-mixin with `showMultiCluster`), the board's Ceph cluster variable filters on it. The Hosts tab also reads the hosts' node_exporter series under the same label. The job label isn't read; Grafana Cloud's Ceph integration calls it `integrations/ceph`.

## The board

| Tab | What | From ceph-mixin's |
|---|---|---|
| Overview | one row per cluster (health, OSDs up and in, capacity used, client reads and writes); health, OSDs, monitors in quorum, managers, capacity, placement groups not active+clean | `ceph-cluster` |
| Cluster | placement groups by state, OSD apply and commit latency, cluster I/O, client IOPS, data stored in and out, recovery, raw capacity | `ceph-cluster` |
| OSDs | read and write latency (average, max, 95th percentile), the slowest OSDs, use per OSD, PGs per OSD, OSDs by device class, slow ops, OSDs up | `osds-overview` |
| Pools | use, stored data, raw use, space left and objects per pool; the pools with the most client IOPS and bandwidth | `pool-overview` |
| Hosts | OSDs, raw capacity and use per host; the hosts' CPU, memory and network | `hosts-overview` |

`topk` (10) sets how many OSDs and pools the top-N panels show.

## The alerts

All of ceph-mixin's: 99 alerts in 16 groups (cluster health, mon, osd, mds, mgr, pgs, nodes, pools, healthchecks, cephadm, hardware, PrometheusServer, rados, generic, rbdmirror, nvmeof), unchanged in `alerts.json`. observ-viz adds each one's `runbook_url`. Their `documentation` annotations link Ceph's health checks.

## Tests

`just ceph-alerts` (`tests/test_ceph_alerts.py`):
- the pack's rules are `alerts.json`'s, group by group and field by field, plus `runbook_url`;
- Ceph's own unit tests (`tests/test_alerts.yml`, 99 cases) pass against them with promtool. Without promtool on `PATH` (or `PROMTOOL`) this step is skipped; CI installs Prometheus's and requires it.

## Moving to a newer Ceph

From a checkout of ceph/ceph at the new branch or commit:

```sh
python3 -c 'import json, sys, yaml; json.dump(yaml.safe_load(open(sys.argv[1])), open(sys.argv[2], "w"), indent=2, ensure_ascii=False)' \
  monitoring/ceph-mixin/prometheus_alerts.yml libs/ceph-observ-lib/alerts.json
cp monitoring/ceph-mixin/tests_alerts/test_alerts.yml libs/ceph-observ-lib/tests/test_alerts.yml
```

Then compare the board's queries with the four upstream boards, update the commit in [NOTICE.md](NOTICE.md) and the header of `main.libsonnet`, and run `just ceph-alerts` and `just packs`.
