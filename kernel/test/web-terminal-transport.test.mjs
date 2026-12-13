import test from 'node:test'
import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { IPCRpcEndpoint } from '../runtime/ipc-protocol.mjs'
import { configureIOSHost } from '../runtime/ios-host-package/index.mjs'
import { IOSGuestPTYSubprocess } from '../runtime/ios-host-package/ios-subprocess.mjs'

const sessionId = '4c8982f4-975f-4a52-88dd-24b8895f67af'
async function open(ready, pushOutput = true) {
  const local = new EventEmitter()
  const remote = new EventEmitter()
  local.write = data => remote.emit('data', data)
  remote.write = data => local.emit('data', data)
  const rpc = new IPCRpcEndpoint(local)
  const host = new IPCRpcEndpoint(remote)
  const credits = []
  const closes = []
  host.handle('native.web_terminal.open', () => ({ sessionId, pushOutput }))
  host.handle('native.web_terminal.close', params => { closes.push(params.sessionId); return {} })
  host.handle('native.web_terminal.ack', params => {
    credits.push(params.bytes)
    if (credits.length === 1) ready(host)
    return { acked: true }
  })
  if (!pushOutput) host.handle('native.web_terminal.read', ready)
  configureIOSHost({ rpc, runtime: {}, workspace: '/tmp' })
  const terminal = await Object.create(IOSGuestPTYSubprocess.prototype).spawnTerminal({
    argv: ['ash'], rows: 24, cols: 80, env: { DSH_SESSION_ID: 'session-test' },
  })
  return { terminal, credits, closes, host, rpc }
}

test('immediate PTY data, split UTF-8 and exit arrive in order with per-session credit', async () => {
  const data = Buffer.from('终端 OK')
  const { terminal, credits, closes } = await open(host => {
    host.notify('native.web_terminal.exit', { sessionId: 'other', seq: 1 })
    for (const [i, chunk] of [data.subarray(0, 1), data.subarray(1)].entries()) {
      host.notify('native.web_terminal.data', { sessionId, seq: i + 1, output: chunk.toString('base64'), byteLength: chunk.length })
    }
    host.notify('native.web_terminal.exit', { sessionId, seq: 3, exitCode: 17 })
  })
  const chunks = []
  for await (const chunk of terminal.output) chunks.push(chunk)
  assert.deepEqual(Buffer.concat(chunks), data)
  assert.equal((await terminal.done).exitCode, 17)
  assert.deepEqual(credits, [65536, 1, data.length - 1])
  await terminal.terminate()
  assert.deepEqual(closes, [sessionId])
})

test('lost transport wakes idle push terminal', async () => {
  const { terminal, rpc } = await open(() => {})
  terminal.output.on('error', () => {})
  rpc.close()
  await assert.rejects(terminal.done, /closed/)
})

test('older hosts use polling and drain output before exit', async () => {
  let reads = 0
  const { terminal, credits } = await open(() => ({
    output: Buffer.from('page' + ++reads).toString('base64'), done: reads === 2, exitCode: 0,
  }), false)
  const chunks = []
  for await (const chunk of terminal.output) chunks.push(chunk)
  assert.equal(Buffer.concat(chunks).toString(), 'page1page2')
  assert.equal((await terminal.done).exitCode, 0)
  assert.deepEqual(credits, [])
})

test('a paused consumer holds credit until drain and resumes without duplicate grants', async () => {
  const chunk = Buffer.alloc(32768, 65)
  const { terminal, host, credits } = await open(() => {})
  // PassThrough can have one chunk queued on the writable side in addition
  // to the 64 KiB already queued on the readable side.
  for (let seq = 1; seq <= 3; seq++) {
    host.notify('native.web_terminal.data', {
      sessionId, seq, output: chunk.toString('base64'), byteLength: chunk.length,
    })
  }
  assert.ok(credits.slice(1).reduce((sum, n) => sum + n, 0) < 3 * chunk.length)
  let total = 0
  terminal.output.on('data', data => { total += data.length })
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(total, 3 * chunk.length)
  assert.equal(credits.slice(1).reduce((sum, n) => sum + n, 0), total)
  await terminal.terminate()
})

test('a missing PTY frame fails the stream rather than claiming success', async () => {
  const { terminal, host, closes } = await open(() => {})
  terminal.output.on('error', () => {})
  host.notify('native.web_terminal.exit', { sessionId, seq: 2, exitCode: 0 })
  await assert.rejects(terminal.done, /out-of-order/)
  assert.deepEqual(closes, [sessionId])
})
