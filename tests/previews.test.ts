import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import type { AddressInfo } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test, type TestContext } from 'node:test'
import { promisify } from 'node:util'

type Answer = { status?: number; body?: unknown }
type Call = { route: string; body: string }

const run = promisify(execFile)

/** Stands in for GitHub, the registry and the preview site at once. */
const startFakeServices = async (
  context: TestContext,
  answer: (route: string, origin: string) => Answer | undefined
) => {
  const calls: Call[] = []
  const server = createServer((request, response) => {
    const chunks: Buffer[] = []
    request.on('data', (chunk: Buffer) => chunks.push(chunk))
    request.on('end', () => {
      const route = `${request.method} ${request.url}`
      calls.push({ route, body: Buffer.concat(chunks).toString() })
      const { status = 200, body = {} } = answer(route, `http://${request.headers.host}`) ?? { status: 404 }
      response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(body))
    })
  })
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  context.after(() => server.close())
  const origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`
  return { calls, origin }
}

/** Stands in for the SSH connection to Dokku, and for the preview's own address. */
const createFakeCommands = (previews: string[], isDokkuBroken: boolean) => {
  const folder = mkdtempSync(join(tmpdir(), 'gateway-'))
  const write = (name: string, script: string) =>
    writeFileSync(join(folder, name), `#!/usr/bin/env bash\n${script}\n`, { mode: 0o755 })
  write('ssh', `echo "\${@: -1}" >> "${folder}/commands"
case "\${@: -1}" in
  previews:list) printf '%s\\n' ${previews.join(' ')} ;;
  *) cat > "${folder}/input"; ${isDokkuBroken ? 'exit 1' : 'exit 0'} ;;
esac`)
  write('docker', 'echo "archive of $3"')
  // The scripts call https addresses; this sends those calls to the fake services.
  writeFileSync(join(folder, 'route.mjs'), `const original = globalThis.fetch
globalThis.fetch = (url, options) => original(String(url).replace(/^https:\\/\\//, process.env.FAKE_ORIGIN + '/site/'), options)`)
  const read = (name: string) => (existsSync(join(folder, name)) ? readFileSync(join(folder, name), 'utf8') : '')
  return { folder, commands: () => read('commands').split('\n').filter(Boolean), input: () => read('input').split('\n') }
}

const runScript = async (
  name: string,
  origin: string,
  { previews = [], isDokkuBroken = false }: { previews?: string[]; isDokkuBroken?: boolean } = {}
) => {
  const fake = createFakeCommands(previews, isDokkuBroken)
  const outputFile = join(fake.folder, 'output')
  writeFileSync(outputFile, '')
  const script = join(import.meta.dirname, '../scripts', name)
  const result = await run(process.execPath, ['--import', join(fake.folder, 'route.mjs'), script], {
    env: {
      PATH: `${fake.folder}:${process.env.PATH}`,
      FAKE_ORIGIN: origin,
      GITHUB_API_URL: origin,
      REGISTRY_URL: origin,
      GITHUB_TOKEN: 'github',
      GITHUB_REPOSITORY: 'owner/My.Games',
      GITHUB_OUTPUT: outputFile,
      PREVIEW_HOST: 'server.test',
      PREVIEW_SSH_KEY: 'key',
      DOMAIN: 'preview.test',
      SETTINGS: 'MODE=test',
      IMAGE: 'ghcr.io/owner/my.games:pr-12',
      CONTAINER_PORT: '3000',
      PULL_REQUEST: '12',
      HEAD_COMMIT: 'abc',
      GITHUB_SHA: 'abc',
      SITE_URL: 'https://games.test/api/health',
      TIMEOUT_SECONDS: '1',
      POLL_MILLISECONDS: '20',
      KEEP_RELEASES: '1'
    }
  }).then(
    ({ stdout }) => ({ code: 0, text: stdout }),
    (error: { code: number; stderr: string }) => ({ code: error.code, text: error.stderr })
  )
  return { ...result, output: readFileSync(outputFile, 'utf8'), commands: fake.commands(), input: fake.input() }
}

const DEPLOYMENTS = '/repos/owner/My.Games/deployments'
const PACKAGE = '/users/owner/packages/container/my.games'
const COMMENTS = '/repos/owner/My.Games/issues/12/comments'
const COMMENT = '/repos/owner/My.Games/issues/comments/8'
const SITE = 'GET /site/my-games-pr-12.preview.test'
const COMPARISON = 'GET /site/my-games-pr-12-compare.preview.test/__compare/'
const LIVE = `${DEPLOYMENTS}?environment=production&task=live`

