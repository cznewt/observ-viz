// strimzi-observ-lib - what the Strimzi boards share: the folder, the links,
// the labels Strimzi's example PodMonitors put on every series, and the JVM
// signals of a Kafka node.
//
// Metric and label names come from Strimzi's metrics example
// (packaging/examples/metrics/kafka-metrics.yaml: metricsConfig type
// jmxPrometheusExporter; prometheus-install/pod-monitors), checked against a
// Strimzi 1.3.1 / Kafka 4.3.2 KRaft cluster. The PodMonitors label every Kafka
// series with the pod's strimzi.io/* labels (strimzi_io_cluster = the Kafka
// cluster, strimzi_io_broker_role / strimzi_io_controller_role, ...) next to
// namespace and pod. A scrape that leaves the strimzi_io_* labels out still
// works: the Kafka cluster variable is then empty and filters nothing.
local panel = import 'custom/panel.libsonnet';
local signal = import 'libs/common-lib/signal/main.libsonnet';

{
  // Platform / Message Bus
  folderPath: (import 'libs/common-lib/folders.libsonnet').messageBus,
  links: [
    { title: 'Environment', type: 'dashboards', icon: 'dashboard', url: '', keepTime: true, targetBlank: false, asDropdown: true, includeVars: false, tooltip: 'Environment-level boards', tags: ['env-level'] },
    { title: 'Strimzi', type: 'dashboards', icon: 'dashboard', url: '', keepTime: true, targetBlank: false, asDropdown: true, includeVars: true, tooltip: 'The other Strimzi boards', tags: ['strimzi'] },
  ],
  references: [
    { title: 'Strimzi metrics', url: 'https://strimzi.io/docs/operators/latest/deploying#assembly-metrics-str', description: 'Enabling metrics in Strimzi, and the example metrics configuration these boards read' },
  ],
  varTitles: { strimzi_io_cluster: 'Kafka cluster', namespace: 'Namespace' },

  // the selector of a pod-level Kafka board, and of its cluster-wide figures
  // (no pod: the controllers report some of them)
  podSelector: 'job=~"$job", cluster=~"$cluster", namespace=~"$namespace", strimzi_io_cluster=~"$strimzi_io_cluster", pod=~"$pod"',
  clusterSelector: 'job=~"$job", cluster=~"$cluster", namespace=~"$namespace", strimzi_io_cluster=~"$strimzi_io_cluster"',

  // signal(name, expr, unit, legend) with a selector
  sig(ds, selector):: function(name, expr, unit, legend='{{pod}}')
    signal.new(name, 'prometheus', ds, expr, unit).filteringSelector(selector).withLegendFormat(legend),

  // the JVM of a Kafka node: the JMX exporter's JVM collectors (client_java names)
  jvmSignals(sig):: {
    heapUsed: sig('Heap used', 'sum by (pod) (jvm_memory_used_bytes{area="heap", %(queriesSelector)s}) / sum by (pod) (jvm_memory_max_bytes{area="heap", %(queriesSelector)s})', 'percentunit'),
    heapBytes: sig('Heap', 'sum by (pod) (jvm_memory_used_bytes{area="heap", %(queriesSelector)s})', 'bytes'),
    gcTime: sig('Time in GC', 'sum by (pod) (rate(jvm_gc_collection_seconds_sum{%(queriesSelector)s}[$__rate_interval]))', 'percentunit'),
    gcCount: sig('GC runs', 'sum by (pod, gc) (rate(jvm_gc_collection_seconds_count{%(queriesSelector)s}[$__rate_interval]))', 'ops', '{{pod}} {{gc}}'),
    threads: sig('Threads', 'sum by (pod) (jvm_threads_current{%(queriesSelector)s})', 'short'),
    openFds: sig('Open file descriptors', 'sum by (pod) (process_open_fds{%(queriesSelector)s}) / sum by (pod) (process_max_fds{%(queriesSelector)s})', 'percentunit'),
  },
  jvmGroup(signals):: {
    title: 'JVM',
    width: 12,
    height: 7,
    elements: {
      a_heap: signals.heapUsed.asTimeSeries('Heap used') + panel.timeSeries.standardOptions.withMax(1),
      b_heapBytes: signals.heapBytes.asTimeSeries('Heap'),
      c_gcTime: signals.gcTime.asTimeSeries('Time in GC'),
      d_gcCount: signals.gcCount.asTimeSeries('GC runs'),
      e_threads: signals.threads.asTimeSeries('Threads'),
      f_fds: signals.openFds.asTimeSeries('Open file descriptors, of the limit') + panel.timeSeries.standardOptions.withMax(1),
    },
  },
}
