import test from 'node:test'
import assert from 'node:assert/strict'
import { searchNativeTopicEvents } from '../runtime/native-topic-search.mjs'
const resolve = value => {
  if (typeof value !== 'string' || !/^[a-z]+(?::[a-z]+)?$/.test(value)) throw new TypeError('Invalid topic')
  return 'ios:' + value
}
const request = { sessionId: 'bot:topic', query: 'needle' }
test('search queries one exact topic, applies current-message filters and retains cursor', async () => {
  let observed
  const result = await searchNativeTopicEvents({ ...request, cursor: 'page' }, {
    resolve, isPrivate: () => false, engine: { searchEvents: async args => {
      observed = args
      return { session: { id: 'ios:bot:topic' }, items: [{ sessionId: 'ios:bot:topic', surface: 'current', seq: 23, type: 'assistant/message', snippet: 'needle' }], nextCursor: 'next' }
    } },
  })
  assert.equal(observed.sessionId, 'ios:bot:topic')
  assert.equal(observed.cursor, 'page')
  assert.equal(observed.limit, 20)
  assert.deepEqual(observed.filters[1], { kind: 'surface', values: ['current'] })
  assert.equal(result.sessionId, request.sessionId)
  assert.equal(result.results[0].sequence, 23)
  assert.equal(result.nextCursor, 'next')
})
test('private topics are rejected before indexing and privacy changes reject pending results', async () => {
  let called = false
  await assert.rejects(searchNativeTopicEvents(request, { resolve, isPrivate: () => true,
    engine: { searchEvents() { called = true } } }))
  assert.equal(called, false)
  let privateNow = false
  await assert.rejects(searchNativeTopicEvents(request, { resolve, isPrivate: () => privateNow,
    engine: { searchEvents: async () => { privateNow = true; return { session: { id: 'ios:bot:topic' }, items: [] } } } }))
})
test('foreign and subagent headers cannot return snippets, malformed queries never execute', async () => {
  for (const session of [{ id: 'ios:other' }, { id: 'ios:bot:topic', origin: 'subagent' }]) {
    await assert.rejects(searchNativeTopicEvents(request, { resolve, isPrivate: () => false,
      engine: { searchEvents: async () => ({ session, items: [{ sessionId: 'ios:bot:topic', surface: 'current', seq: 1, type: 'user/message', snippet: 'secret' }] }) } }))
  }
  for (const query of ['', ' '.repeat(3), '🙂'.repeat(161)]) {
    await assert.rejects(searchNativeTopicEvents({ ...request, query }, { resolve, isPrivate: () => false, engine: null }))
  }
})
test('results deduplicate event IDs, reject non-message events and bound excerpts at scalar boundaries', async () => {
  const result = await searchNativeTopicEvents(request, { resolve, isPrivate: () => false,
    engine: { searchEvents: async () => ({ session: { id: 'ios:bot:topic' }, items: [
      { sessionId: 'ios:bot:topic', surface: 'current', seq: 1, type: 'user/message', snippet: '🙂'.repeat(700) },
      { sessionId: 'ios:bot:topic', surface: 'current', seq: 1, type: 'user/message', snippet: 'duplicate' },
      { sessionId: 'ios:bot:topic', surface: 'current', seq: 2, type: 'tool/result', snippet: 'not a message' },
      { sessionId: 'ios:foreign', surface: 'current', seq: 3, type: 'user/message', snippet: 'foreign' },
    ] }) } })
  assert.equal(result.results.length, 1)
  assert.equal(Array.from(result.results[0].snippet).length, 600)
  assert.equal(result.results[0].snippet.includes('\uFFFD'), false)
})
