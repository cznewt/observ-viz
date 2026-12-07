// sentry-lib — Sentry query builders (g.query.sentry).
local query = import 'custom/query.libsonnet';
local s = query.sentry;

function(cfg) {
  local scope = s.withProjectIds(cfg.projectIds) + s.withEnvironments(cfg.environments),

  // unresolved issues, most frequent first
  issues:
    s.issues(cfg.datasource, cfg.issuesQuery) + scope
    + s.withIssuesSort('freq') + s.withIssuesLimit(cfg.issuesLimit),

  // error count over time, in total and for the top groups
  errors: s.eventsStats(cfg.datasource, cfg.errorsQuery, ['count()']) + scope,
  errorsByGroup:
    s.eventsStats(cfg.datasource, cfg.errorsQuery, ['count()'], [cfg.errorsGroupBy]) + scope
    + s.withEventsStatsSort('-count()') + s.withEventsStatsLimit(cfg.topN),

  // the latest errors, one row per issue title
  latestErrors:
    s.events(cfg.datasource, cfg.errorsQuery, ['title', 'project', 'level', 'count()', 'last_seen()']) + scope
    + s.withEventsSort('last_seen()') + s.withEventsSortDirection('desc') + s.withEventsLimit(cfg.issuesLimit),

  // transaction latency over time, and the busiest transactions
  transactionDuration:
    s.eventsStats(cfg.datasource, cfg.transactionsQuery, ['p50(transaction.duration)', 'p95(transaction.duration)']) + scope,
  transactions:
    s.events(cfg.datasource, cfg.transactionsQuery, ['transaction', 'project', 'count()', 'p95(transaction.duration)', 'failure_rate()']) + scope
    + s.withEventsSort('count()') + s.withEventsSortDirection('desc') + s.withEventsLimit(cfg.issuesLimit),

  // release health from sessions
  crashFree: s.metrics(cfg.datasource, 'session.crash_free_rate') + scope,
  sessions: s.metrics(cfg.datasource, 'session.all') + scope + s.withMetricsGroupBy('session.status'),

  // the organization's usage: events accepted and dropped, by outcome and category
  // (statsV2 has no environments)
  usage:
    s.statsV2(cfg.datasource, ['error', 'transaction'], ['sum(quantity)'], ['outcome', 'category'])
    + s.withProjectIds(cfg.projectIds),
}
