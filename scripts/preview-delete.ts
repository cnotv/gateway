import { deletePreview, readProjectName } from './dokku.ts'
import { commentPreviewDeleted, createGithubClient, removePreviewLinks } from './github.ts'
import { requireEnvironment, requireInteger } from './runtime.ts'

const pullRequest = requireInteger('PULL_REQUEST')
const repository = requireEnvironment('GITHUB_REPOSITORY')
const github = createGithubClient()

deletePreview(readProjectName(), pullRequest)
await removePreviewLinks(github, repository, pullRequest)
await commentPreviewDeleted(github, repository, pullRequest)
