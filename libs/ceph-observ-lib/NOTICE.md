# Notice

`libs/ceph-observ-lib` is a port of Ceph's mixin: `monitoring/ceph-mixin` in [ceph/ceph](https://github.com/ceph/ceph), branch `tentacle` at commit `88037cac8da2340277dd09842883d9542585a60a` (2026-12-08).

Unlike the rest of observ-viz, which is under the Apache License 2.0, the files of this directory keep Ceph's licence: the GNU Lesser General Public License, version 2.1 or version 3 ([COPYING-LGPL2.1](COPYING-LGPL2.1), [COPYING-LGPL3](COPYING-LGPL3)), as Ceph's `COPYING` states for its files.

| File | What it is |
|---|---|
| `alerts.json` | ceph-mixin's `prometheus_alerts.yml`, converted to JSON, unchanged |
| `tests/test_alerts.yml` | ceph-mixin's `tests_alerts/test_alerts.yml`, unchanged |
| `main.libsonnet` | the board: the queries of ceph-mixin's `ceph-cluster`, `osds-overview`, `pool-overview` and `hosts-overview` boards as observ-viz signals and tabs; the joins also match on `cluster`. The alerts come from `alerts.json` as they are, but for two joins: `CephMonDownQuorumAtRisk` and `CephObjectMissing` join `on(cluster) group_right()` where Ceph's join `on() group_right(cluster)`, which fails with more than one Ceph cluster |
| `README.md`, `NOTICE.md` | written for observ-viz |

The ported material's copyright belongs to the Ceph contributors (Ceph's `AUTHORS` and history).
