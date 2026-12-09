import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'
import { configureIOSHost } from '../runtime/ios-host-package/index.mjs'
import { mountIOSNodeTools, executeIOSNodeSandbox } from '../runtime/ios-host-package/ios-node-tool.mjs'
import { claimIOSNodeWorker } from '../runtime/ios-host-package/node-worker-gate.mjs'

function setup({ approval, permissionMode = 'ask', notify = () => {} } = {}) {
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'dsbot-node-tool-'))
  fs.mkdirSync(path.join(workspace, 'files'))
  const session = { id: 'ios:main' }
  const active = { botId: 'main', turnId: 'turn-1', permissionMode }
  configureIOSHost({ rpc: { notify }, runtime: { activeTurns: new Map([[session.id, active]]) }, workspace })
  const tools = new Map()
  const ctx = { tools: { register: tool => { tools.set(tool.name, tool); return () => {} } }, effect() {} }
  if (approval) ctx.approval = approval
  mountIOSNodeTools(ctx)
  return { tools, session, workspace }
}

test('Node scripts require a working approval service and supply complete source for review', async () => {
  let state = setup()
  try {
    const exec = { agent: { session: state.session }, signal: new AbortController().signal }
    await assert.rejects(state.tools.get('node_exec').execute({ code: 'return 1' }, exec), /approval service is unavailable/)
  } finally { fs.rmSync(state.workspace, { recursive: true, force: true }) }

  let request
  state = setup({ approval: { request: async value => { request = value; return 'rejected' } } })
  try {
    const code = `// ${'x'.repeat(5000)}\nreturn 42`
    const exec = { agent: { session: state.session }, signal: new AbortController().signal }
    await assert.rejects(state.tools.get('node_exec').execute({ code }, exec), /did not approve/)
    assert.ok(request.displayReason.zh.includes(code))
    assert.ok(request.displayReason.en.includes(code))
    await assert.rejects(state.tools.get('node_job_start').execute({ code, description: 'test' }, exec), /not approved/)
    assert.ok(request.displayReason.zh.includes(code))
    assert.ok(request.displayReason.en.includes(code))
  } finally { fs.rmSync(state.workspace, { recursive: true, force: true }) }
})

test('a cancelled Node execution is removed promptly from the worker queue', async () => {
  const held = claimIOSNodeWorker()
  assert.equal(typeof held, 'function')
  const controller = new AbortController()
  try {
    const execution = executeIOSNodeSandbox({ code: 'return 1', signal: controller.signal })
    controller.abort()
    await assert.rejects(execution, /aborted/)
  } finally { held() }
  const next = claimIOSNodeWorker()
  assert.equal(typeof next, 'function')
  next()
})

test('native foreground execution sends bounded live output and returns its complete result', async () => {
  const notifications = []
  const state = setup({ permissionMode: 'autoReview', notify: (method, params) => notifications.push({ method, params }) })
  try {
    const exec = { agent: { session: state.session }, callId: 'call-1', signal: new AbortController().signal }
    const result = await state.tools.get('node_exec').execute({ code: "console.log('first'); await new Promise(r => setTimeout(r, 160)); console.log('last')" }, exec)
    assert.match(result.output, /first/)
    assert.match(result.output, /last/)
    const previews = notifications.filter(row => row.method === 'dsh.tool.output')
    assert.ok(previews.length >= 1)
    assert.equal(previews[0].params.sessionId, 'main')
    assert.equal(previews[0].params.turnId, 'turn-1')
    assert.equal(previews[0].params.callId, 'call-1')
    assert.ok(previews.every(row => row.params.output.length <= 8192))
    assert.match(previews.at(-1).params.output, /last/)
  } finally { fs.rmSync(state.workspace, { recursive: true, force: true }) }
})
