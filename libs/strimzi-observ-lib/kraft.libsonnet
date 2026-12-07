// observ-viz Strimzi KRaft pack: the controller quorum of Kafka clusters
// Strimzi runs in KRaft mode, from the JMX exporter rules of Strimzi's metrics
// example (see common.libsonnet). Quorum health (one active controller, the
// leader, epoch and elections, voters and their connections), the replicated
// metadata log (offsets, commit latency, records), the controller's event
// queue and broker registrations, and the JVM. A port of Strimzi's
// strimzi-kraft.json board; the alerts are ours, apart from the active
// controller check of Strimzi's kafka rules.
// Usage:
//   g.libs.messageBus.strimzi.kraft.new({ ruleSelector: 'job="kafka/kafka-resources-metrics"' }).grafana.dashboard
local panel = import 'custom/panel.libsonnet';
local alert = import 'libs/common-lib/alert/main.libsonnet';
local rule = import 'libs/common-lib/alert/rule.libsonnet';
local pack = import 'libs/common-lib/pack.libsonnet';
local common = import 'libs/strimzi-observ-lib/common.libsonnet';

{
  new(config={}):
    local cfg = {
      uid: 'observ-viz-strimzi-kraft',
      dashboardTitle: 'Strimzi KRaft',
      folderPath: common.folderPath,
      dashboardTags: ['kafka', 'strimzi', 'kraft', 'message-bus', 'app-level'],
      links: common.links,
      references: common.references,
      docTabs: true,
      tabbed: true,
      description: 'The KRaft controller quorum of Kafka clusters Strimzi runs: one active controller, the quorum leader, epoch and elections, voters and their connections, the metadata log, the controller event queue, broker registrations and the JVM.',
      rowLabels: ['cluster', 'namespace', 'pod'],
      overviewSignals: ['logEndOffset', 'appliedLag', 'eventQueueTime', 'handlerIdle', 'heapUsed'],
      datasource: '${datasource}',
      selector: common.podSelector,
      // a controller-only metric: the Controller variable lists controllers
      varMetric: 'kafka_controller_kafkacontroller_activecontrollercount',
      varLabels: ['cluster', 'namespace', 'strimzi_io_cluster', 'pod'],
      varTitles: common.varTitles { pod: 'Controller' },
      ruleSelector: '',
      // StrimziKRaftFrequentElections: epochs (elections) per hour
      maxElectionsPerHour: 3,
    } + config;

    local rs = if cfg.ruleSelector != '' then '{' + cfg.ruleSelector + '}' else '';
    local sig = common.sig(cfg.datasource, cfg.selector);
    // the quorum as a whole: every controller reports it the same way
    local csig = common.sig(cfg.datasource, common.clusterSelector);

    local signals = {
      // overview
      activeControllers: csig('Active controllers', 'sum(kafka_controller_kafkacontroller_activecontrollercount{%(queriesSelector)s})', 'short', 'active controllers'),
      leader: csig('Quorum leader', 'max(kafka_server_raftmetrics_current_leader{%(queriesSelector)s})', 'none', 'leader node id'),
      epoch: csig('Epoch', 'max(kafka_server_raftmetrics_current_epoch{%(queriesSelector)s})', 'none', 'epoch'),
      voters: csig('Voters', 'max(kafka_server_raftmetrics_number_of_voters{%(queriesSelector)s})', 'short', 'voters'),
      observers: csig('Observers', 'max(kafka_server_raftmetrics_number_of_observers{%(queriesSelector)s})', 'short', 'observers'),
      unknownVoters: csig('Unreachable voters', 'max(kafka_server_raftmetrics_number_unknown_voter_connections{%(queriesSelector)s})', 'short', 'unreachable voters'),
      activeBrokers: csig('Active brokers', 'max(kafka_controller_kafkacontroller_activebrokercount{%(queriesSelector)s})', 'short', 'active brokers'),
      fencedBrokers: csig('Fenced brokers', 'max(kafka_controller_kafkacontroller_fencedbrokercount{%(queriesSelector)s})', 'short', 'fenced brokers'),
      // quorum
      state: sig('Raft state', 'max by (pod, current_state) (kafka_server_raftmetrics_current_state{%(queriesSelector)s})', 'short', '{{pod}} {{current_state}}'),
      elections: csig('Elections', 'max(delta(kafka_server_raftmetrics_current_epoch{%(queriesSelector)s}[1h]))', 'short', 'epoch changes in 1h'),
      commitLatency: sig('Commit latency', 'max by (pod) (kafka_server_raftmetrics_commit_latency_avg{%(queriesSelector)s}) > 0', 'ms'),
      electionLatency: sig('Election latency', 'max by (pod) (kafka_server_raftmetrics_election_latency_avg{%(queriesSelector)s}) > 0', 'ms'),
      pollIdle: sig('Raft poll idle', 'max by (pod) (kafka_server_raftmetrics_poll_idle_ratio_avg{%(queriesSelector)s})', 'percentunit'),
      // the metadata log
      logEndOffset: sig('Log end offset', 'max by (pod) (kafka_server_raftmetrics_log_end_offset{%(queriesSelector)s})', 'none'),
      highWatermark: sig('High watermark', 'max by (pod) (kafka_server_raftmetrics_high_watermark{%(queriesSelector)s})', 'none'),
      appendRecords: sig('Records appended', 'sum by (pod) (kafka_server_raftmetrics_append_records_rate{%(queriesSelector)s})', 'ops'),
      fetchRecords: sig('Records fetched', 'sum by (pod) (kafka_server_raftmetrics_fetch_records_rate{%(queriesSelector)s})', 'ops'),
      appliedLag: sig('Applied record lag', 'max by (pod) (kafka_controller_kafkacontroller_lastappliedrecordlagms{%(queriesSelector)s})', 'ms'),
      bytesIn: sig('Metadata bytes in', 'sum by (pod) (rate(kafka_server_raftchannelmetrics_incoming_byte_total{%(queriesSelector)s}[$__rate_interval]))', 'Bps'),
      bytesOut: sig('Metadata bytes out', 'sum by (pod) (rate(kafka_server_raftchannelmetrics_outgoing_byte_total{%(queriesSelector)s}[$__rate_interval]))', 'Bps'),
      requests: sig('Metadata requests', 'sum by (pod) (rate(kafka_server_raftchannelmetrics_request_total{%(queriesSelector)s}[$__rate_interval]))', 'reqps'),
      // the controller
      eventQueueTime: sig('Event queue time p99', 'max by (pod) (kafka_controller_controllereventmanager_eventqueuetimems{quantile="0.99", %(queriesSelector)s})', 'ms'),
      eventProcessingTime: sig('Event processing time p99', 'max by (pod) (kafka_controller_controllereventmanager_eventqueueprocessingtimems{quantile="0.99", %(queriesSelector)s})', 'ms'),
      eventIdle: sig('Event manager idle', 'max by (pod) (kafka_controller_controllereventmanager_avgidleratio{%(queriesSelector)s})', 'percentunit'),
      handlerIdle: sig('Request handler idle', 'max by (pod) (kafka_server_kafkarequesthandlerpool_requesthandleravgidle_percent{%(queriesSelector)s})', 'percentunit'),
      metadataErrors: sig('Metadata errors', 'max by (pod) (kafka_controller_kafkacontroller_metadataerrorcount{%(queriesSelector)s})', 'short'),
      brokersActive: csig('Active brokers', 'max(kafka_controller_kafkacontroller_activebrokercount{%(queriesSelector)s})', 'short', 'active'),
      brokersFenced: csig('Fenced brokers', 'max(kafka_controller_kafkacontroller_fencedbrokercount{%(queriesSelector)s})', 'short', 'fenced'),
      brokersShuttingDown: csig('Brokers shutting down', 'max(kafka_controller_kafkacontroller_controlledshutdownbrokercount{%(queriesSelector)s})', 'short', 'shutting down'),
    } + common.jvmSignals(sig);

    local zeroGood = panel.stat.withThresholds([{ color: 'green', value: null }, { color: 'red', value: 1 }]);

    pack.build(cfg, signals, [
      {
        title: 'Overview',
        width: 3,
        height: 5,
        elements: {
          a_active: signals.activeControllers.asStat('Active controllers')
                    + panel.stat.withThresholds([{ color: 'red', value: null }, { color: 'green', value: 1 }, { color: 'red', value: 2 }]),
          b_leader: signals.leader.asStat('Quorum leader (node id)'),
          c_epoch: signals.epoch.asStat('Epoch'),
          d_voters: signals.voters.asStat('Voters'),
          e_unknown: signals.unknownVoters.asStat('Unreachable voters') + zeroGood,
          f_observers: signals.observers.asStat('Observers'),
          g_brokers: signals.activeBrokers.asStat('Active brokers'),
          h_fenced: signals.fencedBrokers.asStat('Fenced brokers') + zeroGood,
        },
      },
      {
        title: 'Quorum',
        width: 12,
        height: 7,
        elements: {
          a_state: signals.state.asTable('Raft state of each node'),
          b_elections: signals.elections.asTimeSeries('Elections in the last hour'),
          c_commit: signals.commitLatency.asTimeSeries('Commit latency (leader)'),
          d_election: signals.electionLatency.asTimeSeries('Election latency'),
          e_leader: signals.leader.asTimeSeries('Quorum leader (node id)'),
          f_poll: signals.pollIdle.asTimeSeries('Raft poll idle') + panel.timeSeries.standardOptions.withMax(1),
        },
      },
      {
        title: 'Metadata log',
        width: 12,
        height: 7,
        elements: {
          a_offsets: signals.logEndOffset.asTimeSeries('Log end offset and high watermark')
                     + panel.withTargetsMixin([signals.highWatermark.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} high watermark' } } } }]),
          b_applied: signals.appliedLag.asTimeSeries('Applied record lag'),
          c_records: signals.appendRecords.asTimeSeries('Records appended and fetched')
                     + panel.withTargetsMixin([signals.fetchRecords.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} fetched' } } } }]),
          d_bytes: signals.bytesIn.asTimeSeries('Metadata traffic')
                   + panel.withTargetsMixin([signals.bytesOut.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} out' } } } }]),
          e_requests: signals.requests.asTimeSeries('Metadata requests'),
        },
      },
      {
        title: 'Controller',
        width: 12,
        height: 7,
        elements: {
          a_queue: signals.eventQueueTime.asTimeSeries('Event queue time p99'),
          b_processing: signals.eventProcessingTime.asTimeSeries('Event processing time p99'),
          c_idle: signals.eventIdle.asTimeSeries('Event manager idle') + panel.timeSeries.standardOptions.withMax(1)
                  + panel.withTargetsMixin([signals.handlerIdle.asTarget() + { spec+: { query+: { spec+: { legendFormat: '{{pod}} request handler' } } } }]),
          d_brokers: signals.brokersActive.asTimeSeries('Broker registrations')
                     + panel.withTargetsMixin([signals.brokersFenced.asTarget(), signals.brokersShuttingDown.asTarget()]),
          e_errors: signals.metadataErrors.asTimeSeries('Metadata errors since start'),
        },
      },
      common.jvmGroup(signals),
    ], [
      alert.rule.group('strimzi-kraft', [
        alert.rule.new(
          'StrimziKafkaNoActiveController',
          'sum by (namespace, strimzi_io_cluster) (kafka_controller_kafkacontroller_activecontrollercount' + rs + ') != 1',
          '5m',
          'critical',
          {},
          { summary: 'Kafka does not have exactly one active controller.', description: 'Kafka {{ $labels.strimzi_io_cluster }} in {{ $labels.namespace }} has {{ $value }} active controllers: with none, no metadata changes (topics, leaders, broker registrations) happen.' }
        ),
        alert.rule.new(
          'StrimziKRaftControllerDown',
          rule.targetDown('kafka_controller_kafkacontroller_activecontrollercount', cfg.ruleSelector),
          '5m',
          'warning',
          {},
          { summary: 'A KRaft controller does not answer its metrics scrape.', description: 'Controller {{ $labels.pod }} in {{ $labels.namespace }} has stopped answering the scrape of its JMX exporter: the quorum has one voter fewer.' }
        ),
        alert.rule.new(
          'StrimziKRaftUnreachableVoters',
          'max by (namespace, strimzi_io_cluster) (kafka_server_raftmetrics_number_unknown_voter_connections' + rs + ') > 0',
          '10m',
          'warning',
          {},
          { summary: 'The KRaft leader cannot reach a voter.', description: 'The quorum leader of Kafka {{ $labels.strimzi_io_cluster }} in {{ $labels.namespace }} has no connection to {{ $value }} voters: one more lost controller can stop the quorum.' }
        ),
        alert.rule.new(
          'StrimziKRaftFrequentElections',
          'max by (namespace, strimzi_io_cluster) (delta(kafka_server_raftmetrics_current_epoch' + rs + '[1h])) > ' + cfg.maxElectionsPerHour,
          '0m',
          'warning',
          {},
          { summary: 'The KRaft quorum keeps electing new leaders.', description: 'Kafka {{ $labels.strimzi_io_cluster }} in {{ $labels.namespace }} went through {{ $value }} quorum epochs in an hour: controllers time out on each other, often from CPU or network trouble.' }
        ),
        alert.rule.new(
          'StrimziKRaftMetadataErrors',
          'sum by (namespace, strimzi_io_cluster, pod) (increase(kafka_controller_kafkacontroller_metadataerrorcount' + rs + '[15m])) > 0',
          '0m',
          'warning',
          {},
          { summary: 'A KRaft controller failed to process metadata.', description: 'Controller {{ $labels.pod }} in {{ $labels.namespace }} hit errors while processing the metadata log in the last 15 minutes. Its log says which records.' }
        ),
        alert.rule.new(
          'StrimziKafkaMetadataApplyErrors',
          'sum by (namespace, strimzi_io_cluster, pod) (increase(kafka_server_brokermetadatametrics_metadata_apply_error_count' + rs + '[15m])) > 0',
          '0m',
          'warning',
          {},
          { summary: 'A Kafka broker failed to apply metadata.', description: 'Broker {{ $labels.pod }} in {{ $labels.namespace }} could not apply metadata records in the last 15 minutes: its view of topics and partitions may be stale.' }
        ),
      ]),
    ]),
}
