import assert from 'node:assert/strict'
import { test } from 'node:test'
import { restoreAddress, toLiveUrl } from '../server/dokku/compare/live-request.ts'

const SCOPE = 'https://preview.test/__compare/'

const requests: [string, string, string | undefined][] = [
  ['a page', '/__compare/before/games?room=1', '/__compare/live/games?room=1'],
  ['the home page', '/__compare/before/', '/__compare/live/'],
  ['a file of a live page', '/assets/entry.js', '/__compare/live/assets/entry.js'],
  ['the comparison itself', '/__compare/compare.js', undefined],
  ['another site', 'https://fonts.test/font.woff2', undefined]
]

requests.forEach(([name, path, expected]) =>
  test(`finds the live copy of ${name}`, () => {
    const url = toLiveUrl(new URL(path, SCOPE).href, SCOPE)
    assert.equal(url, expected && `https://preview.test${expected}`)
  })
)

test('restores the address before any other script runs', () => {
  assert.match(restoreAddress('<head lang="en"><script src="/a.js">'), /^<head lang="en"><script>history/)
  assert.match(restoreAddress('<!doctype html>\n<header>No head</header>'), /^<!doctype html><script>history.*\n<header>No/)
  assert.match(restoreAddress('<p>Nothing</p>'), /^<script>history.*<p>Nothing<\/p>$/)
})
