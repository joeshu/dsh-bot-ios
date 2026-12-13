import assert from 'node:assert/strict'
import crypto from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'
import zlib from 'node:zlib'
import { configureIOSHost } from '../runtime/ios-host-package/index.mjs'
import { mountIOSPythonPkgTool, extractPurePythonWheel, registerWorkbenchPackages } from '../runtime/ios-host-package/ios-python-pkg-tool.mjs'

function makeTestZip(entries) {
  const localParts = []
  const cdParts = []
  let offset = 0
  for (const { name, content, store = false } of entries) {
    const nameBuf = Buffer.from(name, 'utf8')
    const dataBuf = Buffer.isBuffer(content) ? content : Buffer.from(content, 'utf8')
    const compBuf = store ? dataBuf : zlib.deflateRawSync(dataBuf)
    const method = store ? 0 : 8

    const lh = Buffer.alloc(30)
    lh.writeUInt32LE(0x04034b50, 0)
    lh.writeUInt16LE(20, 4)
    lh.writeUInt16LE(method, 8)
    lh.writeUInt32LE(compBuf.length, 18)
    lh.writeUInt32LE(dataBuf.length, 22)
    lh.writeUInt16LE(nameBuf.length, 26)
    localParts.push(lh, nameBuf, compBuf)

    const cd = Buffer.alloc(46)
    cd.writeUInt32LE(0x02014b50, 0)
    cd.writeUInt16LE(20, 4)
    cd.writeUInt16LE(20, 6)
    cd.writeUInt16LE(method, 10)
    cd.writeUInt32LE(compBuf.length, 20)
    cd.writeUInt32LE(dataBuf.length, 24)
    cd.writeUInt16LE(nameBuf.length, 28)
    cd.writeUInt32LE(offset, 42)
    cdParts.push(cd, nameBuf)

    offset += lh.length + nameBuf.length + compBuf.length
  }
  const cdBuf = Buffer.concat(cdParts)
  const eocd = Buffer.alloc(22)
  eocd.writeUInt32LE(0x06054b50, 0)
  eocd.writeUInt16LE(entries.length, 8)
  eocd.writeUInt16LE(entries.length, 10)
  eocd.writeUInt32LE(cdBuf.length, 12)
  eocd.writeUInt32LE(offset, 16)
  return Buffer.concat([...localParts, cdBuf, eocd])
}

test('package install approves the resolved version, verifies digest and preserves old files on error', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsbot-pkg-'))
  const site = path.join(root, 'site-packages')
  fs.mkdirSync(site)
  fs.writeFileSync(path.join(site, 'existing.py'), 'old')
  const wheel = makeTestZip([{ name: 'example/__init__.py', content: 'new' }])
  const hash = crypto.createHash('sha256').update(wheel).digest('hex')
  const previousFetch = globalThis.fetch
  const previousHost = process.env.DS_BOT_IOS_HOST
  process.env.DS_BOT_IOS_HOST = '1'
  let approvals = []
  let calls = []
  let body = wheel
  let digest = hash
  configureIOSHost({
    rpc: { request: async (method, params) => {
      calls.push({ method, params })
      if (method === 'native.python.site_packages') return { path: site }
      return { acquired: true }
    } }, runtime: {}, workspace: root,
  })
  globalThis.fetch = async url => String(url).includes('pypi.org/pypi/')
    ? new Response(JSON.stringify({ info: { version: '1.2.3' }, urls: [{ packagetype: 'bdist_wheel', filename: 'example-1.2.3-py3-none-any.whl', url: 'https://files.pythonhosted.org/wheel', digests: { sha256: digest } }] }))
    : new Response(body)
  const tools = new Map()
  mountIOSPythonPkgTool({
    tools: { register(tool) { tools.set(tool.name, tool); return () => {} } },
    approval: { async request(options) { approvals.push(options.displayReason); return 'allowed-once' } },
    effect() {},
  })
  try {
    const execute = tools.get('python_pkg').execute
    const execution = { agent: { session: { id: 'test' } } }
    await execute({ action: 'install', packageName: 'example' }, execution)
    assert.match(approvals[0], /1\.2\.3/)
    assert.equal(fs.readFileSync(path.join(site, 'existing.py'), 'utf8'), 'old')
    assert.equal(fs.readFileSync(path.join(site, 'example/__init__.py'), 'utf8'), 'new')
    assert.deepEqual(calls.filter(c => c.method.startsWith('native.python.package.')).map(c => c.method), ['native.python.package.begin', 'native.python.package.end'])
    body = makeTestZip([{ name: 'example/__init__.py', content: 'bad' }, { name: '../escape.py', content: 'x' }])
    digest = crypto.createHash('sha256').update(body).digest('hex')
    await assert.rejects(execute({ action: 'install', packageName: 'example' }, execution), /Unsafe wheel entry/)
    assert.equal(fs.readFileSync(path.join(site, 'example/__init__.py'), 'utf8'), 'new')
    digest = ''
    await assert.rejects(execute({ action: 'install', packageName: 'example' }, execution), /no valid SHA-256/)
  } finally {
    globalThis.fetch = previousFetch
    if (previousHost === undefined) delete process.env.DS_BOT_IOS_HOST
    else process.env.DS_BOT_IOS_HOST = previousHost
    fs.rmSync(root, { recursive: true, force: true })
  }
})

