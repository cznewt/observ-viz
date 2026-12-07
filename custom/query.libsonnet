// observ-viz query veneer (hand-written, self-contained).
// Assembles the full g.query namespace: generic base(dsKind, spec), shared
// setters, and typed per-datasource namespaces merging generated spec setters
// (gen/query/*) with a new() constructor.
// v2beta1: the datasource lives inside the DataQuery as { name: <uid> }.
local qbase = import 'custom/queryBase.libsonnet';
local gq = import 'gen/observ-viz-v2beta1/query/main.libsonnet';

local withDs(uid) = { spec+: { query+: { datasource: { name: uid } } } };

local shared = {
  withRefId(value): { spec+: { refId: value } },
  withHidden(value=true): { spec+: { hidden: value } },
  // datasource by uid (a concrete uid or a '${var}' template reference).
  withDatasource(uid): { spec+: { query+: { datasource: { name: uid } } } },
  withDatasourceFromVariable(name): { spec+: { query+: { datasource: { name: '${' + name + '}' } } } },
};

shared {
  // generic escape hatch: works for ANY datasource by name.
  base(dsKind, spec): qbase(dsKind, spec),

  prometheus: gq.prometheus + shared + { new(datasource, expr): qbase('prometheus', { expr: expr }) + withDs(datasource) },
  loki: gq.loki + shared + { new(datasource, expr): qbase('loki', { expr: expr }) + withDs(datasource) },

  // Sentry (grafana-sentry-datasource). new(ds, queryType) plus one constructor
  // per query type; every other field through the generated setters. projectIds
  // and environments start empty, which the plugin reads as every project /
  // environment: give a board's variables with withProjectIds(['$project']).
  sentry: gq.sentry + shared + {
    local scoped(ds, type) = qbase('grafana-sentry-datasource', { queryType: type, projectIds: [], environments: [] }) + withDs(ds),
    pluginId:: 'grafana-sentry-datasource',
    new(datasource, queryType='issues'): scoped(datasource, queryType),
    // the issues list, e.g. issues(ds, 'is:unresolved') + withIssuesSort('freq')
    issues(datasource, query='is:unresolved'): scoped(datasource, 'issues') + gq.sentry.withIssuesQuery(query),
    // event rows (Discover): fields are the columns, the sort must be one of them
    events(datasource, query='', fields=['title', 'project', 'count()', 'last_seen()']):
      scoped(datasource, 'events') + gq.sentry.withEventsQuery(query) + gq.sentry.withEventsFields(fields),
    spans(datasource, query='', fields=['span.op', 'span.description', 'count()', 'avg(span.duration)']):
      scoped(datasource, 'spans') + gq.sentry.withEventsQuery(query) + gq.sentry.withEventsFields(fields),
    // time series of aggregates, optionally one series per group (top N)
    eventsStats(datasource, query='', yAxis=['count()'], groups=[]):
      scoped(datasource, 'eventsStats') + gq.sentry.withEventsStatsQuery(query)
      + gq.sentry.withEventsStatsYAxis(yAxis) + gq.sentry.withEventsStatsGroups(groups),
    spansStats(datasource, query='', yAxis=['count()'], groups=[]):
      scoped(datasource, 'spansStats') + gq.sentry.withEventsStatsQuery(query)
      + gq.sentry.withEventsStatsYAxis(yAxis) + gq.sentry.withEventsStatsGroups(groups),
    // release health (sessions), e.g. metrics(ds, 'session.crash_free_rate')
    metrics(datasource, field='session.crash_free_rate', query=''):
      scoped(datasource, 'metrics') + gq.sentry.withMetricsField(field) + gq.sentry.withMetricsQuery(query),
    // the organization's usage: accepted / filtered / dropped events per outcome.
    // statsV2 takes no environments.
    statsV2(datasource, categories=['error'], fields=['sum(quantity)'], groupBy=['outcome'], interval='1h'):
      qbase('grafana-sentry-datasource', { queryType: 'statsV2', projectIds: [], statsOutcome: [], statsReason: [] })
      + withDs(datasource)
      + gq.sentry.withStatsCategory(categories) + gq.sentry.withStatsFields(fields)
      + gq.sentry.withStatsGroupBy(groupBy) + gq.sentry.withStatsInterval(interval),
  },
}
