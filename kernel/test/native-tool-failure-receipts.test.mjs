import { EventEmitter } from 'node:events'
import { IPCRpcEndpoint } from '../runtime/ipc-protocol.mjs'
import test from 'node:test'
import assert from 'node:assert/strict'
import { configureIOSHost } from '../runtime/ios-host-package/index.mjs'
import { executeIOSPython } from '../runtime/ios-host-package/python-execution.mjs'
import { mountIOSPythonJobTool } from '../runtime/ios-host-package/ios-python-jobs.mjs'
import { claimIOSPythonWorker } from '../runtime/ios-host-package/python-worker-gate.mjs'
import nativeTools from '../runtime/ios-host-package/native-tools.mjs'

test('native Python failures retain partial output and report a failed job', async () => {
  const previousHostFlag = process.env.DS_BOT_IOS_HOST
  process.env.DS_BOT_IOS_HOST = '1'
  let receipt = { output: 'partial output\n[Python Error (exit 1)]\nValueError', error: 'ValueError', exitCode: 1 }
  configureIOSHost({ rpc: { request: async () => receipt }, runtime: {}, workspace: '/tmp' })
  try {
    await assert.rejects(
      executeIOSPython({ code: 'print(1)', botId: 'main', turnId: 'turn' }),
      /partial output[\s\S]*ValueError/,
    )

    const tools = new Map()
    let runningJob
    const output = []
    const context = {
      tools: { register: tool => { tools.set(tool.name, tool); return () => {} } },
      approval: { request: async () => 'allowed-once' },
      jobs: { start: options => {
        runningJob = options.run({ updateProgress() {}, append: text => output.push(text) })
        return 'job-1'
      } },
      effect() {},
    }
    mountIOSPythonJobTool(context)
    await tools.get('python_job_start').execute({ code: 'print(1)', description: 'test' }, {
      agent: { session: { id: 'session-test' } },
    })
    const result = await runningJob.done
    assert.equal(result.status, 'failed')
    assert.match(output.join(''), /partial output[\s\S]*ValueError/)

    receipt = { output: 'stopped', exitCode: 2 }
    await assert.rejects(executeIOSPython({ code: 'print(1)', botId: 'main', turnId: 'turn' }), /stopped/)
    const unicode = '中' + '😀'.repeat(31_998) + '尾'
    receipt = { output: unicode, exitCode: 0 }
    const value = await executeIOSPython({ code: 'print(1)', botId: 'main', turnId: 'unicode' })
    assert.equal(value.output.endsWith('尾'), true)
    assert.equal(value.output.length, unicode.length)
    receipt = { output: 'success', exitCode: 0 }
    assert.deepEqual(await executeIOSPython({ code: 'print(1)', botId: 'main', turnId: 'turn' }), { output: 'success' })
  } finally {
    if (previousHostFlag === undefined) delete process.env.DS_BOT_IOS_HOST
    else process.env.DS_BOT_IOS_HOST = previousHostFlag
  }
})

// Use the real endpoint so an AbortSignal actually removes a pending request.
function nativePythonPeer(calls, execute) {
  const local = new EventEmitter()
  const remote = new EventEmitter()
  local.write = data => remote.emit('data', data)
  remote.write = data => local.emit('data', data)
  const peer = new IPCRpcEndpoint(remote)
  for (const method of ['native.python.execute', 'native.python.cancel']) {
    peer.handle(method, params => {
      calls.push({ method, params })
      return method === 'native.python.cancel' ? { cancelled: true } : execute()
    })
  }
  return new IPCRpcEndpoint(local)
}

