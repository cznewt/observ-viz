// SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only
//
// observ-viz Ceph pack: a port of Ceph's own mixin (ceph/ceph, monitoring/ceph-mixin, branch tentacle at
// 88037cac8da2340277dd09842883d9542585a60a, 2026-12-08). Unlike the rest of observ-viz (Apache-2.0), this
// library keeps Ceph's licence, LGPL-2.1 or LGPL-3: see NOTICE.md, COPYING-LGPL2.1 and COPYING-LGPL3.
//
// What it reads: ceph-mgr's `prometheus` module (port 9283 on the active manager: health, the monitors,
// managers, OSDs' state and capacity, pools, placement groups) and, where the daemons' performance counters
// aren't in the module (mgr/prometheus/exclude_perf_counters, the default since Reef), each host's
// ceph-exporter (port 9926: the OSDs' latencies and ops). Grafana Cloud's Ceph integration names the job
// integrations/ceph; nothing here reads the job.
//
// The cluster label tells Ceph clusters apart, as in ceph-mixin with showMultiCluster: the alerts keep it,
// the board filters on it. The board's queries are ceph-mixin's (ceph-cluster, osds-overview, pool-overview,
// hosts-overview), regrouped into tabs; the joins match on (cluster, ceph_daemon) or (cluster, pool_id) where
// ceph-mixin matches on ceph_daemon or pool_id alone, so that several clusters picked at once don't collide.
//
// The alerts are ceph-mixin's prometheus_alerts.yml as Ceph renders it, every group, rule and field
// unchanged (alerts.json), but for the joins of multiClusterJoins below; observ-viz adds only each alert's
// runbook_url and dashboard_url.
// tests/test_ceph_alerts.py checks that and runs Ceph's own promtool tests against them.
// Usage:
//   g.libs.storage.ceph.new({ defaultCluster: 'cloudstack-kvm-hosts' }).grafana.dashboard
local panel = import 'custom/panel.libsonnet';
local pack = import 'libs/common-lib/pack.libsonnet';
local signal = import 'libs/common-lib/signal/main.libsonnet';

