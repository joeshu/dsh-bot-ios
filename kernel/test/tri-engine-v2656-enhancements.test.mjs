import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import crypto from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'
import zlib from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { configureIOSHost } from '../runtime/ios-host-package/index.mjs'
import {
  evaluatePep508Marker,
  parseRequiresDist,
  mountIOSPythonPkgTool,
  uninstallInstalledPackage,
} from '../runtime/ios-host-package/ios-python-pkg-tool.mjs'
import { dispatchPythonJobChunk } from '../runtime/ios-host-package/ios-python-jobs.mjs'
import { IOSPythonPtcRuntime } from '../runtime/ios-host-package/ios-ptc-runtime.mjs'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')

function makeTestZip(entries) {
  const localParts = []
  const cdParts = []
  let offset = 0
  for (const { name, content } of entries) {
    const nameBuf = Buffer.from(name, 'utf8')
    const dataBuf = Buffer.isBuffer(content) ? content : Buffer.from(content, 'utf8')
    const compBuf = zlib.deflateRawSync(dataBuf)

    const lh = Buffer.alloc(30)
    lh.writeUInt32LE(0x04034b50, 0)
    lh.writeUInt16LE(20, 4)
    lh.writeUInt16LE(8, 8)
    lh.writeUInt32LE(compBuf.length, 18)
    lh.writeUInt32LE(dataBuf.length, 22)
    lh.writeUInt16LE(nameBuf.length, 26)
    localParts.push(lh, nameBuf, compBuf)

    const cd = Buffer.alloc(46)
    cd.writeUInt32LE(0x02014b50, 0)
    cd.writeUInt16LE(20, 4)
    cd.writeUInt16LE(20, 6)
    cd.writeUInt16LE(8, 10)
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

test('v2.6.56 Track 3: PEP 508 marker evaluation and Requires-Dist parsing', () => {
  assert.equal(evaluatePep508Marker(''), true)
  assert.equal(evaluatePep508Marker('extra == "dev"'), false)
  assert.equal(evaluatePep508Marker('sys_platform == "win32"'), false)
  assert.equal(evaluatePep508Marker('sys_platform == "ios"'), true)
  assert.equal(evaluatePep508Marker('python_version >= "3.10"'), true)
  assert.equal(evaluatePep508Marker('python_version < "3.12"'), false)

  const deps = parseRequiresDist([
    'et-xmlfile>=1.0.1',
    'pytest>=7.0; extra == "test"',
    'colorama; sys_platform == "win32"',
    'typing-extensions>=4.0; python_version < "3.12"',
    'helper_pkg>=0.1; os_name == "posix"',
  ])
  assert.deepEqual(deps, ['et-xmlfile', 'helper_pkg'])
})

test('v2.6.56 Track 3: python_pkg resolves transitive pure-Python deps in 1 approval and supports uninstall', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsbot-pkg-deps-'))
  const site = path.join(root, 'site-packages')
  fs.mkdirSync(site)

  const childWhl = makeTestZip([
    { name: 'dep_child/__init__.py', content: 'CHILD = 7\n' },
    { name: 'dep_child-0.9.0.dist-info/RECORD', content: 'dep_child/__init__.py,,\ndep_child-0.9.0.dist-info/RECORD,,\n' },
  ])
  const parentWhl = makeTestZip([
    { name: 'demo_parent/__init__.py', content: 'from dep_child import CHILD\nVAL = CHILD * 6\n' },
    { name: 'demo_parent-2.0.0.dist-info/RECORD', content: 'demo_parent/__init__.py,,\ndemo_parent-2.0.0.dist-info/RECORD,,\n' },
  ])
  const childHash = crypto.createHash('sha256').update(childWhl).digest('hex')
  const parentHash = crypto.createHash('sha256').update(parentWhl).digest('hex')

  const previousFetch = globalThis.fetch
  const previousHost = process.env.DS_BOT_IOS_HOST
  process.env.DS_BOT_IOS_HOST = '1'
  const approvals = []

  configureIOSHost({
    rpc: {
      request: async (method) => {
        if (method === 'native.python.site_packages') return { path: site }
        return { acquired: true }
      },
    },
    runtime: {},
    workspace: root,
  })

  globalThis.fetch = async (url) => {
    const s = String(url)
    if (s.includes('pypi.org/pypi/demo-parent/json')) {
      return new Response(JSON.stringify({
        info: { version: '2.0.0', requires_dist: ['dep-child>=0.5', 'pytest; extra == "dev"'] },
        urls: [{ packagetype: 'bdist_wheel', filename: 'demo_parent-2.0.0-py3-none-any.whl', url: 'https://files.pythonhosted.org/parent.whl', digests: { sha256: parentHash } }],
      }))
    }
    if (s.includes('pypi.org/pypi/dep-child/json')) {
      return new Response(JSON.stringify({
        info: { version: '0.9.0', requires_dist: [] },
        urls: [{ packagetype: 'bdist_wheel', filename: 'dep_child-0.9.0-py3-none-any.whl', url: 'https://files.pythonhosted.org/child.whl', digests: { sha256: childHash } }],
      }))
    }
    if (s.endsWith('/parent.whl')) return new Response(parentWhl)
    if (s.endsWith('/child.whl')) return new Response(childWhl)
    return new Response('not found', { status: 404 })
  }

  const tools = new Map()
  mountIOSPythonPkgTool({
    tools: { register(tool) { tools.set(tool.name, tool); return () => {} } },
    approval: { async request(options) { approvals.push(options.displayReason); return 'allowed-once' } },
    effect() {},
  })

  try {
    const execute = tools.get('python_pkg').execute
    const exec = { agent: { session: { id: 'test' } } }
    const res = await execute({ action: 'install', packageName: 'demo-parent' }, exec)
    assert.equal(approvals.length, 1, 'Transitive install must consolidate into a single approval')
    assert.match(approvals[0], /demo-parent==2\.0\.0/)
    assert.match(approvals[0], /dep-child==0\.9\.0/)
    assert.match(res.output, /免重启模块热加载/)
    assert.equal(fs.existsSync(path.join(site, 'demo_parent/__init__.py')), true)
    assert.equal(fs.existsSync(path.join(site, 'dep_child/__init__.py')), true)

    // Uninstall demo-parent cleanly while preserving dep_child
    const unRes = await execute({ action: 'uninstall', packageName: 'demo-parent' }, exec)
    assert.match(unRes.output, /已卸载纯 Python 包/)
    assert.equal(fs.existsSync(path.join(site, 'demo_parent/__init__.py')), false)
    assert.equal(fs.existsSync(path.join(site, 'dep_child/__init__.py')), true)

    assert.throws(() => uninstallInstalledPackage('does-not-exist', site), /未找到已安装的纯 Python 包/)
  } finally {
    globalThis.fetch = previousFetch
    if (previousHost === undefined) delete process.env.DS_BOT_IOS_HOST
    else process.env.DS_BOT_IOS_HOST = previousHost
    fs.rmSync(root, { recursive: true, force: true })
  }
})

test('v2.6.56 Track 3: IOSPythonPtcRuntime runs over native CPython loopback bridge on iOS host and blocks unsafe imports', async () => {
  const prevHost = process.env.DS_BOT_IOS_HOST
  process.env.DS_BOT_IOS_HOST = '1'
  configureIOSHost({
    rpc: {
      request: async (method, params) => {
        if (method === 'native.python.execute') {
          return await new Promise((resolve) => {
            const child = spawn('python3', ['-c', params.code], { stdio: ['ignore', 'pipe', 'pipe'] })
            let out = ''
            let err = ''
            child.stdout.on('data', (d) => { out += d.toString('utf8') })
            child.stderr.on('data', (d) => { err += d.toString('utf8') })
            child.on('close', (code) => resolve({ output: out, error: err || undefined, exitCode: code ?? 0 }))
          })
        }
        return { ok: true }
      },
    },
    runtime: {},
    workspace: os.tmpdir(),
  })

  try {
    const ptc = Object.create(IOSPythonPtcRuntime.prototype)
    ptc._jobs = new Set()
    assert.equal(ptc.isolation, 'native-cpython-sandbox')

    const spec = ptc.resolve({
      program: `
import math
a, b = await asyncio.gather(tools.add({'x': 10, 'y': 5}), tools.add({'x': 20, 'y': 7}))
print('sum:', a['sum'], b['sum'])
return {'total': a['sum'] + b['sum'], 'sqrt': int(math.sqrt(16))}
`,
      bindings: [{
        global: 'tools',
        functions: {
          add: async ({ x, y }) => ({ sum: x + y }),
        },
      }],
    })
    const result = await ptc.run(spec)
    assert.equal(result.error, undefined)
    assert.deepEqual(result.value, { total: 42, sqrt: 4 })
    assert.match(result.logs[0] ?? '', /sum: 15 27/)

    // Verify sandbox blocks direct os/file imports
    const blockedSpec = ptc.resolve({
      program: `import os\nreturn {'cwd': os.getcwd()}`,
      bindings: [],
    })
    const blockedResult = await ptc.run(blockedSpec)
    assert.ok(blockedResult.error, 'Importing os must be blocked inside PTC sandbox')
    assert.match(blockedResult.error.message, /not permitted inside isolated PTC/)
  } finally {
    if (prevHost === undefined) delete process.env.DS_BOT_IOS_HOST
    else process.env.DS_BOT_IOS_HOST = prevHost
  }
})

test('v2.6.56 Track 1/2/3/4: source contracts across DSH, iSH, Native Python, and TriEngineDashboard', () => {
  assert.equal(dispatchPythonJobChunk({ turnId: 'unknown', chunk: 'hello' }), false)

  // Track 1: DSH SQLite fast-boot + micro-batching + IPC 900s + V8 heap guard + supervisor backoff
  const sqlite = fs.readFileSync(path.join(ROOT, 'kernel/runtime/sqlite-session-persistence.mjs'), 'utf8')
  assert.match(sqlite, /summaries_backfilled/)
  assert.match(sqlite, /last_workspace_root/)
  assert.match(sqlite, /queueMicrotask/)
  const ipc = fs.readFileSync(path.join(ROOT, 'ios/Sources/Runtime/IPCChannel.swift'), 'utf8')
  assert.match(ipc, /min\(timeoutSeconds, 900\)/)
  const entry = fs.readFileSync(path.join(ROOT, 'kernel/runtime/dsh-ios-entry.mjs'), 'utf8')
  assert.match(entry, /proactiveV8HeapGuard/)
  assert.match(entry, /v8UsedHeapMB/)
  assert.match(entry, /dispatchPythonJobChunk/)
  const supervisor = fs.readFileSync(path.join(ROOT, 'kernel/runtime/ios-supervisor.mjs'), 'utf8')
  assert.match(supervisor, /backoffMs/)

  // Track 2: iSH UDS cleanup + boot-once FS preamble + event-driven PTY + APK cache/parallel + TerminalWorkspaceView
  const ishBridge = fs.readFileSync(path.join(ROOT, 'ios/Sources/Runtime/ISHKernelBridge.m'), 'utf8')
  assert.match(ishBridge, /DSBotISHCleanStaleUnixSockets/)
  const ptyRunner = fs.readFileSync(path.join(ROOT, 'ios/Sources/Runtime/ARM64GuestPTYCommandRunner.swift'), 'utf8')
  assert.match(ptyRunner, /includeFilesystemSetup/)
  assert.match(ptyRunner, /waitForActivity/)
  const apk = fs.readFileSync(path.join(ROOT, 'ios/Sources/Runtime/ApkOverlayManager.swift'), 'utf8')
  assert.match(apk, /fetchAndStagePackages/)
  assert.match(apk, /withThrowingTaskGroup/)
  const termUI = fs.readFileSync(path.join(ROOT, 'ios/Sources/UI/TerminalWorkspaceView.swift'), 'utf8')
  assert.match(termUI, /resolveWorkspaceCwd/)
  assert.match(termUI, /VirtualTerminalFeatureView\(host: host, embedded: true\)/)
  assert.match(termUI, /interruptActiveTab/)

  // Track 3 & 4: CPython streaming + hot-reload + PythonWorkspaceView + TriEngine leases & CPython 3.15 ring
  const pyC = fs.readFileSync(path.join(ROOT, 'ios/Sources/Runtime/EmbeddedPythonBridge.c'), 'utf8')
  assert.match(pyC, /importlib\.invalidate_caches\(\)/)
  assert.match(pyC, /dsbot_execute_prepared_python_session_streaming/)
  const pySwift = fs.readFileSync(path.join(ROOT, 'ios/Sources/Runtime/EmbeddedPythonRunner.swift'), 'utf8')
  assert.match(pySwift, /engine: \.nativePython/)
  assert.match(pySwift, /verifiedToolkitPaths/)
  const ishRt = fs.readFileSync(path.join(ROOT, 'ios/Sources/Runtime/ISHLinuxPTYRuntime.swift'), 'utf8')
  assert.match(ishRt, /engine: \.ishArm64/)
  const dash = fs.readFileSync(path.join(ROOT, 'ios/Sources/UI/TriEngineDashboardView.swift'), 'utf8')
  assert.match(dash, /CPython 3\.15/)
  assert.match(dash, /v8UsedHeapMB/)
  assert.equal(fs.existsSync(path.join(ROOT, 'ios/Sources/UI/PythonWorkspaceView.swift')), true)
})
