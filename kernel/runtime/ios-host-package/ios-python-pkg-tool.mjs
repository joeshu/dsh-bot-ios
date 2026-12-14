import crypto from 'node:crypto'
import fs from 'node:fs'
import path from 'node:path'
import zlib from 'node:zlib'
import { defineTool } from '@deepseek-ai/dsh-tools'
import { iosHost } from './index.mjs'
import { getOptionalService, isPrivateSession, resolveSessionBridgeContext } from './turn-context.mjs'

const MAX_WHEEL_BYTES = 15 * 1024 * 1024 // 15 MiB
const MAX_EXPANDED_BYTES = 64 * 1024 * 1024
const MAX_ENTRY_BYTES = 16 * 1024 * 1024
const MAX_METADATA_BYTES = 16 * 1024 * 1024
const BLOCKED_BINARY_EXTS = new Set(['.so', '.dylib', '.dll', '.pyd', '.exe', '.o', '.a', '.framework'])
const PKG_NAME_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/

const outputSchema = {
  type: 'object',
  properties: { output: { type: 'string', required: true } },
  additionalProperties: false,
}

/**
 * Pure-JS minimal ZIP extractor (supports Store method 0 and Deflate method 8)
 * with zip-slip path traversal rejection and native-binary extension blocking.
 */
export function extractPurePythonWheel(zipBuffer, destDir) {
  const buf = Buffer.isBuffer(zipBuffer) ? zipBuffer : Buffer.from(zipBuffer)
  // Locate End of Central Directory (EOCD) signature 0x06054b50
  let eocdOffset = -1
  const minOffset = Math.max(0, buf.length - 65_557)
  for (let i = buf.length - 22; i >= minOffset; i -= 1) {
    if (buf.readUInt32LE(i) === 0x06054b50) {
      eocdOffset = i
      break
    }
  }
  if (eocdOffset < 0) throw new Error('Invalid wheel archive: missing ZIP EOCD header.')

  const entryCount = buf.readUInt16LE(eocdOffset + 10)
  const cdOffset = buf.readUInt32LE(eocdOffset + 16)
  if (entryCount > 4_000) throw new Error('Wheel contains too many entries (> 4,000).')

  const rootReal = path.resolve(destDir)
  fs.mkdirSync(rootReal, { recursive: true })
  const rootInfo = fs.lstatSync(rootReal)
  if (rootInfo.isSymbolicLink() || !rootInfo.isDirectory()) throw new Error('Python package root must be a regular directory.')
  const extracted = []
  let pos = cdOffset
  let expandedBytes = 0
  const seen = new Set()

  for (let idx = 0; idx < entryCount; idx += 1) {
    if (pos + 46 > buf.length || buf.readUInt32LE(pos) !== 0x02014b50) {
      throw new Error('Corrupt wheel central directory.')
    }
    const flags = buf.readUInt16LE(pos + 8)
    const method = buf.readUInt16LE(pos + 10)
    const compSize = buf.readUInt32LE(pos + 20)
    const uncompSize = buf.readUInt32LE(pos + 24)
    const nameLen = buf.readUInt16LE(pos + 28)
    const extraLen = buf.readUInt16LE(pos + 30)
    const commentLen = buf.readUInt16LE(pos + 32)
    const externalAttributes = buf.readUInt32LE(pos + 38)
    const localHeaderOffset = buf.readUInt32LE(pos + 42)
    if (pos + 46 + nameLen + extraLen + commentLen > buf.length) throw new Error('Corrupt wheel entry.')
    const entryName = buf.toString('utf8', pos + 46, pos + 46 + nameLen)
    pos += 46 + nameLen + extraLen + commentLen

    if (!entryName || entryName.endsWith('/')) continue
    if (flags & 1) throw new Error('Encrypted wheel entries are not supported.')
    if (((externalAttributes >>> 16) & 0o170000) === 0o120000) throw new Error('Wheel symlinks are not supported.')
    if (seen.has(entryName)) throw new Error(`Duplicate wheel entry: ${entryName}`)
    seen.add(entryName)
    if (entryName.includes('\u0000') || entryName.startsWith('/') || entryName.includes('..')) {
      throw new Error(`Unsafe wheel entry path rejected: ${entryName}`)
    }
    const ext = path.extname(entryName).toLowerCase()
    if (BLOCKED_BINARY_EXTS.has(ext)) {
      throw new Error(`Native binary '${entryName}' is not allowed on iOS (only pure-Python *-none-any.whl packages are supported).`)
    }
    expandedBytes += uncompSize
    if (expandedBytes > MAX_EXPANDED_BYTES) throw new Error('Wheel exceeds the 64 MiB expanded size limit.')
    if (uncompSize > MAX_ENTRY_BYTES) {
      throw new Error(`Wheel entry '${entryName}' exceeds 16 MiB limit.`)
    }

    const targetPath = path.resolve(rootReal, entryName)
    if (!targetPath.startsWith(rootReal + path.sep)) {
      throw new Error(`Zip-slip path rejected: ${entryName}`)
    }

    if (localHeaderOffset + 30 > buf.length || buf.readUInt32LE(localHeaderOffset) !== 0x04034b50) {
      throw new Error(`Corrupt local file header for '${entryName}'.`)
    }
    const lhNameLen = buf.readUInt16LE(localHeaderOffset + 26)
    const lhExtraLen = buf.readUInt16LE(localHeaderOffset + 28)
    const dataStart = localHeaderOffset + 30 + lhNameLen + lhExtraLen
    if (dataStart + compSize > buf.length) throw new Error(`Truncated wheel entry '${entryName}'.`)
    const rawSlice = buf.subarray(dataStart, dataStart + compSize)

    let content
    if (method === 0) {
      content = rawSlice
    } else if (method === 8) {
      content = zlib.inflateRawSync(rawSlice, { maxOutputLength: Math.min(MAX_ENTRY_BYTES, uncompSize) + 1 })
    } else {
      throw new Error(`Unsupported ZIP compression method ${method} for '${entryName}'.`)
    }

    if (content.length !== uncompSize) throw new Error(`Invalid expanded size for '${entryName}'.`)
    const relativeParent = path.relative(rootReal, path.dirname(targetPath))
    let current = rootReal
    for (const component of relativeParent.split(path.sep).filter(Boolean)) {
      current = path.join(current, component)
      if (fs.lstatSync(current, { throwIfNoEntry: false })?.isSymbolicLink()) throw new Error('Wheel target contains a symlink.')
    }
    if (fs.lstatSync(targetPath, { throwIfNoEntry: false })?.isSymbolicLink()) throw new Error('Wheel target contains a symlink.')
    fs.mkdirSync(path.dirname(targetPath), { recursive: true })
    fs.writeFileSync(targetPath, content)
    extracted.push(entryName)
  }

  return extracted
}

