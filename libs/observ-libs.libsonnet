// Index of all observ-viz observ-libs (the mixins), grouped to mirror the
// alloy-resources module tree. Each entry is a libs/<name>-observ-lib.
{
  // base/cluster fleet overview boards (ported from the base-mixin into common-lib)
  base: import 'libs/common-lib/base.libsonnet',
  runtimes: {
    // the base every client library exposes; the language packs embed it
    process: import 'libs/process-observ-lib/main.libsonnet',
    golang: import 'libs/golang-observ-lib/main.libsonnet',
    jvm: import 'libs/jvm-observ-lib/main.libsonnet',
    python: import 'libs/python-observ-lib/main.libsonnet',
    dotnet: import 'libs/dotnet-observ-lib/main.libsonnet',
    nodejs: import 'libs/nodejs-observ-lib/main.libsonnet',
    rust: import 'libs/rust-observ-lib/main.libsonnet',
    php: import 'libs/php-observ-lib/main.libsonnet',
    ruby: import 'libs/ruby-observ-lib/main.libsonnet',
    beam: import 'libs/beam-observ-lib/main.libsonnet',
  },
  system: {
    linux: import 'libs/linux-observ-lib/main.libsonnet',
    docker: import 'libs/docker-observ-lib/main.libsonnet',
    windows: import 'libs/windows-observ-lib/main.libsonnet',
    // node_exporter systemd collector + process-exporter, by host
    systemd: import 'libs/systemd-observ-lib/main.libsonnet',
    windowsService: import 'libs/windows-service-observ-lib/main.libsonnet',
    // Proxmox VE hosts (node_exporter) + proxmox-exporter allocation, Platform / Infrastructure / Compute
    proxmox: import 'libs/proxmox-observ-lib/main.libsonnet',
    // Apache CloudStack clouds (the management server's exporter), Platform / Infrastructure / Compute
    cloudstack: import 'libs/cloudstack-observ-lib/main.libsonnet',
    processExporter: import 'libs/process-exporter-observ-lib/main.libsonnet',
  },
  kubernetes: {
    pod: import 'libs/kubernetes-observ-lib/main.libsonnet',
    // cluster-level board + kubernetes-mixin-ported rules/alerts
    cluster: import 'libs/kubernetes-observ-lib/cluster.libsonnet',
    // every kube cluster side by side (kubernetes-mixin multi-cluster port)
    multicluster: import 'libs/kubernetes-observ-lib/multicluster.libsonnet',
    // node-level kubelet elements for embedding in host boards
    kubelet: import 'libs/kubernetes-observ-lib/kubelet.libsonnet',
    cadvisor: import 'libs/cadvisor-observ-lib/main.libsonnet',
    // cluster DNS (coredns_*), Platform / Kubernetes
    coredns: import 'libs/coredns-observ-lib/main.libsonnet',
    // cert-manager Certificates / ClusterIssuers / ACME, Platform / Kubernetes
    certManager: import 'libs/cert-manager-observ-lib/main.libsonnet',
  },
  // system overviews: a block per component (status from alerts and target
  // health, what it takes in and puts out), linking to the component boards
  overview: {
    system: import 'libs/system-overview-lib/main.libsonnet',
    monitoring: import 'libs/system-overview-lib/monitoring.libsonnet',
    kubernetes: import 'libs/system-overview-lib/kubernetes.libsonnet',
  },
  iot: {
    // Home Assistant device/entity telemetry (hass_* from home_assistant_exporter)
    devices: import 'libs/iot-observ-lib/main.libsonnet',
  },
  automation: {
    // salt jobs pack (salt-grafana architecture, Alloy edition — see
    // libs/salt-observ-lib/README.md); salt-job-view drill-down is the
    // ported JSON board in libs/salt-observ-lib/dashboards/.
    salt: import 'libs/salt-observ-lib/main.libsonnet',
    // Alcali-style per-minion highstate conformity (same gauges)
    conformity: import 'libs/salt-observ-lib/conformity.libsonnet',
    // fleet view: minion presence + jobs + conformity tabs
    infrastructure: import 'libs/salt-observ-lib/infrastructure.libsonnet',
  },
  databases: {
    sql: {
      postgres: import 'libs/postgres-observ-lib/main.libsonnet',
      mysql: import 'libs/mysql-observ-lib/main.libsonnet',
    },
    kv: {
      redis: import 'libs/redis-observ-lib/main.libsonnet',
      memcached: import 'libs/memcached-observ-lib/main.libsonnet',
      etcd: import 'libs/etcd-observ-lib/main.libsonnet',
    },
    document: {
      // percona/mongodb_exporter (catalog mongodb-mixin alerts), Platform / Databases
      mongodb: import 'libs/mongodb-observ-lib/main.libsonnet',
    },
    search: {
      // elasticsearch_exporter (upstream elasticsearch-mixin port), Platform / Databases
      elasticsearch: import 'libs/elasticsearch-observ-lib/main.libsonnet',
    },
  },
  monitoring: {
    // kube-state-metrics' own health (telemetry port), Platform / Monitoring / Collectors
    kubeStateMetrics: import 'libs/kube-state-metrics-observ-lib/main.libsonnet',
    prometheus: import 'libs/prometheus-observ-lib/main.libsonnet',
    mimir: import 'libs/mimir-observ-lib/main.libsonnet',
    grafana: import 'libs/grafana-observ-lib/main.libsonnet',
    loki: import 'libs/loki-observ-lib/main.libsonnet',
    tempo: import 'libs/tempo-observ-lib/main.libsonnet',
    pyroscope: import 'libs/pyroscope-observ-lib/main.libsonnet',
    anomalyExporter: import 'libs/anomaly-exporter-observ-lib/main.libsonnet',
    alertmanager: import 'libs/alertmanager-observ-lib/main.libsonnet',
    alertHandler: import 'libs/alert-handler-observ-lib/main.libsonnet',
    opencost: import 'libs/opencost-observ-lib/main.libsonnet',
    // the exporter itself, not the machine: collectors, scrape cost, textfiles
    nodeExporter: import 'libs/node-exporter-observ-lib/main.libsonnet',
    // black-box probes (probe_*): availability, latency by phase, HTTP, TLS expiry
    blackboxExporter: import 'libs/blackbox-exporter-observ-lib/main.libsonnet',
    // pushed batch-job groups: freshness, push failures, push traffic
    pushgateway: import 'libs/pushgateway-observ-lib/main.libsonnet',
    // statsd_exporter on itself: ingest, mapping, parse errors, exported metrics
    statsdExporter: import 'libs/statsd-exporter-observ-lib/main.libsonnet',
  },
  collector: {
    alloy: import 'libs/alloy-observ-lib/main.libsonnet',
  },
  networking: {
    wireguard: import 'libs/wg-easy-observ-lib/main.libsonnet',
    unifi: import 'libs/unifi-observ-lib/main.libsonnet',
    ingressNginx: import 'libs/ingress-nginx-observ-lib/main.libsonnet',
    // the F5 NGINX Ingress Controller (open source): controller + stub status,
    // per-Ingress traffic from its upstream latency histogram
    nginxIngress: import 'libs/nginx-ingress-observ-lib/main.libsonnet',
    // the Kong gateway, from the Prometheus plugin or OpenTelemetry
    kong: import 'libs/kong-observ-lib/main.libsonnet',
    // Traefik v3 (entrypoints / routers / services / TLS) and Envoy (admin /stats/prometheus)
    traefik: import 'libs/traefik-observ-lib/main.libsonnet',
    envoy: import 'libs/envoy-observ-lib/main.libsonnet',
    // Pangolin tunnels: the Newt clients (kube health + Loki tunnel events, optional newt_* metrics)
    pangolin: import 'libs/pangolin-observ-lib/main.libsonnet',
  },
  applications: {
    syncthing: import 'libs/syncthing-observ-lib/main.libsonnet',
    // MinIO object storage (v2 metrics), Platform / Infrastructure / Storage
    minio: import 'libs/minio-observ-lib/main.libsonnet',
    guardian: import 'libs/guardian-observ-lib/main.libsonnet',
    // Valheim dedicated servers on Kubernetes (exporter up + kube health + Loki players/logs)
    valheim: import 'libs/valheim-observ-lib/main.libsonnet',
    // Minecraft Java servers + Velocity proxy on Kubernetes (kube health + Loki players/logs)
    minecraft: import 'libs/minecraft-observ-lib/main.libsonnet',
  },
  // a service wherever it runs: whitebox pack + gated platform tabs
  // (Kubernetes / Containers / Docker / systemd / process / Windows / Logs).
  service: import 'libs/service-observ-lib/main.libsonnet',
  services: import 'libs/service-observ-lib/presets.libsonnet',
  // cross-cutting observ-libs (signals + annotations + reusable panels)
  alerts: import 'libs/alerts-observ-lib/main.libsonnet',
  // what an application reports about its own work, whatever it is written in
  instrumentation: {
    httpServer: import 'libs/http-server-observ-lib/main.libsonnet',
    httpClient: import 'libs/http-client-observ-lib/main.libsonnet',
    rpc: import 'libs/rpc-observ-lib/main.libsonnet',
    messaging: import 'libs/messaging-observ-lib/main.libsonnet',
    otelSdk: import 'libs/otel-sdk-observ-lib/main.libsonnet',
  },
  webservers: {
    nginx: import 'libs/nginx-observ-lib/main.libsonnet',
    caddy: import 'libs/caddy-observ-lib/main.libsonnet',
    // Apache httpd via apache_exporter (mod_status)
    apache: import 'libs/apache-observ-lib/main.libsonnet',
  },
  frameworks: {
    django: import 'libs/django-observ-lib/main.libsonnet',
    rails: import 'libs/rails-observ-lib/main.libsonnet',
    // Wagtail CMS: django-prometheus cut by the Wagtail views (pages / admin / media / search)
    wagtail: import 'libs/wagtail-observ-lib/main.libsonnet',
    // WordPress: exporter content counts + PHP-FPM + web server + MySQL + container, presence-gated
    wordpress: import 'libs/wordpress-observ-lib/main.libsonnet',
  },
  // analysis methods (RED / USE) over any instrumentation - they own no metrics
  analysis: import 'libs/analysis-observ-lib/main.libsonnet',
  // CI/CD platforms: the Backstage catalog (Infinity datasource) and Argo CD.
  cicd: {
    backstage: import 'libs/backstage-observ-lib/main.libsonnet',
    argocd: import 'libs/argocd-observ-lib/main.libsonnet',
    // HashiCorp Vault / OpenBao (vault_* telemetry), Platform / Configuration
    vault: import 'libs/vault-observ-lib/main.libsonnet',
  },
  demos: {
    // the demo-apps chart's online store (storefront RED, checkout, inventory), Workloads / Demos
    demoApp: import 'libs/demo-app-observ-lib/main.libsonnet',
  },
  // Backstage catalog context through the Infinity datasource (alias of cicd.backstage)
  backstage: import 'libs/backstage-observ-lib/main.libsonnet',
  logs: import 'libs/logs-lib/main.libsonnet',
  // Sentry errors, issues, performance and release health (grafana-sentry-datasource)
  sentry: import 'libs/sentry-lib/main.libsonnet',
  // message brokers and event streaming, Platform / Message Bus: Kafka run by
  // Strimzi (brokers, KRaft quorum, consumer lag, operators)
  messageBus: {
    strimzi: import 'libs/strimzi-observ-lib/main.libsonnet',
  },
  // storage, Platform / Infrastructure / Storage: Ceph, a port of Ceph's ceph-mixin
  // (libs/ceph-observ-lib keeps Ceph's licence, LGPL-2.1 or LGPL-3)
  storage: {
    ceph: import 'libs/ceph-observ-lib/main.libsonnet',
  },
}