{
  // ceph-mixin's rendered alerts (prometheus_alerts.yml), as JSON: { groups: [...] }
  upstreamAlerts:: import 'libs/ceph-observ-lib/alerts.json',

  // Two of ceph-mixin's alerts join a health check to a count per cluster on(): right with one Ceph, but with
  // several each check matches every cluster's count and the ruler fails the rule ("multiple matches for
  // labels"). They join on(cluster) instead; group_right() keeps the count's labels, as Ceph's join does
  // (Prometheus rejects a label in both on() and group_right()).
  multiClusterJoins:: {
    CephMonDownQuorumAtRisk: ['on() group_right(cluster)', 'on(cluster) group_right()'],
    CephObjectMissing: ['on() group_right(cluster)', 'on(cluster) group_right()'],
  },
  alertGroups::
    local fixes = self.multiClusterJoins;
    local fix(r) =
      if std.objectHas(r, 'alert') && std.objectHas(fixes, r.alert) then
        local f = fixes[r.alert];
        assert std.length(std.findSubstr(f[0], r.expr)) == 1 : 'ceph-mixin changed ' + r.alert + "'s join";
        r { expr: std.strReplace(r.expr, f[0], f[1]) }
      else r;
    [g { rules: [fix(r) for r in g.rules] } for g in self.upstreamAlerts.groups],

  new(config={}):
    local cfg = {
      uid: 'observ-viz-ceph',
      dashboardTitle: 'Ceph',
      // Platform / Infrastructure / Storage
      folderPath: (import 'libs/common-lib/folders.libsonnet').storage,
      dashboardTags: ['ceph', 'storage', 'app-level'],
      links: [
        { title: 'Environment', type: 'dashboards', icon: 'dashboard', url: '', keepTime: true, targetBlank: false, asDropdown: true, includeVars: false, tooltip: 'Environment-level boards', tags: ['env-level'] },
        { title: 'Cluster', type: 'dashboards', icon: 'dashboard', url: '', keepTime: true, targetBlank: false, asDropdown: true, includeVars: true, tooltip: 'Boards for this cluster', tags: ['cluster-level'] },
      ],
      references: [
        { title: "Ceph's Prometheus module", url: 'https://docs.ceph.com/en/tentacle/mgr/prometheus/', description: "The metrics this board and its alerts read, and ceph-exporter for the daemons' performance counters" },
        { title: 'ceph-mixin', url: 'https://github.com/ceph/ceph/tree/tentacle/monitoring/ceph-mixin', description: "Ceph's own boards and alerts, which this pack ports (LGPL-2.1 or LGPL-3)" },
        { title: 'Health checks', url: 'https://docs.ceph.com/en/tentacle/rados/operations/health-checks/', description: 'What each HEALTH_WARN / HEALTH_ERR check means, and what to do' },
      ],
      docTabs: true,
      tabbed: true,
      description: "Ceph clusters, from ceph-mgr's prometheus module and ceph-exporter: health, monitors, managers, OSDs and their latency, placement groups, pools, capacity and client I/O, per cluster label. A port of Ceph's ceph-mixin, with its alerts unchanged.",
      datasource: '${datasource}',
      // one Ceph cluster per value of the cluster label
      selector: 'cluster=~"$cluster"',
      groupVar: 'cluster',
      varMetric: 'ceph_health_status',
      varLabels: [],
      varTitles: { cluster: 'Ceph cluster' },
      defaultCluster: '',
      rowLabels: ['cluster'],
      overviewSignals: ['clusterHealth', 'clusterOsdsUp', 'clusterOsdsIn', 'clusterCapacityUsed', 'clusterReadOps', 'clusterWriteOps'],
      overviewPods: false,
      // how many pools and OSDs the top-N panels show
      topk: 10,
    } + config;

    local sig(name, expr, unit, legend='{{cluster}}') =
      signal.new(name, 'prometheus', cfg.datasource, expr, unit).filteringSelector(cfg.selector).withLegendFormat(legend);
    // a second series on a panel, with its own legend
    local also(s, legend) = s.asTarget() + { spec+: { query+: { spec+: { legendFormat: legend } } } };
    local t = std.toString(cfg.topk);
    // an OSD's mean read or write latency over the rate window, in ms (ceph-mixin's osds-overview)
    local osdLatency(op) =
      'rate(ceph_osd_op_' + op + '_latency_sum{%(queriesSelector)s}[$__rate_interval]) / on (cluster, ceph_daemon) rate(ceph_osd_op_' + op + '_latency_count{%(queriesSelector)s}[$__rate_interval]) * 1000';
    // a pool series with its name (ceph_pool_metadata carries it)
    local named(expr) = '(' + expr + ') * on (cluster, pool_id) group_left (name) ceph_pool_metadata{%(queriesSelector)s}';
    // an OSD series with its host (ceph_osd_metadata carries the hostname)
    local onHost(expr) = '(' + expr + ') * on (cluster, ceph_daemon) group_left (hostname) ceph_osd_metadata{%(queriesSelector)s}';

    local signals = {
      // --- the Instances table: one row per cluster -------------------------------------------------
      clusterHealth: sig('Health', 'max by (cluster) (ceph_health_status{%(queriesSelector)s})', 'short'),
      clusterOsdsUp: sig('OSDs up', 'sum by (cluster) (ceph_osd_up{%(queriesSelector)s})', 'short'),
      clusterOsdsIn: sig('OSDs in', 'sum by (cluster) (ceph_osd_in{%(queriesSelector)s})', 'short'),
      clusterCapacityUsed: sig('Capacity used', 'sum by (cluster) (ceph_osd_stat_bytes_used{%(queriesSelector)s}) / sum by (cluster) (ceph_osd_stat_bytes{%(queriesSelector)s})', 'percentunit'),
      clusterReadOps: sig('Client reads', 'sum by (cluster) (rate(ceph_pool_rd{%(queriesSelector)s}[$__rate_interval]))', 'ops'),
      clusterWriteOps: sig('Client writes', 'sum by (cluster) (rate(ceph_pool_wr{%(queriesSelector)s}[$__rate_interval]))', 'ops'),

      // --- Overview: ceph-mixin's ceph-cluster stats -----------------------------------------------
      health: sig('Health', 'max(ceph_health_status{%(queriesSelector)s})', 'short', 'health'),
      osds: sig('OSDs', 'count(ceph_osd_metadata{%(queriesSelector)s})', 'short', 'OSDs'),
      osdsUp: sig('OSDs up', 'sum(ceph_osd_up{%(queriesSelector)s})', 'short', 'up'),
      osdsIn: sig('OSDs in', 'sum(ceph_osd_in{%(queriesSelector)s})', 'short', 'in'),
      osdsOut: sig('OSDs out', 'sum(ceph_osd_in{%(queriesSelector)s} == bool 0)', 'short', 'out'),
      monsInQuorum: sig('Monitors in quorum', 'sum(ceph_mon_quorum_status{%(queriesSelector)s})', 'short', 'in quorum'),
      mons: sig('Monitors', 'count(ceph_mon_quorum_status{%(queriesSelector)s})', 'short', 'monitors'),
      mgrsActive: sig('Managers active', 'count(ceph_mgr_status{%(queriesSelector)s} == 1) or vector(0)', 'short', 'active'),
      mgrsStandby: sig('Managers standby', 'count(ceph_mgr_status{%(queriesSelector)s} == 0) or vector(0)', 'short', 'standby'),
      capacityUsed: sig('Capacity used', 'sum(ceph_osd_stat_bytes_used{%(queriesSelector)s}) / sum(ceph_osd_stat_bytes{%(queriesSelector)s})', 'percentunit', 'used'),
      pools: sig('Pools', 'count(ceph_pool_metadata{%(queriesSelector)s})', 'short', 'pools'),
      pgsNotClean: sig('PGs not active+clean', 'sum(ceph_pg_total{%(queriesSelector)s}) - sum(ceph_pg_clean{%(queriesSelector)s})', 'short', 'not clean'),

      // --- Cluster: ceph-mixin's ceph-cluster graphs -----------------------------------------------
      pgTotal: sig('PGs', 'sum(ceph_pg_total{%(queriesSelector)s})', 'short', 'total'),
      pgActive: sig('PGs active', 'sum(ceph_pg_active{%(queriesSelector)s})', 'short', 'active'),
      pgInactive: sig('PGs inactive', 'sum(ceph_pg_total{%(queriesSelector)s} - ceph_pg_active{%(queriesSelector)s})', 'short', 'inactive'),
      pgUndersized: sig('PGs undersized', 'sum(ceph_pg_undersized{%(queriesSelector)s})', 'short', 'undersized'),
      pgDegraded: sig('PGs degraded', 'sum(ceph_pg_degraded{%(queriesSelector)s})', 'short', 'degraded'),
      pgInconsistent: sig('PGs inconsistent', 'sum(ceph_pg_inconsistent{%(queriesSelector)s})', 'short', 'inconsistent'),
      applyP95: sig('Apply latency, 95th percentile', 'quantile(0.95, ceph_osd_apply_latency_ms{%(queriesSelector)s})', 'ms', 'apply p95'),
      commitP95: sig('Commit latency, 95th percentile', 'quantile(0.95, ceph_osd_commit_latency_ms{%(queriesSelector)s})', 'ms', 'commit p95'),
      applyAvg: sig('Apply latency, average', 'avg(ceph_osd_apply_latency_ms{%(queriesSelector)s})', 'ms', 'apply avg'),
      commitAvg: sig('Commit latency, average', 'avg(ceph_osd_commit_latency_ms{%(queriesSelector)s})', 'ms', 'commit avg'),
      writeBytes: sig('Writes', 'sum(rate(ceph_osd_op_w_in_bytes{%(queriesSelector)s}[$__rate_interval]))', 'Bps', 'write'),
      readBytes: sig('Reads', 'sum(rate(ceph_osd_op_r_out_bytes{%(queriesSelector)s}[$__rate_interval]))', 'Bps', 'read'),
      readOps: sig('Client reads', 'sum(rate(ceph_pool_rd{%(queriesSelector)s}[$__rate_interval]))', 'ops', 'read'),
      writeOps: sig('Client writes', 'sum(rate(ceph_pool_wr{%(queriesSelector)s}[$__rate_interval]))', 'ops', 'write'),
      ingress: sig('Data stored, change', 'sum(deriv(ceph_pool_stored{%(queriesSelector)s}[$__rate_interval]))', 'Bps', 'in / out'),
      recovery: sig('Recovery', 'sum(rate(ceph_osd_recovery_ops{%(queriesSelector)s}[$__rate_interval]))', 'ops', 'recovery'),
      rawUsed: sig('Raw used', 'sum(ceph_osd_stat_bytes_used{%(queriesSelector)s})', 'bytes', 'used'),
      rawTotal: sig('Raw capacity', 'sum(ceph_osd_stat_bytes{%(queriesSelector)s})', 'bytes', 'capacity'),

      // --- OSDs: ceph-mixin's osds-overview --------------------------------------------------------
      readLatencyAvg: sig('Read latency, average', 'avg(' + osdLatency('r') + ')', 'ms', 'average'),
      readLatencyMax: sig('Read latency, max', 'max(' + osdLatency('r') + ')', 'ms', 'max'),
      readLatencyP95: sig('Read latency, 95th percentile', 'quantile(0.95, (' + osdLatency('r') + '))', 'ms', '95th percentile'),
      writeLatencyAvg: sig('Write latency, average', 'avg(' + osdLatency('w') + ')', 'ms', 'average'),
      writeLatencyMax: sig('Write latency, max', 'max(' + osdLatency('w') + ')', 'ms', 'max'),
      writeLatencyP95: sig('Write latency, 95th percentile', 'quantile(0.95, (' + osdLatency('w') + '))', 'ms', '95th percentile'),
      slowestReads: sig('Slowest reads', 'topk(' + t + ', ' + osdLatency('r') + ')', 'ms', '{{ceph_daemon}}'),
      slowestWrites: sig('Slowest writes', 'topk(' + t + ', ' + osdLatency('w') + ')', 'ms', '{{ceph_daemon}}'),
      osdUsed: sig('OSD used', 'ceph_osd_stat_bytes_used{%(queriesSelector)s} / ceph_osd_stat_bytes{%(queriesSelector)s}', 'percentunit', '{{ceph_daemon}}'),
      pgsPerOsd: sig('PGs per OSD', 'ceph_osd_numpg{%(queriesSelector)s}', 'short', '{{ceph_daemon}}'),
      osdsByClass: sig('OSDs by device class', 'count by (device_class) (ceph_osd_metadata{%(queriesSelector)s})', 'short', '{{device_class}}'),
      slowOps: sig('Slow ops', 'topk(' + t + ', ceph_daemon_health_metrics{type="SLOW_OPS", ceph_daemon=~"osd.*", %(queriesSelector)s})', 'short', '{{ceph_daemon}}'),
      osdUp: sig('OSD up', 'ceph_osd_up{%(queriesSelector)s}', 'short', '{{ceph_daemon}}'),

      // --- Pools: ceph-mixin's pool-overview -------------------------------------------------------
      poolUsed: sig('Pool used', named('ceph_pool_percent_used{%(queriesSelector)s}'), 'percentunit', '{{name}}'),
      poolStored: sig('Pool stored', named('ceph_pool_stored{%(queriesSelector)s}'), 'bytes', '{{name}}'),
      poolRawUsed: sig('Pool raw used', named('ceph_pool_bytes_used{%(queriesSelector)s}'), 'bytes', '{{name}}'),
      poolMaxAvail: sig('Pool space left', named('ceph_pool_max_avail{%(queriesSelector)s}'), 'bytes', '{{name}}'),
      poolObjects: sig('Pool objects', named('ceph_pool_objects{%(queriesSelector)s}'), 'short', '{{name}}'),
      poolIops: sig('Pool client IOPS', 'topk(' + t + ', ' + named('rate(ceph_pool_rd{%(queriesSelector)s}[$__rate_interval]) + rate(ceph_pool_wr{%(queriesSelector)s}[$__rate_interval])') + ')', 'ops', '{{name}}'),
      poolBandwidth: sig('Pool client bandwidth', 'topk(' + t + ', ' + named('rate(ceph_pool_rd_bytes{%(queriesSelector)s}[$__rate_interval]) + rate(ceph_pool_wr_bytes{%(queriesSelector)s}[$__rate_interval])') + ')', 'Bps', '{{name}}'),
      logicalStored: sig('Data stored', 'sum(ceph_pool_stored{%(queriesSelector)s})', 'bytes', 'stored'),

      // --- Hosts: ceph-mixin's hosts-overview, by the hosts' cluster label ----------------------------
      osdHosts: sig('OSD hosts', 'count(count by (hostname) (ceph_osd_metadata{%(queriesSelector)s}))', 'short', 'hosts'),
      osdsPerHost: sig('OSDs per host', 'count by (hostname) (ceph_osd_metadata{%(queriesSelector)s})', 'short', '{{hostname}}'),
      hostRaw: sig('Raw capacity per host', 'sum by (hostname) (' + onHost('ceph_osd_stat_bytes{%(queriesSelector)s}') + ')', 'bytes', '{{hostname}}'),
      hostUsed: sig('Raw used per host', 'sum by (hostname) (' + onHost('ceph_osd_stat_bytes_used{%(queriesSelector)s}') + ') / sum by (hostname) (' + onHost('ceph_osd_stat_bytes{%(queriesSelector)s}') + ')', 'percentunit', '{{hostname}}'),
      hostCpu: sig('CPU busy', '1 - avg by (instance) (rate(node_cpu_seconds_total{mode="idle", %(queriesSelector)s}[$__rate_interval]))', 'percentunit', '{{instance}}'),
      hostMemory: sig('Memory used', '1 - node_memory_MemAvailable_bytes{%(queriesSelector)s} / node_memory_MemTotal_bytes{%(queriesSelector)s}', 'percentunit', '{{instance}}'),
      hostNetwork: sig('Network', 'sum by (instance) (rate(node_network_receive_bytes_total{device!="lo", %(queriesSelector)s}[$__rate_interval]) + rate(node_network_transmit_bytes_total{device!="lo", %(queriesSelector)s}[$__rate_interval]))', 'Bps', '{{instance}}'),
    };

    // HEALTH_OK, HEALTH_WARN, HEALTH_ERR as ceph_health_status reports them
    local healthMappings = panel.withMappings([{ type: 'value', options: {
      '0': { text: 'HEALTH_OK', color: 'green', index: 0 },
      '1': { text: 'HEALTH_WARN', color: 'orange', index: 1 },
      '2': { text: 'HEALTH_ERR', color: 'red', index: 2 },
    } }]);
    local zeroGood = panel.withThresholds([{ color: 'green', value: null }, { color: 'red', value: 1 }]);

    pack.build(cfg, signals, [
      {
        title: 'Overview',
        width: 4,
        height: 5,
        elements: {
          a_health: signals.health.asStat('Health') + healthMappings + panel.withThresholds([{ color: 'green', value: null }, { color: 'orange', value: 1 }, { color: 'red', value: 2 }]),
          b_osds: signals.osds.asStat('OSDs: all, up, in') + panel.withTargetsMixin([also(signals.osdsUp, 'up'), also(signals.osdsIn, 'in')]),
          c_mons: signals.monsInQuorum.asStat('Monitors in quorum, of all') + panel.withTargetsMixin([also(signals.mons, 'monitors')]),
          d_mgrs: signals.mgrsActive.asStat('Managers: active, standby') + panel.withTargetsMixin([also(signals.mgrsStandby, 'standby')]),
          e_capacity: signals.capacityUsed.asStat('Capacity used') + panel.withMax(1) + panel.withThresholds([{ color: 'green', value: null }, { color: 'orange', value: 0.75 }, { color: 'red', value: 0.85 }]),
          f_pgsUnclean: signals.pgsNotClean.asStat('PGs not active+clean') + zeroGood,
        },
      },
      {
        title: 'Cluster',
        width: 12,
        height: 8,
        elements: {
          a_pgs: signals.pgTotal.asTimeSeries('Placement groups')
                 + panel.withTargetsMixin([also(signals.pgActive, 'active'), also(signals.pgInactive, 'inactive'), also(signals.pgUndersized, 'undersized'), also(signals.pgDegraded, 'degraded'), also(signals.pgInconsistent, 'inconsistent')]),
          b_latency: signals.applyP95.asTimeSeries('OSD latency')
                     + panel.withTargetsMixin([also(signals.commitP95, 'commit p95'), also(signals.applyAvg, 'apply avg'), also(signals.commitAvg, 'commit avg')]),
          c_io: signals.writeBytes.asTimeSeries('Cluster I/O') + panel.withTargetsMixin([also(signals.readBytes, 'read')]),
          d_iops: signals.writeOps.asTimeSeries('Client IOPS') + panel.withTargetsMixin([also(signals.readOps, 'read')]),
          e_ingress: signals.ingress.asTimeSeries('Data stored, in and out'),
          f_recovery: signals.recovery.asTimeSeries('Recovery'),
          g_raw: signals.rawUsed.asTimeSeries('Raw capacity, used and all') + panel.withTargetsMixin([also(signals.rawTotal, 'capacity')]),
          h_stored: signals.logicalStored.asTimeSeries('Data stored, logical'),
        },
      },
      {
        title: 'OSDs',
        width: 12,
        height: 8,
        elements: {
          a_read: signals.readLatencyAvg.asTimeSeries('Read latency') + panel.withTargetsMixin([also(signals.readLatencyMax, 'max'), also(signals.readLatencyP95, '95th percentile')]),
          b_write: signals.writeLatencyAvg.asTimeSeries('Write latency') + panel.withTargetsMixin([also(signals.writeLatencyMax, 'max'), also(signals.writeLatencyP95, '95th percentile')]),
          c_slowReads: signals.slowestReads.asTimeSeries('Slowest reads, top ' + t),
          d_slowWrites: signals.slowestWrites.asTimeSeries('Slowest writes, top ' + t),
          e_used: signals.osdUsed.asTimeSeries('OSD used') + panel.withMax(1),
          f_pgsPerOsd: signals.pgsPerOsd.asTimeSeries('PGs per OSD'),
          g_class: signals.osdsByClass.asTimeSeries('OSDs by device class'),
          h_slowOps: signals.slowOps.asTimeSeries('Slow ops, top ' + t),
          i_up: signals.osdUp.asTimeSeries('OSD up'),
        },
      },
      {
        title: 'Pools',
        width: 12,
        height: 8,
        elements: {
          a_used: signals.poolUsed.asTimeSeries('Pool used') + panel.withMax(1),
          b_stored: signals.poolStored.asTimeSeries('Pool stored, logical'),
          c_raw: signals.poolRawUsed.asTimeSeries('Pool used, raw'),
          d_avail: signals.poolMaxAvail.asTimeSeries('Pool space left'),
          e_objects: signals.poolObjects.asTimeSeries('Pool objects'),
          f_iops: signals.poolIops.asTimeSeries('Client IOPS by pool, top ' + t),
          g_bandwidth: signals.poolBandwidth.asTimeSeries('Client bandwidth by pool, top ' + t),
        },
      },
      {
        title: 'Hosts',
        width: 12,
        height: 8,
        elements: {
          a_osds: signals.osdsPerHost.asTimeSeries('OSDs per host'),
          b_raw: signals.hostRaw.asTimeSeries('Raw capacity per host'),
          c_used: signals.hostUsed.asTimeSeries('Raw used per host') + panel.withMax(1),
          d_cpu: signals.hostCpu.asTimeSeries('CPU busy') + panel.withMax(1),
          e_memory: signals.hostMemory.asTimeSeries('Memory used') + panel.withMax(1),
          f_network: signals.hostNetwork.asTimeSeries('Network, in and out'),
        },
      },
    ], self.alertGroups),
}
