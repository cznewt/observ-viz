# cloudstack-observ-lib

A board and alerts for [Apache CloudStack](https://cloudstack.apache.org) clouds,
from the Prometheus exporter built into the management server, filed in
**Platform / Infrastructure / Compute**:

| Pack | Board | What it shows |
|------|-------|---------------|
| `g.libs.system.cloudstack` | CloudStack | per zone: hypervisor hosts by state, their CPU, memory, VM cores and VMs, allocation against capacity, host certificates, host tags and dedicated hosts; primary storage pools (used, allocated against the overprovisioned capacity) and secondary storage; public, private and shared network addresses and guest VLANs; VMs and volumes by state, VMs by size, accounts; domain usage against limits |

```jsonnet
local cs = g.libs.system.cloudstack.new({ ruleSelector: 'job="cloudstack"' });
cs.grafana.dashboard
cs.asMonitoringMixin()   // the board + its alerting rules
```

## Turning the exporter on

The exporter is off by default. Its global settings ([CloudStack's
guide](https://docs.cloudstack.apache.org/en/4.23.0.0/installguide/optional_installation.html#health-checks-and-monitoring-optional)):

```sh
cmk update configuration name=prometheus.exporter.enable value=true        # then restart the management server
cmk update configuration name=prometheus.exporter.port value=9595
cmk update configuration name=prometheus.exporter.allowed.ips value=127.0.0.1,<scraper address>
```

- `prometheus.exporter.allowed.ips` takes exact addresses, no CIDR: list the
  address the scrape comes from, after any NAT. Anyone else gets `403`.
- Every scrape reads the database and recalculates capacity, zone by zone.
  Scrape every minute rather than every 15 s, and keep an eye on its
  `scrape_duration_seconds`.
- Scrape every management server under one job. They all serve the same
  figures; the board and the alerts take the max across them.

```yaml
- job_name: cloudstack
  scrape_interval: 1m
  static_configs:
    - targets: ['ms1.example.com:9595', 'ms2.example.com:9595']
```

## What it reads

The metric and label names come from the exporter's source
([`PrometheusExporterImpl.java`](https://github.com/apache/cloudstack/blob/4.23.0.0/plugins/integrations/prometheus/src/main/java/org/apache/cloudstack/metrics/PrometheusExporterImpl.java),
CloudStack 4.23.0.0), checked against a CloudStack 4.23.0.0 simulator.

- Most series carry `zone` and a `filter` label naming the figure: a state
  (hosts `online` / `offline` / `total`, VMs `running` / `stopped` / ..., volumes
  `ready` / `destroy` / `total`) or a capacity figure (`used` / `allocated` /
  `unallocated` / `total`).
- **Hosts** are the hypervisor hosts. `online` = Up and not in maintenance,
  `offline` = down, disconnected or in maintenance; the rest of `total` is in
  between (alert, connecting). A host in maintenance reports 0 for its capacity
  and drops out of the ratios.
- **CPU** is in MHz, **memory** in MiB, **storage pools** in GiB (`type`
  primary or secondary). A cluster's overprovisioning factor is a label, not a
  number, so a host's allocation "of the host" passes 100 % on an
  overprovisioned cluster. Primary storage also reports what is still
  unallocated, which gives its allocation against the overprovisioned capacity.
  A pool or store CloudStack has no statistics for reports 0 of 0 and drops out
  of the ratios.
- **VMs** count every VM, system VMs and virtual routers included; by size
  (`cloudstack_vms_total_by_size`), only user VMs.
- **Domains** have no zone. A domain is a path (`/` for ROOT, `/tenant/`) and
  its count includes its subdomains; only the domains right under ROOT report
  limits, `-1` = unlimited. Memory is in MiB, storage in bytes.
- Host certificates (`cloudstack_host_cert_expiry_timestamp`) exist only for
  hosts CloudStack's certificate authority issued one to.

## Alerts

| Alert | Severity | For | When |
|-------|----------|-----|------|
| `CloudStackExporterDown` | warning | 10m | a management server that served CloudStack's metrics stops answering |
| `CloudStackHostsNotUp` | warning | 15m | a zone has hosts that are not online - planned maintenance counts too |
| `CloudStackStoragePoolAlmostFull` | warning | 15m | a primary pool is above `storageUsedWarning` (0.85, CloudStack's `pool.storage.capacity.disablethreshold`) |
| `CloudStackStoragePoolFull` | critical | 5m | a primary pool is above `storageUsedCritical` (0.95) |
| `CloudStackStoragePoolOverallocated` | warning | 15m | volumes take more than `storageAllocatedWarning` (0.85, `pool.storage.allocated.capacity.disablethreshold`) of the overprovisioned capacity |
| `CloudStackSecondaryStorageAlmostFull` | warning | 15m | a secondary store is above `secondaryUsedWarning` (0.90, `secondary.storage.capacity.threshold`) |
| `CloudStackHostCertificateExpiring` | warning | 1h | a host certificate expires within `certExpiryDays` (14); CloudStack renews them from 15 days before |
| `CloudStackPublicIpsRunningOut` | warning | 15m | a zone has allocated more than `addressesWarning` (0.90) of its public IP addresses |
| `CloudStackGuestVlansRunningOut` | warning | 15m | the same for its guest VLANs |

`tests/test_cloudstack_alerts.py` runs this library's promtool tests
(`tests/test_alerts.yml`): every alert quiet on a healthy cloud and firing on
its condition, on series labelled the way the exporter labels them.

`config`: `uid, dashboardTitle, datasource, selector, domainSelector, varMetric,
varLabels, ruleSelector` and the thresholds above.
