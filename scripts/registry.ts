import { expectSuccess, listAllPages, runInOrder, toList, toNumber, toRecord, toText } from './runtime.ts'
import type { HttpRequest, PackageVersion, RegistryCleanupRules } from './types.ts'

const RELEASE_TAG = /^(sha-)?[0-9a-f]{7,40}$/
const SERVER_RELEASE_TAG = /^sha-[0-9a-f]{7,40}-server$/

const isEveryTag = (version: PackageVersion, matches: (tag: string) => boolean): boolean =>
  version.tags.length > 0 && version.tags.every(matches)

/**
 * Only versions whose every tag is recognised are ever chosen: `latest`, a semantic version or a
 * tag made by hand keeps the image, whatever else points at it.
 */
export const chooseVersionsToDelete = (
  versions: PackageVersion[],
  rules: RegistryCleanupRules
): PackageVersion[] => {
  const newestFirst = versions.toSorted((left, right) => right.createdAt.localeCompare(left.createdAt))
  const oldReleases = [RELEASE_TAG, SERVER_RELEASE_TAG].flatMap((releaseTag) =>
    newestFirst
      .filter((version) => isEveryTag(version, (tag) => releaseTag.test(tag)))
      .slice(rules.keepReleases)
  )
  const untagged = newestFirst.filter(
    (version) =>
      version.tags.length === 0 &&
      version.createdAt < rules.untaggedBefore &&
      !rules.referencedDigests.includes(version.digest)
  )
  return [...oldReleases, ...untagged]
}

const toPackageVersion = (version: Record<string, unknown>): PackageVersion => {
  const tags = toRecord(toRecord(version.metadata).container).tags
  return {
    id: toNumber(version.id),
    digest: toText(version.name),
    tags: Array.isArray(tags) ? tags.map(toText) : [],
    createdAt: toText(version.created_at)
  }
}

/** The path of the repository's image in GitHub's API: a person's and an organisation's differ. */
export const findPackagePath = async (github: HttpRequest, repository: string): Promise<string> => {
  const [owner = '', name = ''] = repository.split('/')
  const ownerType = toRecord(
    toRecord(await expectSuccess(github, 'GET', `/repos/${repository}`)).owner
  ).type
  const scope = ownerType === 'Organization' ? 'orgs' : 'users'
  return `/${scope}/${owner}/packages/container/${encodeURIComponent(name.toLowerCase())}`
}

export const listVersions = async (github: HttpRequest, packagePath: string): Promise<PackageVersion[]> => {
  const { status } = await github('GET', packagePath)
  if (status === 404) return []
  return (await listAllPages(github, `${packagePath}/versions`)).map(toPackageVersion)
}

export const deleteVersions = (
  github: HttpRequest,
  packagePath: string,
  versions: PackageVersion[]
): Promise<void> =>
  runInOrder(versions, async (version) => {
    process.stdout.write(`Deleting ${version.tags.join(', ') || version.digest}\n`)
    await expectSuccess(github, 'DELETE', `${packagePath}/versions/${version.id}`, { accept: [404] })
  })

const MANIFEST_TYPES = [
  'application/vnd.oci.image.index.v1+json',
  'application/vnd.docker.distribution.manifest.list.v2+json',
  'application/vnd.oci.image.manifest.v1+json',
  'application/vnd.docker.distribution.manifest.v2+json'
].join(', ')

/**
 * The digests the given images are made of. Any failure throws: guessing here would delete a
 * part of an image that is still in use.
 */
export const listReferencedDigests = async (
  repository: string,
  versions: PackageVersion[],
  githubToken: string
): Promise<string[]> => {
  const registryUrl = process.env.REGISTRY_URL || 'https://ghcr.io'
  const image = repository.toLowerCase()
  const credentials = Buffer.from(`token:${githubToken}`).toString('base64')
  const login = await fetch(`${registryUrl}/token?scope=repository:${image}:pull&service=ghcr.io`, {
    headers: { authorization: `Basic ${credentials}` }
  })
  const registryToken = toText(toRecord(await login.json()).token)
  if (!login.ok || !registryToken) throw new Error(`The registry refused the login: ${login.status}`)

  const readDigests = async (version: PackageVersion): Promise<string[]> => {
    const response = await fetch(`${registryUrl}/v2/${image}/manifests/${version.digest}`, {
      headers: { authorization: `Bearer ${registryToken}`, accept: MANIFEST_TYPES }
    })
    if (!response.ok) throw new Error(`The registry answered ${response.status} for ${version.digest}`)
    return toList(toRecord(await response.json()).manifests).map((manifest) => toText(manifest.digest))
  }
  // One after the other: a project can have hundreds of old images.
  return versions.reduce<Promise<string[]>>(
    async (previous, version) => [...(await previous), ...(await readDigests(version))],
    Promise.resolve([])
  )
}
