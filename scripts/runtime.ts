import { appendFileSync } from 'node:fs'
import type { HttpRequest, JsonRecord } from './types.ts'

export const isRecord = (value: unknown): value is JsonRecord =>
  typeof value === 'object' && value !== null && !Array.isArray(value)

export const toRecord = (value: unknown): JsonRecord => (isRecord(value) ? value : {})

export const toList = (value: unknown): JsonRecord[] =>
  Array.isArray(value) ? value.filter(isRecord) : []

export const toText = (value: unknown): string => (typeof value === 'string' ? value : '')

export const toNumber = (value: unknown): number => (typeof value === 'number' ? value : Number.NaN)

export const requireEnvironment = (name: string): string => {
  const value = process.env[name]
  if (!value) throw new Error(`${name} is not set`)
  return value
}

export const requireInteger = (name: string): number => {
  const value = requireEnvironment(name)
  if (!/^\d+$/.test(value)) throw new Error(`${name} must be a whole number, not '${value}'`)
  return Number(value)
}

export const wait = (milliseconds: number): Promise<void> =>
  new Promise((resolve) => setTimeout(resolve, milliseconds))

const appendToRunnerFile = (variable: string, line: string): void => {
  const path = process.env[variable]
  if (path) appendFileSync(path, `${line}\n`)
}

export const setOutput = (name: string, value: string): void =>
  appendToRunnerFile('GITHUB_OUTPUT', `${name}=${value.replace(/[\r\n]/g, '')}`)

export const addToSummary = (markdown: string): void =>
  appendToRunnerFile('GITHUB_STEP_SUMMARY', markdown)

const parseBody = (text: string): unknown => {
  try {
    return JSON.parse(text)
  } catch {
    return text
  }
}

export const createHttpClient =
  (baseUrl: string, token: string): HttpRequest =>
  async (method, path, body) => {
    const response = await fetch(`${baseUrl.replace(/\/+$/, '')}${path}`, {
      method,
      headers: {
        accept: 'application/json',
        authorization: `Bearer ${token}`,
        'user-agent': 'gateway-workflows',
        ...(body ? { 'content-type': 'application/json' } : {})
      },
      ...(body ? { body: JSON.stringify(body) } : {}),
      signal: AbortSignal.timeout(30_000)
    })
    return { status: response.status, body: parseBody(await response.text()) }
  }

/** Fails on any status that is neither a success nor listed as acceptable. */
export const expectSuccess = async (
  request: HttpRequest,
  method: string,
  path: string,
  options: { body?: JsonRecord; accept?: number[] } = {}
): Promise<unknown> => {
  const result = await request(method, path, options.body)
  const isAccepted = (result.status >= 200 && result.status < 300) || options.accept?.includes(result.status)
  if (!isAccepted) {
    const answer = toRecord(result.body)
    // GitHub explains an error in message, Bugsink in detail.
    const message = toText(answer.message) || toText(answer.detail) || 'no message'
    throw new Error(`${method} ${path} answered ${result.status}: ${message}`)
  }
  return result.body
}

const PAGE_SIZE = 100

export const listAllPages = async (
  request: HttpRequest,
  path: string,
  page = 1
): Promise<JsonRecord[]> => {
  const separator = path.includes('?') ? '&' : '?'
  const items = toList(
    await expectSuccess(request, 'GET', `${path}${separator}per_page=${PAGE_SIZE}&page=${page}`)
  )
  return items.length < PAGE_SIZE ? items : [...items, ...(await listAllPages(request, path, page + 1))]
}

/** One after the other, so a long list never trips a rate limit. */
export const runInOrder = async <Item>(
  items: Item[],
  action: (item: Item) => Promise<unknown>
): Promise<void> => items.reduce(async (previous, item) => {
  await previous
  await action(item)
}, Promise.resolve())
