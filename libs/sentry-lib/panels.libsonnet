// sentry-lib — panels over the Sentry queries.
local panel = import 'custom/panel.libsonnet';

local bars(p) =
  p
  + panel.timeSeries.custom.withDrawStyle('bars')
  + panel.timeSeries.custom.withFillOpacity(60)
  + panel.timeSeries.custom.stacking.withMode('normal')
  + panel.timeSeries.standardOptions.withMin(0);

function(cfg, queries) {
  errors:
    bars(panel.timeSeries.new('Errors'))
    + panel.timeSeries.withDescription('Error events over time (' + cfg.errorsQuery + ').')
    + panel.timeSeries.withTargets([queries.errors])
    + panel.timeSeries.standardOptions.withUnit('short'),

  errorsByGroup:
    bars(panel.timeSeries.new('Errors by ' + cfg.errorsGroupBy))
    + panel.timeSeries.withDescription('The ' + cfg.topN + ' ' + cfg.errorsGroupBy + ' values with the most error events.')
    + panel.timeSeries.withTargets([queries.errorsByGroup])
    + panel.timeSeries.standardOptions.withUnit('short'),

  issues:
    panel.table.new('Unresolved issues')
    + panel.table.withDescription('Issues matching "' + cfg.issuesQuery + '", most frequent first.')
    + panel.table.withTargets([queries.issues]),

  latestErrors:
    panel.table.new('Latest errors')
    + panel.table.withDescription('Error events grouped by title, most recent first.')
    + panel.table.withTargets([queries.latestErrors]),

  transactionDuration:
    panel.timeSeries.new('Transaction duration')
    + panel.timeSeries.withDescription('p50 and p95 transaction duration.')
    + panel.timeSeries.withTargets([queries.transactionDuration])
    + panel.timeSeries.standardOptions.withUnit('ms'),

  transactions:
    panel.table.new('Transactions')
    + panel.table.withDescription('The busiest transactions with their p95 duration and failure rate.')
    + panel.table.withTargets([queries.transactions]),

  crashFree:
    panel.timeSeries.new('Crash-free sessions')
    + panel.timeSeries.withDescription('Share of sessions that did not crash (release health).')
    + panel.timeSeries.withTargets([queries.crashFree])
    + panel.timeSeries.standardOptions.withUnit('percentunit')
    + panel.timeSeries.standardOptions.withMax(1),

  sessions:
    bars(panel.timeSeries.new('Sessions by status'))
    + panel.timeSeries.withDescription('Sessions by how they ended: healthy, errored, abnormal, crashed.')
    + panel.timeSeries.withTargets([queries.sessions])
    + panel.timeSeries.standardOptions.withUnit('short'),

  usage:
    bars(panel.timeSeries.new('Events by outcome'))
    + panel.timeSeries.withDescription('Error and transaction events the organization accepted, filtered or dropped.')
    + panel.timeSeries.withTargets([queries.usage])
    + panel.timeSeries.standardOptions.withUnit('short'),
}
