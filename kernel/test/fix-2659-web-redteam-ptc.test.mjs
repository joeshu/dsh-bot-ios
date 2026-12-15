import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawn } from 'node:child_process'
import { fileURLToPath } from 'node:url'

import { PtcInspectableValue } from '../runtime/node_modules/@deepseek-ai/dsh-ptc-runtime/lib/index.js'
import { IOSPythonPtcRuntime } from '../runtime/ios-host-package/ios-ptc-runtime.mjs'
import { IOSPtcExecutor } from '../runtime/ios-host-package/ios-ptc-executor.mjs'
import { configureIOSHost } from '../runtime/ios-host-package/index.mjs'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')

test('v2.6.59 PTC: IOSPythonPtcRuntime satisfies DSH 0.2.3-alpha.2 output contract, unwraps PtcInspectableValue, supports inspect(), and blocks recursive python_exec', async () => {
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

    // Upstream dsh-tool-executor-ptc 0.2.3-alpha.2 requires language === 'typescript'
    assert.equal(ptc.language, 'typescript')
    assert.equal(ptc.executionLanguage, 'python')

    const spec = ptc.resolve({
      program: `
res = await tools.read_doc({'path': 'README.md'})
inspect({'loaded': res['title']})
blocked_msg = ''
try:
    await tools.python_exec({'code': '1+1'})
except ToolCallError as e:
    blocked_msg = str(e)
return {'title': res['title'], 'blocked': 'recursively' in blocked_msg}
`,
      bindings: [{
        global: 'tools',
        errorClass: { name: 'ToolCallError', memberNameProperty: 'toolName' },
        functions: {
          read_doc: async ({ path: p }) => new PtcInspectableValue({ title: `doc:${p}`, ok: true }, `doc:${p}`),
          python_exec: async () => ({ output: 'should not run' }),
        },
      }],
    })

    const result = await ptc.run(spec)
    assert.equal(result.error, undefined)
    assert.ok(Array.isArray(result.output), 'DSH 0.2.3-alpha.2 requires result.output array')
    assert.ok(result.output.length > 0 && result.output.every((b) => b.type === 'text' && typeof b.text === 'string'))
    assert.deepEqual(result.value, { title: 'doc:README.md', blocked: true })
    const joinedOutput = result.output.map((b) => b.text).join('\n')
    assert.match(joinedOutput, /doc:README\.md/)
  } finally {
    if (prevHost === undefined) delete process.env.DS_BOT_IOS_HOST
    else process.env.DS_BOT_IOS_HOST = prevHost
  }
})

test('v2.6.59 PTC: IOSPtcExecutor renders Python SDK instructions and run_code schema without ToolContextUnavailableError', () => {
  const ptcRuntime = Object.create(IOSPythonPtcRuntime.prototype)
  ptcRuntime._jobs = new Set()

  const fakeCtx = {
    get: (key) => (key === 'ptcRuntime' ? ptcRuntime : undefined),
    tools: { executable: () => undefined, schemas: () => [] },
    systemPrompt: { getSectionOrder: () => 500 },
    logger: { warn: () => {}, info: () => {} },
    on: () => {},
    effect: () => {},
  }

  const executor = new IOSPtcExecutor(fakeCtx, { maxSubCallsPerMinute: 30, maxParallelSubCalls: 2 })
  const transport = executor.requirePtcTransport()
  assert.match(transport.description, /async Python program/i)
  assert.match(transport.parameters.properties.code.description, /async Python function/i)

  const sdk = executor.renderSdk([])
  assert.match(sdk, /Writing Python code for run_code/)
  assert.match(sdk, /await asyncio\.gather/)
  assert.match(sdk, /inspect\(\.\.\.\)/)

  const ptcRuntimeSrc = fs.readFileSync(path.join(ROOT, 'kernel/runtime/ios-host-package/ios-ptc-runtime.mjs'), 'utf8')
  assert.match(ptcRuntimeSrc, /sock\.on\('error'/)
})

test('v2.6.59 RedTeam & Web -1004: kernel and Swift source contracts', () => {
  const entry = fs.readFileSync(path.join(ROOT, 'kernel/runtime/dsh-ios-entry.mjs'), 'utf8')
  assert.match(entry, /probeLoopbackTcp\(/)
  assert.match(entry, /const requestedRedteam = params\.redteamMode === true && !isPrivateBotOrThread\(botId\)/)
  assert.match(entry, /if \(requestedRedteam && !runtime\.redteamToolsEnabled && redteamToolsModulePath\(\)\)/)

  const host = fs.readFileSync(path.join(ROOT, 'ios/Sources/Runtime/LocalAgentHost.swift'), 'utf8')
  assert.match(host, /public func setBotRedteamPermissions\(/)
  assert.match(host, /case "redteam": return "红队模式"/)
  assert.match(host, /await loadDSHAgentPresets\(on: rpc\)/)
  assert.match(host, /loopbackConnectOk/)

  const sheet = fs.readFileSync(path.join(ROOT, 'ios/Sources/UI/ChatSessionTrajectoryAndPlugins.swift'), 'utf8')
  assert.match(sheet, /Text\("红队模式 · 授权与护栏"\)/)
  assert.match(sheet, /Label\("重新挂载红队工具"/)

  const webView = fs.readFileSync(path.join(ROOT, 'ios/Sources/UI/DSHWebUIView.swift'), 'utf8')
  assert.match(webView, /session\.runtimeGeneration == host\.runtimeGeneration/)
  assert.match(webView, /重启引擎并重连/)

  const expView = fs.readFileSync(path.join(ROOT, 'ios/Sources/UI/ExperimentalFeaturesView.swift'), 'utf8')
  assert.ok(!expView.includes('io.github.dsbot.terminal.feed'), 'TerminalView.feed must never run on a background queue')
  assert.match(expView, /dispatchPrecondition\(condition:\s*\.onQueue\(\.main\)\)/)
  assert.match(expView, /DispatchQueue\.main\.async\s*\{\s*\[weak self\] in self\?\.drainOnMain\(\)\s*\}/)
})
// Release v2.6.59 (Build 113): Web -1004 self-healing, RedTeam session toggle & mounting, PTC crash fixes.
