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

function listInstalledPackages(sitePackagesDir) {
  if (!sitePackagesDir || !fs.existsSync(sitePackagesDir)) return []
  const entries = fs.readdirSync(sitePackagesDir, { withFileTypes: true })
  const dists = entries
    .filter((e) => e.isDirectory() && e.name.endsWith('.dist-info'))
    .map((e) => e.name.replace(/\.dist-info$/, ''))
    .sort()
  return dists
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
  return { name: safeName, version: String(resolvedVersion), wheel }
}

async function installPurePythonFromPyPI(distribution, sitePackagesDir, signal) {
  const { name: safeName, version: resolvedVersion, wheel } = distribution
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

  const { rpc } = iosHost()
  const requiresLease = process.env.DS_BOT_IOS_HOST === '1'
  if (requiresLease && typeof rpc?.request !== 'function') throw new Error('Native Python package lock is unavailable.')
  const leaseId = crypto.randomUUID()
  try {
    if (requiresLease) {
      await rpc.request('native.python.package.begin', { id: leaseId }, 190_000, signal)
      signal?.throwIfAborted?.()
    }
    return installPreparedWheel(distribution, sitePackagesDir, whlBuf, signal)
  } finally {
    if (requiresLease) await rpc.request('native.python.package.end', { id: leaseId }, 5_000).catch(() => {})
  }
}

export function installPreparedWheel(distribution, sitePackagesDir, whlBuf, signal) {
  const { name: safeName, version: resolvedVersion, wheel } = distribution
  const target = path.resolve(sitePackagesDir)
  const backup = `${target}.dsbot-backup`
  recoverPackageDirectory(target)
  const staging = `${target}.dsbot-staging`
  fs.mkdirSync(staging)
  let extracted
  try {
    if (fs.existsSync(target)) fs.cpSync(target, staging, { recursive: true, force: true })
    extracted = extractPurePythonWheel(whlBuf, staging)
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
  return {
    name: safeName,
    version: resolvedVersion,
    filename: wheel.filename,
    fileCount: extracted.length,
    sitePackagesDir,
  }
}

// Native Workbench only. The Swift confirmation sheet displays the exact
// artifact. Never accept a wheel URL, filesystem path or script from the UI.
export function registerWorkbenchPackages(rpc) {
  const supported = new Set(['pypdf', 'tabulate', 'et-xmlfile', 'openpyxl', 'qrcode', 'altgraph', 'macholib'])
  const plans = new Map()
  rpc.handle('workbench.python.prepare', async ({ name } = {}) => {
    if (!supported.has(name)) throw new Error('Unsupported workbench package')
    const { wheel, version } = await resolveWheel(name, undefined, AbortSignal.timeout(20000))
    for (const [id, plan] of plans) if (plan.expires <= Date.now()) plans.delete(id)
    if (plans.size >= 32) plans.delete(plans.keys().next().value)
    const token = crypto.randomUUID()
    plans.set(token, { distribution: { name, version, wheel }, expires: Date.now() + 300000 })
    return { token, name, version, filename: wheel.filename, sha256: wheel.digests.sha256, size: wheel.size ?? null }
  })
  rpc.handle('workbench.python.install', async ({ token, name } = {}) => {
    const plan = plans.get(token)
    plans.delete(token)
    if (!plan || plan.expires <= Date.now() || plan.distribution.name !== name) {
      throw new Error('安装清单已过期，请重新确认。')
    }
    const dir = await resolveSitePackagesDir()
    const result = await installPurePythonFromPyPI(plan.distribution, dir, AbortSignal.timeout(230000))
    return { name: result.name, version: result.version }
  })
}

export function mountIOSPythonPkgTool(ctx) {
  const remove = ctx.tools.register(defineTool({
    name: 'python_pkg',
    description: 'Manage pure-Python (*-none-any.whl) packages in the persistent iOS Route C Python site-packages directory (e.g., openpyxl, pypdf, beautifulsoup4, pyyaml, jinja2, tabulate, sympy, qrcode). Supports action="list" or action="install". Installs one wheel only; transitive dependencies must be requested separately. Native C-extension wheels are blocked for iOS compliance.',
    parameters: {
      action: { type: 'string', required: true, description: '"list" to view installed packages, or "install" to download & install one pure-Python wheel from PyPI; dependencies are not installed automatically.' },
      packageName: { type: 'string', description: 'PyPI package name when action="install" (e.g. "pyyaml", "openpyxl", "tabulate").' },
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
      if (action !== 'install') {
        throw new TypeError(`Unsupported python_pkg action '${action}'. Use "list" or "install".`)
      }
      if (bridgeCtx?.permissionMode === 'readOnly') {
        throw new Error('只读保护模式已拦截 python_pkg install。')
      }
      const pkgName = String(args?.packageName ?? '').trim()
      if (!PKG_NAME_RE.test(pkgName)) {
        throw new TypeError('packageName must be a valid PyPI package identifier.')
      }
      const distribution = await resolveWheel(pkgName, args?.version, exec.signal)
      const approvalService = getOptionalService(ctx, 'approval')
      if (!approvalService || typeof approvalService.request !== 'function') {
        throw new Error('Python package approval service is unavailable.')
      }
      {
        const declaredSize = Number(distribution.wheel.size)
        const sizeLabel = Number.isFinite(declaredSize) && declaredSize > 0
          ? `${(declaredSize / (1024 * 1024)).toFixed(2)} MiB`
          : '未提供（下载上限 15 MiB）'
        const outcome = await approvalService.request({
          agent: exec.agent,
          toolName: 'python_pkg',
          ...(exec.callId ? { callId: exec.callId } : {}),
          reason: `Install pure-Python wheel '${pkgName}==${distribution.version}' from PyPI into persistent site-packages`,
          displayReason: `允许从 PyPI 下载并安装纯 Python 包 \`${pkgName}\`==${distribution.version}？不会自动安装依赖。\n文件：${distribution.wheel.filename}\n来源：files.pythonhosted.org（HTTPS）\n大小：${sizeLabel}\nSHA-256：${String(distribution.wheel.digests.sha256).toLowerCase()}\n仅允许 *-none-any.whl；下载后会再次校验 SHA-256。`,
          signal: exec.signal,
        })
        if (outcome !== 'allowed-once' && outcome !== 'allowed-session') {
          throw new Error('User did not approve python_pkg install.')
        }
      }
      try {
        exec.signal?.throwIfAborted?.()
        const installed = await installPurePythonFromPyPI(distribution, sitePackagesDir, exec.signal)
        return {
          output: `已安装纯 Python 包 ${installed.name}==${installed.version}（${installed.filename}，共 ${installed.fileCount} 个文件）。如果本次 App 启动后已导入过此包，请完全退出并重新打开 App，再导入磁盘上的新版本。`,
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
