// observ-viz Strimzi Kafka pack: the brokers of Kafka clusters Strimzi runs,
// from the JMX exporter rules of Strimzi's metrics example (see common.libsonnet).
// Cluster health (active controller, offline / under-replicated / under-min-ISR
// partitions, fenced brokers), throughput per broker and topic, partitions and
// replication, request handling, storage and the JVM. A port of Strimzi's
// strimzi-kafka.json board and its kafka alert rules: the rules that watch
// containers (restarts, missing containers) are left to the Kubernetes pack.
// Strimzi's example rules export no per-request latency
// (kafka_network_requestmetrics_*), so there is none here either.
// Usage:
//   g.libs.messageBus.strimzi.kafka.new({ ruleSelector: 'job="kafka/kafka-resources-metrics"' }).grafana.dashboard
local panel = import 'custom/panel.libsonnet';
local alert = import 'libs/common-lib/alert/main.libsonnet';
local rule = import 'libs/common-lib/alert/rule.libsonnet';
local pack = import 'libs/common-lib/pack.libsonnet';
local common = import 'libs/strimzi-observ-lib/common.libsonnet';

{
  new(config={}):
    local cfg = {
      uid: 'observ-viz-strimzi-kafka',
      dashboardTitle: 'Strimzi Kafka',
      folderPath: common.folderPath,
      dashboardTags: ['kafka', 'strimzi', 'message-bus', 'app-level'],
      links: common.links,
      references: common.references,
      docTabs: true,
      tabbed: true,
      description: 'Kafka brokers run by Strimzi: cluster health (active controller, offline, under-replicated and under-min-ISR partitions, fenced brokers), throughput per broker and topic, replication, request handling, storage and the JVM.',
      rowLabels: ['cluster', 'namespace', 'pod'],
      overviewSignals: ['leaders', 'partitions', 'underReplicatedByBroker', 'bytesIn', 'bytesOut', 'messagesIn', 'heapUsed'],
      datasource: '${datasource}',
      selector: common.podSelector,
      // the broker-only identity metric: the Broker variable lists brokers
      varMetric: 'kafka_server_replicamanager_leadercount',
      varLabels: ['cluster', 'namespace', 'strimzi_io_cluster', 'pod'],
      varTitles: common.varTitles { pod: 'Broker' },
      ruleSelector: '',
      // KafkaDataDiskFilling: the share of a data volume still free
      diskFreeRatio: 0.15,
    } + config;

    local rs = if cfg.ruleSelector != '' then '{' + cfg.ruleSelector + '}' else '';
    local sig = common.sig(cfg.datasource, cfg.selector);
    // cluster-wide figures; the controllers report some of them
    local csig = common.sig(cfg.datasource, common.clusterSelector);
    // a broker's totals are the series without a topic label
    local brokerRate(name, metric, unit) =
      sig(name, 'sum by (pod) (rate(' + metric + '{topic="", %(queriesSelector)s}[$__rate_interval]))', unit);
    local topicRate(name, metric, unit) =
      sig(name, 'sum by (topic) (rate(' + metric + '{topic!="", %(queriesSelector)s}[$__rate_interval]))', unit, '{{topic}}');

    local signals = {
      // overview: the whole Kafka cluster
      brokers: csig('Brokers', 'count(kafka_server_replicamanager_leadercount{%(queriesSelector)s})', 'short', 'brokers'),
      activeControllers: csig('Active controllers', 'sum(kafka_controller_kafkacontroller_activecontrollercount{%(queriesSelector)s})', 'short', 'active controllers'),
      offlinePartitions: csig('Offline partitions', 'sum(kafka_controller_kafkacontroller_offlinepartitionscount{%(queriesSelector)s})', 'short', 'offline'),
      underReplicated: csig('Under-replicated partitions', 'sum(kafka_server_replicamanager_underreplicatedpartitions{%(queriesSelector)s})', 'short', 'under-replicated'),
      underMinIsr: csig('Under min ISR', 'sum(kafka_server_replicamanager_underminisrpartitioncount{%(queriesSelector)s})', 'short', 'under min ISR'),
      fencedBrokers: csig('Fenced brokers', 'max(kafka_controller_kafkacontroller_fencedbrokercount{%(queriesSelector)s})', 'short', 'fenced'),
      topics: csig('Topics', 'max(kafka_controller_kafkacontroller_globaltopiccount{%(queriesSelector)s})', 'short', 'topics'),
      globalPartitions: csig('Partitions', 'max(kafka_controller_kafkacontroller_globalpartitioncount{%(queriesSelector)s})', 'short', 'partitions'),
      // throughput
      bytesIn: brokerRate('Bytes in', 'kafka_server_brokertopicmetrics_bytesin_total', 'Bps'),
      bytesOut: brokerRate('Bytes out', 'kafka_server_brokertopicmetrics_bytesout_total', 'Bps'),
      messagesIn: brokerRate('Messages in', 'kafka_server_brokertopicmetrics_messagesin_total', 'ops'),
      bytesInByTopic: topicRate('Bytes in by topic', 'kafka_server_brokertopicmetrics_bytesin_total', 'Bps'),
      bytesOutByTopic: topicRate('Bytes out by topic', 'kafka_server_brokertopicmetrics_bytesout_total', 'Bps'),
      messagesInByTopic: topicRate('Messages in by topic', 'kafka_server_brokertopicmetrics_messagesin_total', 'ops'),
      produceRequests: brokerRate('Produce requests', 'kafka_server_brokertopicmetrics_totalproducerequests_total', 'reqps'),
      fetchRequests: brokerRate('Fetch requests', 'kafka_server_brokertopicmetrics_totalfetchrequests_total', 'reqps'),
      failedProduce: brokerRate('Failed produce requests', 'kafka_server_brokertopicmetrics_failedproducerequests_total', 'reqps'),
      failedFetch: brokerRate('Failed fetch requests', 'kafka_server_brokertopicmetrics_failedfetchrequests_total', 'reqps'),
      bytesRejected: brokerRate('Bytes rejected', 'kafka_server_brokertopicmetrics_bytesrejected_total', 'Bps'),
      replicationIn: brokerRate('Replication in', 'kafka_server_brokertopicmetrics_replicationbytesin_total', 'Bps'),
      replicationOut: brokerRate('Replication out', 'kafka_server_brokertopicmetrics_replicationbytesout_total', 'Bps'),
      // partitions & replication
      partitions: sig('Partitions', 'sum by (pod) (kafka_server_replicamanager_partitioncount{%(queriesSelector)s})', 'short'),
      leaders: sig('Leaders', 'sum by (pod) (kafka_server_replicamanager_leadercount{%(queriesSelector)s})', 'short'),
      underReplicatedByBroker: sig('Under-replicated', 'sum by (pod) (kafka_server_replicamanager_underreplicatedpartitions{%(queriesSelector)s})', 'short'),
      underMinIsrByBroker: sig('Under min ISR', 'sum by (pod) (kafka_server_replicamanager_underminisrpartitioncount{%(queriesSelector)s})', 'short'),
      atMinIsr: sig('At min ISR', 'sum by (pod) (kafka_server_replicamanager_atminisrpartitioncount{%(queriesSelector)s})', 'short'),
      offlineReplicas: sig('Offline replicas', 'sum by (pod) (kafka_server_replicamanager_offlinereplicacount{%(queriesSelector)s})', 'short'),
      reassigning: sig('Reassigning partitions', 'sum by (pod) (kafka_server_replicamanager_reassigningpartitions{%(queriesSelector)s})', 'short'),
      isrShrinks: sig('ISR shrinks', 'sum by (pod) (rate(kafka_server_replicamanager_isrshrinks_total{%(queriesSelector)s}[$__rate_interval]))', 'ops'),
      isrExpands: sig('ISR expands', 'sum by (pod) (rate(kafka_server_replicamanager_isrexpands_total{%(queriesSelector)s}[$__rate_interval]))', 'ops'),
      failedIsrUpdates: sig('Failed ISR updates', 'sum by (pod) (rate(kafka_server_replicamanager_failedisrupdates_total{%(queriesSelector)s}[$__rate_interval]))', 'ops'),
      replicaLag: sig('Replica fetcher lag', 'max by (pod) (kafka_server_replicafetchermanager_maxlag{%(queriesSelector)s})', 'short'),
      imbalance: csig('Not on preferred leader', 'max(kafka_controller_kafkacontroller_preferredreplicaimbalancecount{%(queriesSelector)s})', 'short', 'partitions'),
      uncleanElections: csig('Unclean leader elections', 'sum(rate(kafka_controller_controllerstats_uncleanleaderelections_total{%(queriesSelector)s}[$__rate_interval]))', 'ops', 'unclean elections'),
      // requests & network
      handlerIdle: sig('Request handler idle', 'max by (pod) (kafka_server_kafkarequesthandlerpool_requesthandleravgidle_percent{%(queriesSelector)s})', 'percentunit'),
      networkIdle: sig('Network processor idle', 'max by (pod) (kafka_network_socketserver_networkprocessoravgidle_percent{%(queriesSelector)s})', 'percentunit'),
      requestQueue: sig('Request queue', 'sum by (pod) (kafka_network_requestchannel_requestqueuesize{%(queriesSelector)s})', 'short'),
      responseQueue: sig('Response queue', 'sum by (pod) (kafka_network_requestchannel_responsequeuesize{%(queriesSelector)s})', 'short'),
      connections: sig('Connections', 'sum by (pod, listener) (kafka_server_socket_server_metrics_connection_count{%(queriesSelector)s})', 'short', '{{pod}} {{listener}}'),
      purgatory: sig('Purgatory', 'sum by (pod, delayedOperation) (kafka_server_delayedoperationpurgatory_purgatorysize{%(queriesSelector)s})', 'short', '{{pod}} {{delayedOperation}}'),
      // storage
      logSize: sig('Log size', 'sum by (pod) (kafka_log_log_size{%(queriesSelector)s})', 'bytes'),
      logSizeByTopic: sig('Log size by topic', 'sum by (topic) (kafka_log_log_size{%(queriesSelector)s})', 'bytes', '{{topic}}'),
      diskWrites: sig('Disk writes', 'sum by (pod) (rate(kafka_server_kafkaserver_linux_disk_write_bytes{%(queriesSelector)s}[$__rate_interval]))', 'Bps'),
      diskReads: sig('Disk reads', 'sum by (pod) (rate(kafka_server_kafkaserver_linux_disk_read_bytes{%(queriesSelector)s}[$__rate_interval]))', 'Bps'),
      // the data volumes (PVCs data[-<id>]-<pod>) of the selected brokers, from kubelet
      dataDiskUsed: sig(
        'Data volume used',
        'label_replace(1 - kubelet_volume_stats_available_bytes{cluster=~"$cluster", namespace=~"$namespace"} / kubelet_volume_stats_capacity_bytes{cluster=~"$cluster", namespace=~"$namespace"}, "pod", "$2", "persistentvolumeclaim", "data(-[0-9]+)?-(.+)")'
        + ' and on (cluster, namespace, pod) group by (cluster, namespace, pod) (kafka_server_replicamanager_leadercount{%(queriesSelector)s})',
        'percentunit',
        '{{persistentvolumeclaim}}'
      ),
      offlineLogDirs: sig('Offline log directories', 'sum by (pod) (kafka_log_logmanager_offlinelogdirectorycount{%(queriesSelector)s})', 'short'),
    } + common.jvmSignals(sig);

    local zeroGood = panel.stat.withThresholds([{ color: 'green', value: null }, { color: 'red', value: 1 }]);

    pack.build(cfg, signals, [
      {
        title: 'Overview',
        width: 3,
        height: 5,
        elements: {
          a_brokers: signals.brokers.asStat('Brokers'),
          b_controllers: signals.activeControllers.asStat('Active controllers')
                         + panel.stat.withThresholds([{ color: 'red', value: null }, { color: 'green', value: 1 }, { color: 'red', value: 2 }]),
          c_offline: signals.offlinePartitions.asStat('Offline partitions') + zeroGood,
          d_under: signals.underReplicated.asStat('Under-replicated') + zeroGood,
          e_minIsr: signals.underMinIsr.asStat('Under min ISR') + zeroGood,
          f_fenced: signals.fencedBrokers.asStat('Fenced brokers') + zeroGood,
          g_topics: signals.topics.asStat('Topics'),
          h_partitions: signals.globalPartitions.asStat('Partitions'),
        },
      },
      {
        title: 'Throughput',
        width: 12,
        height: 7,
        elements: {
          a_bytesIn: signals.bytesIn.asTimeSeries('Bytes in'),
          b_bytesOut: signals.bytesOut.asTimeSeries('Bytes out'),
          c_messagesIn: signals.messagesIn.asTimeSeries('Messages in'),
          d_requests: signals.produceRequests.asTimeSeries('Produce and fetch requests')
                      + panel.withTargetsMixin([signals.fetchRequests.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} fetch' } } } }]),
          e_bytesInTopic: signals.bytesInByTopic.asTimeSeries('Bytes in by topic'),
          f_bytesOutTopic: signals.bytesOutByTopic.asTimeSeries('Bytes out by topic'),
          g_messagesTopic: signals.messagesInByTopic.asTimeSeries('Messages in by topic'),
          h_failed: signals.failedProduce.asTimeSeries('Failed produce and fetch requests')
                    + panel.withTargetsMixin([signals.failedFetch.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} fetch' } } } }]),
          i_replication: signals.replicationIn.asTimeSeries('Replication in and out')
                         + panel.withTargetsMixin([signals.replicationOut.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} out' } } } }]),
          j_rejected: signals.bytesRejected.asTimeSeries('Bytes rejected'),
        },
      },
      {
        title: 'Replication',
        width: 12,
        height: 7,
        elements: {
          a_partitions: signals.partitions.asTimeSeries('Partitions per broker'),
          b_leaders: signals.leaders.asTimeSeries('Leaders per broker'),
          c_under: signals.underReplicatedByBroker.asTimeSeries('Under-replicated partitions'),
          d_minIsr: signals.underMinIsrByBroker.asTimeSeries('Under min ISR')
                    + panel.withTargetsMixin([signals.atMinIsr.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} at min ISR' } } } }]),
          e_isr: signals.isrShrinks.asTimeSeries('ISR shrinks and expands')
                 + panel.withTargetsMixin([signals.isrExpands.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} expands' } } } }]),
          f_failedIsr: signals.failedIsrUpdates.asTimeSeries('Failed ISR updates'),
          g_lag: signals.replicaLag.asTimeSeries('Replica fetcher lag, messages'),
          h_offline: signals.offlineReplicas.asTimeSeries('Offline replicas')
                     + panel.withTargetsMixin([signals.reassigning.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} reassigning' } } } }]),
          i_imbalance: signals.imbalance.asTimeSeries('Partitions not led by their preferred replica'),
          j_unclean: signals.uncleanElections.asTimeSeries('Unclean leader elections'),
        },
      },
      {
        title: 'Requests',
        width: 12,
        height: 7,
        elements: {
          a_handler: signals.handlerIdle.asTimeSeries('Request handler idle') + panel.timeSeries.standardOptions.withMax(1),
          b_network: signals.networkIdle.asTimeSeries('Network processor idle') + panel.timeSeries.standardOptions.withMax(1),
          c_queues: signals.requestQueue.asTimeSeries('Request and response queues')
                    + panel.withTargetsMixin([signals.responseQueue.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} responses' } } } }]),
          d_connections: signals.connections.asTimeSeries('Connections per listener'),
          e_purgatory: signals.purgatory.asTimeSeries('Requests waiting in purgatory'),
        },
      },
      {
        title: 'Storage',
        width: 12,
        height: 7,
        elements: {
          a_logSize: signals.logSize.asTimeSeries('Log size per broker'),
          b_logTopic: signals.logSizeByTopic.asTimeSeries('Log size by topic, every replica'),
          c_volume: signals.dataDiskUsed.asTimeSeries('Data volume used') + panel.timeSeries.standardOptions.withMax(1),
          d_disk: signals.diskWrites.asTimeSeries('Disk writes and reads')
                  + panel.withTargetsMixin([signals.diskReads.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} read' } } } }]),
          e_offlineDirs: signals.offlineLogDirs.asTimeSeries('Offline log directories'),
        },
      },
      common.jvmGroup(signals),
    ], [
      alert.rule.group('strimzi-kafka', [
        alert.rule.new(
          'StrimziKafkaBrokerDown',
          rule.targetDown('kafka_server_replicamanager_leadercount', cfg.ruleSelector),
          '5m',
          'critical',
          {},
          { summary: 'A Kafka broker does not answer its metrics scrape.', description: 'Broker {{ $labels.pod }} in {{ $labels.namespace }} has stopped answering the scrape of its JMX exporter: it is down, or too busy to answer.' }
        ),
        alert.rule.new(
          'StrimziKafkaOfflinePartitions',
          'sum by (namespace, strimzi_io_cluster) (kafka_controller_kafkacontroller_offlinepartitionscount' + rs + ') > 0',
          '5m',
          'critical',
          {},
          { summary: 'Kafka has partitions without a leader.', description: '{{ $value }} partitions of Kafka {{ $labels.strimzi_io_cluster }} in {{ $labels.namespace }} have no leader: nothing can be written to or read from them.' }
        ),
        alert.rule.new(
          'StrimziKafkaUnderMinIsrPartitions',
          'sum by (namespace, strimzi_io_cluster, pod) (kafka_server_replicamanager_underminisrpartitioncount' + rs + ') > 0',
          '5m',
          'critical',
          {},
          { summary: 'Kafka partitions have fewer in-sync replicas than min.insync.replicas.', description: 'Broker {{ $labels.pod }} leads {{ $value }} partitions with fewer in-sync replicas than min.insync.replicas: producers with acks=all fail on them.' }
        ),
        alert.rule.new(
          'StrimziKafkaUnderReplicatedPartitions',
          'sum by (namespace, strimzi_io_cluster, pod) (kafka_server_replicamanager_underreplicatedpartitions' + rs + ') > 0',
          '10m',
          'warning',
          {},
          { summary: 'Kafka partitions are under-replicated.', description: 'Broker {{ $labels.pod }} leads {{ $value }} partitions whose followers are not in sync: one more lost broker can lose data or make them unavailable.' }
        ),
        alert.rule.new(
          'StrimziKafkaFencedBrokers',
          'max by (namespace, strimzi_io_cluster) (kafka_controller_kafkacontroller_fencedbrokercount' + rs + ') > 0',
          '10m',
          'warning',
          {},
          { summary: 'The KRaft controller has fenced Kafka brokers.', description: '{{ $value }} brokers of Kafka {{ $labels.strimzi_io_cluster }} in {{ $labels.namespace }} are fenced: they miss their heartbeats to the controller and get no partitions.' }
        ),
        alert.rule.new(
          'StrimziKafkaOfflineLogDirectory',
          'sum by (namespace, strimzi_io_cluster, pod) (kafka_log_logmanager_offlinelogdirectorycount' + rs + ') > 0',
          '5m',
          'critical',
          {},
          { summary: 'A Kafka broker has an offline log directory.', description: 'Broker {{ $labels.pod }} has taken {{ $value }} log directories offline, usually after a disk error: the partitions on them are unavailable on this broker.' }
        ),
        alert.rule.new(
          'StrimziKafkaDataVolumeFilling',
          'label_replace(kubelet_volume_stats_available_bytes / kubelet_volume_stats_capacity_bytes, "pod", "$2", "persistentvolumeclaim", "data(-[0-9]+)?-(.+)") < ' + cfg.diskFreeRatio
          + ' and on (cluster, namespace, pod) group by (cluster, namespace, pod) (kafka_server_raftmetrics_current_state' + rs + ')',
          '15m',
          'warning',
          {},
          { summary: 'A Kafka data volume is filling up.', description: 'Volume {{ $labels.persistentvolumeclaim }} of {{ $labels.pod }} has {{ $value | humanizePercentage }} free: when it is full, the broker or controller stops.' }
        ),
      ]),
    ]),
}