test('aborting native Python requests cancellation and keeps the worker slot until execution ends', async () => {
  const previousHostFlag = process.env.DS_BOT_IOS_HOST
  process.env.DS_BOT_IOS_HOST = '1'
  let finishExecution
  let startedExecution
  const started = new Promise(resolve => { startedExecution = resolve })
  const calls = []
  configureIOSHost({
    rpc: nativePythonPeer(calls, () => {
      startedExecution()
      return new Promise(resolve => { finishExecution = resolve })
    }),
    runtime: {},
    workspace: '/tmp',
  })
  try {
    const controller = new AbortController()
    const execution = executeIOSPython({ code: 'print(1)', botId: 'main', turnId: 'turn', signal: controller.signal })
    await started
    controller.abort()
    assert.deepEqual(calls.at(-1), { method: 'native.python.cancel', params: { botId: 'main', turnId: 'turn' } })
    await new Promise(resolve => setImmediate(resolve))
    assert.equal(claimIOSPythonWorker(), undefined)
    finishExecution({ output: 'cancelled', exitCode: 1 })
    await assert.rejects(execution, /aborted/)
    const release = claimIOSPythonWorker()
    assert.equal(typeof release, 'function')
    release()
  } finally {
    if (previousHostFlag === undefined) delete process.env.DS_BOT_IOS_HOST
    else process.env.DS_BOT_IOS_HOST = previousHostFlag
  }
})

test('cancelling a native Python background job waits for the execution receipt', async () => {
  const previousHostFlag = process.env.DS_BOT_IOS_HOST
  process.env.DS_BOT_IOS_HOST = '1'
  let finishExecution
  const calls = []
  configureIOSHost({
    rpc: nativePythonPeer(calls, () => {
      return new Promise(resolve => { finishExecution = resolve })
    }),
    runtime: {},
    workspace: '/tmp',
  })
  try {
    const tools = new Map()
    let runningJob
    const context = {
      tools: { register: tool => { tools.set(tool.name, tool); return () => {} } },
      approval: { request: async () => 'allowed-once' },
      jobs: { start: options => {
        runningJob = options.run({ updateProgress() {}, append() {} })
        return 'job-1'
      } },
      effect() {},
    }
    mountIOSPythonJobTool(context)
    await tools.get('python_job_start').execute({ code: 'print(1)', description: 'test' }, {
      agent: { session: { id: 'session-test' } },
    })
    runningJob.cancel()
    assert.equal(calls.at(-1).method, 'native.python.cancel')
    await new Promise(resolve => setImmediate(resolve))
    assert.equal(claimIOSPythonWorker(), undefined)
    finishExecution({ output: 'cancelled', exitCode: 1 })
    assert.equal((await runningJob.done).status, 'killed')
    const release = claimIOSPythonWorker()
    assert.equal(typeof release, 'function')
    release()
  } finally {
    if (previousHostFlag === undefined) delete process.env.DS_BOT_IOS_HOST
    else process.env.DS_BOT_IOS_HOST = previousHostFlag
  }
})

test('native Python bridge failure requests cancellation of the execution', async () => {
  const previousHostFlag = process.env.DS_BOT_IOS_HOST
  process.env.DS_BOT_IOS_HOST = '1'
  const calls = []
  configureIOSHost({
    rpc: { request: async (method, params) => {
      calls.push({ method, params })
      if (method === 'native.python.execute') throw new Error('IPC request timeout')
      return { cancelled: true }
    } },
    runtime: {},
    workspace: '/tmp',
  })
  try {
    await assert.rejects(executeIOSPython({ code: 'print(1)', botId: 'main', turnId: 'turn' }), /IPC request timeout/)
    assert.deepEqual(calls.at(-1), { method: 'native.python.cancel', params: { botId: 'main', turnId: 'turn' } })
  } finally {
    if (previousHostFlag === undefined) delete process.env.DS_BOT_IOS_HOST
    else process.env.DS_BOT_IOS_HOST = previousHostFlag
  }
})

