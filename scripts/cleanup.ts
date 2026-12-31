import { deletePreview, listPreviews, readProjectName } from './dokku.ts'
import { createGithubClient, listOpenPullRequests, removePreviewLinks } from './github.ts'
import { chooseVersionsToDelete, deleteVersions, findPackagePath, listReferencedDigests, listVersions } from './registry.ts'
import { addToSummary, requireEnvironment, requireInteger, runInOrder } from './runtime.ts'

const DAY_MILLISECONDS = 24 * 60 * 60 * 1000

const repository = requireEnvironment('GITHUB_REPOSITORY')
const keepReleases = requireInteger('KEEP_RELEASES')
if (keepReleases < 1) throw new Error('KEEP_RELEASES must be at least 1')
const github = createGithubClient()

const deleteOrphanPreviews = async (openPullRequests: number[]): Promise<number> => {
  if (!process.env.DOMAIN) return 0
  const project = readProjectName()
  const orphans = listPreviews(project).filter(
    (pullRequest) => !openPullRequests.includes(pullRequest)
  )
  await runInOrder(orphans, async (pullRequest) => {
    process.stdout.write(`Deleting the forgotten preview of pull request ${pullRequest}\n`)
    deletePreview(project, pullRequest)
    await removePreviewLinks(github, repository, pullRequest)
  })
  return orphans.length
}

const openPullRequests = await listOpenPullRequests(github, repository)
const deletedPreviews = await deleteOrphanPreviews(openPullRequests)

const packagePath = await findPackagePath(github, repository)
const versions = await listVersions(github, packagePath)
const outdatedVersions = chooseVersionsToDelete(versions, {
  keepReleases,
  referencedDigests: await listReferencedDigests(
    repository,
    versions.filter((version) => version.tags.length > 0),
    requireEnvironment('GITHUB_TOKEN')
  ),
  untaggedBefore: new Date(Date.now() - DAY_MILLISECONDS).toISOString()
})
await deleteVersions(github, packagePath, outdatedVersions)
addToSummary(`### Cleanup\n\nDeleted ${deletedPreviews} forgotten previews and ${outdatedVersions.length} old images.`)
