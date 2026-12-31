import { createHttpClient, expectSuccess, listAllPages, requireEnvironment, runInOrder, toNumber, toRecord } from './runtime.ts'
import type { HttpRequest } from './types.ts'

const PREVIEW_ENVIRONMENT = 'preview'

const previewTask = (pullRequest: number): string => `preview-${pullRequest}`

export const createGithubClient = (): HttpRequest =>
  createHttpClient(process.env.GITHUB_API_URL || 'https://api.github.com', requireEnvironment('GITHUB_TOKEN'))

export const isPullRequestOpen = async (
  github: HttpRequest,
  repository: string,
  pullRequest: number
): Promise<boolean> =>
  toRecord(await expectSuccess(github, 'GET', `/repos/${repository}/pulls/${pullRequest}`)).state === 'open'

export const listOpenPullRequests = async (github: HttpRequest, repository: string): Promise<number[]> =>
  (await listAllPages(github, `/repos/${repository}/pulls?state=open`)).map((pull) => toNumber(pull.number))

/** Takes the "View deployment" buttons of a pull request away, except the one to keep. */
export const removePreviewLinks = async (
  github: HttpRequest,
  repository: string,
  pullRequest: number,
  keepId?: number
): Promise<void> => {
  const deployments = await listAllPages(
    github,
    `/repos/${repository}/deployments?environment=${PREVIEW_ENVIRONMENT}&task=${previewTask(pullRequest)}`
  )
  const outdatedIds = deployments.map((deployment) => toNumber(deployment.id)).filter((id) => id !== keepId)
  await runInOrder(outdatedIds, async (id) => {
    const path = `/repos/${repository}/deployments/${id}`
    // GitHub refuses to delete a deployment that is still active.
    await expectSuccess(github, 'POST', `${path}/statuses`, { body: { state: 'inactive' } })
    await expectSuccess(github, 'DELETE', path, { accept: [404] })
  })
}

/** Shows the "View deployment" button on the pull request. */
export const publishPreviewLink = async (
  github: HttpRequest,
  preview: { repository: string; pullRequest: number; commit: string; url: string; logUrl: string }
): Promise<void> => {
  const deployment = toRecord(
    await expectSuccess(github, 'POST', `/repos/${preview.repository}/deployments`, {
      body: {
        ref: preview.commit,
        task: previewTask(preview.pullRequest),
        environment: PREVIEW_ENVIRONMENT,
        description: `Preview of pull request ${preview.pullRequest}`,
        auto_merge: false,
        required_contexts: [],
        transient_environment: true,
        production_environment: false
      }
    })
  )
  const id = toNumber(deployment.id)
  await expectSuccess(github, 'POST', `/repos/${preview.repository}/deployments/${id}/statuses`, {
    // All pull requests share one environment, so without auto_inactive: false a new preview
    // would take the button away from every other pull request.
    body: { state: 'success', environment_url: preview.url, log_url: preview.logUrl, auto_inactive: false }
  })
  await removePreviewLinks(github, preview.repository, preview.pullRequest, id)
}
