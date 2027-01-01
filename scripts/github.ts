import { createHttpClient, expectSuccess, listAllPages, requireEnvironment, runInOrder, toNumber, toRecord } from './runtime.ts'
import type { HttpRequest } from './types.ts'

const PREVIEW_ENVIRONMENT = 'preview'

// Not shown on GitHub. It tells this comment apart from others that the same bot writes.
const COMMENT_MARKER = '<!-- gateway-preview -->'
const COMMENT_AUTHOR = 'github-actions[bot]'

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

const findPreviewComment = async (
  github: HttpRequest,
  repository: string,
  pullRequest: number
): Promise<number | undefined> => {
  const comments = await listAllPages(github, `/repos/${repository}/issues/${pullRequest}/comments`)
  const comment = comments.find(
    ({ body, user }) => String(body).startsWith(COMMENT_MARKER) && toRecord(user).login === COMMENT_AUTHOR
  )
  return comment && toNumber(comment.id)
}

/** Writes the preview's comment on the pull request, or updates the one from an earlier push. */
export const commentPreviewLink = async (
  github: HttpRequest,
  preview: { repository: string; pullRequest: number; commit: string; url: string }
): Promise<void> => {
  const { repository, pullRequest } = preview
  const text = `**Preview:** ${preview.url}\n\nShows ${preview.commit}. Each push updates it, and closing the pull request deletes it.`
  const body = { body: `${COMMENT_MARKER}\n${text}` }
  const commentId = await findPreviewComment(github, repository, pullRequest)
  await (commentId === undefined
    ? expectSuccess(github, 'POST', `/repos/${repository}/issues/${pullRequest}/comments`, { body })
    : expectSuccess(github, 'PATCH', `/repos/${repository}/issues/comments/${commentId}`, { body }))
}

/** Replaces the link in the comment, if there is one, because it no longer opens. */
export const commentPreviewDeleted = async (
  github: HttpRequest,
  repository: string,
  pullRequest: number
): Promise<void> => {
  const commentId = await findPreviewComment(github, repository, pullRequest)
  if (commentId === undefined) return
  await expectSuccess(github, 'PATCH', `/repos/${repository}/issues/comments/${commentId}`, {
    body: { body: `${COMMENT_MARKER}\n**Preview:** deleted, because the pull request is closed.` }
  })
}
