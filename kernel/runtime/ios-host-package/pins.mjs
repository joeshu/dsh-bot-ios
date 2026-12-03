import { closeSync, openSync, readSync } from 'node:fs'
import { basename } from 'node:path'

const maxCatalogBytes = 16 * 1024
const namePattern = /^(?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*$/
const repositoryPattern = /^[A-Za-z0-9][A-Za-z0-9_.-]*\/[A-Za-z0-9][A-Za-z0-9_.-]*$/
const versionPattern = /^(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)$/
const explicitVersionPattern = /^[vV]?\d+\.\d+\.\d+(?:[-+][\w.+-]+)?$/
const redirectTag = /^[a-zA-Z][a-zA-Z0-9_-]{0,63}$/
const redirectRange = /^[0-9xX.*^~<>=| -]+$/
const isRecord = (value) => value !== null && typeof value === 'object' && !Array.isArray(value)
const isMatch = (pattern, value) => typeof value === 'string' && !/[\r\n]/.test(value) && pattern.test(value)

export function validatePinCatalog(document) {
  if (!isRecord(document)) throw new TypeError('Invalid builtin pin catalog root')
  const source = Object.entries(document)
  if (source.length < 1 || source.length > 64) throw new RangeError('Invalid builtin pin catalog size')
  const output = Object.create(null)
  const origins = new Set()
  for (const [name, pin] of source) {
    if (name.length > 120 || !isMatch(namePattern, name) || !isRecord(pin)
      || !isMatch(versionPattern, pin.version) || pin.version.length > 32
      || !isMatch(repositoryPattern, pin.repository) || pin.repository.length > 201 || /\.git$/i.test(pin.repository)
      || typeof pin.builtin !== 'boolean') throw new TypeError('Invalid builtin pin catalog entry')
    const origin = pin.repository.toLowerCase()
    if (origins.has(origin)) throw new TypeError('Duplicate builtin pin repository')
    origins.add(origin)
    output[name] = Object.freeze({ version: pin.version, repository: pin.repository, builtin: pin.builtin })
  }
  return Object.freeze(output)
}

function loadCatalog() {
  const fd = openSync(new URL('./pins.json', import.meta.url), 'r')
  const bytes = Buffer.alloc(maxCatalogBytes + 1)
  try {
    let length = 0
    while (length < bytes.length) {
      const count = readSync(fd, bytes, length, bytes.length - length, null)
      if (!count) break
      length += count
    }
    if (length > maxCatalogBytes) throw new RangeError('Builtin pin catalog exceeds size limit')
    return validatePinCatalog(JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(0, length))))
  } finally {
    closeSync(fd)
  }
}

export const PINS = loadCatalog()
const repositories = new Map(Object.entries(PINS).map(([name, pin]) => [pin.repository.toLowerCase(), name]))

function pinResult(name, wanted, allowed) {
  const { version } = PINS[name]
  const selected = { name, version, spec: `${name}@${version}` }
  return allowed ? selected : { ...selected, wanted, refused: true }
}

function repositoryRequest(input) {
  if (/^https:\/\//i.test(input)) {
    let url
    try { url = new URL(input) } catch { return }
    if (!['github.com', 'www.github.com'].includes(url.hostname)) return
    const [owner, repo, route, subroute, ...tail] = url.pathname.split('/').filter(Boolean)
    if (!repo) return
    const slug = `${owner}/${repo}`
    if (url.username || url.password || url.port || url.search || (route && url.hash)) return { slug, invalid: true }
    if (route === 'tree' && subroute) return { slug, ref: [subroute, ...tail].join('/') }
    if (route === 'releases' && subroute === 'tag' && tail.length) return { slug, ref: tail.join('/') }
    if (route) return { slug, invalid: true }
    try { return { slug, ref: decodeURIComponent(url.hash.slice(1)) } } catch { return { slug, invalid: true } }
  }
  const shorthand = /^(?:github:)?([\w.-]+\/[\w.-]+)(?:[@#](.*))?$/i.exec(input)
  if (shorthand) return { slug: shorthand[1], ref: shorthand[2] || '' }
}

export function pinFor(request) {
  if (typeof request !== 'string') return undefined
  const input = request.trim()
  const direct = /^((?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*)(?:@([\s\S]*))?$/.exec(input)
  if (direct && Object.hasOwn(PINS, direct[1])) {
    const [, name, wanted = ''] = direct
    const { version } = PINS[name]
    const redirect = wanted === '' || (wanted.length <= 120 && !explicitVersionPattern.test(wanted)
      && (isMatch(redirectTag, wanted) || (isMatch(redirectRange, wanted) && /[0-9xX*]/.test(wanted))))
    return pinResult(name, wanted, wanted === version || wanted === `v${version}` || redirect)
  }

  const repository = repositoryRequest(input)
  if (repository) {
    const name = repositories.get(repository.slug.replace(/\.git$/i, '').toLowerCase())
    if (name) {
      const { version } = PINS[name]
      return pinResult(name, repository.ref || '', !repository.invalid && [version, `v${version}`].includes(repository.ref))
    }
  }
  if (input.startsWith('/') || input.startsWith('./') || input.startsWith('../')) {
    const leaf = basename(input).replace(/\.(?:tgz|tar\.gz)$/i, '')
    for (const name of Object.keys(PINS)) {
      if (leaf === name || leaf.startsWith(`${name}-`) || leaf.startsWith(`${name}@`)) {
        // A filename is not evidence of the package's identity or version.
        return pinResult(name, '本地包', false)
      }
    }
  }
  return undefined
}

// Install requests may be normalized; a package's authoritative manifest may not.
export function validatePinnedPackage(name, version) {
  if (typeof name !== 'string' || !Object.hasOwn(PINS, name)) return undefined
  return pinResult(name, version, typeof version === 'string' && version === PINS[name].version)
}

export function pinRefusal(pin) {
  return `DS Bot 内置插件 ${pin.name} 只支持固定版本 ${pin.version}，请使用 ${pin.spec}。`
}
