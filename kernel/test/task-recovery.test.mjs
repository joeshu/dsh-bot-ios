import test from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { recoverTask, ReasoningGuard } from '../runtime/task-recovery.mjs'

const anchor = { sequence: 0, messageID: 'user', latestID: 'user' }
const goal = { seq: 0, type: 'user/message', data: { id: 'user', content: '整理文件' } }
const call = { seq: 1, type: 'tool/call', data: { name: 'write', callId: 'w', arguments: '{"path":"file","content":"one","purpose":"初次"}' } }
const result = { seq: 2, type: 'tool/result', sourceEventSeqs: [1], data: { message: { source: { callId: 'w' } } } }

test('recovery preserves receipts and file state, prevents reordered replays and requires new approval', () => {
  const task = recoverTask([goal, call, result], anchor)
  assert.equal(task.context.completed, 1)
  assert.deepEqual(task.context.files, ['file'])
  assert.match(task.check('write', { content: 'one', path: 'file', purpose: 'retry' }), /已完成/)
  assert.equal(task.check('read', { path: 'file' }), undefined)
  assert.equal(task.requiresApproval('write'), true)
  assert.equal(task.requiresApproval('python_exec'), true)
  assert.equal(task.requiresApproval('read'), false)
  const failed = recoverTask([goal, call, { ...result, data: { ...result.data, isError: true } }], anchor)
  assert.equal(failed.context.pendingCount, 1)
  assert.match(failed.check('write', call.data.arguments), /核验/)
})

test('refuse stale, missing and completed checkpoints, keep the original goal through a second interruption', () => {
  const more = { seq: 4, type: 'user/message', data: { id: 'more', content: '继续任务\n[任务恢复记录] ...' } }
  assert.throws(() => recoverTask([], anchor))
  assert.throws(() => recoverTask([goal, more], anchor))
  assert.throws(() => recoverTask([goal, { seq: 2, type: 'assistant/message', data: { message: { content: '已完成' } } },
    { seq: 3, type: 'turn/end', data: { reason: { kind: 'completed' } } }], anchor))
  const again = recoverTask([goal, call, result, more], { ...anchor, latestID: 'more' })
  assert.equal(again.context.goal, '整理文件')
  assert.deepEqual(again.context.updates, [])
  assert.equal(again.context.completed, 1)
})

test('reasoning protection bounds memory and stops repeated or progress-free output', () => {
  const guard = new ReasoningGuard()
  assert.equal(guard.observe('normal thought'), undefined)
  assert.match(guard.observe('重复'.repeat(1400)), /重复推理/)
  const long = new ReasoningGuard()
  assert.match(long.observe('x'.repeat(48000)), /仅有思考/)
  assert.ok(long.tail.length <= 4096)
})

const cwd = new URL('../runtime/', import.meta.url)
test('SIGKILL after SQLite flush: reopening identifies an unconfirmed write without replaying it', {
  skip: !existsSync(new URL('node_modules/@deepseek-ai/dsh-session-persistence', cwd))
}, () => {
  const dir = mkdtempSync(join(tmpdir(), 'dsh-checkpoint-'))
  try {
    const run = code => spawnSync(process.execPath, ['--input-type=module', '-e', `
      import { Context } from '@deepseek-ai/cordis'
      import { SQLiteSessionPersistence } from './sqlite-session-persistence.mjs'
      const db = new SQLiteSessionPersistence(new Context())
      ${code}`, '--', '--database=' + join(dir, 'chat.sqlite')], {cwd, encoding: 'utf8', timeout: 10000})
    const killed = run(`
      const writer = await db.create({id:'bot',createdAt:1,version:4})
      await writer.append([{... ${JSON.stringify(goal)}, time:1, surfaceOp:'append',
        data:{id:'user',role:'user',source:{kind:'user'},content:[{type:'text',text:'整理文件'}]}},
        {... ${JSON.stringify(call)},time:2}])
      await writer.flush()
      process.kill(process.pid, 'SIGKILL')`)
    assert.equal(killed.signal, 'SIGKILL', killed.stderr)
    const read = run("console.log(JSON.stringify(await db.history('bot')))")
    assert.equal(read.status, 0, read.stderr)
    const task = recoverTask(JSON.parse(read.stdout), anchor)
    assert.equal(task.context.pendingCount, 1)
    assert.match(task.check('write', call.data.arguments), /禁止原样重放/)
  } finally { rmSync(dir, {recursive: true, force: true}) }
})

test('only a confirmed todo update advances the durable plan', () => {
  const todos = [{status:'completed',content:'a'}, {status:'in_progress',content:'b'}, {status:'pending',content:'c'}]
  const event = {...call, data:{...call.data,name:'todo_write',arguments:{todos}}}
  const task = recoverTask([goal,event,result,{...event,seq:3,data:{...event.data,arguments:{todos:[]}}}],anchor)
  assert.deepEqual(task.context.remainingSteps, [['in_progress','b'],['pending','c']])
  assert.equal(task.context.pendingCount,1)
})

test('autoReview keeps permissionMode on recovery and does not hard-deny large recovery payloads', () => {
  const entry = readFileSync(new URL('../runtime/dsh-ios-entry.mjs', import.meta.url), 'utf8')
  assert.doesNotMatch(entry, /params\.recovery \? 'ask' :/)
  assert.doesNotMatch(entry, /恢复操作参数过长，请拆分后逐项审批/)
})


test('latest identical operation determines recovery advice even when a prior attempt succeeded', () => {
  const repeated = { ...call, seq: 3, data: { ...call.data, callId: 'again' } }
  const events = [goal, call, result, repeated]
  assert.match(recoverTask(events, anchor).check('write', call.data.arguments), /核验/)
  const receipt = { ...result, seq: 4, sourceEventSeqs: [3], data: { message: { source: { callId: 'again' } } } }
  assert.match(recoverTask([...events, receipt], anchor).check('write', call.data.arguments), /已完成/)
})