const botComment = { id: 8, body: '<!-- gateway-preview -->\n**Preview:** old', user: { login: 'github-actions[bot]' } }
// Someone else's comment that quotes the marker must stay as it is.
const copiedComment = { ...botComment, id: 7, user: { login: 'someone' } }

const answerComments = (comments: unknown[]) => (route: string): Answer | undefined => {
  if (route.startsWith(`GET ${COMMENTS}`)) return { body: comments }
  if (route === `POST ${COMMENTS}` || route === `PATCH ${COMMENT}`) return { status: 201 }
  return undefined
}

const writtenComments = (calls: Call[]) =>
  calls
    .filter(({ route }) => /^(POST|PATCH) .*comments/.test(route))
    .map(({ route, body }) => ({ route, text: String(JSON.parse(body).body) }))

const answerDeploy = (siteStatuses: number[], pullState = 'open') => (route: string): Answer | undefined => {
  if (route === 'GET /repos/owner/My.Games/pulls/12') return { body: { state: pullState } }
  if (route === SITE) return { status: siteStatuses.shift() ?? 502 }
  if (route === `POST ${DEPLOYMENTS}`) return { status: 201, body: { id: 2 } }
  if (route.startsWith(`GET ${LIVE}`)) return { body: [] }
  if (route.startsWith(`GET ${DEPLOYMENTS}?`)) return { body: [{ id: 1 }, { id: 2 }] }
  if (/^(POST|DELETE) .*\/deployments\/\d+/.test(route)) return { status: 201 }
  return answerComments([copiedComment])(route)
}

test('deploys, waits for the address, then links it and removes the older link', async (context) => {
  const { calls, origin } = await startFakeServices(context, answerDeploy([502, 502, 200]))
  const result = await runScript('preview-deploy.ts', origin)
  assert.equal(result.code, 0, result.text)
  assert.equal(result.output, 'url=https://my-games-pr-12.preview.test\n')
  assert.deepEqual(result.commands, ['previews:deploy my-games 12 3000 ghcr.io/owner/my.games:pr-12'])
  assert.equal(Buffer.from(result.input[0] ?? '', 'base64').toString(), 'MODE=test')
  assert.equal(result.input[1], 'archive of ghcr.io/owner/my.games:pr-12')
  const routes = calls.map(({ route }) => route)
  assert.equal(routes.filter((route) => route === SITE).length, 3)
  assert.ok(routes.includes(`DELETE ${DEPLOYMENTS}/1`))
  assert.ok(!routes.includes(`DELETE ${DEPLOYMENTS}/2`))
})

test('comments the link once, then updates that comment', async (context) => {
  const first = await startFakeServices(context, answerDeploy([200]))
  await runScript('preview-deploy.ts', first.origin)
  const [created, ...others] = writtenComments(first.calls)
  assert.equal(others.length, 0)
  assert.equal(created?.route, `POST ${COMMENTS}`)
  assert.match(created?.text ?? '', /^<!-- gateway-preview -->\n.*https:\/\/my-games-pr-12\.preview\.test\n/)

  const deploy = answerDeploy([200])
  const second = await startFakeServices(context, (route) =>
    answerComments([copiedComment, botComment])(route) ?? deploy(route)
  )
  await runScript('preview-deploy.ts', second.origin)
  assert.deepEqual(writtenComments(second.calls).map(({ route }) => route), [`PATCH ${COMMENT}`])
})

const answerWithLiveSite = (comparison: Answer) => {
  const deploy = answerDeploy([200])
  return (route: string): Answer | undefined => {
    if (route.startsWith(`GET ${LIVE}`)) return { body: [{ id: 5 }] }
    if (route === `GET ${DEPLOYMENTS}/5/statuses`) {
      return { body: [{ environment_url: '' }, { environment_url: 'https://games.test/api/health' }] }
    }
    return route === COMPARISON ? comparison : deploy(route)
  }
}

test('compares the preview with the live site, and links that too', async (context) => {
  const page = { body: '<title>Before and after</title>' }
  const { calls, origin } = await startFakeServices(context, answerWithLiveSite(page))
  const result = await runScript('preview-deploy.ts', origin)
  assert.equal(result.code, 0, result.text)
  assert.match(result.commands[0] ?? '', / https:\/\/games\.test$/)
  assert.match(writtenComments(calls)[0]?.text ?? '', /https:\/\/my-games-pr-12-compare\.preview\.test\/__compare\/\n/)
})

test('leaves that link out while the server cannot show the page yet', async (context) => {
  const { calls, origin } = await startFakeServices(context, answerWithLiveSite({ body: 'version 1' }))
  assert.equal((await runScript('preview-deploy.ts', origin)).code, 0)
  assert.doesNotMatch(writtenComments(calls)[0]?.text ?? '', /compare/)
})

