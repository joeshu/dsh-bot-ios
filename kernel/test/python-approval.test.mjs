import test from 'node:test'
import assert from 'node:assert/strict'
import { configureIOSHost } from '../runtime/ios-host-package/index.mjs'
import { mountIOSPythonTool } from '../runtime/ios-host-package/ios-python-tool.mjs'

function registerPythonTool(approval) {
  let tool
  const context = {
    tools: { register: value => { tool = value; return () => {} } },
    approval,
    effect() {},
  }
  mountIOSPythonTool(context)
  return tool
}

test('Python approval shows the entire program and fails closed without an approval service', async () => {
  configureIOSHost({ rpc: {}, runtime: {}, workspace: '/tmp' })
  const code = `${'#'.repeat(5000)}\nprint('end of source')`
  const exec = { agent: { session: { id: 'session-test' } } }
  let prompt
  const tool = registerPythonTool({ request: async request => {
    prompt = request.displayReason
    return 'denied'
  } })
  await assert.rejects(tool.execute({ code }, exec), /did not approve/)
  assert.ok(prompt.includes(code))
  assert.match(prompt, /网络/)
  await assert.rejects(registerPythonTool(undefined).execute({ code }, exec), /approval service is unavailable/)
})
