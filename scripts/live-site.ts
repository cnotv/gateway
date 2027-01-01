import { createGithubClient, recordLiveSite } from './github.ts'
import { requireEnvironment } from './runtime.ts'

await recordLiveSite(createGithubClient(), {
  repository: requireEnvironment('GITHUB_REPOSITORY'),
  commit: requireEnvironment('GITHUB_SHA'),
  url: requireEnvironment('SITE_URL')
})