test('wheel extraction rejects duplicate entries and oversized expansion', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsbot-pkg-zip-'))
  try {
    const duplicate = makeTestZip([{ name: 'x.py', content: '1' }, { name: 'x.py', content: '2' }])
    assert.throws(() => extractPurePythonWheel(duplicate, root), /Duplicate/)
    const oversized = makeTestZip([{ name: 'large.py', content: 'x' }])
    const offset = oversized.indexOf(Buffer.from([0x50, 0x4b, 0x01, 0x02]))
    oversized.writeUInt32LE(17 * 1024 * 1024, offset + 24)
    assert.throws(() => extractPurePythonWheel(oversized, root), /16 MiB/)
  } finally { fs.rmSync(root, { recursive: true, force: true }) }
})

test('a fresh process recovers real package files after SIGKILL during rotation or cleanup', async () => {
  const { spawnSync } = await import('node:child_process')
  const moduleURL = new URL('../runtime/ios-host-package/ios-python-pkg-tool.mjs', import.meta.url).href
  const wheel = makeTestZip([
    { name: 'example.py', content: 'new' },
    { name: 'installed.py', content: 'complete' },
  ]).toString('base64')
  const code = `
    import fs from 'node:fs'
    import path from 'node:path'
    import { installPreparedWheel, recoverPackageDirectory } from ${JSON.stringify(moduleURL)}
    const [target, phase, wheel] = process.argv.slice(1)
    if (phase === 'recover') {
      recoverPackageDirectory(target)
    } else {
      const backup = target + '.dsbot-backup'
      const cleanup = backup + '.cleanup'
      const rename = fs.renameSync
      const remove = fs.rmSync
      const die = () => process.kill(process.pid, 'SIGKILL')
      fs.renameSync = (from, to) => {
        rename(from, to)
        if (phase === 'rotate' && to === backup) die()
        if (phase === 'promote' && to === target) die()
      }
      fs.rmSync = (file, options) => {
        if (phase === 'cleanup' && file === cleanup && fs.existsSync(cleanup)) {
          remove(path.join(cleanup, 'old.py'))
          die()
        }
        return remove(file, options)
      }
      installPreparedWheel({ name: 'example', version: '1', wheel: { filename: 'example.whl' } }, target, Buffer.from(wheel, 'base64'))
    }
  `
  for (const phase of ['rotate', 'promote', 'cleanup']) {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsbot-pkg-crash-'))
    try {
      const site = path.join(root, 'site-packages')
      fs.mkdirSync(site)
      fs.writeFileSync(path.join(site, 'old.py'), 'keep')
      fs.writeFileSync(path.join(site, 'example.py'), 'old')
      const killed = spawnSync(process.execPath, ['--input-type=module', '-e', code, site, phase, wheel], { encoding: 'utf8', timeout: 10_000 })
      assert.equal(killed.signal, 'SIGKILL', killed.stderr)
      const restarted = spawnSync(process.execPath, ['--input-type=module', '-e', code, site, 'recover'], { encoding: 'utf8', timeout: 10_000 })
      assert.equal(restarted.status, 0, restarted.stderr)
      assert.equal(fs.readFileSync(path.join(site, 'old.py'), 'utf8'), 'keep')
      assert.equal(fs.readFileSync(path.join(site, 'example.py'), 'utf8'), phase === 'rotate' ? 'old' : 'new')
      assert.equal(fs.existsSync(path.join(site, 'installed.py')), phase !== 'rotate')
      assert.equal(fs.existsSync(site + '.dsbot-backup'), false)
      assert.equal(fs.existsSync(site + '.dsbot-backup.cleanup'), false)
      assert.equal(fs.existsSync(site + '.dsbot-staging'), false)
    } finally { fs.rmSync(root, { recursive: true, force: true }) }
  }
})

test('workbench installs only the selected, confirmed artifact once', async t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'workbench-python-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const site = path.join(root, 'site-packages')
  configureIOSHost({ workspace: root, runtime: {}, rpc: { request: async method =>
    method === 'native.python.site_packages' ? { path: site } : { acquired: true } } })
  const wheel = makeTestZip([{ name: 'tabulate/__init__.py', content: 'ok' }])
  const sha256 = crypto.createHash('sha256').update(wheel).digest('hex')
  let body = wheel
  t.mock.method(globalThis, 'fetch', async url => String(url).startsWith('https://pypi.org/')
    ? Response.json({ info: { version: '1.0' }, urls: [{ packagetype: 'bdist_wheel',
      filename: 'tabulate-1.0-py3-none-any.whl', url: 'https://files.pythonhosted.org/test.whl',
      size: wheel.length, digests: { sha256 } }] }) : new Response(body))
  const handlers = {}
  registerWorkbenchPackages({ handle(key, fn) { handlers[key] = fn } })
  const prepare = handlers['workbench.python.prepare']
  const install = handlers['workbench.python.install']
  const name = 'tabulate'
  await assert.rejects(prepare({ name: '../other' }), /Unsupported/)
  const first = await prepare({ name })
  assert.equal(first.sha256, sha256)
  await assert.rejects(install({ ...first, name: 'qrcode' }), /过期/)
  await assert.rejects(install(first), /过期/)
  const expired = await prepare({ name })
  const now = Date.now()
  const clock = t.mock.method(Date, 'now', () => now + 301000)
  await assert.rejects(install(expired), /过期/)
  clock.mock.restore()
  const plan = await prepare({ name })
  body = Buffer.alloc(wheel.length)
  await assert.rejects(install(plan), /SHA-256/)
  assert.equal(fs.existsSync(path.join(site, name, '__init__.py')), false)
  body = wheel
  const accepted = await prepare({ name })
  assert.deepEqual(await install(accepted), { name, version: '1.0' })
  await assert.rejects(install(accepted), /过期/)
  assert.equal(fs.readFileSync(path.join(site, name, '__init__.py'), 'utf8'), 'ok')
})
