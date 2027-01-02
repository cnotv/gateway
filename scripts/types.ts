export type JsonRecord = Record<string, unknown>

export type HttpResult = { status: number; body: unknown }

export type HttpRequest = (method: string, path: string, body?: JsonRecord) => Promise<HttpResult>

export type PackageVersion = { id: number; digest: string; tags: string[]; createdAt: string }

export type RegistryCleanupRules = {
  keepReleases: number
  /** Untagged versions that a kept image still points at, such as the parts of a multi-platform image. */
  referencedDigests: string[]
  /** Untagged versions younger than this may belong to a push that is still running. */
  untaggedBefore: string
}

export type LighthouseMinimums = Record<string, number>

export type LighthouseSummary = {
  scores: Record<string, number>
  metrics: Record<string, { displayValue: string; value: number }>
}

export type Badge = {
  schemaVersion: 1
  label: string
  message: string
  color: string
  cacheSeconds: number
}

export type ErrorFrame = { file: string; line: number; isProjectCode: boolean }

export type ErrorProject = { id: string; repository: string }

export type ErrorReference = { id: string; shortId: string; type: string; message: string }

export type LiveError = ErrorReference & {
  /** From the place that failed to the outermost call. */
  frames: ErrorFrame[]
  isUnhandled: boolean
  environment: string
}

export type ReportedError = { number: number; errorId: string; isOpen: boolean; isWaitingForCopilot: boolean }
