// A board on the Sentry datasource (grafana-sentry-datasource), built from the
// core API: a Sentry datasource variable, project and environment variables
// read from Sentry, an error-count time series and the unresolved issues.
// The full board, with events, performance, release health and usage, is
// g.libs.sentry.new({}).grafana.dashboard.
local g = import 'g.libsonnet';
local s = g.query.sentry;

local ds = '${sentry_datasource}';
// every query reads the board's project and environment selection
local scope = s.withProjectIds(['$project']) + s.withEnvironments(['$environment']);
local all = { spec+: { current: { text: 'All', value: '$__all' } } };

local errors =
  g.panel.timeSeries.new('Errors by project')
  + g.panel.timeSeries.withTargets([
    s.eventsStats(ds, 'event.type:error', ['count()'], ['project'])
    + scope
    + s.withEventsStatsSort('-count()')
    + s.withEventsStatsLimit(5),
  ])
  + g.panel.timeSeries.standardOptions.withUnit('short');

local issues =
  g.panel.table.new('Unresolved issues')
  + g.panel.table.withTargets([
    s.issues(ds, 'is:unresolved')
    + scope
    + s.withIssuesSort('freq')
    + s.withIssuesLimit(25),
  ]);

local crashFree =
  g.panel.stat.new('Crash-free sessions')
  + g.panel.stat.withTargets([s.metrics(ds, 'session.crash_free_rate') + scope])
  + g.panel.stat.standardOptions.withUnit('percentunit');

local board =
  g.dashboard.new('Sentry example')
  + g.dashboard.withUid('sentry-example')
  + g.dashboard.withTags(['example', 'sentry'])
  + g.dashboard.withVariables([
    g.variable.datasource.new('sentry_datasource', s.pluginId)
    + g.variable.datasource.withLabel('Sentry'),
    g.variable.query.new('project')
    + g.variable.query.withLabel('Project')
    + g.variable.query.withSentryProjects()
    + g.variable.query.withMulti()
    + g.variable.query.withIncludeAll()
    + all,
    g.variable.query.new('environment')
    + g.variable.query.withLabel('Environment')
    // every project's environments (a multi-value $project can't narrow them)
    + g.variable.query.withSentryEnvironments()
    + g.variable.query.withMulti()
    + g.variable.query.withIncludeAll()
    + all,
  ])
  + g.dashboard.withElements(
    g.element.panel('errors', errors)
    + g.element.panel('crashFree', crashFree)
    + g.element.panel('issues', issues)
  )
  + g.dashboard.withLayout(
    g.layout.grid.new()
    + g.layout.grid.withItems([
      g.layout.grid.item('errors', 0, 0, 18, 8),
      g.layout.grid.item('crashFree', 18, 0, 6, 8),
      g.layout.grid.item('issues', 0, 8, 24, 10),
    ])
  );

board.toResource()