export function recoverPackageDirectory(directory) {
  const target = path.resolve(directory)
  const backup = `${target}.dsbot-backup`
  const targetInfo = fs.lstatSync(target, { throwIfNoEntry: false })
  const backupInfo = fs.lstatSync(backup, { throwIfNoEntry: false })
  if (backupInfo && (backupInfo.isSymbolicLink() || !backupInfo.isDirectory())) {
    throw new Error('Python package recovery backup is not a regular directory.')
  }
  if (targetInfo && (targetInfo.isSymbolicLink() || !targetInfo.isDirectory())) {
    throw new Error('Python site-packages path is not a regular directory.')
  }
  if (backupInfo && !targetInfo) {
    fs.renameSync(backup, target)
  } else if (backupInfo) {
    retirePackageBackup(backup)
  }
  try { fs.rmSync(`${backup}.cleanup`, { recursive: true, force: true }) } catch {}
  try { fs.rmSync(`${target}.dsbot-staging`, { recursive: true, force: true }) } catch {}
  fs.mkdirSync(target, { recursive: true })
  const recoveredInfo = fs.lstatSync(target)
  if (recoveredInfo.isSymbolicLink() || !recoveredInfo.isDirectory()) {
    throw new Error('Python site-packages path is not a regular directory.')
  }
  return target
}

// The validated live directory is committed as soon as its rename succeeds.
function retirePackageBackup(backup) {
  const cleanup = `${backup}.cleanup`
  try {
    fs.rmSync(cleanup, { recursive: true, force: true })
    fs.renameSync(backup, cleanup)
    fs.rmSync(cleanup, { recursive: true, force: true })
  } catch {
    // The next recovery pass retries cleanup without replacing the live directory.
  }
}

