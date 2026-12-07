// observ-viz Strimzi operators pack: the Cluster Operator and the entity
// operator's Topic and User Operators, from their own /metrics (Micrometer;
// Strimzi's example PodMonitors cluster-operator-metrics and
// entity-operator-metrics). The custom resources they manage, reconciliations
// (started, succeeded, failed, waiting for a lock, periodic) and their
// duration, the Topic Operator's queue, the CA certificates and the JVM.
// A port of Strimzi's strimzi-operators.json board; its container-down rules
// become a scrape-target check, and failing reconciliations get an alert.
// NOTE: the operators label series with their own `namespace` (and the
// certificate metric with `cluster` = the Kafka cluster). A scrape that sets
// namespace and cluster on the target, as Strimzi's PodMonitors and the
// observ-viz collectors do, keeps those in exported_namespace (the watched
// namespace) and exported_cluster.
// Usage:
//   g.libs.messageBus.strimzi.operators.new({}).grafana.dashboard
local panel = import 'custom/panel.libsonnet';
local alert = import 'libs/common-lib/alert/main.libsonnet';
local rule = import 'libs/common-lib/alert/rule.libsonnet';
local pack = import 'libs/common-lib/pack.libsonnet';
local common = import 'libs/strimzi-observ-lib/common.libsonnet';
local variable =
  local gv = import 'gen/observ-viz-v2beta1/variable/main.libsonnet';
  local cv = import 'custom/variable.libsonnet';
  { query: gv.query + cv.query };

