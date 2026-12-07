// observ-viz Strimzi consumer lag pack: topics, partitions and consumer group
// lag of Kafka clusters Strimzi runs, from the Kafka Exporter Strimzi deploys
// (Kafka.spec.kafkaExporter; Strimzi 1.4 replaces it with spec.extraMetrics,
// which exposes the same metric names). Lag, consumption and production per
// group and topic, the time a group needs to catch up, replicas, ISR and
// leaders per topic. A port of Strimzi's strimzi-kafka-exporter.json board and
// its kafka-exporter rules: TooLargeConsumerGroupLag becomes a lag that is
// high and still growing; NoMessageForTooLong is opt-in (quietTopics), since
// it fires for every idle topic.
// Usage:
//   g.libs.messageBus.strimzi.consumerLag.new({ lagThreshold: 5000 }).grafana.dashboard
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
      uid: 'observ-viz-strimzi-consumer-lag',
      dashboardTitle: 'Strimzi consumer lag',
      folderPath: common.folderPath,
      dashboardTags: ['kafka', 'strimzi', 'consumer-lag', 'message-bus', 'app-level'],
      links: common.links,
      references: common.references,
      docTabs: true,
      tabbed: true,
      description: 'Topics and consumer groups of Kafka clusters Strimzi runs, from its Kafka Exporter: lag, consumption and production per group and topic, the time a group needs to catch up, and replicas, in-sync replicas and leaders per topic.',
      // the Overview table: one row per consumer group and topic
      rowLabels: ['consumergroup', 'topic'],
      overviewInstancesTitle: 'Consumer groups',
      overviewSignals: ['lag', 'consumed', 'catchUp'],
      datasource: '${datasource}',
      // the exporter's series: no pod filter (one exporter per Kafka cluster)
      selector: common.clusterSelector,
      varMetric: 'kafka_brokers',
      varLabels: ['cluster', 'namespace', 'strimzi_io_cluster'],
      varTitles: common.varTitles { consumergroup: 'Consumer group', topic: 'Topic' },
      ruleSelector: '',
      // StrimziConsumerGroupLagGrowing: a lag above this, still growing
      lagThreshold: 1000,
      // StrimziTopicNoNewMessages: topics (regex) that must keep receiving
      // messages, '' = no alert; and for how long a quiet one may stay quiet
      quietTopics: '',
      quietFor: '30m',
    } + config;

    local rs = if cfg.ruleSelector != '' then '{' + cfg.ruleSelector + '}' else '';
    local rsComma = if cfg.ruleSelector != '' then ', ' + cfg.ruleSelector else '';
    local groupSel = cfg.selector + ', consumergroup=~"$consumergroup", topic=~"$topic"';
    local topicSel = cfg.selector + ', topic=~"$topic"';
    local gsig = common.sig(cfg.datasource, groupSel);
    local tsig = common.sig(cfg.datasource, topicSel);
    local allCurrent = { spec+: { current: { text: 'All', value: '$__all' } } };
    local qvar(name, title, query) =
      variable.query.new(name)
      + variable.query.withLabel(title)
      + variable.query.withRangeValues(name, query)
      + variable.query.withMulti()
      + variable.query.withIncludeAll()
      + variable.query.withAllValue('.*')
      + allCurrent;

    local signals = {
      // overview
      brokers: tsig('Brokers', 'max(kafka_brokers{' + cfg.selector + '})', 'short', 'brokers'),
      topics: tsig('Topics', 'count(kafka_topic_partitions{%(queriesSelector)s})', 'short', 'topics'),
      partitions: tsig('Partitions', 'sum(kafka_topic_partitions{%(queriesSelector)s})', 'short', 'partitions'),
      underReplicated: tsig('Under-replicated partitions', 'sum(kafka_topic_partition_under_replicated_partition{%(queriesSelector)s})', 'short', 'under-replicated'),
      notPreferred: tsig('Not on preferred leader', 'sum(1 - kafka_topic_partition_leader_is_preferred{%(queriesSelector)s})', 'short', 'not on preferred leader'),
      groups: gsig('Consumer groups', 'count(count by (consumergroup) (kafka_consumergroup_lag{%(queriesSelector)s}))', 'short', 'groups'),
      totalLag: gsig('Total lag', 'sum(kafka_consumergroup_lag{%(queriesSelector)s})', 'short', 'lag'),
      // consumer groups
      lag: gsig('Lag', 'sum by (consumergroup, topic) (kafka_consumergroup_lag{%(queriesSelector)s})', 'short', '{{consumergroup}} {{topic}}'),
      consumed: gsig('Consumed', 'sum by (consumergroup, topic) (rate(kafka_consumergroup_current_offset{%(queriesSelector)s}[$__rate_interval]))', 'ops', '{{consumergroup}} {{topic}}'),
      // the lag divided by how fast the group consumes it; a group that has
      // stopped has no rate and no catch-up time (its lag only grows)
      catchUp: gsig('Time to catch up', 'sum by (consumergroup, topic) (kafka_consumergroup_lag{%(queriesSelector)s}) / (sum by (consumergroup, topic) (rate(kafka_consumergroup_current_offset{%(queriesSelector)s}[$__rate_interval])) > 0)', 's', '{{consumergroup}} {{topic}}'),
      lagByPartition: gsig('Lag by partition', 'sum by (consumergroup, topic, partition) (kafka_consumergroup_lag{%(queriesSelector)s})', 'short', '{{consumergroup}} {{topic}} {{partition}}'),
      members: gsig('Members', 'sum by (consumergroup) (kafka_consumergroup_members{consumergroup=~"$consumergroup", ' + cfg.selector + '})', 'short', '{{consumergroup}}'),
      // topics
      produced: tsig('Produced', 'sum by (topic) (rate(kafka_topic_partition_current_offset{%(queriesSelector)s}[$__rate_interval]))', 'ops', '{{topic}}'),
      retained: tsig('Messages retained', 'sum by (topic) (kafka_topic_partition_current_offset{%(queriesSelector)s} - kafka_topic_partition_oldest_offset{%(queriesSelector)s})', 'short', '{{topic}}'),
      partitionsByTopic: tsig('Partitions', 'sum by (topic) (kafka_topic_partitions{%(queriesSelector)s})', 'short', '{{topic}}'),
      replicas: tsig('Replicas', 'sum by (topic) (kafka_topic_partition_replicas{%(queriesSelector)s})', 'short', '{{topic}} replicas'),
      inSync: tsig('In-sync replicas', 'sum by (topic) (kafka_topic_partition_in_sync_replica{%(queriesSelector)s})', 'short', '{{topic}} in sync'),
      underReplicatedByTopic: tsig('Under-replicated', 'sum by (topic) (kafka_topic_partition_under_replicated_partition{%(queriesSelector)s})', 'short', '{{topic}}'),
      notPreferredByTopic: tsig('Not on preferred leader', 'sum by (topic) (1 - kafka_topic_partition_leader_is_preferred{%(queriesSelector)s})', 'short', '{{topic}}'),
    };

    local zeroGood = panel.stat.withThresholds([{ color: 'green', value: null }, { color: 'red', value: 1 }]);

    pack.build(cfg {
      extraVariables: [
        qvar('consumergroup', 'Consumer group', 'kafka_consumergroup_lag{' + cfg.selector + '}'),
        qvar('topic', 'Topic', 'kafka_topic_partitions{' + cfg.selector + '}'),
      ],
    }, signals, [
      {
        title: 'Overview',
        width: 3,
        height: 5,
        elements: {
          a_brokers: signals.brokers.asStat('Brokers'),
          b_topics: signals.topics.asStat('Topics'),
          c_partitions: signals.partitions.asStat('Partitions'),
          d_under: signals.underReplicated.asStat('Under-replicated') + zeroGood,
          e_preferred: signals.notPreferred.asStat('Not on preferred leader'),
          f_groups: signals.groups.asStat('Consumer groups'),
          g_lag: signals.totalLag.asStat('Total lag'),
        },
      },
      {
        title: 'Consumer groups',
        width: 12,
        height: 8,
        elements: {
          a_lag: signals.lag.asTimeSeries('Lag'),
          b_consumed: signals.consumed.asTimeSeries('Messages consumed'),
          c_catchUp: signals.catchUp.asTimeSeries('Time to catch up'),
          d_members: signals.members.asTimeSeries('Members'),
          e_partitions: signals.lagByPartition.asTable('Lag by partition'),
        },
      },
      {
        title: 'Topics',
        width: 12,
        height: 8,
        elements: {
          a_produced: signals.produced.asTimeSeries('Messages produced'),
          b_retained: signals.retained.asTimeSeries('Messages retained'),
          c_replicas: signals.replicas.asTimeSeries('Replicas and in-sync replicas')
                      + panel.withTargetsMixin([signals.inSync.asTarget()]),
          d_underByTopic: signals.underReplicatedByTopic.asTimeSeries('Under-replicated partitions'),
          e_preferredByTopic: signals.notPreferredByTopic.asTimeSeries('Partitions not on their preferred leader'),
          f_partitionsByTopic: signals.partitionsByTopic.asTimeSeries('Partitions'),
        },
      },
    ], [
      alert.rule.group('strimzi-consumer-lag', [
        alert.rule.new(
          'StrimziKafkaExporterDown',
          rule.targetDown('kafka_brokers', cfg.ruleSelector),
          '10m',
          'warning',
          {},
          { summary: 'The Kafka Exporter does not answer its metrics scrape.', description: 'Kafka Exporter {{ $labels.pod }} in {{ $labels.namespace }} has stopped answering: consumer lag and topic offsets of its Kafka cluster are not monitored.' }
        ),
        alert.rule.new(
          'StrimziConsumerGroupLagGrowing',
          'sum by (namespace, strimzi_io_cluster, consumergroup, topic) (kafka_consumergroup_lag' + rs + ') > ' + cfg.lagThreshold
          + ' and sum by (namespace, strimzi_io_cluster, consumergroup, topic) (delta(kafka_consumergroup_lag' + rs + '[15m])) > 0',
          '15m',
          'warning',
          {},
          { summary: 'A Kafka consumer group falls behind.', description: 'Consumer group {{ $labels.consumergroup }} is {{ $value }} messages behind on topic {{ $labels.topic }} (Kafka {{ $labels.strimzi_io_cluster }}), and the lag keeps growing: its consumers are too slow, stuck or gone.' }
        ),
      ] + (if cfg.quietTopics == '' then [] else [
             alert.rule.new(
               'StrimziTopicNoNewMessages',
               'sum by (namespace, strimzi_io_cluster, topic) (changes(kafka_topic_partition_current_offset{topic=~"' + cfg.quietTopics + '"' + rsComma + '}[' + cfg.quietFor + '])) == 0',
               '5m',
               'warning',
               {},
               { summary: 'A Kafka topic receives no messages.', description: 'Topic {{ $labels.topic }} of Kafka {{ $labels.strimzi_io_cluster }} has had no new message for ' + cfg.quietFor + ': its producers have stopped.' }
             ),
           ])),
    ]),
}
