import assert from 'node:assert/strict'
import { test } from 'node:test'
import { createBadges, findFailures, pickMedianReport, readReport } from '../scripts/lighthouse.ts'

const report = (performance: number) => ({
  categories: { performance: { score: performance }, 'best-practices': { score: 0.5 } },
  audits: { 'largest-contentful-paint': { numericValue: 3000, displayValue: '3.0 s' } }
})

test('takes the middle run, not the best or the worst', () => {
  assert.equal(readReport(pickMedianReport([report(0.2), report(0.95), report(0.8)])).scores.performance, 80)
})

test('writes the badges the README files link to', () => {
  const badges = createBadges(readReport(report(0.93)))
  assert.deepEqual(Object.keys(badges), ['lighthouse-performance.json', 'lighthouse-best-practices.json', 'lighthouse-lcp.json'])
  assert.deepEqual(badges['lighthouse-best-practices.json'], {
    schemaVersion: 1, label: 'best practices', message: '50', color: 'fe7d37', cacheSeconds: 300
  })
  assert.equal(badges['lighthouse-lcp.json']?.color, 'fe7d37')
})

test('fails a score below its minimum, and a missing one', () => {
  const summary = readReport(report(0.8))
  assert.deepEqual(findFailures(summary, { performance: 80, seo: 0 }), [])
  assert.deepEqual(findFailures(summary, { performance: 81, seo: 1 }), ['performance is 80, below 81', 'seo is missing, below 1'])
})
