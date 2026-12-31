import { deletePreview, readProjectName } from './dokku.ts'
import { createGithubClient, removePreviewLinks } from './github.ts'
import { requireEnvironment, requireInteger } from './runtime.ts'

const pullRequest = requireInteger('PULL_REQUEST')

deletePreview(readProjectName(), pullRequest)
await removePreviewLinks(createGithubClient(), requireEnvironment('GITHUB_REPOSITORY'), pullRequest)
