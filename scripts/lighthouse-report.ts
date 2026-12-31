import { mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { createBadges, createSummaryTable, findFailures, pickMedianReport, readReport } from './lighthouse.ts'
import { addToSummary, requireEnvironment, requireInteger } from './runtime.ts'

const reportDirectory = requireEnvironment('REPORT_DIRECTORY')
const badgeDirectory = requireEnvironment('BADGE_DIRECTORY')

const reports = readdirSync(reportDirectory)
  .filter((name) => /^lhr-.*\.json$/.test(name))
  .map((name): unknown => JSON.parse(readFileSync(join(reportDirectory, name), 'utf8')))
if (reports.length === 0) throw new Error(`No Lighthouse report in ${reportDirectory}`)

const summary = readReport(pickMedianReport(reports))
const table = createSummaryTable(requireEnvironment('TARGET_URL'), summary)
process.stdout.write(`${table}\n`)
addToSummary(table)

mkdirSync(badgeDirectory, { recursive: true })
Object.entries(createBadges(summary)).forEach(([name, badge]) =>
  writeFileSync(join(badgeDirectory, name), JSON.stringify(badge, null, 2))
)

const failures = findFailures(summary, {
  performance: requireInteger('MINIMUM_PERFORMANCE'),
  accessibility: requireInteger('MINIMUM_ACCESSIBILITY'),
  'best-practices': requireInteger('MINIMUM_BEST_PRACTICES'),
  seo: requireInteger('MINIMUM_SEO')
})
failures.forEach((failure) => process.stdout.write(`::error::Lighthouse: ${failure}\n`))
process.exitCode = failures.length > 0 ? 1 : 0
