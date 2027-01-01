import { compareUrl, deployPreview, previewUrl, readProjectName } from './dokku.ts'
import { commentPreviewLink, createGithubClient, findLiveSite, isPullRequestOpen, publishPreviewLink } from './github.ts'
import { addToSummary, requireEnvironment, requireInteger, setOutput, wait } from './runtime.ts'

const POLL_MILLISECONDS = Number(process.env.POLL_MILLISECONDS || 5000)

const isSiteReady = async (url: string): Promise<boolean> =>
  fetch(url, { signal: AbortSignal.timeout(10_000) })
    // 401 is a preview behind a password: it is up, and only its owner can go further.
    .then((response) => response.ok || response.status === 401)
    .catch(() => false)

const waitForSite = async (url: string, deadline: number): Promise<void> => {
  if (await isSiteReady(url)) return
  if (Date.now() >= deadline) {
    throw new Error(`${url} did not answer. Check its DNS record, its certificate and the container-port input.`)
  }
  await wait(POLL_MILLISECONDS)
  return waitForSite(url, deadline)
}

// The server may run an older version of server/dokku, without the page.
const findComparison = async (url: string): Promise<string> =>
  fetch(url, { signal: AbortSignal.timeout(10_000) })
    .then(async (response) => (response.ok && (await response.text()).includes('<title>Before and after</title>') ? url : ''))
    .catch(() => '')

const publishPreview = async (): Promise<void> => {
  const repository = requireEnvironment('GITHUB_REPOSITORY')
  const pullRequest = requireInteger('PULL_REQUEST')
  const serverUrl = process.env.GITHUB_SERVER_URL || 'https://github.com'
  const github = createGithubClient()

  // The image takes minutes to build. A pull request closed meanwhile must not get a preview
  // that nothing would delete.
  if (!(await isPullRequestOpen(github, repository, pullRequest))) {
    process.stdout.write('The pull request is closed, so it gets no preview.\n')
    return
  }

  const project = readProjectName()
  const domain = requireEnvironment('DOMAIN')
  const liveSite = await findLiveSite(github, repository)
  const url = previewUrl(project, pullRequest, domain)
  deployPreview(project, pullRequest, liveSite)
  const deadline = Date.now() + requireInteger('TIMEOUT_SECONDS') * 1000
  await waitForSite(url, deadline)
  const preview = { repository, pullRequest, commit: requireEnvironment('HEAD_COMMIT'), url }
  await publishPreviewLink(github, {
    ...preview,
    logUrl: `${serverUrl}/${repository}/actions/runs/${process.env.GITHUB_RUN_ID ?? ''}`
  })
  const comparison = liveSite && (await findComparison(compareUrl(project, pullRequest, domain)))
  await commentPreviewLink(github, { ...preview, compareUrl: comparison })
  setOutput('url', url)
  addToSummary(`### Preview\n\n${url}${comparison && `\n\nBefore and after: ${comparison}`}`)
  process.stdout.write(`Preview ready: ${url}\n`)
}

await publishPreview()
