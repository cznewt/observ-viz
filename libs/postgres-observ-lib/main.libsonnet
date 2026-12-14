// observ-viz PostgreSQL pack (hand-written).
// Mirrors postgres_exporter (pg_stat_database) conventions, emitted as native v2
// elements. Usage:
//   g.libs.databases.postgres.new({ selector: 'job="postgres"' }).grafana.dashboard
//   g.libs.databases.postgres.new({...}).grafana.elements   // reuse in a board
local alert = import 'libs/common-lib/alert/main.libsonnet';
local pack = import 'libs/common-lib/pack.libsonnet';
local signal = import 'libs/common-lib/signal/main.libsonnet';

{
  new(config={}):
    local cfg = {
      uid: 'observ-viz-postgres',
      dashboardTitle: 'PostgreSQL',
      dashboardTags: ['postgres', 'database', 'app-level'],
      datasource: '${datasource}',
      // the identity metric (varMetric) scopes the $instance dropdown, so a
      // generic signal (process_*, go_*) cannot reach another component's
      // instances where the job label does not discriminate them
      selector: 'job=~"$job", instance=~"$instance"',
      varLabels: ['instance'],
      varMetric: 'pg_up',
      // static label filter for the alerting/recording rules (no dashboard vars).
      ruleSelector: '',
      docTabs: true,  // add Signals + Runbooks reference tabs (built from this pack)
      // deploy target: Components / Database (nested Grafana folders; loader creates both).
      // the shared tabbed board: Overview + a tab per signal group
      tabbed: true,
      // columns of the Overview tab's instances table
      overviewSignals: ['backends', 'commits', 'rollbacks', 'cacheHitRatio', 'databaseSize'],
      folderPath: (import 'libs/common-lib/folders.libsonnet').databases,
      // A Postgres cluster run by Crunchy's operator (PGO, also Percona's): alerts from
      // kube-state-metrics, no exporter needed (group postgres-operator, off while operatorCluster is '').
      // kube-state-metrics has to export the pods' labels postgres-operator.crunchydata.com/{cluster,role}
      // (metricLabelsAllowlist) for PostgresOperatorNoPrimary.
      operatorNamespace: '',
      operatorCluster: '',  // the PostgresCluster's name
      operatorBackupStaleHours: 30,  // PostgresOperatorBackupStale: no successful pgBackRest job for this long
      operatorMemoryRatio: 0.8,  // PostgresOperatorMemoryHigh: the database container's working set / its limit
    } + config;
    local rsBrace = if cfg.ruleSelector != '' then '{' + cfg.ruleSelector + '}' else '';
    local rsComma = if cfg.ruleSelector != '' then ', ' + cfg.ruleSelector else '';
    // the operator group's selectors
    local ns = 'namespace="' + cfg.operatorNamespace + '"';
    local key = 'cluster, namespace, pod';
    local pods = 'kube_pod_labels{' + ns + ', label_postgres_operator_crunchydata_com_cluster="' + cfg.operatorCluster + '"';
    local jobs = ns + ', job_name=~"' + cfg.operatorCluster + '-backup-.*"';
    local inst = ns + ', container="database", pod=~"' + cfg.operatorCluster + '-instance.*"';

    local sig(name, expr, unit) =
      signal.new(name, 'prometheus', cfg.datasource, expr, unit).filteringSelector(cfg.selector);

    local signals = {
      backends: sig('Connections', 'sum by (datname)(pg_stat_database_numbackends{%(queriesSelector)s})', 'short'),
      commits: sig('Commits', 'sum(rate(pg_stat_database_xact_commit{%(queriesSelector)s}[$__rate_interval]))', 'ops'),
      rollbacks: sig('Rollbacks', 'sum(rate(pg_stat_database_xact_rollback{%(queriesSelector)s}[$__rate_interval]))', 'ops'),
      cacheHitRatio: sig('Cache hit ratio', 'sum(rate(pg_stat_database_blks_hit{%(queriesSelector)s}[$__rate_interval])) / (sum(rate(pg_stat_database_blks_hit{%(queriesSelector)s}[$__rate_interval])) + sum(rate(pg_stat_database_blks_read{%(queriesSelector)s}[$__rate_interval])))', 'percentunit'),
      databaseSize: sig('Database size', 'pg_database_size_bytes{%(queriesSelector)s}', 'bytes'),
      deadlocks: sig('Deadlocks', 'sum(rate(pg_stat_database_deadlocks{%(queriesSelector)s}[$__rate_interval]))', 'ops'),
    };

    pack.build(cfg, signals, [
      {
        title: 'Connections',
        width: 12,
        height: 7,
        elements: {
          backends: signals.backends.asTimeSeries('Active connections by database'),
        },
      },
      {
        title: 'Throughput',
        width: 12,
        height: 7,
        elements: {
          commits: signals.commits.asTimeSeries('Commits/s'),
          rollbacks: signals.rollbacks.asTimeSeries('Rollbacks/s'),
        },
      },
      {
        title: 'Cache',
        width: 12,
        height: 7,
        elements: {
          cacheHitRatio: signals.cacheHitRatio.asTimeSeries('Buffer cache hit ratio'),
        },
      },
      {
        title: 'Size',
        width: 12,
        height: 7,
        elements: {
          databaseSize: signals.databaseSize.asTimeSeries('Database size'),
          deadlocks: signals.deadlocks.asTimeSeries('Deadlocks/s'),
        },
      },
    ], [
      // alerting rule group
      alert.rule.group('postgres', [
        alert.rule.new(
          'PostgresDown',
          'pg_up' + rsBrace + ' == 0',
          '5m',
          'critical',
          {},
          { summary: 'PostgreSQL instance {{ $labels.instance }} is down.' }
        ),
        alert.rule.new(
          'PostgresHighRollbackRate',
          'sum without (datname) (rate(pg_stat_database_xact_rollback' + rsBrace + '[5m])) / sum without (datname) (rate(pg_stat_database_xact_commit' + rsBrace + '[5m]) + rate(pg_stat_database_xact_rollback' + rsBrace + '[5m])) > 0.1',
          '15m',
          'warning',
          {},
          { summary: 'Rollback rate on {{ $labels.instance }} is above 10% of transactions.' }
        ),
        alert.rule.new(
          'PostgresLowCacheHitRatio',
          'sum without (datname) (rate(pg_stat_database_blks_hit' + rsBrace + '[5m])) / (sum without (datname) (rate(pg_stat_database_blks_hit' + rsBrace + '[5m])) + sum without (datname) (rate(pg_stat_database_blks_read' + rsBrace + '[5m]))) < 0.9',
          '15m',
          'warning',
          {},
          { summary: 'Buffer cache hit ratio on {{ $labels.instance }} is below 90%.' }
        ),
        alert.rule.new(
          'PostgresDeadlocks',
          'sum without (datname) (rate(pg_stat_database_deadlocks' + rsBrace + '[5m])) > 0',
          '15m',
          'warning',
          {},
          { summary: 'Deadlocks detected on {{ $labels.instance }}.' }
        ),
      ]),
    ] + (if cfg.operatorCluster != '' then [
      alert.rule.group('postgres-operator', [
        alert.rule.new(
          'PostgresOperatorNoPrimary',
          'count by (cluster, namespace) (' + pods + '})'
          + ' unless on (cluster, namespace) (sum by (cluster, namespace) (max by (' + key + ') (' + pods + ', label_postgres_operator_crunchydata_com_role="primary"})'
          + ' * on (' + key + ') max by (' + key + ') (kube_pod_status_ready{' + ns + ', condition="true"})) >= 1)',
          '1m',
          'critical',
          {},
          { summary: 'The Postgres cluster has no ready primary.', description: 'PostgresCluster ' + cfg.operatorNamespace + '/' + cfg.operatorCluster + ' has pods but none of them is a ready primary: writes fail until Patroni elects one.' }
        ),
        alert.rule.new(
          'PostgresOperatorBackupFailed',
          'kube_job_status_failed{' + jobs + '} > 0',
          '1m',
          'critical',
          {},
          { summary: 'A Postgres backup failed.', description: 'pgBackRest job {{ $labels.namespace }}/{{ $labels.job_name }} failed.' }
        ),
        alert.rule.new(
          'PostgresOperatorBackupStale',
          'time() - max by (cluster, namespace) (kube_job_status_completion_time{' + jobs + '}) > ' + (cfg.operatorBackupStaleHours * 3600),
          '15m',
          'critical',
          {},
          { summary: 'The Postgres backups are stale.', description: 'No pgBackRest job of PostgresCluster ' + cfg.operatorNamespace + '/' + cfg.operatorCluster + ' completed in the last ' + cfg.operatorBackupStaleHours + ' hours.' }
        ),
        alert.rule.new(
          'PostgresOperatorMemoryHigh',
          'max by (' + key + ') (container_memory_working_set_bytes{' + inst + '})'
          + ' / on (' + key + ') max by (' + key + ') (kube_pod_container_resource_limits{' + inst + ', resource="memory"}) > ' + cfg.operatorMemoryRatio,
          '10m',
          'critical',
          {},
          { summary: 'A Postgres instance is near its memory limit.', description: '{{ $labels.namespace }}/{{ $labels.pod }} uses {{ $value | humanizePercentage }} of its memory limit; an OOM kill restarts it and, on the primary, fails over.' }
        ),
      ]),
    ] else []), [
      // recording rule group
      alert.rule.group('postgres.rules', [
        alert.rule.record('instance:pg_cache_hit_ratio:ratio5m', 'sum without (datname) (rate(pg_stat_database_blks_hit' + rsBrace + '[5m])) / (sum without (datname) (rate(pg_stat_database_blks_hit' + rsBrace + '[5m])) + sum without (datname) (rate(pg_stat_database_blks_read' + rsBrace + '[5m])))'),
        alert.rule.record('instance:pg_commits:rate5m', 'sum without (datname) (rate(pg_stat_database_xact_commit' + rsBrace + '[5m]))'),
      ]),
    ]),
}
