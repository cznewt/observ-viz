// strimzi-observ-lib: boards and alerts for Kafka clusters Strimzi runs,
// filed in Platform / Message Bus.
//   kafka        the brokers: cluster health, throughput, replication, requests, storage, JVM
//   kraft        the KRaft controller quorum and the metadata log
//   consumerLag  topics and consumer group lag (Kafka Exporter / Extra Metrics)
//   operators    the Cluster, Topic and User Operators
// Each is a pack: new(config) -> { signals, grafana, prometheus, asMonitoringMixin() }.
{
  kafka: import 'libs/strimzi-observ-lib/kafka.libsonnet',
  kraft: import 'libs/strimzi-observ-lib/kraft.libsonnet',
  consumerLag: import 'libs/strimzi-observ-lib/consumer-lag.libsonnet',
  operators: import 'libs/strimzi-observ-lib/operators.libsonnet',
}
