import assert from 'node:assert/strict'
import { fetchError, listErrorProjects, listNewErrors, writeIssueTitle } from '../scripts/bugsink.ts'
import { createHttpClient, requireEnvironment } from '../scripts/runtime.ts'

const bugsink = createHttpClient(`${requireEnvironment('BUGSINK_URL')}/api/canonical/0`, requireEnvironment('BUGSINK_TOKEN'))

const [project] = await listErrorProjects(bugsink, 'owner')
assert.equal(project?.repository, 'owner/my-app')
const references = await listNewErrors(bugsink, project.id, new Date(Date.now() - 60_000))
assert.equal(references.length, 1, 'three reports of one error are one error')
const [reference] = references
assert.ok(reference)
const error = await fetchError(bugsink, reference)
assert.equal(error.isUnhandled, true)
assert.equal(error.environment, 'production')
assert.equal(writeIssueTitle(error), 'Fix TypeError in src/game.ts:42')