test('notes where the project is live', async (context) => {
  const { calls, origin } = await startFakeServices(context, answerDeploy([]))
  const result = await runScript('live-site.ts', origin)
  assert.equal(result.code, 0, result.text)
  const status = calls.find(({ route }) => route === `POST ${DEPLOYMENTS}/2/statuses`)
  assert.equal(JSON.parse(status?.body ?? '{}').environment_url, 'https://games.test/api/health')
})

test('fails when Dokku fails, and publishes no link', async (context) => {
  const { calls, origin } = await startFakeServices(context, answerDeploy([200]))
  assert.equal((await runScript('preview-deploy.ts', origin, { isDokkuBroken: true })).code, 1)
  assert.ok(!calls.some(({ route }) => route === `POST ${DEPLOYMENTS}`))
  assert.deepEqual(writtenComments(calls), [])
})

test('gives up when the address never answers', async (context) => {
  const { origin } = await startFakeServices(context, answerDeploy([]))
  assert.match((await runScript('preview-deploy.ts', origin)).text, /did not answer/)
})

test('creates nothing for a pull request that was closed meanwhile', async (context) => {
  const { origin } = await startFakeServices(context, answerDeploy([], 'closed'))
  const result = await runScript('preview-deploy.ts', origin)
  assert.deepEqual([result.code, result.output, result.commands], [0, '', []])
})

const packageVersion = (id: number, tags: string[], day: string) => ({
  id, name: `sha256:${id}`, created_at: `2026-01-${day}T00:00:00Z`, metadata: { container: { tags } }
})

const answerDelete = (route: string): Answer | undefined => {
  if (route.startsWith('GET /repos/owner/My.Games/pulls?')) return { body: [{ number: 13 }] }
  if (route.startsWith(`GET ${DEPLOYMENTS}?`)) return { body: [{ id: 1 }] }
  if (/^(POST|DELETE) .*\/deployments\/1/.test(route)) return { status: 201 }
  if (route === 'GET /repos/owner/My.Games') return { body: { owner: { type: 'User' } } }
  if (route === `GET ${PACKAGE}`) return {}
  if (route.startsWith(`GET ${PACKAGE}/versions?`)) {
    return {
      body: [
        packageVersion(3, ['sha-aaaaaaa', 'latest'], '03'), packageVersion(4, ['sha-bbbbbbb'], '02'),
        packageVersion(5, ['sha-ccccccc'], '01'), packageVersion(6, [], '01'), packageVersion(7, [], '01')
      ]
    }
  }
  if (route.startsWith('GET /token?')) return { body: { token: 'registry' } }
  if (route === 'GET /v2/owner/my.games/manifests/sha256:3') return { body: { manifests: [{ digest: 'sha256:6' }] } }
  if (route.startsWith('GET /v2/')) return {}
  if (route.startsWith(`DELETE ${PACKAGE}/versions/`)) return { status: 204 }
  return undefined
}

const deletedImages = (calls: Call[]): string[] =>
  calls.map(({ route }) => /^DELETE .*\/versions\/(\d+)$/.exec(route)?.[1] ?? '').filter(Boolean)

test('deletes the preview and its link', async (context) => {
  const { calls, origin } = await startFakeServices(context, (route) =>
    answerComments([botComment])(route) ?? answerDelete(route)
  )
  const result = await runScript('preview-delete.ts', origin)
  assert.equal(result.code, 0, result.text)
  assert.deepEqual(result.commands, ['previews:delete my-games 12'])
  assert.ok(calls.some(({ route }) => route === `DELETE ${DEPLOYMENTS}/1`))
  const [updated] = writtenComments(calls)
  assert.equal(updated?.route, `PATCH ${COMMENT}`)
  assert.doesNotMatch(updated?.text ?? '', /https/)
})

test('sweeps forgotten previews and old images, and keeps what is in use', async (context) => {
  const { calls, origin } = await startFakeServices(context, answerDelete)
  const previews = ['my-games-pr-12', 'my-games-pr-13', 'games-pr-12', 'other-my-games-pr-5']
  const result = await runScript('cleanup.ts', origin, { previews })
  assert.equal(result.code, 0, result.text)
  assert.deepEqual(result.commands, ['previews:list', 'previews:delete my-games 12'])
  assert.deepEqual(deletedImages(calls), ['5', '7'])
})

test('deletes no image when the registry cannot say what is in use', async (context) => {
  const { calls, origin } = await startFakeServices(context, (route) =>
    route.startsWith('GET /v2/') ? { status: 500 } : answerDelete(route)
  )
  assert.equal((await runScript('cleanup.ts', origin)).code, 1)
  assert.deepEqual(deletedImages(calls), [])
})