async function resolveSitePackagesDir() {
  try {
    const { rpc } = iosHost()
    if (rpc && typeof rpc.request === 'function') {
      const res = await rpc.request('native.python.site_packages', {}, 5_000)
      if (res?.path) return String(res.path)
    }
  } catch (error) {
    if (process.env.DS_BOT_IOS_HOST === '1') throw error
  }
  if (process.env.DS_BOT_IOS_HOST === '1') throw new Error('原生 Python 软件包目录不可用。')
  const fallbackBase = process.env.DS_BOT_PYTHON_SITE_PACKAGES
    || (process.env.DSH_HOME ? path.join(process.env.DSH_HOME, 'python-site-packages') : '')
  if (fallbackBase) {
    return recoverPackageDirectory(fallbackBase)
  }
  throw new Error('无法解析持久化 Python site-packages 目录。')
}

const MAX_TRANSITIVE_WHEELS = 8

function normalizePkgName(name) {
  return String(name ?? '').trim().toLowerCase().replace(/[-_.]+/g, '-')
}

function listInstalledPackages(sitePackagesDir) {
  if (!sitePackagesDir || !fs.existsSync(sitePackagesDir)) return []
  const entries = fs.readdirSync(sitePackagesDir, { withFileTypes: true })
  const dists = entries
    .filter((e) => e.isDirectory() && e.name.endsWith('.dist-info'))
    .map((e) => e.name.replace(/\.dist-info$/, ''))
    .sort()
  return dists
}

function listInstalledPackageNames(sitePackagesDir) {
  const names = new Set()
  for (const dist of listInstalledPackages(sitePackagesDir)) {
    const idx = dist.lastIndexOf('-')
    names.add(normalizePkgName(idx > 0 ? dist.slice(0, idx) : dist))
  }
  return names
}

/**
 * Evaluates simple PEP 508 environment markers for embedded iOS CPython 3.15.
 * Returns false for optional `extra == ...` dependencies or non-iOS/non-Darwin targets.
 */
export function evaluatePep508Marker(marker) {
  const raw = String(marker ?? '').trim()
  if (!raw) return true
  // Skip optional extras (e.g., extra == "dev")
  if (/\bextra\s*==/.test(raw)) return false
  const env = {
    os_name: 'posix',
    sys_platform: 'ios',
    platform_system: 'Darwin',
    platform_machine: 'arm64',
    implementation_name: 'cpython',
    python_version: '3.15',
    python_full_version: '3.15.0',
  }
  const compareVer = (a, b) => {
    const pa = String(a).split('.').map((n) => Number.parseInt(n, 10) || 0)
    const pb = String(b).split('.').map((n) => Number.parseInt(n, 10) || 0)
    const len = Math.max(pa.length, pb.length)
    for (let i = 0; i < len; i += 1) {
      const diff = (pa[i] ?? 0) - (pb[i] ?? 0)
      if (diff !== 0) return diff
    }
    return 0
  }
  const evalAtom = (expr) => {
    const cleaned = expr.trim().replace(/^\(+|\)+$/g, '').trim()
    const m = cleaned.match(/^([a-z_]+)\s*(==|!=|>=|<=|>|<|in|not\s+in)\s*['"]([^'"]+)['"]$/)
    if (!m) return true
    const [, key, op, rhs] = m
    const lhs = env[key]
    if (lhs === undefined) return true
    if (op === '==') return lhs === rhs
    if (op === '!=') return lhs !== rhs
    if (op === 'in') return rhs.includes(lhs)
    if (op.startsWith('not')) return !rhs.includes(lhs)
    const cmp = compareVer(lhs, rhs)
    if (op === '>=') return cmp >= 0
    if (op === '<=') return cmp <= 0
    if (op === '>') return cmp > 0
    if (op === '<') return cmp < 0
    return true
  }
  return raw.split(/\bor\b/).some((orBranch) =>
    orBranch.split(/\band\b/).every((atom) => evalAtom(atom))
  )
}

