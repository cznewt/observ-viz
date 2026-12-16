// observ-viz CloudStack pack (hand-written): Apache CloudStack clouds, from the
// Prometheus exporter built into the management server (global settings
// prometheus.exporter.enable, then a management server restart;
// prometheus.exporter.port, 9595; prometheus.exporter.allowed.ips, the
// scrapers' addresses - exact addresses, no CIDR - else it answers 403).
//
// What the exporter serves:
//   - every scrape reads the CloudStack database and recalculates capacity,
//     zone by zone: scrape it every minute, not every 15 s;
//   - every management server serves the same figures, so the queries take
//     the max across them, never the sum;
//   - most series carry `zone` and a `filter` label naming the figure: a state
//     (hosts online / offline / total, VMs running / stopped / ..., volumes
//     ready / destroy / total) or a capacity figure (used / allocated /
//     unallocated / total);
//   - hosts are the hypervisor hosts. online = Up and not in maintenance,
//     offline = disconnected, down or in maintenance; the rest of total is in
//     between (alert, connecting, ...). A host in maintenance reports 0 for
//     its capacity, so the ratios leave it out;
//   - VMs are every VM, system VMs and virtual routers included; by size,
//     only user VMs;
//   - per-host CPU is in MHz, memory in MiB, storage pools in GiB (`type`
//     primary or secondary). A cluster's overprovisioning factor is a label,
//     not a number, so a host's allocation "of its capacity" passes 100 % on
//     an overprovisioned cluster; primary storage alone also reports what is
//     still unallocated, which gives its allocation against the
//     overprovisioned capacity. A pool or store CloudStack has no statistics
//     for reports 0, and the ratios leave it out;
//   - the domain series carry no zone: they are the whole cloud's. A domain
//     is a path (/ for ROOT, /tenant/), its count includes its subdomains;
//     only the domains right under ROOT report limits (-1 = unlimited).
//     Memory is in MiB, storage in bytes.
//
// Metric and label names come from the exporter's source (CloudStack 4.23.0.0,
// plugins/integrations/prometheus/.../PrometheusExporterImpl.java), checked
// against a CloudStack 4.23.0.0 simulator.
// Usage:
//   g.libs.system.cloudstack.new({ ruleSelector: 'job="cloudstack"' }).grafana.dashboard
local panel = import 'custom/panel.libsonnet';
local alert = import 'libs/common-lib/alert/main.libsonnet';
local rule = import 'libs/common-lib/alert/rule.libsonnet';
local pack = import 'libs/common-lib/pack.libsonnet';
local signal = import 'libs/common-lib/signal/main.libsonnet';