{
  new(config={}):
    local cfg = {
      uid: 'observ-viz-strimzi-operators',
      dashboardTitle: 'Strimzi operators',
      folderPath: common.folderPath,
      dashboardTags: ['kafka', 'strimzi', 'operator', 'message-bus', 'app-level'],
      links: common.links,
      references: common.references,
      docTabs: true,
      tabbed: true,
      description: 'The Strimzi Cluster, Topic and User Operators: the custom resources they manage, reconciliations and their duration, the Topic Operator queue, the CA certificates and the JVM.',
      rowLabels: ['cluster', 'namespace', 'pod'],
      overviewSignals: ['reconciliationsByPod', 'failedByPod', 'durationMaxByPod', 'heapUsed'],
      datasource: '${datasource}',
      // namespace = where the operators run; the resource kind filters the
      // resource and reconciliation figures
      selector: 'job=~"$job", cluster=~"$cluster", namespace=~"$namespace", pod=~"$pod"',
      varMetric: 'strimzi_reconciliations_total',
      varLabels: ['cluster', 'namespace', 'pod'],
      varTitles: common.varTitles { namespace: 'Operator namespace', pod: 'Operator' },
      ruleSelector: '',
      // StrimziCertificateExpiring: days left (Strimzi renews 30 days before)
      certWarningDays: 14,
      certCriticalDays: 7,
    } + config;

    local rs = if cfg.ruleSelector != '' then '{' + cfg.ruleSelector + '}' else '';
    local sig = common.sig(cfg.datasource, cfg.selector);
    local ksel = cfg.selector + ', kind=~"$kind"';
    local ksig = common.sig(cfg.datasource, ksel);
    // a failed-reconciliation counter exists only after the first failure:
    // read it as 0 for every kind that reconciles until then
    local failed(by) =
      local agg = if by == '' then 'sum' else 'sum by (' + by + ')';
      agg + ' (rate(strimzi_reconciliations_failed_total{%(queriesSelector)s}[$__rate_interval])) or ' + agg + ' (rate(strimzi_reconciliations_total{%(queriesSelector)s}[$__rate_interval])) * 0';

    local signals = {
      // overview
      resources: ksig('Custom resources', 'sum(strimzi_resources{%(queriesSelector)s})', 'short', 'resources'),
      paused: ksig('Paused', 'sum(strimzi_resources_paused{%(queriesSelector)s})', 'short', 'paused'),
      reconciliations: ksig('Reconciliations', 'sum(rate(strimzi_reconciliations_total{%(queriesSelector)s}[$__rate_interval]))', 'ops', 'reconciliations'),
      failedTotal: ksig('Failed', failed(''), 'ops', 'failed'),
      certLeft: sig('Next CA certificate expiry', 'min(strimzi_certificate_expiration_timestamp_ms{%(queriesSelector)s}) / 1000 - time()', 's', 'expires in'),
      // resources
      resourcesByKind: ksig('Custom resources', 'sum by (kind) (strimzi_resources{%(queriesSelector)s})', 'short', '{{kind}}'),
      pausedByKind: ksig('Paused resources', 'sum by (kind) (strimzi_resources_paused{%(queriesSelector)s})', 'short', '{{kind}}'),
      // reconciliations
      byKind: ksig('Reconciliations', 'sum by (kind) (rate(strimzi_reconciliations_total{%(queriesSelector)s}[$__rate_interval]))', 'ops', '{{kind}}'),
      successful: ksig('Successful', 'sum by (kind) (rate(strimzi_reconciliations_successful_total{%(queriesSelector)s}[$__rate_interval]))', 'ops', '{{kind}}'),
      failed: ksig('Failed', failed('kind'), 'ops', '{{kind}}'),
      locked: ksig('Waiting for a lock', 'sum by (kind) (rate(strimzi_reconciliations_locked_total{%(queriesSelector)s}[$__rate_interval]))', 'ops', '{{kind}}'),
      periodical: ksig('Periodic', 'sum by (kind) (rate(strimzi_reconciliations_periodical_total{%(queriesSelector)s}[$__rate_interval]))', 'ops', '{{kind}}'),
      durationP95: ksig('Duration p95', 'histogram_quantile(0.95, sum by (kind, le) (rate(strimzi_reconciliations_duration_seconds_bucket{%(queriesSelector)s}[$__rate_interval])))', 's', '{{kind}}'),
      durationMax: ksig('Longest reconciliation', 'max by (kind) (strimzi_reconciliations_duration_seconds_max{%(queriesSelector)s})', 's', '{{kind}}'),
      queue: sig('Topic Operator queue', 'max by (pod) (strimzi_reconciliations_max_queue_size{%(queriesSelector)s})', 'short'),
      batch: sig('Topic Operator batch', 'max by (pod) (strimzi_reconciliations_max_batch_size{%(queriesSelector)s})', 'short'),
      // per operator, for the Overview table
      reconciliationsByPod: sig('Reconciliations', 'sum by (pod) (rate(strimzi_reconciliations_total{%(queriesSelector)s}[$__rate_interval]))', 'ops'),
      failedByPod: sig('Failed', failed('pod'), 'ops'),
      durationMaxByPod: sig('Longest reconciliation', 'max by (pod) (strimzi_reconciliations_duration_seconds_max{%(queriesSelector)s})', 's'),
      // certificates: the Kafka cluster's name is in exported_cluster where the
      // scrape sets `cluster`, else in cluster
      certificates: sig('CA certificates', 'min by (exported_cluster, resource_namespace, type) (strimzi_certificate_expiration_timestamp_ms{%(queriesSelector)s}) / 1000 - time()', 's', '{{exported_cluster}} {{type}}'),
      // the JVM (Micrometer names)
      heapUsed: sig('Heap used', 'sum by (pod) (jvm_memory_used_bytes{area="heap", %(queriesSelector)s}) / sum by (pod) (jvm_memory_max_bytes{area="heap", %(queriesSelector)s} > 0)', 'percentunit'),
      heapBytes: sig('Heap', 'sum by (pod) (jvm_memory_used_bytes{area="heap", %(queriesSelector)s})', 'bytes'),
      gcTime: sig('Time in GC pauses', 'sum by (pod) (rate(jvm_gc_pause_seconds_sum{%(queriesSelector)s}[$__rate_interval]))', 'percentunit'),
      gcCount: sig('GC pauses', 'sum by (pod) (rate(jvm_gc_pause_seconds_count{%(queriesSelector)s}[$__rate_interval]))', 'ops'),
    };

    pack.build(cfg {
      // the resource kind (Kafka, KafkaTopic, KafkaUser, StrimziPodSet, ...)
      extraVariables: [
        variable.query.new('kind')
        + variable.query.withLabel('Resource kind')
        + variable.query.withRangeValues('kind', 'strimzi_reconciliations_total{' + cfg.selector + '}')
        + variable.query.withMulti()
        + variable.query.withIncludeAll()
        + variable.query.withAllValue('.*')
        + { spec+: { current: { text: 'All', value: '$__all' } } },
      ],
    }, signals, [
      {
        title: 'Overview',
        width: 4,
        height: 5,
        elements: {
          a_resources: signals.resources.asStat('Custom resources'),
          b_paused: signals.paused.asStat('Paused'),
          c_rate: signals.reconciliations.asStat('Reconciliations'),
          d_failed: signals.failedTotal.asStat('Failed reconciliations')
                    + panel.stat.withThresholds([{ color: 'green', value: null }, { color: 'red', value: 0.0001 }]),
          e_cert: signals.certLeft.asStat('Next CA certificate expiry')
                  + panel.stat.withThresholds([{ color: 'red', value: null }, { color: 'orange', value: cfg.certCriticalDays * 86400 }, { color: 'green', value: cfg.certWarningDays * 86400 }]),
        },
      },
      {
        title: 'Resources',
        width: 12,
        height: 8,
        elements: {
          a_resourcesByKind: signals.resourcesByKind.asTimeSeries('Custom resources by kind'),
          b_pausedByKind: signals.pausedByKind.asTimeSeries('Paused resources by kind'),
        },
      },
      {
        title: 'Reconciliations',
        width: 12,
        height: 7,
        elements: {
          a_started: signals.byKind.asTimeSeries('Reconciliations started'),
          b_successful: signals.successful.asTimeSeries('Successful'),
          c_failed: signals.failed.asTimeSeries('Failed'),
          d_locked: signals.locked.asTimeSeries('Waiting for a lock')
                    + panel.withTargetsMixin([signals.periodical.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{kind}} periodic' } } } }]),
          e_p95: signals.durationP95.asTimeSeries('Duration p95'),
          f_max: signals.durationMax.asTimeSeries('Longest reconciliation'),
          g_queue: signals.queue.asTimeSeries('Topic Operator queue and batch')
                   + panel.withTargetsMixin([signals.batch.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} batch' } } } }]),
        },
      },
      {
        title: 'Certificates',
        width: 24,
        height: 8,
        elements: {
          a_certs: signals.certificates.asTable('CA certificates: time until expiry'),
        },
      },
      {
        title: 'JVM',
        width: 12,
        height: 7,
        elements: {
          a_heap: signals.heapUsed.asTimeSeries('Heap used') + panel.timeSeries.standardOptions.withMax(1),
          b_heapBytes: signals.heapBytes.asTimeSeries('Heap'),
          c_gcTime: signals.gcTime.asTimeSeries('Time in GC pauses'),
          d_gcCount: signals.gcCount.asTimeSeries('GC pauses'),
        },
      },
    ], [
      alert.rule.group('strimzi-operators', [
        alert.rule.new(
          'StrimziOperatorDown',
          rule.targetDown('strimzi_reconciliations_total', cfg.ruleSelector),
          '5m',
          'warning',
          {},
          { summary: 'A Strimzi operator does not answer its metrics scrape.', description: 'Operator {{ $labels.pod }} in {{ $labels.namespace }} has stopped answering: until it is back, changes to its Kafka resources are not applied. Kafka itself keeps running.' }
        ),
        alert.rule.new(
          'StrimziReconciliationsFailing',
          'sum by (namespace, exported_namespace, kind) (increase(strimzi_reconciliations_failed_total' + rs + '[30m])) > 0',
          '30m',
          'warning',
          {},
          { summary: 'Strimzi keeps failing to reconcile a resource.', description: 'Reconciliations of {{ $labels.kind }} resources in {{ $labels.exported_namespace }} have failed for 30 minutes: their status conditions and the operator log say why.' }
        ),
        alert.rule.new(
          'StrimziCertificateExpiring',
          'min by (namespace, exported_cluster, resource_namespace, type) (strimzi_certificate_expiration_timestamp_ms' + rs + ') / 1000 - time() < ' + cfg.certWarningDays + ' * 86400',
          '1h',
          'warning',
          {},
          { summary: 'A Strimzi CA certificate expires soon.', description: 'The {{ $labels.type }} certificate of Kafka {{ $labels.exported_cluster }} in {{ $labels.resource_namespace }} expires in {{ $value | humanizeDuration }}. Strimzi renews it 30 days ahead, so the renewal has not happened.' }
        ),
        alert.rule.new(
          'StrimziCertificateExpiryImminent',
          'min by (namespace, exported_cluster, resource_namespace, type) (strimzi_certificate_expiration_timestamp_ms' + rs + ') / 1000 - time() < ' + cfg.certCriticalDays + ' * 86400',
          '5m',
          'critical',
          {},
          { summary: 'A Strimzi CA certificate is about to expire.', description: 'The {{ $labels.type }} certificate of Kafka {{ $labels.exported_cluster }} in {{ $labels.resource_namespace }} expires in {{ $value | humanizeDuration }}: when it does, clients and brokers can no longer connect over TLS.' }
        ),
      ]),
    ]),
}