export function parseRequiresDist(requiresDist) {
  if (!Array.isArray(requiresDist)) return []
  const deps = []
  const seen = new Set()
  for (const item of requiresDist) {
    if (typeof item !== 'string') continue
    const [reqPart, markerPart] = item.split(';', 2)
    if (markerPart && !evaluatePep508Marker(markerPart)) continue
    const nameMatch = reqPart.trim().match(/^([A-Za-z0-9][A-Za-z0-9._-]{0,63})/)
    if (!nameMatch) continue
    const depName = nameMatch[1]
    const norm = normalizePkgName(depName)
    if (!seen.has(norm)) {
      seen.add(norm)
      deps.push(depName)
    }
  }
  return deps
}

async function resolveWheel(pkgName, version, signal) {
  const safeName = String(pkgName ?? '').trim()
  if (!PKG_NAME_RE.test(safeName)) {
    throw new TypeError(`Invalid PyPI package name: ${safeName}`)
  }
  const safeVer = version ? String(version).trim() : ''
  const metaUrl = safeVer
    ? `https://pypi.org/pypi/${encodeURIComponent(safeName)}/${encodeURIComponent(safeVer)}/json`
    : `https://pypi.org/pypi/${encodeURIComponent(safeName)}/json`

  const metaResp = await fetch(metaUrl, { signal, headers: { Accept: 'application/json' }, redirect: 'error' })
  if (!metaResp.ok) {
    throw new Error(`PyPI metadata lookup failed (HTTP ${metaResp.status}) for ${safeName}${safeVer ? `==${safeVer}` : ''}.`)
  }
  if (!metaResp.body) throw new Error('PyPI metadata response has no body.')
  const metadataChunks = []
  let metadataBytes = 0
  for await (const chunk of metaResp.body) {
    metadataBytes += chunk.length
    if (metadataBytes > MAX_METADATA_BYTES) throw new Error('PyPI metadata exceeds the 16 MiB limit.')
    metadataChunks.push(Buffer.from(chunk))
  }
  let meta
  try { meta = JSON.parse(Buffer.concat(metadataChunks, metadataBytes).toString('utf8')) }
  catch { throw new Error('PyPI returned invalid package metadata.') }
  const resolvedVersion = meta?.info?.version
  if (typeof resolvedVersion !== 'string' || !resolvedVersion.trim()) throw new Error('PyPI metadata has no version.')
  const urls = Array.isArray(meta?.urls) ? meta.urls : []
  const wheel = urls.find((u) =>
    u?.packagetype === 'bdist_wheel'
    && typeof u?.filename === 'string'
    && u.filename.endsWith('-none-any.whl')
  )
  if (!wheel || !wheel.url) {
    throw new Error(`Package '${safeName}' (${resolvedVersion}) has no pure-Python (*-none-any.whl) wheel on PyPI. Native C-extension wheels cannot be dynamically loaded on iOS.`)
  }
  let wheelURL
  try { wheelURL = new URL(wheel.url) } catch { throw new Error('PyPI returned an invalid wheel URL.') }
  if (wheelURL.protocol !== 'https:' || wheelURL.hostname !== 'files.pythonhosted.org'
      || (wheelURL.port && wheelURL.port !== '443') || wheelURL.username || wheelURL.password) {
    throw new Error('PyPI returned a wheel URL outside the official HTTPS file host.')
  }
  if (Number(wheel.size ?? 0) > MAX_WHEEL_BYTES) {
    throw new Error(`Wheel '${wheel.filename}' exceeds the 15 MiB size limit.`)
  }

  if (!/^[a-fA-F0-9]{64}$/.test(String(wheel?.digests?.sha256 ?? ''))) {
    throw new Error(`Wheel '${wheel.filename}' has no valid SHA-256 digest.`)
  }
  const requiresDist = parseRequiresDist(meta?.info?.requires_dist)
  return { name: safeName, version: String(resolvedVersion), wheel, requiresDist }
}

/**
 * Resolves the requested pure-Python package plus any missing transitive pure-Python
 * dependencies (up to MAX_TRANSITIVE_WHEELS = 8) in BFS order.
 */
