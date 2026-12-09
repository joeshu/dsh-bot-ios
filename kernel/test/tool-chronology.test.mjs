import { strict as assert } from 'node:assert'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { CheckpointTurn, ChatToolCalls, chatToolID, chatToolOutcome, toolIntentMetadata, ToolParentLinks } from '../runtime/chat-tool-outcome.mjs'

const entry = readFileSync(new URL('../runtime/dsh-ios-entry.mjs', import.meta.url), 'utf8')
const start = entry.indexOf('const PTC_TOOL_PAIR_WINDOW')
const stop = entry.indexOf('async function approvalEventsForHistoryPage(', start)
const toolActivityArguments = new Function('excerpt',
  entry.slice(entry.indexOf('function toolActivityArguments('), start) + '\nreturn toolActivityArguments;',
)(value => (typeof value === 'string' ? value : JSON.stringify(value ?? {})).slice(0, 2400))
const { eventToolActivities, eventApprovalAudits, PTCToolCalls } = new Function(
  'CheckpointTurn', 'ChatToolCalls', 'chatToolID', 'chatToolOutcome', 'fileActivitySummary', 'excerpt', 'toolResultText', 'toolIntentMetadata', 'toolActivityArguments', 'ToolParentLinks',
  entry.slice(start, stop) + '\nreturn { eventToolActivities, eventApprovalAudits, PTCToolCalls };',
)(CheckpointTurn, ChatToolCalls, chatToolID, chatToolOutcome, () => undefined, () => '', () => '', toolIntentMetadata, toolActivityArguments, ToolParentLinks)

const begin = { type: 'turn/start', seq: 0, time: 100, data: { turn: 1 } }
const call = (seq, time, callId) => ({ type: 'tool/call', seq, time, data: { callId, turn: 1, step: 0, name: 'fixture-read' } })
const result = (seq, time, callId, callSeq) => ({
  type: 'tool/result', seq, time, sourceEventSeqs: [callSeq],
  data: { turn: 1, step: 0, message: { source: { callId } } },
})
const ask = (seq, time, id, callId) => ({
  type: 'approval/asked', seq, time, data: { id, toolName: 'fixture-read', ...(callId ? { callId } : {}) },
})
const decision = (seq, time, id) => ({
  type: 'approval/decided', seq, time, data: { id, outcome: 'allowed-once' },
})

test('reverse completion does not mutate tool call time, placement, or identity after reload', () => {
  const a = call(1, 100, 'a')
  const b = call(2, 150, 'b')
  const rows = eventToolActivities([begin, a, b, result(3, 155, 'b', 2), result(4, 200, 'a', 1)], 'fixture')
  assert.deepEqual(rows.map(({ id, timestamp, startedAt, finishedAt, durationMs, sequence, callSequence }) =>
    [id, timestamp, startedAt, finishedAt, durationMs, sequence, callSequence]),
  [['dsh-tool-1', 100, 100, 200, 100, 4, 1], ['dsh-tool-2', 150, 150, 155, 5, 3, 2]])
  const [regressed] = eventToolActivities([a, result(4, 95, 'a', 1)], 'fixture')
  assert.equal(regressed.durationMs, undefined, 'clock regression cannot invent a duration')
})

test('audit uses exact live call identity; duplicate/no ID and incomplete history do not invent a link', () => {
  const c = call(1, 105, 'same-name-a')
  const d = call(2, 110, 'same-name-b')
  const yes = ask(3, 120, 'one', 'same-name-b')
  const no = ask(4, 125, 'two')
  const duplicate = call(5, 130, 'same-name-b')
  const ambiguous = ask(6, 140, 'three', 'same-name-b')
  const decided = decision(7, 145, 'one')
  const rows = eventApprovalAudits([begin, c, d, yes, no, duplicate, ambiguous, decided], 'fixture')
  assert.deepEqual(rows.map(x => [x.id, x.toolActivityId]), [
    ['one', 'dsh-tool-2'], ['two', undefined], ['three', undefined],
  ])
  assert.deepEqual([rows[0].timestamp, rows[0].sequence, rows[0].decisionTimestamp, rows[0].decisionSequence], [120, 3, 145, 7])
  assert.equal(eventApprovalAudits([c, d, yes, decided], 'fixture')[0].toolActivityId, undefined)
})

test('PTC result-only rows do not claim a false start', () => {
  const [row] = eventToolActivities([{
    type: 'tool/ptc-dispatch', seq: 11, time: 400,
    data: { parentCallId: 'p', subCallId: 'child', name: 'fixture-read' },
  }], 'fixture')
  assert.equal(row.finishedAt, 400)
  assert.equal(row.startedAt, undefined)
  assert.equal(row.durationMs, undefined)
})

const ptc = (type, seq, time, subCallId, parentCallId = 'parent') => ({
  type, seq, time,
  data: { rootCallId: 'parent', parentCallId, subCallId, name: 'fixture-read', arguments: { path: 'fixture' } },
})
const startPTC = (seq, time, id, parent) => ptc('tool/ptc-dispatch-start', seq, time, id, parent)
const finishPTC = (seq, time, id, parent) => ptc('tool/ptc-dispatch', seq, time, id, parent)

