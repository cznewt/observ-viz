// sentry-lib config.
{
  uid: 'observ-viz-sentry',
  dashboardTitle: 'Sentry',
  dashboardTags: ['sentry'],
  // the Sentry datasource (grafana-sentry-datasource), a board variable
  datasource: '${sentry_datasource}',
  // which projects and environments every query reads. '$project' and
  // '$environment' are board variables, declared only while a query reads them;
  // fixed values (project ids, environment names) or [] (every project /
  // environment) drop the variable.
  projectIds: ['$project'],
  environments: ['$environment'],
  // the issues table
  issuesQuery: 'is:unresolved',
  issuesLimit: 50,
  // event searches (Sentry search syntax)
  errorsQuery: 'event.type:error',
  transactionsQuery: 'event.type:transaction',
  // the column the error series are split by, and how many series to keep
  errorsGroupBy: 'project',
  topN: 10,
  // rows that need more than errors: Performance needs transactions, Release
  // health needs sessions, Usage needs the token to read the organization's stats
  performance: true,
  releaseHealth: true,
  usage: true,
  // optional Grafana folder chain, root first (see libs/common-lib/folders.libsonnet)
  folderPath: [],
}