export async function resolveDistributionPlan(pkgName, version, sitePackagesDir, signal, { includeDeps = true } = {}) {
  const installedNames = listInstalledPackageNames(sitePackagesDir)
  const root = await resolveWheel(pkgName, version, signal)
  const plan = [root]
  const visited = new Set([normalizePkgName(root.name)])
  if (!includeDeps) return plan

  const queue = [...(root.requiresDist ?? [])]
  while (queue.length > 0) {
    signal?.throwIfAborted?.()
    const dep = queue.shift()
    const norm = normalizePkgName(dep)
    if (visited.has(norm) || installedNames.has(norm)) continue
    if (plan.length >= MAX_TRANSITIVE_WHEELS) {
      throw new Error(`Package '${pkgName}' requires more than ${MAX_TRANSITIVE_WHEELS} transitive wheels; install core dependencies explicitly.`)
    }
    visited.add(norm)
    let depDist
    try {
      depDist = await resolveWheel(dep, undefined, signal)
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err)
      throw new Error(`传递依赖 '${dep}' 无法解析为纯 Python Wheel：${msg}`)
    }
    plan.push(depDist)
    for (const nextDep of depDist.requiresDist ?? []) {
      const nextNorm = normalizePkgName(nextDep)
      if (!visited.has(nextNorm) && !installedNames.has(nextNorm)) {
        queue.push(nextDep)
      }
    }
  }
  return plan
}

async function downloadAndVerifyWheel(distribution, signal) {
  const { wheel } = distribution
  const whlResp = await fetch(wheel.url, { signal, redirect: 'error' })
  if (!whlResp.ok) {
    throw new Error(`Failed to download wheel '${wheel.filename}' (HTTP ${whlResp.status}).`)
  }
  if (!whlResp.body) throw new Error('Wheel response has no body.')
  const chunks = []
  let bytes = 0
  for await (const chunk of whlResp.body) {
    bytes += chunk.length
    if (bytes > MAX_WHEEL_BYTES) throw new Error(`Downloaded wheel '${wheel.filename}' exceeds 15 MiB.`)
    chunks.push(Buffer.from(chunk))
  }
  const whlBuf = Buffer.concat(chunks, bytes)
  const expectedSha256 = String(wheel.digests.sha256).toLowerCase()
  const actualSha256 = crypto.createHash('sha256').update(whlBuf).digest('hex')
  if (actualSha256 !== expectedSha256) throw new Error(`SHA-256 checksum mismatch for '${wheel.filename}'.`)
  signal?.throwIfAborted?.()
  return whlBuf
}

async function withPackageLease(signal, fn) {
  const { rpc } = iosHost()
  const requiresLease = process.env.DS_BOT_IOS_HOST === '1'
  if (requiresLease && typeof rpc?.request !== 'function') throw new Error('Native Python package lock is unavailable.')
  const leaseId = crypto.randomUUID()
  try {
    if (requiresLease) {
      await rpc.request('native.python.package.begin', { id: leaseId }, 190_000, signal)
      signal?.throwIfAborted?.()
    }
    return await fn()
  } finally {
    if (requiresLease) await rpc.request('native.python.package.end', { id: leaseId }, 5_000).catch(() => {})
  }
}

async function installPurePythonPlanFromPyPI(distributions, sitePackagesDir, signal) {
  const prepared = []
  for (const dist of distributions) {
    const whlBuf = await downloadAndVerifyWheel(dist, signal)
    prepared.push({ distribution: dist, whlBuf })
  }
  return withPackageLease(signal, () => installPreparedWheels(prepared, sitePackagesDir, signal))
}

export function installPreparedWheel(distribution, sitePackagesDir, whlBuf, signal) {
  const results = installPreparedWheels([{ distribution, whlBuf }], sitePackagesDir, signal)
  return results[0]
}

export function installPreparedWheels(preparedList, sitePackagesDir, signal) {
  const target = path.resolve(sitePackagesDir)
  const backup = `${target}.dsbot-backup`
  recoverPackageDirectory(target)
  const staging = `${target}.dsbot-staging`
  fs.mkdirSync(staging)
  const summaries = []
  try {
    if (fs.existsSync(target)) fs.cpSync(target, staging, { recursive: true, force: true })
    for (const { distribution, whlBuf } of preparedList) {
      const extracted = extractPurePythonWheel(whlBuf, staging)
      summaries.push({
        name: distribution.name,
        version: distribution.version,
        filename: distribution.wheel.filename,
        fileCount: extracted.length,
        sitePackagesDir,
      })
    }
    signal?.throwIfAborted?.()
    const hadTarget = fs.existsSync(target)
    if (fs.existsSync(backup)) throw new Error('Could not retire the previous Python package backup.')
    if (hadTarget) fs.renameSync(target, backup)
    try {
      fs.renameSync(staging, target)
    } catch (error) {
      if (hadTarget) fs.renameSync(backup, target)
      throw error
    }
    if (hadTarget) retirePackageBackup(backup)
  } finally {
    fs.rmSync(staging, { recursive: true, force: true })
  }
  return summaries
}

