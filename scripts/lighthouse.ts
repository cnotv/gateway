import type { Badge, LighthouseMinimums, LighthouseSummary } from './types.ts'
import { toNumber, toRecord, toText } from './runtime.ts'

const CATEGORIES = ['performance', 'accessibility', 'best-practices', 'seo']

const METRICS: Record<string, { audit: string; good: number; poor: number }> = {
  lcp: { audit: 'largest-contentful-paint', good: 2500, poor: 4000 },
  cls: { audit: 'cumulative-layout-shift', good: 0.1, poor: 0.25 },
  tbt: { audit: 'total-blocking-time', good: 200, poor: 600 }
}

const COLORS = { good: '4c1', average: 'fe7d37', poor: 'e05d44' }

const readable = (key: string): string => key.replace(/-/g, ' ')

export const readReport = (report: unknown): LighthouseSummary => {
  const { categories, audits } = toRecord(report)
  const scores = CATEGORIES.map((key) => [key, toNumber(toRecord(toRecord(categories)[key]).score)] as const)
    .filter(([, score]) => !Number.isNaN(score))
    .map(([key, score]) => [key, Math.round(score * 100)] as const)
  const metrics = Object.entries(METRICS)
    .map(([key, { audit }]) => [key, toRecord(toRecord(audits)[audit])] as const)
    .filter(([, audit]) => !Number.isNaN(toNumber(audit.numericValue)))
    .map(([key, audit]) => [key, { displayValue: toText(audit.displayValue), value: toNumber(audit.numericValue) }] as const)
  return { scores: Object.fromEntries(scores), metrics: Object.fromEntries(metrics) }
}

/** The run in the middle by performance: one slow or lucky run then decides nothing. */
export const pickMedianReport = (reports: unknown[]): unknown => {
  const performance = (report: unknown): number => readReport(report).scores.performance ?? 0
  return reports.toSorted((left, right) => performance(left) - performance(right))[Math.floor((reports.length - 1) / 2)]
}

export const findFailures = (summary: LighthouseSummary, minimums: LighthouseMinimums): string[] =>
  Object.entries(minimums)
    .filter(([key, minimum]) => minimum > 0 && (summary.scores[key] ?? 0) < minimum)
    .map(([key, minimum]) => `${readable(key)} is ${summary.scores[key] ?? 'missing'}, below ${minimum}`)

const badge = (label: string, message: string, color: string): Badge => ({
  schemaVersion: 1,
  label,
  message,
  color,
  cacheSeconds: 300
})

const metricColor = (key: string, value: number): string => {
  const limits = METRICS[key]
  if (!limits || value >= limits.poor) return COLORS.poor
  return value < limits.good ? COLORS.good : COLORS.average
}

const scoreColor = (score: number): string => {
  if (score >= 90) return COLORS.good
  return score >= 50 ? COLORS.average : COLORS.poor
}

/** File names and contents match the badges the README files already link to. */
export const createBadges = (summary: LighthouseSummary): Record<string, Badge> =>
  Object.fromEntries([
    ...Object.entries(summary.scores).map(([key, score]) => [
      `lighthouse-${key}.json`,
      badge(readable(key), String(score), scoreColor(score))
    ]),
    ...Object.entries(summary.metrics).map(([key, { displayValue, value }]) => [
      `lighthouse-${key}.json`,
      badge(key, displayValue, metricColor(key, value))
    ])
  ])

export const createSummaryTable = (url: string, summary: LighthouseSummary): string =>
  [
    `### Lighthouse: ${url}`,
    '',
    '| Measure | Result |',
    '| --- | --- |',
    ...Object.entries(summary.scores).map(([key, score]) => `| ${readable(key)} | ${score} |`),
    ...Object.entries(summary.metrics).map(([key, { displayValue }]) => `| ${key.toUpperCase()} | ${displayValue} |`)
  ].join('\n')