{
  new(config={}):
    local cfg = {
      uid: 'observ-viz-cloudstack',
      dashboardTitle: 'CloudStack',
      // Platform / Infrastructure / Compute
      folderPath: (import 'libs/common-lib/folders.libsonnet').compute,
      dashboardTags: ['cloudstack', 'iaas', 'virtualization', 'hosts', 'app-level'],
      links: [
        { title: 'Environment', type: 'dashboards', icon: 'dashboard', url: '', keepTime: true, targetBlank: false, asDropdown: true, includeVars: false, tooltip: 'Environment-level boards', tags: ['env-level'] },
        { title: 'Cluster', type: 'dashboards', icon: 'dashboard', url: '', keepTime: true, targetBlank: false, asDropdown: true, includeVars: true, tooltip: 'Boards for this cluster', tags: ['cluster-level'] },
      ],
      references: [
        { title: 'CloudStack metrics', url: 'https://docs.cloudstack.apache.org/en/4.23.0.0/installguide/optional_installation.html#health-checks-and-monitoring-optional', description: 'Turning the exporter on in the management server, and scraping it' },
        { title: 'The exporter', url: 'https://github.com/apache/cloudstack/blob/4.23.0.0/plugins/integrations/prometheus/src/main/java/org/apache/cloudstack/metrics/PrometheusExporterImpl.java', description: 'Every series this board reads, with its labels' },
      ],
      docTabs: true,
      tabbed: true,
      description: 'Apache CloudStack clouds, from the exporter built into the management server: hypervisor hosts with their CPU, memory, VMs and certificates, primary and secondary storage, public and private addresses and guest VLANs, VMs and volumes by state, accounts and domain limits, per zone.',
      datasource: '${datasource}',
      // the zone's series; the domain series have no zone label
      selector: 'job=~"$job", cluster=~"$cluster", zone=~"$zone"',
      domainSelector: 'job=~"$job", cluster=~"$cluster"',
      varMetric: 'cloudstack_hosts_total',
      varLabels: ['cluster', 'zone'],
      // the Overview table: one row per zone
      rowLabels: ['zone'],
      overviewInstancesTitle: 'Zones',
      overviewSignals: ['hostsUp', 'hostsTotal', 'vmsRunning', 'primaryUsed', 'publicIpsAllocated'],
      // management servers are hosts, not pods
      overviewPods: false,
      ruleSelector: '',
      // the alert thresholds, CloudStack's own defaults where it has one:
      // pool.storage.capacity.disablethreshold - above it CloudStack places
      // no new volume on the pool
      storageUsedWarning: 0.85,
      storageUsedCritical: 0.95,
      // pool.storage.allocated.capacity.disablethreshold, the same for allocation
      storageAllocatedWarning: 0.85,
      // secondary.storage.capacity.threshold
      secondaryUsedWarning: 0.90,
      // public IP addresses and guest VLANs allocated, of the zone's ranges
      addressesWarning: 0.90,
      // CloudStack renews a host certificate from ca.framework.cert.expiry.alert.period
      // (15 days) before it expires; one that gets closer was not renewed
      certExpiryDays: 14,
    } + config;

    local sig(name, expr, unit, legend='{{zone}}') =
      signal.new(name, 'prometheus', cfg.datasource, expr, unit).filteringSelector(cfg.selector).withLegendFormat(legend);
    local dsig(name, expr, unit, legend='{{domain}} {{type}}') =
      signal.new(name, 'prometheus', cfg.datasource, expr, unit).filteringSelector(cfg.domainSelector).withLegendFormat(legend);
    // a figure, the same on every management server: the max across them
    local fig(metric, matchers, by) =
      'max by (' + by + ') (' + metric + '{' + (if matchers != '' then matchers + ', ' else '') + '%(queriesSelector)s})';
    // a host's figure; the zone's own allocated series has no hostname
    local host(metric, filter) = fig(metric, 'filter="' + filter + '", hostname!=""', 'zone, hostname');
    local ofHost(metric, part) = host(metric, part) + ' / (' + host(metric, 'total') + ' > 0)';
    // the zone's allocation, of its hosts' capacity
    local ofZone(metric) =
      fig(metric, 'filter="allocated", hostname=""', 'zone') + ' / (sum by (zone) (' + host(metric, 'total') + ') > 0)';
    local pool(type, filter) = fig('cloudstack_storage_pool_gibs_total', 'type="' + type + '", filter="' + filter + '"', 'zone, name');
    local ofPool(type, part) = pool(type, part) + ' / (' + pool(type, 'total') + ' > 0)';
    // a zone's address range: allocated, of total
    local ofRange(metric) = fig(metric, 'filter="allocated"', 'zone') + ' / (' + fig(metric, 'filter="total"', 'zone') + ' > 0)';
    local gib = ' * 1073741824';

    local signals = {
      // --- Overview, and the Zones table (one row per zone) --------------------
      hostsUp: sig('Hosts up', 'sum(' + fig('cloudstack_hosts_total', 'filter="online"', 'zone') + ')', 'short', 'up'),
      hostsTotal: sig('Hosts', 'sum(' + fig('cloudstack_hosts_total', 'filter="total"', 'zone') + ')', 'short', 'hosts'),
      hostsNotUp: sig('Hosts not online', 'sum(' + fig('cloudstack_hosts_total', 'filter="total"', 'zone') + ') - sum(' + fig('cloudstack_hosts_total', 'filter="online"', 'zone') + ')', 'short', 'not online'),
      vmsRunning: sig('VMs running', 'sum(' + fig('cloudstack_vms_total', 'filter="running"', 'zone') + ')', 'short', 'running'),
      vmsError: sig('VMs in error', 'sum(' + fig('cloudstack_vms_total', 'filter="error"', 'zone') + ')', 'short', 'error'),
      primaryUsed: sig('Primary storage used', 'sum(' + pool('primary', 'used') + ') / (sum(' + pool('primary', 'total') + ') > 0)', 'percentunit', 'used'),
      secondaryUsed: sig('Secondary storage used', 'sum(' + pool('secondary', 'used') + ') / (sum(' + pool('secondary', 'total') + ') > 0)', 'percentunit', 'used'),
      publicIpsAllocated: sig('Public IPs allocated', 'sum(' + fig('cloudstack_public_ips_total', 'filter="allocated"', 'zone') + ') / (sum(' + fig('cloudstack_public_ips_total', 'filter="total"', 'zone') + ') > 0)', 'percentunit', 'allocated'),
      certSoonest: sig('Next host certificate expiry', 'min(cloudstack_host_cert_expiry_timestamp{%(queriesSelector)s}) - time()', 's', 'expires in'),

      // --- Hosts ---------------------------------------------------------------
      hostStates: sig('Hosts by state', fig('cloudstack_hosts_total', '', 'zone, filter'), 'short', '{{zone}} {{filter}}'),
      hostCpuUsed: sig('CPU used', ofHost('cloudstack_host_cpu_usage_mhz_total', 'used'), 'percentunit', '{{hostname}}'),
      hostCpuAllocated: sig('CPU allocated', ofHost('cloudstack_host_cpu_usage_mhz_total', 'allocated'), 'percentunit', '{{hostname}}'),
      hostMemUsed: sig('Memory used', ofHost('cloudstack_host_memory_usage_mibs_total', 'used'), 'percentunit', '{{hostname}}'),
      hostMemAllocated: sig('Memory allocated', ofHost('cloudstack_host_memory_usage_mibs_total', 'allocated'), 'percentunit', '{{hostname}}'),
      hostCores: sig('VM cores', ofHost('cloudstack_host_vms_cores_total', 'used'), 'percentunit', '{{hostname}}'),
      hostVms: sig('VMs', fig('cloudstack_host_vms_total', '', 'zone, hostname'), 'short', '{{hostname}}'),
      zoneCpuAllocated: sig('Zone CPU allocated', ofZone('cloudstack_host_cpu_usage_mhz_total'), 'percentunit', '{{zone}} CPU'),
      zoneMemAllocated: sig('Zone memory allocated', ofZone('cloudstack_host_memory_usage_mibs_total'), 'percentunit', '{{zone}} memory'),
      zoneCoresAllocated: sig('Zone cores allocated', ofZone('cloudstack_host_vms_cores_total'), 'percentunit', '{{zone}} cores'),
      hostCertExpiry: sig('Certificate expires in', 'min by (zone, hostname) (cloudstack_host_cert_expiry_timestamp{%(queriesSelector)s}) - time()', 's', '{{hostname}}'),
      // the host's agent sent no statistics (hostStats) or CloudStack has no
      // capacity record for it (cpuCapacity, memCapacity, coreCapacity)
      hostMissing: sig('Missing data', 'count by (zone, hostname, filter) (cloudstack_host_missing_info{%(queriesSelector)s})', 'short', '{{hostname}} {{filter}}'),
      hostsByTag: sig('Hosts by host tag', fig('cloudstack_hosts_total_by_tag', '', 'zone, tags, filter'), 'short', '{{tags}} {{filter}}'),
      // dedicated to a domain (account empty) or to one of its accounts
      hostDedicated: sig('Dedicated hosts', fig('cloudstack_host_dedicated_to_account', '', 'zone, hostname, domain, account'), 'short', '{{hostname}}'),

      // --- Storage -------------------------------------------------------------
      poolUsed: sig('Primary storage used', ofPool('primary', 'used'), 'percentunit', '{{name}}'),
      poolAllocated: sig('Primary storage allocated', pool('primary', 'allocated') + ' / ((' + pool('primary', 'allocated') + ' + ' + pool('primary', 'unallocated') + ') > 0)', 'percentunit', '{{name}}'),
      poolCapacity: sig('Primary storage capacity', pool('primary', 'total') + gib, 'bytes', '{{name}}'),
      poolUsedBytes: sig('Primary storage used, bytes', pool('primary', 'used') + gib, 'bytes', '{{name}} used'),
      storeUsed: sig('Secondary storage used, by store', ofPool('secondary', 'used'), 'percentunit', '{{name}}'),
      volumes: sig('Volumes', fig('cloudstack_volumes_total', '', 'zone, filter'), 'short', '{{zone}} {{filter}}'),

      // --- Network -------------------------------------------------------------
      rangePublic: sig('Public IPs allocated, of the range', ofRange('cloudstack_public_ips_total'), 'percentunit', '{{zone}} public IPs'),
      rangePrivate: sig('Private IPs allocated, of the range', ofRange('cloudstack_private_ips_total'), 'percentunit', '{{zone}} private IPs'),
      rangeShared: sig('Shared network IPs allocated, of the range', ofRange('cloudstack_shared_network_ips_total'), 'percentunit', '{{zone}} shared network IPs'),
      rangeVlans: sig('Guest VLANs allocated, of the range', ofRange('cloudstack_vlans_total'), 'percentunit', '{{zone}} guest VLANs'),
      publicIps: sig('Public IPs', fig('cloudstack_public_ips_total', '', 'zone, filter'), 'short', '{{zone}} {{filter}}'),
      privateIps: sig('Private IPs', fig('cloudstack_private_ips_total', '', 'zone, filter'), 'short', '{{zone}} {{filter}}'),
      sharedIps: sig('Shared network IPs', fig('cloudstack_shared_network_ips_total', '', 'zone, filter'), 'short', '{{zone}} {{filter}}'),
      vlans: sig('Guest VLANs', fig('cloudstack_vlans_total', '', 'zone, filter'), 'short', '{{zone}} {{filter}}'),

      // --- Tenants -------------------------------------------------------------
      vmStates: sig('VMs by state', fig('cloudstack_vms_total', '', 'zone, filter') + ' > 0', 'short', '{{zone}} {{filter}}'),
      accounts: sig('Active accounts', fig('cloudstack_active_accounts_total', '', 'zone'), 'short', '{{zone}}'),
      // user VMs only, by their cores and memory (MiB); unit none, or Grafana shows
      // the numeric memory label 1024 as 1.02 K
      vmsBySize: sig('VMs by size', fig('cloudstack_vms_total_by_size', '', 'zone, cpu, memory'), 'none', '{{cpu}} cores, {{memory}} MiB'),
      // domains are paths (/, /tenant/); a domain's count includes its subdomains.
      // Only the domains right under ROOT report limits, -1 = unlimited
      domainUsage: dsig('Domain usage, of its limit', 'max by (domain, type) (cloudstack_domain_resource_count{%(queriesSelector)s}) / max by (domain, type) (cloudstack_domain_resource_limit{%(queriesSelector)s} > 0)', 'percentunit'),
      domainCpu: dsig('Domain CPU cores', 'max by (domain) (cloudstack_domain_resource_count{type="cpu", %(queriesSelector)s})', 'short', '{{domain}}'),
      // memory in MiB, storage in bytes
      domainMemory: dsig('Domain memory', 'max by (domain) (cloudstack_domain_resource_count{type="memory", %(queriesSelector)s}) * 1048576', 'bytes', '{{domain}}'),
      domainStorage: dsig('Domain storage', 'max by (domain, type) (cloudstack_domain_resource_count{type=~"primary_storage|secondary_storage", %(queriesSelector)s})', 'bytes'),
    };

    local zeroGood = panel.stat.withThresholds([{ color: 'green', value: null }, { color: 'red', value: 1 }]);
    local fill(warn) = panel.stat.withThresholds([{ color: 'green', value: null }, { color: 'orange', value: warn - 0.1 }, { color: 'red', value: warn }]);
    local max1 = panel.timeSeries.standardOptions.withMax(1);
    // a table of an instant query: no Time column, these columns first, in this
    // order and under these names, and the `hide` ones left out
    local columns(cols, hide=[]) = panel.withTransformations([{
      id: 'organize',
      options: {
        excludeByName: { Time: true } + { [h]: true for h in hide },
        indexByName: { [cols[i][0]]: i for i in std.range(0, std.length(cols) - 1) },
        renameByName: { [c[0]]: c[1] for c in cols },
      },
    }]);

    // the rules' selector, with the rule's own matchers first
    local rsel(matchers) =
      local parts = std.filter(function(s) s != '', [matchers, cfg.ruleSelector]);
      if std.length(parts) > 0 then '{' + std.join(', ', parts) + '}' else '';
    local by = 'cluster, job, zone';
    // a threshold as PromQL reads it (0.85, not 0.84999999999999998)
    local num(x) = std.format('%g', x);
    local rfig(metric, matchers, labels=by) = 'max by (' + labels + ') (' + metric + rsel(matchers) + ')';
    local rpool(type, filter) = rfig('cloudstack_storage_pool_gibs_total', 'type="' + type + '", filter="' + filter + '"', by + ', name');
    local rrange(metric) = rfig(metric, 'filter="allocated"') + ' / (' + rfig(metric, 'filter="total"') + ' > 0)';

    pack.build(cfg, signals, [
      {
        title: 'Overview',
        width: 3,
        height: 5,
        elements: {
          a_hostsUp: signals.hostsUp.asStat('Hosts up'),
          b_hostsNotUp: signals.hostsNotUp.asStat('Hosts not online') + zeroGood,
          c_vmsRunning: signals.vmsRunning.asStat('VMs running'),
          d_vmsError: signals.vmsError.asStat('VMs in error') + zeroGood,
          e_primaryUsed: signals.primaryUsed.asStat('Primary storage used') + fill(cfg.storageUsedWarning),
          f_secondaryUsed: signals.secondaryUsed.asStat('Secondary storage used') + fill(cfg.secondaryUsedWarning),
          g_publicIps: signals.publicIpsAllocated.asStat('Public IPs allocated') + fill(cfg.addressesWarning),
          h_cert: signals.certSoonest.asStat('Next host certificate expiry'),
        },
      },
      {
        title: 'Hosts',
        width: 12,
        height: 8,
        elements: {
          a_hostStates: signals.hostStates.asTimeSeries('Hosts by state'),
          b_hostVms: signals.hostVms.asTimeSeries('VMs per host'),
          c_cpuUsed: signals.hostCpuUsed.asTimeSeries('CPU used') + max1,
          d_memUsed: signals.hostMemUsed.asTimeSeries('Memory used') + max1,
          e_cpuAllocated: signals.hostCpuAllocated.asTimeSeries('CPU allocated to VMs, of the host (above 100 % when overprovisioned)'),
          f_memAllocated: signals.hostMemAllocated.asTimeSeries('Memory allocated to VMs, of the host (above 100 % when overprovisioned)'),
          g_cores: signals.hostCores.asTimeSeries('VM cores, of the host cores'),
          h_zone: signals.zoneCpuAllocated.asTimeSeries("Zone allocation, of its hosts' capacity")
                  + panel.withTargetsMixin([signals.zoneMemAllocated.asTarget(), signals.zoneCoresAllocated.asTarget()]),
          i_cert: signals.hostCertExpiry.asTable('Host certificates')
                  + columns([['hostname', 'Host'], ['zone', 'Zone'], ['Value', 'Expires in']]),
          j_missing: signals.hostMissing.asTable('Hosts with missing data')
                     + columns([['hostname', 'Host'], ['zone', 'Zone'], ['filter', 'Missing']], hide=['Value']),
          k_byTag: signals.hostsByTag.asTable('Hosts by host tag')
                   + columns([['tags', 'Host tag'], ['zone', 'Zone'], ['filter', 'State'], ['Value', 'Hosts']]),
          // a host dedicated to a domain has no account
          l_dedicated: signals.hostDedicated.asTable('Dedicated hosts')
                       + columns([['hostname', 'Host'], ['zone', 'Zone'], ['domain', 'Domain'], ['account', 'Account']], hide=['Value']),
        },
      },
      {
        title: 'Storage',
        width: 12,
        height: 8,
        elements: {
          a_poolUsed: signals.poolUsed.asTimeSeries('Primary storage used') + max1,
          b_poolAllocated: signals.poolAllocated.asTimeSeries('Primary storage allocated, of the overprovisioned capacity') + max1,
          c_poolBytes: signals.poolCapacity.asTimeSeries('Primary storage capacity and use')
                       + panel.withTargetsMixin([signals.poolUsedBytes.asTarget()]),
          d_storeUsed: signals.storeUsed.asTimeSeries('Secondary storage used') + max1,
          e_volumes: signals.volumes.asTimeSeries('Volumes'),
        },
      },
      {
        title: 'Network',
        width: 12,
        height: 8,
        elements: {
          a_ranges: signals.rangePublic.asTimeSeries('Allocated, of the zone ranges')
                    + panel.withTargetsMixin([signals.rangePrivate.asTarget(), signals.rangeShared.asTarget(), signals.rangeVlans.asTarget()])
                    + max1,
          b_publicIps: signals.publicIps.asTimeSeries('Public IPs'),
          c_privateIps: signals.privateIps.asTimeSeries('Private IPs'),
          d_sharedIps: signals.sharedIps.asTimeSeries('Shared network IPs'),
          e_vlans: signals.vlans.asTimeSeries('Guest VLANs'),
        },
      },
      {
        title: 'Tenants',
        width: 12,
        height: 8,
        elements: {
          a_vmStates: signals.vmStates.asTimeSeries('VMs by state'),
          b_accounts: signals.accounts.asTimeSeries('Active accounts'),
          c_bySize: signals.vmsBySize.asTable('VMs by size')
                    + columns([['zone', 'Zone'], ['cpu', 'Cores'], ['memory', 'Memory (MiB)'], ['Value', 'VMs']]),
          d_domainUsage: signals.domainUsage.asTable('Domain usage, of its limit')
                         + columns([['domain', 'Domain'], ['type', 'Resource'], ['Value', 'Used, of the limit']]),
          e_domainCpu: signals.domainCpu.asTimeSeries('Domain CPU cores'),
          f_domainMemory: signals.domainMemory.asTimeSeries('Domain memory'),
          g_domainStorage: signals.domainStorage.asTimeSeries('Domain storage'),
        },
      },
    ], [
      alert.rule.group('cloudstack', [
        alert.rule.new(
          'CloudStackExporterDown',
          rule.targetDown('cloudstack_hosts_total', cfg.ruleSelector),
          '10m',
          'warning',
          {},
          { summary: 'A CloudStack management server does not answer its metrics scrape.', description: 'The exporter of management server {{ $labels.instance }} has stopped answering: the management server is down, the exporter was turned off, or the scraper is no longer among prometheus.exporter.allowed.ips.' }
        ) + alert.rule.withRunbook(std.join('\n', [
          '### Meaning',
          '',
          'Prometheus cannot read the exporter that runs inside a CloudStack management server: the management server is down, the exporter is off, or the exporter refuses the scraper.',
          '',
          '### Impact',
          '',
          'The board and the other CloudStack alerts lose this management server; with only one, nothing watches the hosts, storage and addresses. A management server that is down also takes its API and UI with it: running VMs keep running, but nothing can be started, stopped or changed through it.',
          '',
          '### Diagnosis',
          '',
          "- From the scraper's host: `curl -s -o /dev/null -w '%{http_code}\\n' http://<management server>:9595/metrics`. A refused connection: the management server or its exporter is down. `403`: the scraper's address is not in prometheus.exporter.allowed.ips.",
          '- On the management server: `systemctl status cloudstack-management` and `/var/log/cloudstack/management/management-server.log`.',
          '- `cmk list configurations keyword=prometheus.exporter` shows the exporter settings.',
          '',
          '### Mitigation',
          '',
          '- Start the management server again: `systemctl restart cloudstack-management`.',
          '- prometheus.exporter.allowed.ips takes exact addresses, comma separated, no CIDR: list the address the scrape comes from, after any NAT.',
          '- Turning prometheus.exporter.enable on takes a management server restart.',
        ])),
        alert.rule.new(
          'CloudStackHostsNotUp',
          rfig('cloudstack_hosts_total', 'filter="total"') + ' - ' + rfig('cloudstack_hosts_total', 'filter="online"') + ' > 0',
          '15m',
          'warning',
          {},
          { summary: 'CloudStack hypervisor hosts are not online.', description: 'Hypervisor hosts not online in zone {{ $labels.zone }}: {{ $value }}. They are down, disconnected, in alert or connecting, or in maintenance - a host in planned maintenance counts too.' }
        ) + alert.rule.withRunbook(std.join('\n', [
          '### Meaning',
          '',
          'Hypervisor hosts of the zone are not online: CloudStack sees them down, disconnected, in alert or still connecting, or they are in maintenance. The exporter counts hosts per zone, so the alert says how many, not which.',
          '',
          '### Impact',
          '',
          "A host that is down takes its VMs with it: CloudStack restarts the HA-enabled ones on other hosts, the rest stay down. A disconnected host's VMs may still run, but CloudStack cannot manage them. Every host out shrinks the zone's capacity.",
          '',
          '### Diagnosis',
          '',
          '- `cmk list hosts type=Routing zoneid=<zone id> filter=name,state,resourcestate` names them (`cmk list zones name=<zone>` gives the id): state Down, Disconnected, Alert or Connecting, or resource state Maintenance, PrepareForMaintenance or ErrorInMaintenance.',
          '- On a KVM host: `systemctl status cloudstack-agent` and `/var/log/cloudstack/agent/agent.log`.',
          '',
          '### Mitigation',
          '',
          '- Planned maintenance: silence the alert for the window; `cmk cancel hostmaintenance id=<host id>` ends it.',
          '- A disconnected host whose agent runs again: `cmk reconnect host id=<host id>`.',
        ])),
        alert.rule.new(
          'CloudStackStoragePoolAlmostFull',
          rpool('primary', 'used') + ' / (' + rpool('primary', 'total') + ' > 0) > ' + num(cfg.storageUsedWarning),
          '15m',
          'warning',
          {},
          { summary: 'A CloudStack primary storage pool is almost full.', description: 'Primary storage pool {{ $labels.name }} in zone {{ $labels.zone }} is {{ $value | humanizePercentage }} full: CloudStack places no new volume on it above pool.storage.capacity.disablethreshold.' }
        ),
        alert.rule.new(
          'CloudStackStoragePoolFull',
          rpool('primary', 'used') + ' / (' + rpool('primary', 'total') + ' > 0) > ' + num(cfg.storageUsedCritical),
          '5m',
          'critical',
          {},
          { summary: 'A CloudStack primary storage pool is full.', description: 'Primary storage pool {{ $labels.name }} in zone {{ $labels.zone }} is {{ $value | humanizePercentage }} full: thin-provisioned volumes on it can no longer grow, and the VMs writing to them stop with I/O errors.' }
        ) + alert.rule.withRunbook(std.join('\n', [
          '### Meaning',
          '',
          "A primary storage pool is almost out of space on its storage. CloudStack provisions volumes thin and promises more than the pool holds (storage.overprovisioning.factor, 2 by default), so the volumes on it have grown into room it doesn't have.",
          '',
          '### Impact',
          '',
          'A volume that cannot grow fails the VM writing to it: the guest sees I/O errors, or the hypervisor pauses the VM. CloudStack already places no new volume on the pool (above pool.storage.capacity.disablethreshold, 0.85 by default).',
          '',
          '### Diagnosis',
          '',
          '- `cmk list storagepools zoneid=<zone id> filter=name,disksizetotal,disksizeused,disksizeallocated` compares the pools.',
          "- The storage itself (`df` on the NFS server, the array's console) is current; CloudStack's figure is as old as its last storage statistics.",
          '',
          '### Mitigation',
          '',
          "- Move volumes to a pool with room: `cmk migrate volume volumeid=<volume id> storageid=<pool id> livemigrate=true` for a running VM's volume.",
          '- Destroyed volumes keep their space until CloudStack expunges them: `cmk list volumes state=Destroy listall=true`, then `cmk destroy volume id=<volume id> expunge=true`.',
          '- Add capacity to the pool, or a new pool to the cluster.',
          '- Lower the overprovisioning of the pool so CloudStack stops promising more than it has: `cmk update configuration name=storage.overprovisioning.factor value=<factor> storageid=<pool id>`.',
        ])),
        alert.rule.new(
          'CloudStackStoragePoolOverallocated',
          rpool('primary', 'allocated') + ' / ((' + rpool('primary', 'allocated') + ' + ' + rpool('primary', 'unallocated') + ') > 0) > ' + num(cfg.storageAllocatedWarning),
          '15m',
          'warning',
          {},
          { summary: 'A CloudStack primary storage pool is almost fully allocated.', description: 'Volumes take {{ $value | humanizePercentage }} of what primary storage pool {{ $labels.name }} in zone {{ $labels.zone }} may hold with its overprovisioning factor: CloudStack allocates no new volume on it above pool.storage.allocated.capacity.disablethreshold.' }
        ),
        alert.rule.new(
          'CloudStackSecondaryStorageAlmostFull',
          rpool('secondary', 'used') + ' / (' + rpool('secondary', 'total') + ' > 0) > ' + num(cfg.secondaryUsedWarning),
          '15m',
          'warning',
          {},
          { summary: 'A CloudStack secondary storage is almost full.', description: 'Secondary storage {{ $labels.name }} in zone {{ $labels.zone }} is {{ $value | humanizePercentage }} full: above secondary.storage.capacity.threshold CloudStack stores no new template, ISO or snapshot on it.' }
        ),
        alert.rule.new(
          'CloudStackHostCertificateExpiring',
          'min by (' + by + ', hostname) (cloudstack_host_cert_expiry_timestamp' + rsel('') + ') - time() < ' + (cfg.certExpiryDays * 86400),
          '1h',
          'warning',
          {},
          { summary: "A CloudStack host's certificate expires soon and was not renewed.", description: 'The certificate of host {{ $labels.hostname }} in zone {{ $labels.zone }} expires in {{ $value | humanizeDuration }}, and CloudStack, which renews host certificates from ca.framework.cert.expiry.alert.period before they expire, has not renewed it. Once it has expired, the management servers refuse the host if ca.plugin.root.allow.expired.cert is false.' }
        ) + alert.rule.withRunbook(std.join('\n', [
          '### Meaning',
          '',
          "CloudStack's certificate authority issued the host a certificate for its agent's connection to the management servers. With ca.framework.cert.automatic.renewal on (the default), CloudStack renews it by itself from ca.framework.cert.expiry.alert.period (15 days) before it expires. This one is closer than that and was not renewed.",
          '',
          '### Impact',
          '',
          'None while the certificate is valid. Once it has expired, the management servers log it on every connection, and refuse the host when ca.plugin.root.allow.expired.cert is false (true by default): the host goes Disconnected and CloudStack can no longer manage its VMs.',
          '',
          '### Diagnosis',
          '',
          '- `cmk list configurations keyword=ca.framework` and `cmk list configurations keyword=ca.plugin.root` show the renewal and strictness settings.',
          "- The management server log (`/var/log/cloudstack/management/management-server.log`) has the CA background task's renewal attempts and their errors.",
          '',
          '### Mitigation',
          '',
          '- Renew it now: `cmk provision certificate hostid=<host id>` issues a new certificate and reconnects the host.',
          '- With automatic renewal off on purpose, renew every host before its certificate expires, or turn renewal on.',
        ])),
        alert.rule.new(
          'CloudStackPublicIpsRunningOut',
          rrange('cloudstack_public_ips_total') + ' > ' + num(cfg.addressesWarning),
          '15m',
          'warning',
          {},
          { summary: 'A CloudStack zone is running out of public IP addresses.', description: '{{ $value | humanizePercentage }} of the public IP addresses of zone {{ $labels.zone }} are allocated: new isolated networks and VPCs need one for their source NAT.' }
        ),
        alert.rule.new(
          'CloudStackGuestVlansRunningOut',
          rrange('cloudstack_vlans_total') + ' > ' + num(cfg.addressesWarning),
          '15m',
          'warning',
          {},
          { summary: 'A CloudStack zone is running out of guest VLANs.', description: '{{ $value | humanizePercentage }} of the guest VLANs of zone {{ $labels.zone }} are allocated: a new isolated network needs one when it starts.' }
        ),
      ]),
    ]),
}