test('one-shot iSH failures preserve stderr and guide the next tool choice', async () => {
  let receipt
  configureIOSHost({
    rpc: { request: async () => receipt },
    runtime: { botPolicies: new Map([['main', { permissionMode: 'autoReview' }]]) },
    workspace: '/tmp',
  })
  const tools = new Map()
  const context = {
    web: { registerFetchProvider: () => () => {} },
    tools: { register: tool => { tools.set(tool.name, tool); return () => {} } },
    effect() {},
  }
  nativeTools.apply(context)
  const execute = () => tools.get('terminal_exec').execute({ command: 'false' }, {
    agent: { session: { id: 'session-test' } },
  })
  receipt = { isError: true, exitCode: 127, output: '[exit 127]\n/bin/ash: python3: not found' }
  await assert.rejects(execute(), /python3: not found\n.*python_exec.*plistlib/)
  receipt = { isError: true, exitCode: 1, output: '[exit 1]\n' }
  await assert.rejects(execute(), /未输出错误详情/)
  receipt = { isError: true, exitCode: 1, output: '[exit 1]\nactual stderr' }
  await assert.rejects(execute(), { message: receipt.output })
  receipt = { output: '[exit 0]\nok' }
  assert.deepEqual(await execute(), receipt)
  receipt = { output: '[exit 2]\nfailed without flag' }
  await assert.rejects(execute(), /failed without flag/)
  receipt = { output: '[exit 1]\nconflict', exitCode: 0 }
  await assert.rejects(execute(), /不一致/)
  receipt = {}
  await assert.rejects(execute(), /退出状态缺失/)
})

test('persistent terminal reports failed, timed out and incomplete receipts as failures', async () => {
  let receipt
  configureIOSHost({
    rpc: { request: async () => receipt },
    runtime: { botPolicies: new Map([['main', { permissionMode: 'autoReview' }]]) },
    workspace: '/tmp',
  })
  const tools = new Map()
  const context = {
    web: { registerFetchProvider: () => () => {} },
    tools: { register: tool => { tools.set(tool.name, tool); return () => {} } },
    effect() {},
  }
  nativeTools.apply(context)
  const execute = () => tools.get('terminal_session').execute({ action: 'exec', terminalId: 'term', command: 'false' }, {
    agent: { session: { id: 'session-test' } },
  })
  receipt = { exitCode: 1, output: 'partial' }
  await assert.rejects(execute(), /\[exit 1\]\npartial/)
  receipt = { exitCode: 127, output: '/bin/ash: python3: not found' }
  await assert.rejects(execute(), /python_exec/)
  receipt = { timedOut: true, exitCode: -1, output: 'working' }
  await assert.rejects(execute(), /\[timedOut\]\nworking/)
  receipt = { output: 'partial' }
  await assert.rejects(execute(), /did not return an exit code/)
  receipt = { exitCode: 0, output: 'done' }
  assert.deepEqual(await execute(), { output: '[exit 0]\ndone' })
})

test('aborting a persistent terminal execution forwards its owner and turn to the native cancellation bridge', async () => {
  const calls = []
  configureIOSHost({
    rpc: { request(method, params, _timeout, signal) {
      calls.push({ method, params })
      if (method === 'native.terminal.session.cancel') return Promise.resolve({ cancelled: true })
      return new Promise((resolve, reject) => {
        signal.addEventListener('abort', () => reject(new Error('aborted')), { once: true })
      })
    } },
    runtime: { botPolicies: new Map([['main', { permissionMode: 'autoReview' }]]) },
    workspace: '/tmp',
  })
  const tools = new Map()
  nativeTools.apply({
    web: { registerFetchProvider: () => () => {} },
    tools: { register: tool => { tools.set(tool.name, tool); return () => {} } },
    effect() {},
  })
  const abort = new AbortController()
  const operation = tools.get('terminal_session').execute({ action: 'exec', terminalId: 'term', command: 'true' }, {
    agent: { session: { id: 'session-test' } },
    signal: abort.signal,
  })
  abort.abort()
  await assert.rejects(operation, /aborted/)
  const original = calls.find(call => call.method === 'native.terminal.session')
  const cancelled = calls.find(call => call.method === 'native.terminal.session.cancel')
  assert.ok(original)
  assert.deepEqual(cancelled.params, {
    botId: original.params.botId,
    webSessionId: original.params.webSessionId,
    turnId: original.params.turnId,
  })
})