test('PTC dispatches occupy their start positions and complete by exact scoped identity', () => {
  const events = [begin, startPTC(1, 101, 'child-a'), startPTC(2, 102, 'child-b'),
    finishPTC(3, 112, 'child-b'), finishPTC(4, 130, 'child-a')]
  const rows = eventToolActivities(events, 'fixture')
  assert.deepEqual(rows.map(row => [row.id, row.callSequence, row.sequence, row.startedAt, row.finishedAt]),
    [['dsh-tool-1', 1, 4, 101, 130], ['dsh-tool-2', 2, 3, 102, 112]])
  // Context includes the result on a later page, not a duplicate result row.
  assert.deepEqual(eventToolActivities(events, 'fixture', 3, 30, 1).map(x => x.id), ['dsh-tool-1', 'dsh-tool-2'])
  assert.deepEqual(eventToolActivities(events, 'fixture', 5, 30, 3), [])
})

test('PTC clocks/links do not guess across turns, collisions, parent identity or the event bound', () => {
  const cases = [
    [begin, startPTC(1, 101, 'child'), startPTC(2, 102, 'child'), finishPTC(3, 110, 'child')],
    [begin, startPTC(1, 101, 'child'), finishPTC(3, 110, 'child', 'different-parent')],
    [begin, startPTC(1, 101, 'child'), { type: 'turn/end', seq: 2 }, finishPTC(3, 110, 'child')],
    [begin, startPTC(1, 101, 'child'), finishPTC(502, 210, 'child')],
  ]
  for (const events of cases) {
    const rows = eventToolActivities(events, 'fixture')
    assert.equal(rows.find(x => x.id === 'dsh-tool-1').finishedAt, undefined)
    assert.equal(rows.at(-1).startedAt, undefined, 'unlinked result labels no start')
  }
})

test('PTC tool detail resolves a bounded canonical start and still accepts old result locators', async () => {
  const events = [begin, startPTC(1, 100, 'child'), finishPTC(2, 105, 'child')]
  const handlers = new Map()
  const rpc = { handle: (method, handler) => handlers.set(method, handler) }
  const runtime = { persistence: {
    flushSession: async () => {},
    stat: async () => ({ eventCount: events.length }),
    open: async () => ({
      read: async (offset, count) => ({ events: events.slice(offset, offset + count) }),
      close: async () => {},
    }),
  } }
  const from = entry.indexOf("rpc.handle('session.history.tool',")
  const to = entry.indexOf("rpc.handle('session.history.markdown',", from)
  new Function('rpc', 'runtime', 'nativeHistorySessionId', 'PTCToolCalls', 'PTC_TOOL_PAIR_WINDOW',
    'chatToolID', 'chatToolOutcome', 'pagedHistoryToolPayload', 'fullToolResultText', 'toolIntentMetadata', entry.slice(from, to))(
    rpc, runtime, id => id, PTCToolCalls, 500, chatToolID, chatToolOutcome, value => value, () => 'fixture result', toolIntentMetadata,
  )
  const fetch = handlers.get('session.history.tool')
  for (const sequence of [1, 2]) {
    const result = await fetch({ sessionId: 'fixture', sequence })
    assert.equal(result.id, 'dsh-tool-' + sequence)
    assert.equal(result.phase, 'completed')
    assert.equal(result.result, 'fixture result')
  }
})

test('a PTC approval decorates its exact dispatch start, not its parent or a colliding normal call', () => {
  const c = call(1, 120, 'parent')
  const sub = startPTC(2, 125, 'parent:ptc:1')
  const pending = ask(3, 130, 'ptc-approval', 'parent:ptc:1')
  const settled = decision(4, 145, 'ptc-approval')
  const [audit] = eventApprovalAudits([begin, c, sub, pending, settled], 'fixture')
  assert.equal(audit.toolActivityId, 'dsh-tool-2')
  const [collision] = eventApprovalAudits([begin, call(1, 120, 'parent:ptc:1'), sub, pending, settled], 'fixture')
  assert.equal(collision.toolActivityId, undefined)
})


test('history replay preserves task metadata independently of clipped argument payloads', () => {
  const invocation = call(1, 100, 'late-intent')
  invocation.data.name = 'python_exec'
  invocation.data.arguments = JSON.stringify({ code: 'x'.repeat(30_000), purpose: '核对鉴权头传递' })
  const [row] = eventToolActivities([begin, invocation, result(2, 200, 'late-intent', 1)], 'fixture')
  assert.equal(row.intent.summary, '核对鉴权头传递')
  assert.equal(row.intent.source, 'argument')
  const compact = JSON.parse(JSON.stringify({ ...row, arguments: row.arguments.slice(0, 10), result: '' }))
  assert.equal(compact.intent.summary, row.intent.summary)
  assert.equal(compact.id, 'dsh-tool-1')
})

test('paged PTC replay keeps the exact parent purpose without inheriting it as the child purpose', () => {
  const parent = {type:'tool/call',seq:1,time:101,data:{turn:1,step:0,callId:'root',name:'run_code',arguments:JSON.stringify({description:'定位鉴权传递路径'})}}
  const child = {type:'tool/ptc-dispatch-start',seq:2,time:102,data:{rootCallId:'root',parentCallId:'root',subCallId:'child',name:'read',arguments:{path:'a.py'}}}
  const rows = eventToolActivities([begin,parent,child], 'fixture', Infinity, 30, 2)
  assert.equal(rows.length, 1)
  assert.equal(rows[0].parentTask.activityId, 'dsh-tool-1')
  assert.equal(rows[0].parentTask.summary, '定位鉴权传递路径')
  assert.equal(rows[0].intent, undefined, 'parent context is not the child declaration')
  const [orphan] = eventToolActivities([child], 'fixture')
  assert.equal(orphan.parentTask, undefined, 'a parent outside loaded context stays unknown')
})
