// observ-viz MySQL pack (hand-written).
// Mirrors mysqld_exporter metric conventions, emitted as native v2 elements.
// Usage:
//   g.libs.databases.mysql.new({ selector: 'job="mysql"' }).grafana.dashboard
//   g.libs.databases.mysql.new({...}).grafana.elements   // reuse in a board
local alert = import 'libs/common-lib/alert/main.libsonnet';
local pack = import 'libs/common-lib/pack.libsonnet';
local signal = import 'libs/common-lib/signal/main.libsonnet';

{
  new(config={}):
    local cfg = {
      uid: 'observ-viz-mysql',
      dashboardTitle: 'MySQL',
      dashboardTags: ['mysql', 'database', 'app-level'],
      datasource: '${datasource}',
      // the identity metric (varMetric) scopes the $instance dropdown, so a
      // generic signal (process_*, go_*) cannot reach another component's
      // instances where the job label does not discriminate them
      selector: 'job=~"$job", instance=~"$instance"',
      varLabels: ['instance'],
      varMetric: 'mysql_up',
      // static label filter for the alerting/recording rules (no dashboard vars).
      ruleSelector: '',
      // MysqlConnectionsNearLimit: share of max_connections (warning / critical)
      connectionsWarningRatio: 0.8,
      connectionsCriticalRatio: 0.9,
      // MysqlReplicationLag: seconds behind the source (warning / critical)
      replicationLagWarningSeconds: 300,
      replicationLagCriticalSeconds: 900,
      docTabs: true,  // add Signals + Runbooks reference tabs (built from this pack)
      // deploy target: Components / Database (nested Grafana folders; loader creates both).
      // the shared tabbed board: Overview + a tab per signal group
      tabbed: true,
      // columns of the Overview tab's instances table
      overviewSignals: ['connected', 'qps', 'running', 'slow', 'bufferPool'],
      folderPath: (import 'libs/common-lib/folders.libsonnet').databases,
    } + config;
    local rsBrace = if cfg.ruleSelector != '' then '{' + cfg.ruleSelector + '}' else '';
    local rsComma = if cfg.ruleSelector != '' then ', ' + cfg.ruleSelector else '';

    local sig(name, expr, unit) =
      signal.new(name, 'prometheus', cfg.datasource, expr, unit).filteringSelector(cfg.selector);

    local signals = {
      connected: sig('Threads connected', 'mysql_global_status_threads_connected{%(queriesSelector)s}', 'short'),
      running: sig('Threads running', 'mysql_global_status_threads_running{%(queriesSelector)s}', 'short'),
      qps: sig('Queries per second', 'rate(mysql_global_status_queries{%(queriesSelector)s}[$__rate_interval])', 'ops'),
      slow: sig('Slow queries', 'rate(mysql_global_status_slow_queries{%(queriesSelector)s}[$__rate_interval])', 'ops'),
      bufferPool: sig('Buffer pool data', 'mysql_global_status_innodb_buffer_pool_bytes_data{%(queriesSelector)s}', 'bytes'),
      bytesSent: sig('Bytes sent', 'rate(mysql_global_status_bytes_sent{%(queriesSelector)s}[$__rate_interval])', 'Bps'),
      bytesReceived: sig('Bytes received', 'rate(mysql_global_status_bytes_received{%(queriesSelector)s}[$__rate_interval])', 'Bps'),
    };

    pack.build(cfg, signals, [
      {
        title: 'Connections',
        width: 12,
        height: 7,
        elements: {
          connected: signals.connected.asTimeSeries('Threads connected'),
          running: signals.running.asTimeSeries('Threads running'),
        },
      },
      {
        title: 'Queries',
        width: 12,
        height: 7,
        elements: {
          qps: signals.qps.asTimeSeries('Queries per second'),
          slow: signals.slow.asTimeSeries('Slow queries per second'),
        },
      },
      {
        title: 'InnoDB',
        width: 12,
        height: 7,
        elements: {
          bufferPool: signals.bufferPool.asTimeSeries('Buffer pool data bytes'),
        },
      },
      {
        title: 'Traffic',
        width: 12,
        height: 7,
        elements: {
          bytesSent: signals.bytesSent.asTimeSeries('Bytes sent'),
          bytesReceived: signals.bytesReceived.asTimeSeries('Bytes received'),
        },
      },
    ], [
      // alerting rule group
      alert.rule.group('mysql', [
        alert.rule.new(
          'MysqlDown',
          'mysql_up' + rsBrace + ' == 0',
          '5m',
          'critical',
          {},
          { summary: 'MySQL instance {{ $labels.instance }} is down.' }
        ),
        alert.rule.new(
          'MysqlHighThreadsRunning',
          'mysql_global_status_threads_running' + rsBrace + ' > 50',
          '15m',
          'warning',
          {},
          { summary: 'MySQL on {{ $labels.instance }} has more than 50 running threads.' }
        ),
        alert.rule.new(
          'MysqlHighSlowQueries',
          'rate(mysql_global_status_slow_queries' + rsBrace + '[5m]) > 1',
          '15m',
          'warning',
          {},
          { summary: 'MySQL on {{ $labels.instance }} has more than 1 slow query per second.' }
        ),
        alert.rule.new(
          'MysqlHighConnections',
          'mysql_global_status_threads_connected' + rsBrace + ' > 200',
          '15m',
          'warning',
          {},
          { summary: 'MySQL on {{ $labels.instance }} has more than 200 connected threads.' }
        ),
        // --- connections, as a share of max_connections ---
        alert.rule.new(
          'MysqlConnectionsNearLimit',
          'mysql_global_status_threads_connected%(rb)s / mysql_global_variables_max_connections%(rb)s > %(t)s' % { rb: rsBrace, t: cfg.connectionsWarningRatio },
          '15m',
          'warning',
          {},
          {
            summary: 'MySQL uses more than %s %% of max_connections.' % std.round(cfg.connectionsWarningRatio * 100),
            description: 'MySQL on {{ $labels.instance }} uses {{ $value | humanizePercentage }} of max_connections; at the limit it refuses new clients.',
          }
        ),
        alert.rule.new(
          'MysqlConnectionsNearLimit',
          'mysql_global_status_threads_connected%(rb)s / mysql_global_variables_max_connections%(rb)s > %(t)s' % { rb: rsBrace, t: cfg.connectionsCriticalRatio },
          '15m',
          'critical',
          {},
          {
            summary: 'MySQL uses more than %s %% of max_connections.' % std.round(cfg.connectionsCriticalRatio * 100),
            description: 'MySQL on {{ $labels.instance }} uses {{ $value | humanizePercentage }} of max_connections; at the limit it refuses new clients.',
          }
        ),
        // --- replication: MariaDB and MySQL up to 8.0 report slave_*, MySQL 8.4's
        // SHOW REPLICA STATUS replica_* ---
        alert.rule.new(
          'MysqlReplicationNotRunning',
          |||
            mysql_slave_status_slave_io_running%(rb)s == 0 or mysql_slave_status_slave_sql_running%(rb)s == 0
            or mysql_slave_status_replica_io_running%(rb)s == 0 or mysql_slave_status_replica_sql_running%(rb)s == 0
          ||| % { rb: rsBrace },
          '5m',
          'critical',
          {},
          {
            summary: 'A MySQL replica\'s IO or SQL thread isn\'t running.',
            description: 'Replication on {{ $labels.instance }} is stopped: the replica no longer follows its source.',
          }
        ),
        alert.rule.new(
          'MysqlReplicationLag',
          'mysql_slave_status_seconds_behind_master%(rb)s > %(t)s or mysql_slave_status_seconds_behind_source%(rb)s > %(t)s' % { rb: rsBrace, t: cfg.replicationLagWarningSeconds },
          '15m',
          'warning',
          {},
          {
            summary: 'A MySQL replica is more than %s minutes behind.' % std.round(cfg.replicationLagWarningSeconds / 60),
            description: 'The replica on {{ $labels.instance }} is {{ $value | humanizeDuration }} behind its source.',
          }
        ),
        alert.rule.new(
          'MysqlReplicationLag',
          'mysql_slave_status_seconds_behind_master%(rb)s > %(t)s or mysql_slave_status_seconds_behind_source%(rb)s > %(t)s' % { rb: rsBrace, t: cfg.replicationLagCriticalSeconds },
          '15m',
          'critical',
          {},
          {
            summary: 'A MySQL replica is more than %s minutes behind.' % std.round(cfg.replicationLagCriticalSeconds / 60),
            description: 'The replica on {{ $labels.instance }} is {{ $value | humanizeDuration }} behind its source.',
          }
        ),
        // --- Galera: wsrep cluster Primary (the exporter turns Primary into 1),
        // node ready and Synced (local_state 4), cluster size ---
        alert.rule.new(
          'MysqlGaleraNotPrimary',
          'mysql_global_status_wsrep_cluster_status' + rsBrace + ' != 1',
          '5m',
          'critical',
          {},
          {
            summary: 'A Galera node isn\'t part of the Primary component.',
            description: '{{ $labels.instance }} is in a non-Primary or disconnected component: it refuses writes (a split or a lost quorum).',
          }
        ),
        alert.rule.new(
          'MysqlGaleraNotReady',
          'mysql_global_status_wsrep_ready' + rsBrace + ' != 1',
          '5m',
          'critical',
          {},
          {
            summary: 'A Galera node doesn\'t accept queries.',
            description: 'wsrep_ready is OFF on {{ $labels.instance }}: it answers no queries.',
          }
        ),
        alert.rule.new(
          'MysqlGaleraNotSynced',
          'mysql_global_status_wsrep_local_state' + rsBrace + ' != 4',
          '15m',
          'warning',
          {},
          {
            summary: 'A Galera node isn\'t Synced.',
            description: '{{ $labels.instance }} is in wsrep state {{ $value }} (1 joining, 2 donor, 3 joined, 4 synced) for 15 minutes.',
          }
        ),
        alert.rule.new(
          'MysqlGaleraClusterShrank',
          'mysql_global_status_wsrep_cluster_size%(rb)s < max_over_time(mysql_global_status_wsrep_cluster_size%(rb)s[1d])' % { rb: rsBrace },
          '15m',
          'warning',
          {},
          {
            summary: 'The Galera cluster has fewer nodes than during the past day.',
            description: '{{ $labels.instance }} sees {{ $value }} nodes in its cluster, fewer than during the past day.',
          }
        ),
      ]),
    ], [
      // recording rule group
      alert.rule.group('mysql.rules', [
        alert.rule.record('instance:mysql_queries:rate5m', 'rate(mysql_global_status_queries' + rsBrace + '[5m])'),
        alert.rule.record('instance:mysql_slow_queries:rate5m', 'rate(mysql_global_status_slow_queries' + rsBrace + '[5m])'),
      ]),
    ]),
}
