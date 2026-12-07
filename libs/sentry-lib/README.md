# sentry-lib

A **Sentry** board and its panels, on the Grafana Sentry datasource
([`grafana-sentry-datasource`](https://grafana.com/grafana/plugins/grafana-sentry-datasource/)):
errors, unresolved issues, the latest errors, transaction performance, release
health and the organization's usage.

```jsonnet
local s = g.libs.sentry.new({ errorsGroupBy: 'release' });

s.grafana.dashboard            // the board
s.grafana.panels.issues        // any panel on its own: errors, errorsByGroup, issues,
                               // latestErrors, transactionDuration, transactions,
                               // crashFree, sessions, usage
s.queries.errors               // the Sentry queries behind them
s.asMonitoringMixin()
```

- **Variables**: `sentry_datasource` (the Sentry datasource), `project` and
  `environment`, both read from Sentry and multi-select with All. A board whose
  config gives fixed `projectIds` / `environments` drops the variable.
  `environment` lists the environments of every project (or of the fixed
  projects): the plugin cannot narrow it by a multi-value `$project`.
- **Rows**: Errors (count over time, and split by `errorsGroupBy`), Issues,
  Events, then Performance (transactions), Release health (sessions) and Usage
  (accepted and dropped events), each of the last three behind a switch.

`config`: `{ uid, dashboardTitle, dashboardTags, datasource, projectIds,
environments, issuesQuery, issuesLimit, errorsQuery, transactionsQuery,
errorsGroupBy, topN, performance, releaseHealth, usage, folderPath }`.

The datasource needs a Sentry auth token with read access to the organization's
projects, events and issues; the Usage row also reads the organization's stats.
"All" environments sends every environment name the variable found, so events
recorded without an environment do not count.

The queries come from `g.query.sentry` (see docs/api.md); `tests/test_sentry.py`
checks them against the plugin's query model.
