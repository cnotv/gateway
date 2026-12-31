import { deployPreview, previewUrl, readProjectName } from './dokku.ts'
import { commentPreviewLink, createGithubClient, isPullRequestOpen, publishPreviewLink } from './github.ts'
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
  const url = previewUrl(project, pullRequest, requireEnvironment('DOMAIN'))
  deployPreview(project, pullRequest)
  const deadline = Date.now() + requireInteger('TIMEOUT_SECONDS') * 1000
  await waitForSite(url, deadline)
  const preview = { repository, pullRequest, commit: requireEnvironment('HEAD_COMMIT'), url }
  await publishPreviewLink(github, {
    ...preview,
    logUrl: `${serverUrl}/${repository}/actions/runs/${process.env.GITHUB_RUN_ID ?? ''}`
  })
  await commentPreviewLink(github, preview)
  setOutput('url', url)
  addToSummary(`### Preview\n\n${url}`)
  process.stdout.write(`Preview ready: ${url}\n`)
}

await publishPreview()
