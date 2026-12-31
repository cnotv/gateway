import { execFileSync } from 'node:child_process'
import { join } from 'node:path'
import { requireEnvironment } from './runtime.ts'

const PREVIEW_SERVER = join(import.meta.dirname, 'preview-server.sh')

/** Dokku turns the name into part of an address, so only what fits in one is kept. */
export const readProjectName = (): string =>
  (process.env.PROJECT || (requireEnvironment('GITHUB_REPOSITORY').split('/')[1] ?? ''))
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-|-$/g, '')

export const previewUrl = (project: string, pullRequest: number, domain: string): string =>
  `https://${project}-pr-${pullRequest}.${domain}`

const runOnPreviewServer = (project: string, action: string[]): void => {
  execFileSync(PREVIEW_SERVER, action, { stdio: 'inherit', env: { ...process.env, PROJECT: project } })
}

export const deployPreview = (project: string, pullRequest: number): void =>
  runOnPreviewServer(project, ['deploy', String(pullRequest)])

export const deletePreview = (project: string, pullRequest: number): void =>
  runOnPreviewServer(project, ['delete', String(pullRequest)])

/** The server lists the previews of every project; only this one's are returned. */
export const listPreviews = (project: string): number[] =>
  execFileSync(PREVIEW_SERVER, ['list'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] })
    .split('\n')
    .filter((app) => app.startsWith(`${project}-pr-`))
    .map((app) => app.slice(`${project}-pr-`.length))
    .filter((pullRequest) => /^\d+$/.test(pullRequest))
    .map(Number)
