// sentry-lib — the Sentry board: errors, issues, events, then performance,
// release health and usage (each of those three can be turned off).
local dashboard = (import 'gen/observ-viz-v2beta1/dashboard.libsonnet') + (import 'custom/dashboard.libsonnet');
local element = import 'custom/element.libsonnet';
local layout = import 'custom/layout.libsonnet';
// the variable veneer without g.libsonnet (which imports every library, this one too)
local variable =
  local gv = import 'gen/observ-viz-v2beta1/variable/main.libsonnet';
  local cv = import 'custom/variable.libsonnet';
  { datasource: gv.datasource + cv.datasource, query: gv.query + cv.query };
local query = import 'custom/query.libsonnet';

function(cfg, panels)
  local reads(name) = std.length([v for v in cfg.projectIds + cfg.environments if v == '$' + name || v == '${' + name + '}']) > 0;
  local all = { spec+: { current: { text: 'All', value: '$__all' } } };
  local row(title, items) = layout.rows.row(title, layout.grid.new() + layout.grid.withItems(items));
  local rows =
    [
      row('Errors', [layout.grid.item('errors', 0, 0, 8, 8), layout.grid.item('errorsByGroup', 8, 0, 16, 8)]),
      row('Issues', [layout.grid.item('issues', 0, 0, 24, 10)]),
      row('Events', [layout.grid.item('latestErrors', 0, 0, 24, 10)]),
    ]
    + (if cfg.performance then [row('Performance', [layout.grid.item('transactionDuration', 0, 0, 24, 8), layout.grid.item('transactions', 0, 8, 24, 10)])] else [])
    + (if cfg.releaseHealth then [row('Release health', [layout.grid.item('crashFree', 0, 0, 12, 8), layout.grid.item('sessions', 12, 0, 12, 8)])] else [])
    + (if cfg.usage then [row('Usage', [layout.grid.item('usage', 0, 0, 24, 8)])] else []);
  local shown = std.set(std.flattenArrays([[i.spec.element.name for i in r.spec.layout.spec.items] for r in rows]));
  local elements = std.foldl(function(acc, k) acc + (if std.count(shown, k) > 0 then element.panel(k, panels[k]) else {}), std.objectFields(panels), {});

  dashboard.new(cfg.dashboardTitle)
  + dashboard.withUid(cfg.uid)
  + dashboard.withTags(cfg.dashboardTags)
  + dashboard.withDescription('Application errors, issues, performance and release health from Sentry.')
  + (if std.length(cfg.folderPath) > 0 then dashboard.withFolderPath(cfg.folderPath) else {})
  + dashboard.withVariables(
    [variable.datasource.new('sentry_datasource', query.sentry.pluginId) + variable.datasource.withLabel('Sentry')]
    + (if reads('project') then [
         variable.query.new('project') + variable.query.withLabel('Project')
         + variable.query.withSentryProjects()
         + variable.query.withRefresh('onDashboardLoad')
         + variable.query.withMulti() + variable.query.withIncludeAll() + all,
       ] else [])
    + (if reads('environment') then [
         variable.query.new('environment') + variable.query.withLabel('Environment')
         // every project's environments, or the fixed projects': the plugin cannot
         // narrow them by a multi-value $project (see withSentryEnvironments)
         + variable.query.withSentryEnvironments([p for p in cfg.projectIds if std.length(std.findSubstr('$', p)) == 0])
         + variable.query.withRefresh('onDashboardLoad')
         + variable.query.withMulti() + variable.query.withIncludeAll() + all,
       ] else [])
  )
  + dashboard.withElements(elements)
  + dashboard.withLayout(layout.rows.new() + layout.rows.withRows(rows))
