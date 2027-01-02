import { fetchError, listErrorProjects, listNewErrors } from './bugsink.ts'
import { assignCopilot, createIssue, findAuthor, listReportedErrors } from './copilot.ts'
import { addToSummary, createHttpClient, requireEnvironment, requireInteger, runInOrder } from './runtime.ts'
import type { ErrorProject, LiveError } from './types.ts'

const HOUR_MILLISECONDS = 60 * 60 * 1000
const ENVIRONMENT = 'production'
// Each error takes two requests, and a flood of them must not keep this running.
const MOST_ERRORS_READ = 50

const mostOpenIssues = requireInteger('MOST_OPEN_ISSUES')
const since = new Date(Date.now() - requireInteger('PERIOD_HOURS') * HOUR_MILLISECONDS)
const bugsink = createHttpClient(
  `${requireEnvironment('BUGSINK_URL').replace(/\/+$/, '')}/api/canonical/0`,
  requireEnvironment('BUGSINK_TOKEN')
)
const github = createHttpClient(process.env.GITHUB_API_URL || 'https://api.github.com', requireEnvironment('COPILOT_TOKEN'))
const author = await findAuthor(github)

const handleProject = async ({ id, repository }: ErrorProject): Promise<number> => {
  const reported = await listReportedErrors(github, repository, author)
  const unreported = (await listNewErrors(bugsink, id, since))
    .filter((error) => !reported.some(({ errorId }) => errorId === error.id))
    .slice(0, MOST_ERRORS_READ)
  const freePlaces = Math.max(0, mostOpenIssues - reported.filter(({ isOpen }) => isOpen).length)
  const errors: LiveError[] = []
  if (freePlaces > 0) {
    await runInOrder(unreported, async (reference) => errors.push(await fetchError(bugsink, reference)))
  }
  const chosen = errors
    .filter(({ environment, isUnhandled }) => isUnhandled && environment === ENVIRONMENT)
    .slice(0, freePlaces)
  await runInOrder(chosen, (error) => createIssue(github, repository, error))

  // Read again, so that an issue whose assignment failed in an earlier run gets another try.
  const waiting = (await listReportedErrors(github, repository, author)).filter(
    ({ isOpen, isWaitingForCopilot }) => isOpen && isWaitingForCopilot
  )
  await runInOrder(waiting, ({ number }) => assignCopilot(github, repository, number))
  return chosen.length
}

const projects = await listErrorProjects(bugsink, requireEnvironment('GITHUB_REPOSITORY_OWNER'))
const created: number[] = []
// One project that fails must not hold up the others.
await runInOrder(projects, async (project) => {
  try {
    created.push(await handleProject(project))
  } catch (error) {
    // This log is public, and a project can be private.
    const message = (error instanceof Error ? error.message : String(error)).replaceAll(project.repository, '<repository>')
    process.stdout.write(`::error::Project ${project.id} in Bugsink: ${message}\n`)
    process.exitCode = 1
  }
})

const total = created.reduce((sum, count) => sum + count, 0)
process.stdout.write(`Checked ${projects.length} projects and created ${total} issues\n`)
addToSummary(`### Errors\n\nChecked ${projects.length} projects and created ${total} issues.`)
