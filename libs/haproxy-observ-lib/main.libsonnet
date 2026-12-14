// observ-viz HAProxy pack (hand-written), from HAProxy's own Prometheus exporter
// (`http-request use-service prometheus-exporter`, HAProxy 2.0 and later; label
// proxy = the frontend / backend name, server = the server).
// Alerts: the exporter target down, and a backend with no usable server (active
// + backup) - the one that means "this service is down for everyone behind the LB".
// Usage:
//   g.libs.networking.haproxy.new({ ruleSelector: 'job="haproxy"', backends: 'web|api' }).grafana.dashboard
local panel = import 'custom/panel.libsonnet';
local alert = import 'libs/common-lib/alert/main.libsonnet';
local pack = import 'libs/common-lib/pack.libsonnet';
local signal = import 'libs/common-lib/signal/main.libsonnet';

{
  new(config={}):
    local cfg = {
      uid: 'observ-viz-haproxy',
      dashboardTitle: 'HAProxy',
      // Platform / Ingress
      folderPath: (import 'libs/common-lib/folders.libsonnet').ingress,
      dashboardTags: ['haproxy', 'load-balancer', 'app-level'],
      links: [
        { title: 'Environment', type: 'dashboards', icon: 'dashboard', url: '', keepTime: true, targetBlank: false, asDropdown: true, includeVars: false, tooltip: 'Environment-level boards', tags: ['env-level'] },
        { title: 'Cluster', type: 'dashboards', icon: 'dashboard', url: '', keepTime: true, targetBlank: false, asDropdown: true, includeVars: true, tooltip: 'Boards for this cluster', tags: ['cluster-level'] },
      ],
      docTabs: true,
      description: 'HAProxy load balancers from their built-in Prometheus exporter: backends and their servers, frontend sessions and traffic.',
      datasource: '${datasource}',
      selector: 'job=~"$job", instance=~"$instance"',
      varMetric: 'haproxy_process_start_time_seconds',
      varLabels: ['job', 'instance'],
      ruleSelector: '',
      // HaproxyBackendNoServers: the backends that must always have a server (a proxy-name regex)
      backends: '.*',
    } + config;

    local rsBrace = if cfg.ruleSelector != '' then '{' + cfg.ruleSelector + '}' else '';
    local rsComma = if cfg.ruleSelector != '' then ', ' + cfg.ruleSelector else '';
    local be = 'proxy=~"' + cfg.backends + '"' + rsComma;

    local sig(name, expr, unit, legend='{{instance}}') =
      signal.new(name, 'prometheus', cfg.datasource, expr, unit).filteringSelector(cfg.selector).withLegendFormat(legend);

    local signals = {
      instances: sig('Instances', 'count(haproxy_process_start_time_seconds{%(queriesSelector)s})', 'short', 'instances'),
      emptyBackends: sig('Backends without servers', 'count((sum by (instance, proxy) (haproxy_backend_active_servers{%(queriesSelector)s}) + sum by (instance, proxy) (haproxy_backend_backup_servers{%(queriesSelector)s})) == 0) or vector(0)', 'short', 'empty'),
      sessions: sig('Frontend sessions', 'sum(haproxy_frontend_current_sessions{%(queriesSelector)s})', 'short', 'sessions'),
      uptime: sig('Uptime', 'time() - haproxy_process_start_time_seconds{%(queriesSelector)s}', 's'),
      activeServers: sig('Active servers', 'sum by (proxy) (haproxy_backend_active_servers{%(queriesSelector)s})', 'short', '{{proxy}}'),
      backupServers: sig('Backup servers', 'sum by (proxy) (haproxy_backend_backup_servers{%(queriesSelector)s})', 'short', '{{proxy}} backup'),
      backendSessions: sig('Backend sessions', 'sum by (proxy) (haproxy_backend_current_sessions{%(queriesSelector)s})', 'short', '{{proxy}}'),
      frontendSessions: sig('Sessions per frontend', 'sum by (proxy) (haproxy_frontend_current_sessions{%(queriesSelector)s})', 'short', '{{proxy}}'),
      bytesIn: sig('Bytes in', 'sum by (proxy) (rate(haproxy_frontend_bytes_in_total{%(queriesSelector)s}[$__rate_interval]))', 'Bps', '{{proxy}} in'),
      bytesOut: sig('Bytes out', 'sum by (proxy) (rate(haproxy_frontend_bytes_out_total{%(queriesSelector)s}[$__rate_interval]))', 'Bps', '{{proxy}} out'),
    };

    pack.build(cfg, signals, [
      {
        title: 'Overview',
        width: 6,
        height: 5,
        elements: {
          a_instances: signals.instances.asStat('Instances'),
          b_empty: signals.emptyBackends.asStat('Backends without servers')
                   + panel.stat.withThresholds([{ color: 'green', value: null }, { color: 'red', value: 1 }]),
          c_sessions: signals.sessions.asStat('Frontend sessions'),
          d_uptime: signals.uptime.asStat('Uptime'),
        },
      },
      {
        title: 'Backends',
        width: 12,
        height: 7,
        elements: {
          a_servers: signals.activeServers.asTimeSeries('Servers per backend')
                     + panel.withTargetsMixin([signals.backupServers.asTarget()]),
          b_sessions: signals.backendSessions.asTimeSeries('Sessions per backend'),
        },
      },
      {
        title: 'Frontends',
        width: 12,
        height: 7,
        elements: {
          a_sessions: signals.frontendSessions.asTimeSeries('Sessions per frontend'),
          b_bytes: signals.bytesIn.asTimeSeries('Traffic per frontend')
                   + panel.withTargetsMixin([signals.bytesOut.asTarget()]),
        },
      },
    ], [
      alert.rule.group('haproxy', [
        alert.rule.new(
          'HaproxyDown',
          (import 'libs/common-lib/alert/rule.libsonnet').targetDown('haproxy_process_start_time_seconds', cfg.ruleSelector),
          '2m',
          'critical',
          {},
          { summary: 'HAProxy {{ $labels.instance }} is not scraped.', description: 'The HAProxy exporter {{ $labels.instance }} is down: the load balancer is down or unreachable, and its backend alerts are blind.' }
        ),
        // usable servers: active + backup (a backup server takes over while the active ones are in maintenance)
        alert.rule.new(
          'HaproxyBackendNoServers',
          '(sum by (cluster, instance, proxy) (haproxy_backend_active_servers{' + be + '}) + sum by (cluster, instance, proxy) (haproxy_backend_backup_servers{' + be + '})) == 0',
          '2m',
          'critical',
          {},
          { summary: 'An HAProxy backend has no servers.', description: 'Backend {{ $labels.proxy }} on {{ $labels.instance }} has no active or backup server left: every request to it fails.' }
        ),
      ]),
    ]),
}
