import assert from 'node:assert/strict'
import { test } from 'node:test'
import { chooseVersionsToDelete } from '../scripts/registry.ts'
import type { PackageVersion } from '../scripts/types.ts'

const version = (id: number, tags: string[], day = id): PackageVersion => ({
  id,
  digest: `sha256:${id}`,
  tags,
  createdAt: `2026-01-${String(day).padStart(2, '0')}T00:00:00Z`
})

const rules = { keepReleases: 2, referencedDigests: [], untaggedBefore: '2026-01-20T00:00:00Z' }

const chosenIds = (versions: PackageVersion[], overrides = {}): number[] =>
  chooseVersionsToDelete(versions, { ...rules, ...overrides }).map(({ id }) => id)

test('keeps the newest releases and deletes the older ones', () => {
  assert.deepEqual(chosenIds([version(1, ['sha-aaaaaaa']), version(2, ['sha-bbbbbbb']), version(3, ['a'.repeat(40)])]), [1])
})

test('counts the images of a project\'s own server apart from the site', () => {
  const versions = [1, 2, 3].flatMap((day) => [
    version(day, [`sha-${day}aaaaaa`]),
    version(day + 10, [`sha-${day}aaaaaa-server`], day)
  ])
  assert.deepEqual(chosenIds(versions), [1, 11])
  assert.deepEqual(chosenIds([version(1, ['sha-aaaaaaa-server', 'latest-server'])], { keepReleases: 0 }), [])
})

test('never deletes a version that also has a tag it does not know', () => {
  const versions = [version(1, ['sha-aaaaaaa', 'latest']), version(2, ['v1.2.3']), version(3, ['v2', 'sha-ccccccc'])]
  assert.deepEqual(chosenIds(versions, { keepReleases: 0 }), [])
})

test('deletes untagged versions unless an image needs them or they are recent', () => {
  const versions = [version(1, []), version(2, []), version(25, [])]
  assert.deepEqual(chosenIds(versions, { referencedDigests: ['sha256:2'] }), [1])
})
