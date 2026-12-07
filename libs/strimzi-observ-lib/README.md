# strimzi-observ-lib

Boards and alerts for Kafka clusters run by [Strimzi](https://strimzi.io),
filed in **Platform / Message Bus**:

| Pack | Board | What it shows |
|------|-------|---------------|
| `g.libs.messageBus.strimzi.kafka` | Strimzi Kafka | brokers: active controller, offline / under-replicated / under-min-ISR partitions, fenced brokers; throughput per broker and topic; replication; request handling; storage; JVM |
| `g.libs.messageBus.strimzi.kraft` | Strimzi KRaft | the controller quorum: leader, epoch and elections, voters, the metadata log, the controller event queue, broker registrations; JVM |
| `g.libs.messageBus.strimzi.consumerLag` | Strimzi consumer lag | lag, consumption and production per consumer group and topic, time to catch up; replicas, ISR and leaders per topic |
| `g.libs.messageBus.strimzi.operators` | Strimzi operators | Cluster, Topic and User Operators: custom resources, reconciliations and their duration, the Topic Operator queue, CA certificates; JVM |

```jsonnet
local k = g.libs.messageBus.strimzi.kafka.new({ ruleSelector: 'job="kafka/kafka-resources-metrics"' });
k.grafana.dashboard
k.asMonitoringMixin()   // the board + its alerting rules
```

## What they read

The metric names are those of Strimzi's metrics example
(`packaging/examples/metrics/kafka-metrics.yaml`): Kafka with
`metricsConfig.type: jmxPrometheusExporter` and its rules, the Kafka Exporter
(`spec.kafkaExporter`, or `spec.extraMetrics` from Strimzi 1.4, which keeps the
names), and the operators' own `/metrics`. They were checked against a Strimzi
1.3.1 / Kafka 4.3.2 KRaft cluster. The Strimzi Metrics Reporter
(`strimziMetricsReporter`) names its metrics differently and is not covered.

The labels are those of Strimzi's example PodMonitors (`prometheus-install/pod-monitors`):
every Kafka series carries the pod's `strimzi_io_*` labels (`strimzi_io_cluster`
= the Kafka cluster) next to `namespace` and `pod`. A scrape without the
`strimzi_io_*` labels still works: the Kafka cluster variable is then empty
and filters nothing, and alerts group by namespace only.

- **Kafka brokers:** totals per broker read the series without a `topic` label,
  per topic the others. Cluster-wide figures that the controllers report
  (active controllers, offline partitions, fenced brokers, topics) ignore the
  Broker variable. Strimzi's example exports no per-request latency
  (`kafka_network_requestmetrics_*`), so there is none.
- **Data volumes:** from kubelet (`kubelet_volume_stats_*`) for PVCs named
  `data[-<id>]-<pod>`; storage that kubelet reports no stats for (hostPath,
  local-path) leaves that panel empty.
- **Operators:** they label series with their own `namespace` and, for
  certificates, `cluster` (the Kafka cluster). A scrape that sets those on the
  target keeps the operators' values in `exported_namespace` (the watched
  namespace) and `exported_cluster`. `strimzi_reconciliations_failed_total`
  exists only after a first failure: until then the board reads 0.

## Alerts

Ported from Strimzi's example `PrometheusRule`s with longer `for`s, summaries
and descriptions. The rules that watch containers (restarts, missing
containers) are left to the Kubernetes pack, `ScrapeProblem` becomes a
scrape-target check per board, `TooLargeConsumerGroupLag` becomes a lag that is
high and still growing, and `NoMessageForTooLong` is opt-in (`quietTopics`),
because it fires for every idle topic. New: fenced brokers, unreachable voters,
frequent elections, metadata errors, failing reconciliations and a critical
certificate threshold.

`config` (each pack): `uid, dashboardTitle, datasource, selector, varMetric,
varLabels, ruleSelector`, plus `diskFreeRatio` (kafka), `maxElectionsPerHour`
(kraft), `lagThreshold, quietTopics, quietFor` (consumerLag) and
`certWarningDays, certCriticalDays` (operators).
