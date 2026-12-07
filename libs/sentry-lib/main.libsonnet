// sentry-lib.
// A Sentry board and its panels, on the Grafana Sentry datasource
// (grafana-sentry-datasource): errors, issues, events, transaction
// performance, release health and the organization's usage.
//   g.libs.sentry.new({ projectIds: ['$project'], errorsGroupBy: 'release' }).grafana.dashboard
local defaults = import 'libs/sentry-lib/config.libsonnet';
local dashboardsFn = import 'libs/sentry-lib/dashboards.libsonnet';
local panelsFn = import 'libs/sentry-lib/panels.libsonnet';
local queriesFn = import 'libs/sentry-lib/queries.libsonnet';

{
  withConfigMixin(config):: { config+: config },

  new(config={}):
    local cfg = defaults + config;
    local queries = queriesFn(cfg);
    local panels = panelsFn(cfg, queries);
    local board = dashboardsFn(cfg, panels);
    {
      config: cfg,
      queries: queries,
      grafana: {
        panels: panels,
        dashboard: board,
        dashboards: { [cfg.uid + '.json']: board },
      },
      prometheus: { alerts: [], rules: [] },
      asMonitoringMixin():: {
        grafanaDashboards+:: { [cfg.uid + '.json']: board.toSpec() },
      },
    },
}