/**
 * Atomically removes an installed pure-Python distribution using its `.dist-info/RECORD`
 * manifest (with safe path containment and fallback directory cleanup).
 */
export function uninstallInstalledPackage(pkgName, sitePackagesDir, signal) {
  const target = path.resolve(sitePackagesDir)
  const norm = normalizePkgName(pkgName)
  const backup = `${target}.dsbot-backup`
  recoverPackageDirectory(target)

  const dists = listInstalledPackages(target)
  const matchedDist = dists.find((d) => {
    const idx = d.lastIndexOf('-')
    return normalizePkgName(idx > 0 ? d.slice(0, idx) : d) === norm
  })
  if (!matchedDist) {
    throw new Error(`未找到已安装的纯 Python 包 '${pkgName}'。`)
  }

  const staging = `${target}.dsbot-staging`
  fs.mkdirSync(staging)
  let removedCount = 0
  try {
    fs.cpSync(target, staging, { recursive: true, force: true })
    const distInfoDir = path.join(staging, `${matchedDist}.dist-info`)
    const recordPath = path.join(distInfoDir, 'RECORD')
    const relPaths = new Set()
    if (fs.existsSync(recordPath)) {
      const lines = fs.readFileSync(recordPath, 'utf8').split(/\r?\n/)
      for (const line of lines) {
        const rel = line.split(',')[0]?.trim()
        if (!rel || rel.startsWith('/') || rel.includes('..') || rel.includes('\u0000')) continue
        relPaths.add(rel)
      }
    }
    for (const rel of relPaths) {
      const abs = path.resolve(staging, rel)
      if (!abs.startsWith(staging + path.sep)) continue
      if (fs.existsSync(abs)) {
        fs.rmSync(abs, { recursive: true, force: true })
        removedCount += 1
      }
    }
    if (fs.existsSync(distInfoDir)) {
      fs.rmSync(distInfoDir, { recursive: true, force: true })
      removedCount += 1
    }
    // Remove empty parent directories left behind
    const topPkg = norm.replace(/-/g, '_')
    for (const candidate of [path.join(staging, topPkg), path.join(staging, `${topPkg}.py`)]) {
      if (fs.existsSync(candidate)) {
        const stat = fs.lstatSync(candidate)
        if (stat.isFile() && relPaths.size === 0) {
          fs.rmSync(candidate, { force: true })
          removedCount += 1
        } else if (stat.isDirectory() && (relPaths.size === 0 || fs.readdirSync(candidate).length === 0)) {
          fs.rmSync(candidate, { recursive: true, force: true })
          removedCount += 1
        }
      }
    }
    signal?.throwIfAborted?.()
    if (fs.existsSync(backup)) throw new Error('Could not retire the previous Python package backup.')
    fs.renameSync(target, backup)
    try {
      fs.renameSync(staging, target)
    } catch (error) {
      fs.renameSync(backup, target)
      throw error
    }
    retirePackageBackup(backup)
  } finally {
    fs.rmSync(staging, { recursive: true, force: true })
  }
  return { dist: matchedDist, removedCount, sitePackagesDir }
}

