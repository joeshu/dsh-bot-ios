import test from 'node:test'
import assert from 'node:assert/strict'
import { ChatStreamRelay } from '../runtime/chat-stream-relay.mjs'
import { projectChatCompletion } from '../runtime/ipc-protocol.mjs'
import { readFileSync } from 'node:fs'

function fixture() {
  let now = 0
  const frames = []
  const timers = []
  const relay = new ChatStreamRelay((turnId, payload) => frames.push({ turnId, ...payload }), {
    clock: () => now,
    schedule: (callback, delay) => {
      const timer = { callback, at: now + delay, cancelled: false }
      timers.push(timer)
      return timer
    },
    cancel: timer => { timer.cancelled = true },
  })
  function advance(time) {
    now = time
    for (const timer of timers) {
      if (!timer.cancelled && timer.at <= now) {
        timer.cancelled = true
        timer.callback()
      }
    }
  }
  return { frames, relay, timers, advance }
}

test('leading edge is immediate, switches preserve order, and each watermark is reproducible', () => {
  const { frames, relay, advance } = fixture()
  relay.append('one', 'reasoning', '想')
  assert.equal(frames.length, 1)
  relay.append('one', 'reasoning', '法')
  relay.append('one', 'content', '正文')
  assert.equal(relay.flush('one', true), 3)
  advance(100)
  assert.deepEqual(frames.map(row => [row.deltaIndex, row.reasoning || row.content]), [[1, '想'], [2, '法'], [3, '正文']])
  assert.equal(frames[2].final, true)
  assert.equal(relay.watermark('one'), 3)
})

test('trailing text batches at 30 Hz while keeping first token and semantic boundaries immediate', () => {
  const { frames, relay, advance, timers } = fixture()
  relay.append('paced', 'content', 'first')
  assert.equal(frames.length, 1)
  advance(10)
  relay.append('paced', 'content', ' second')
  assert.equal(timers.at(-1).at, 33)
  advance(32)
  assert.equal(frames.length, 1)
  advance(33)
  assert.equal(frames.length, 2)
  assert.equal(frames[1].content, ' second')

  advance(34)
  relay.append('paced', 'content', ' third')
  advance(35)
  relay.append('paced', 'reasoning', 'think')
  assert.equal(frames.length, 3, 'a content/reasoning boundary flushes queued text immediately')
  assert.equal(frames[2].content, ' third')
  relay.flush('paced')
  assert.equal(frames[3].reasoning, 'think')

  const source = readFileSync(new URL('../runtime/chat-stream-relay.mjs', import.meta.url), 'utf8')
  assert.match(source, /CHAT_DELTA_INTERVAL_MS = 33/)
})

test('rolled-over timer cannot write into a newer turn and giant Unicode bursts are bounded', () => {
  const { frames, relay, timers } = fixture()
  relay.append('old', 'content', 'opening')
  relay.append('old', 'content', 'stale tail')
  const staleTimer = timers[0]
  const text = 'a'.repeat(32767) + '🌱𝄞'.repeat(40000)
  relay.append('new', 'content', text)
  staleTimer.callback()
  relay.flush('new')
  const fresh = frames.filter(row => row.turnId === 'new')
  assert.equal(frames.filter(row => row.turnId === 'old').length, 1)
  assert.equal(fresh.map(row => row.content).join(''), text)
  assert.deepEqual(fresh.map(row => row.deltaIndex), fresh.map((_, index) => index + 1))
  assert.ok(fresh.every(row => row.content.length <= 32768 && !/[\uD800-\uDBFF]$/.test(row.content)))
})

test('bursty fixture preserves all text with fewer writes than a 96-code-unit threshold', () => {
  const { frames, relay, advance } = fixture()
  const piece = '输出ab12🌱'
  const samples = 10_000
  for (let index = 0; index < samples; index++) {
    advance(Math.floor(index / 10))
    relay.append('stress', 'content', piece)
  }
  relay.flush('stress')
  assert.equal(frames.map(row => row.content).join(''), piece.repeat(samples))
  assert.ok(frames.length <= 240, `wire batches: ${frames.length}`)
  assert.ok(frames.every((row, i) => row.deltaIndex === i + 1))
})

test('turn completion can omit duplicate aggregates while keeping structured rows', () => {
  const rows = [{ id: 'a', content: '答', reasoning: '想' }]
  assert.deepEqual(projectChatCompletion(rows, { includeAggregate: false }), { assistantMessages: rows })
})

test('Swift advances checkpoints on disk receipt, and range repair is scoped and read-only', () => {
  const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
  const step = host.split('case "chat.stepCommitted":')[1].split('case "chat.stepRetried":')[0]
  assert.match(step, /ctx\.durability\.record/)
  assert.match(step, /case "chat\.durableThrough":[\s\S]*?ctx\.durability\.acknowledge/)
  assert.doesNotMatch(step.split('case "chat.durableThrough":')[0], /ctx\.durability\.acknowledge/)
  const repair = host.split('private func repairCompletedRange')[1].split('private func mergeCommittedRows')[0]
  assert.match(repair, /request\("session\.history\.reconcile"/)
  assert.match(repair, /chatRepairTokens\[sessionId\] == token/)
  assert.match(repair, /record\["sessionId"\] as\? String == sessionId/)
  assert.doesNotMatch(repair, /sendMessage|retryModelStep|callTool/)
})
