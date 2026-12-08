// System overview preset: the Kubernetes system of one cluster. The API
// server, etcd, scheduler, controller manager, CoreDNS, the kubelets and
// kube-proxy, each with what it takes in and puts out, linking to its
// observ-viz board.
//
// Health of the API server, CoreDNS and the kubelets is their own scrape
// target (up). etcd, the scheduler, the controller manager and kube-proxy are
// healthy while their pods are Ready (kube-state-metrics): kubeadm binds their
// metrics to 127.0.0.1, so a scrape of them fails on a healthy cluster. Their
// figures come from kube-state-metrics and the API server for the same reason.
// A control plane that runs no pods (managed Kubernetes, k3s) shows "no data".
//   g.libs.overview.kubernetes.new({ defaultCluster: 'prod' })
// Its map draws what each part talks to: the API server stores in etcd, the
// rest talk to the API server. extraComponents / extraDependsOn add a site's
// own parts and arrows (the hypervisors the nodes run on, the storage).
local main = import 'libs/system-overview-lib/main.libsonnet';
local get = main.lib.get;

{
  new(config={}):
    local defaults = {
      uid: 'observ-viz-overview-kubernetes',
      dashboardTitle: 'Kubernetes system overview',
      dashboardTags: ['overview', 'system-overview', 'kubernetes'],
      folderPath: (import 'libs/common-lib/folders.libsonnet').kubernetes,
      clusterLabel: 'cluster',
      clusterMetric: 'kube_node_info',
      defaultCluster: '',
      // job regexes of the components scraped themselves
      jobs: {
        apiserver: '.*apiserver.*',
        coredns: '.*(coredns|kube-dns).*',
        kubelet: '.*kubelet.*',
      },
      // pod-name prefixes of the components known by their pods
      pods: {
        apiserver: 'kube-apiserver',
        etcd: 'etcd',
        scheduler: 'kube-scheduler',
        controllerManager: 'kube-controller-manager',
        coredns: 'coredns',
        kubeProxy: 'kube-proxy',
      },
      // where the control-plane and CoreDNS pods run
      podNamespaces: 'kube-system',
      // the boards the tiles link to
      boards: {
        apiserver: 'observ-viz-red-apiserver',
        etcd: 'observ-viz-etcd',
        coredns: 'observ-viz-coredns',
        cluster: 'kube-cluster',
      },
    };
    // the maps merge, so a config may name only the keys it changes
    local merged(k) = defaults[k] + get(config, k, {});
    local cfg = defaults + config + { [k]: merged(k) for k in ['jobs', 'pods', 'boards'] };

    local s = '%s=~"$%s"' % [cfg.clusterLabel, cfg.clusterLabel];
    local j = cfg.jobs;
    local p = cfg.pods;
    local inPods(prefix) = 'namespace=~"%s", pod=~"%s-.*"' % [cfg.podNamespaces, prefix];
    local up(job) = 'up{%s, job=~"%s"}' % [s, job];
    // one sample per pod, 1 while it is Ready
    local ready(prefix) = 'kube_pod_status_ready{%s, condition="true", %s}' % [s, inPods(prefix)];
    // the Kubernetes alerts of those pods (crash loop, not ready, ...)
    local podAlerts(prefix) = 'alertname=~"Kube.*", %s' % inPods(prefix);
    local rate(m, extra='') = 'sum(rate(%s{%s%s}[$__rate_interval]))' % [m, s, if extra == '' then '' else ', ' + extra];

    local components = [
      {
        key: 'apiserver',
        title: 'API server',
        description: 'The Kubernetes API server: up when its metrics answer. In: the requests it serves; out: the objects it stores in etcd.',
        health: up(j.apiserver),
        alerts: ['alertname=~"KubeAPI.*"', 'alertname=~"KubeAggregatedAPI.*"', 'alertname="KubeClientCertificateExpiration"', podAlerts(p.apiserver)],
        consumes: [{ title: 'Requests/s', expr: rate('apiserver_request_total'), unit: 'reqps' }],
        produces: [{ title: 'Stored objects', expr: 'sum(apiserver_storage_objects{%s})' % s, unit: 'locale', decimals: 0 }],
        link: cfg.boards.apiserver,
        pods: p.apiserver,
        dependsOn: ['etcd'],
      },
      {
        key: 'etcd',
        title: 'etcd',
        description: 'etcd, the cluster store: up while its pods are Ready. In: the requests the API server sends it; out: its database size, as the API server reads it.',
        health: ready(p.etcd),
        alerts: ['alertname=~"Etcd.*"', 'alertname=~"etcd.*"', podAlerts(p.etcd)],
        consumes: [{ title: 'Requests/s', expr: rate('etcd_requests_total'), unit: 'reqps' }],
        produces: [{ title: 'DB size', expr: 'max(apiserver_storage_size_bytes{%s})' % s, unit: 'bytes' }],
        link: cfg.boards.etcd,
        pods: p.etcd,
      },
      {
        key: 'scheduler',
        title: 'Scheduler',
        description: 'The scheduler: up while its pods are Ready. In: the pods waiting to be placed; out: the pods placed on a node (both from kube-state-metrics).',
        health: ready(p.scheduler),
        alerts: ['alertname=~"KubeScheduler.*"', podAlerts(p.scheduler)],
        consumes: [{ title: 'Pending pods', expr: 'sum(kube_pod_status_phase{%s, phase="Pending"})' % s, unit: 'short', decimals: 0 }],
        produces: [{ title: 'Scheduled pods', expr: 'sum(kube_pod_status_scheduled{%s, condition="true"})' % s, unit: 'short', decimals: 0 }],
        link: cfg.boards.cluster,
        linkTab: 'control-plane',
        pods: p.scheduler,
        dependsOn: ['apiserver'],
      },
      {
        key: 'controller_manager',
        title: 'Controller manager',
        description: 'The controller manager: up while its pods are Ready. In: the replicas the Deployments and StatefulSets ask for; out: the share of them available (both from kube-state-metrics).',
        health: ready(p.controllerManager),
        alerts: ['alertname=~"KubeControllerManager.*"', podAlerts(p.controllerManager)],
        consumes: [{ title: 'Desired replicas', expr: 'sum(kube_deployment_spec_replicas{%(s)s}) + sum(kube_statefulset_replicas{%(s)s})' % { s: s }, unit: 'short', decimals: 0 }],
        produces: [{ title: 'Available', expr: '(sum(kube_deployment_status_replicas_available{%(s)s}) + sum(kube_statefulset_status_replicas_ready{%(s)s})) / (sum(kube_deployment_spec_replicas{%(s)s}) + sum(kube_statefulset_replicas{%(s)s}))' % { s: s }, unit: 'percentunit' }],
        link: cfg.boards.cluster,
        linkTab: 'control-plane',
        pods: p.controllerManager,
        dependsOn: ['apiserver'],
      },
      {
        key: 'coredns',
        title: 'CoreDNS',
        description: 'The cluster DNS: up when its metrics answer. In: the queries it answers; out: the share answered with SERVFAIL and the cache hit ratio.',
        health: up(j.coredns),
        alerts: ['alertname=~"CoreDNS.*"', podAlerts(p.coredns)],
        consumes: [{ title: 'Queries/s', expr: rate('coredns_dns_requests_total'), unit: 'reqps' }],
        produces: [
          { title: 'SERVFAIL', expr: '%s / %s' % [rate('coredns_dns_responses_total', 'rcode="SERVFAIL"'), rate('coredns_dns_responses_total')], unit: 'percentunit', decimals: 2 },
          { title: 'Cache hits', expr: '%s / %s' % [rate('coredns_cache_hits_total'), rate('coredns_cache_requests_total')], unit: 'percentunit' },
        ],
        link: cfg.boards.coredns,
        pods: p.coredns,
        dependsOn: ['apiserver'],
      },
      {
        key: 'kubelet',
        title: 'Kubelets',
        description: 'The kubelets, one per node: degraded when some are unreachable. In: the pods they run; out: the running containers.',
        health: up(j.kubelet),
        alerts: ['alertname=~"Kubelet.*"', 'alertname=~"KubeNode.*"'],
        consumes: [{ title: 'Running pods', expr: 'sum(kubelet_running_pods{%s})' % s, unit: 'short', decimals: 0 }],
        produces: [{ title: 'Running containers', expr: 'sum(kubelet_running_containers{%s, container_state="running"})' % s, unit: 'short', decimals: 0 }],
        link: cfg.boards.cluster,
        linkTab: 'nodes',
        dependsOn: ['apiserver'],
      },
      {
        key: 'kube_proxy',
        title: 'kube-proxy',
        description: 'kube-proxy, one per node, programs the Service rules: degraded when some of its pods are not Ready. In: the Services it routes (kube-state-metrics).',
        health: ready(p.kubeProxy),
        alerts: ['alertname=~"KubeProxy.*"', podAlerts(p.kubeProxy)],
        consumes: [{ title: 'Services', expr: 'count(kube_service_info{%s})' % s, unit: 'short', decimals: 0 }],
        link: cfg.boards.cluster,
        linkTab: 'control-plane',
        pods: p.kubeProxy,
        dependsOn: ['apiserver'],
      },
    ];

    // a site's own parts on the map: extraComponents join the control plane
    // (their dependsOn may name its keys) and extraDependsOn adds arrows from
    // the preset's components to them, e.g. { kubelet: ['hypervisors'] }
    local extraDeps = get(config, 'extraDependsOn', {});
    local all = [
      c + (if std.objectHas(extraDeps, c.key) then { dependsOn: get(c, 'dependsOn', []) + extraDeps[c.key] } else {})
      for c in components
    ] + get(config, 'extraComponents', []);

    // what a caller gives itself wins over the preset's
    local given = { [k]: config[k] for k in ['components', 'rows', 'links', 'description', 'datasource', 'lokiDatasource', 'map', 'mapHeight'] if std.objectHas(config, k) };

    main.new(
      {
        uid: cfg.uid,
        dashboardTitle: cfg.dashboardTitle,
        dashboardTags: cfg.dashboardTags,
        folderPath: cfg.folderPath,
        clusterLabel: cfg.clusterLabel,
        clusterMetric: cfg.clusterMetric,
        defaultCluster: cfg.defaultCluster,
        podNamespaces: cfg.podNamespaces,
        columns: 4,
        components: all,
      }
      + given
    ),
}