// Native Workbench only. The Swift confirmation sheet displays the exact
// artifact. Never accept a wheel URL, filesystem path or script from the UI.
export function registerWorkbenchPackages(rpc) {
  const plans = new Map()
  rpc.handle('workbench.python.list', async () => {
    const dir = await resolveSitePackagesDir()
    return { packages: listInstalledPackages(dir), sitePackagesDir: dir }
  })
  rpc.handle('workbench.python.prepare', async ({ name, version } = {}) => {
    const safeName = String(name ?? '').trim()
    if (!PKG_NAME_RE.test(safeName)) throw new Error('Unsupported workbench package')
    const dir = await resolveSitePackagesDir()
    const distributions = await resolveDistributionPlan(safeName, version, dir, AbortSignal.timeout(25000))
    const primary = distributions[0]
    for (const [id, plan] of plans) if (plan.expires <= Date.now()) plans.delete(id)
    if (plans.size >= 32) plans.delete(plans.keys().next().value)
    const token = crypto.randomUUID()
    plans.set(token, { distributions, primaryName: safeName, expires: Date.now() + 300000 })
    return {
      token,
      name: primary.name,
      version: primary.version,
      filename: primary.wheel.filename,
      sha256: primary.wheel.digests.sha256,
      size: primary.wheel.size ?? null,
      dependencies: distributions.slice(1).map((d) => ({
        name: d.name,
        version: d.version,
        filename: d.wheel.filename,
        sha256: d.wheel.digests.sha256,
      })),
    }
  })
  rpc.handle('workbench.python.install', async ({ token, name } = {}) => {
    const plan = plans.get(token)
    plans.delete(token)
    if (!plan || plan.expires <= Date.now() || plan.primaryName !== name) {
      throw new Error('安装清单已过期，请重新确认。')
    }
    const dir = await resolveSitePackagesDir()
    const installed = await installPurePythonPlanFromPyPI(plan.distributions, dir, AbortSignal.timeout(230000))
    if (installed.length === 1) {
      return { name: installed[0].name, version: installed[0].version }
    }
    return {
      name: installed[0].name,
      version: installed[0].version,
      installedCount: installed.length,
    }
  })
  rpc.handle('workbench.python.uninstall', async ({ name } = {}) => {
    const safeName = String(name ?? '').trim()
    if (!PKG_NAME_RE.test(safeName)) throw new Error('无效的 PyPI 包名')
    const dir = await resolveSitePackagesDir()
    return withPackageLease(AbortSignal.timeout(60000), () => uninstallInstalledPackage(safeName, dir))
  })
}

export function mountIOSPythonPkgTool(ctx) {
  const remove = ctx.tools.register(defineTool({
    name: 'python_pkg',
    description: 'Manage pure-Python (*-none-any.whl) packages in the persistent iOS Route C Python site-packages directory (e.g., openpyxl, pypdf, beautifulsoup4, pyyaml, jinja2, tabulate, sympy, qrcode). Supports action="list", "install" (auto-resolves up to 8 missing pure-Python transitive dependencies in one consolidated SHA-256 approval), "upgrade", or "uninstall". Newly installed packages hot-reload immediately without restarting the app. Native C-extension wheels are blocked for iOS compliance.',
    parameters: {
      action: { type: 'string', required: true, description: '"list", "install", "upgrade", or "uninstall".' },
      packageName: { type: 'string', description: 'PyPI package name when action is "install", "upgrade", or "uninstall".' },
      version: { type: 'string', description: 'Optional exact version pin (e.g. "6.0.2").' },
    },
    output: { schema: outputSchema, render: (_args, value) => [{ type: 'text', text: value.output }] },
    // Allow the ten-minute approval window plus a bounded Python lock wait and
    // the actual download/install transaction.
    timeoutMs: 15 * 60_000,
    async execute(args, exec) {
      const { runtime } = iosHost()
      const session = exec?.agent?.session
      const bridgeCtx = resolveSessionBridgeContext(ctx, runtime, session)
      if (bridgeCtx && isPrivateSession(runtime, bridgeCtx.rootSessionId)) {
        throw new Error('私密会话已禁止管理 Python 第三方包。')
      }
      const action = String(args?.action ?? 'list').trim().toLowerCase()
      const sitePackagesDir = await resolveSitePackagesDir()
      if (action === 'list') {
        const pkgs = listInstalledPackages(sitePackagesDir)
        return {
          output: pkgs.length > 0
            ? `已安装的纯 Python 包（${pkgs.length} 个，路径：${sitePackagesDir}）：\n${pkgs.map((p) => `- ${p}`).join('\n')}`
            : `当前尚未安装第三方纯 Python 包（持久化目录已就绪：${sitePackagesDir}）。`,
        }
      }
      if (action !== 'install' && action !== 'upgrade' && action !== 'uninstall') {
        throw new TypeError(`Unsupported python_pkg action '${action}'. Use "list", "install", "upgrade", or "uninstall".`)
      }
      if (bridgeCtx?.permissionMode === 'readOnly') {
        throw new Error(`只读保护模式已拦截 python_pkg ${action}。`)
      }
      const pkgName = String(args?.packageName ?? '').trim()
      if (!PKG_NAME_RE.test(pkgName)) {
        throw new TypeError('packageName must be a valid PyPI package identifier.')
      }
      const approvalService = getOptionalService(ctx, 'approval')
      if (!approvalService || typeof approvalService.request !== 'function') {
        throw new Error('Python package approval service is unavailable.')
      }

      if (action === 'uninstall') {
        const outcome = await approvalService.request({
          agent: exec.agent,
          toolName: 'python_pkg',
          ...(exec.callId ? { callId: exec.callId } : {}),
          reason: `Uninstall pure-Python package '${pkgName}' from persistent site-packages`,
          displayReason: `允许从持久化 Python 环境卸载包 \`${pkgName}\`？`,
          signal: exec.signal,
        })
        if (outcome !== 'allowed-once' && outcome !== 'allowed-session') {
          throw new Error('User did not approve python_pkg uninstall.')
        }
        try {
          const res = await withPackageLease(exec.signal, () => uninstallInstalledPackage(pkgName, sitePackagesDir, exec.signal))
          return {
            output: `已卸载纯 Python 包 ${res.dist}（移除 ${res.removedCount} 项），下次 Python 执行将自动刷新模块缓存。`,
          }
        } catch (err) {
          const detail = err instanceof Error ? err.message : String(err)
          throw new Error(`python_pkg uninstall '${pkgName}' 失败：${detail}`)
        }
      }

      const distributions = await resolveDistributionPlan(pkgName, args?.version, sitePackagesDir, exec.signal)
      const primary = distributions[0]
      const manifestLines = distributions.map((d, i) => {
        const declaredSize = Number(d.wheel.size)
        const sizeLabel = Number.isFinite(declaredSize) && declaredSize > 0
          ? `${(declaredSize / (1024 * 1024)).toFixed(2)} MiB`
          : '未提供'
        const tag = i === 0 ? '主包' : '依赖'
        return `- [${tag}] ${d.name}==${d.version} (${d.wheel.filename}, ${sizeLabel})\n  SHA-256: ${String(d.wheel.digests.sha256).toLowerCase()}`
      })
      const outcome = await approvalService.request({
        agent: exec.agent,
        toolName: 'python_pkg',
        ...(exec.callId ? { callId: exec.callId } : {}),
        reason: `Install pure-Python wheel '${pkgName}==${primary.version}'${distributions.length > 1 ? ` (+${distributions.length - 1} pure-Python deps)` : ''} from PyPI into persistent site-packages`,
        displayReason: `允许从 PyPI 下载并安装以下 ${distributions.length} 个纯 Python 包（*-none-any.whl）？\n来源：files.pythonhosted.org（HTTPS），下载后会再次校验全部 SHA-256：\n${manifestLines.join('\n')}`,
        signal: exec.signal,
      })
      if (outcome !== 'allowed-once' && outcome !== 'allowed-session') {
        throw new Error('User did not approve python_pkg install.')
      }
      try {
        exec.signal?.throwIfAborted?.()
        const installedList = await installPurePythonPlanFromPyPI(distributions, sitePackagesDir, exec.signal)
        const summary = installedList.map((item) => `${item.name}==${item.version}（${item.fileCount} 文件）`).join('、')
        return {
          output: `已安装纯 Python 包：${summary}。已启用免重启模块热加载，下次 python_exec 可直接 import。`,
        }
      } catch (err) {
        const detail = err instanceof Error
          ? `${err.message}${err.cause ? ` (${err.cause instanceof Error ? err.cause.message : String(err.cause)})` : ''}`
          : (typeof err === 'object' && err !== null ? (err.message || JSON.stringify(err)) : String(err))
        throw new Error(`python_pkg install '${pkgName}' 失败：${detail}`)
      }
    },
  }))

  ctx.effect(() => () => remove?.(), 'dsbot-ios.python-pkg-tool')
}

export const name = 'dsbot-ios-python-pkg'
export const inject = ['tools', 'approval']

export function apply(ctx) {
  mountIOSPythonPkgTool(ctx)
}

export default { name, inject, apply }
