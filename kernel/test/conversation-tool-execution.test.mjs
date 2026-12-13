import test from 'node:test'
import assert from 'node:assert/strict'
import { join, basename } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import search from '../runtime/ios-host-package/fs-search.mjs'
import { createAnthropicSseFromOpenAiResponse } from '../runtime/ios-openai-compat-adapter.mjs'

function fixture(files, read) {
  const tools = {}
  const stats = { reads: 0, active: 0, peak: 0, stats: 0 }
  const root = '/workspace'
  const fs = {
    processPath: path => path,
    resolve: async path => join(root, path),
    listDir: async () => Object.keys(files).map(name => ({ name, type: 'file', target: join(root, name) })),
    stat: async path => {
      if (path === root) return { type: 'directory' }
      stats.stats++
      return { type: 'file', size: Buffer.byteLength(files[basename(path)]) }
    },
    readText: async path => {
      stats.reads++
      stats.peak = Math.max(stats.peak, ++stats.active)
      try {
        if (read) await read(basename(path))
        return files[basename(path)]
      } finally { stats.active-- }
    },
  }
  search.apply({ fs, tools: { register(tool) { tools[tool.name] = tool } },
    workingDirectory: { ensure: async () => root }, effect() {} })
  return { stats, grep: async (args, signal) => (await tools.grep.execute(args, { signal })).output }
}

test('grep filters before file budget and retains order with bounded parallel reads', async () => {
  const files = Object.fromEntries(Array.from({ length: 520 }, (_, i) => [i + '.log', 'noise']))
  for (let i = 0; i < 9; i++) files[i + '.js'] = 'no\r\nhit'
  const { grep, stats } = fixture(files, name => delay(name === '0.js' ? 10 : 1))
  const output = await grep({ pattern: 'hit', include: '**/*.js' })
  assert.equal(output, Array.from({ length: 9 }, (_, i) => i + '.js:2: hit').join('\n'))
  assert.deepEqual(stats, { stats: 9, reads: 9, active: 0, peak: 4 })
})

test('single-file literal search reaches long lines and leaves regex safety enabled', async () => {
  const { grep } = fixture({ 'one.txt': 'x'.repeat(8000) + 'A[B]+.c\ntail' })
  const args = { pattern: 'a[b]+.C', path: 'one.txt', ignoreCase: true, literal: true }
  assert.match(await grep(args), /^one\.txt:1: …x+A\[B\]\+\.c$/)
  assert.match(await grep({ pattern: 'missing' }), /partial search/)
  await assert.rejects(grep({ pattern: '(foo)+' }), /Unsafe grep/)
})

test('grep reports partial scans and stops scheduling reads after cancellation', async () => {
  const files = Object.fromEntries(Array.from({ length: 501 }, (_, i) => [i + '.js', 'miss']))
  const { grep, stats } = fixture(files)
  assert.match(await grep({ pattern: 'absent' }), /partial search: 500/)
  assert.equal(stats.reads, 500)
  const controller = new AbortController()
  const cancelled = fixture(files, () => controller.abort())
  await assert.rejects(cancelled.grep({ pattern: 'miss' }, controller.signal), { name: 'AbortError' })
  assert.ok(cancelled.stats.reads <= 4)
  assert.equal((await fixture({ 'big.txt': 'x'.repeat(300000) }).grep({ pattern: 'x' })).includes('skipped'), true)
})

async function convert(frames) {
  const data = frames.map(tool_calls => 'data: ' + JSON.stringify({ choices: [{ delta: { tool_calls } }] }) + '\n\n')
  const response = new Response(data.join('') + 'data: [DONE]\n\n', { headers: { 'content-type': 'text/event-stream' } })
  const text = await createAnthropicSseFromOpenAiResponse(response, 'model').text()
  return text.split('\n').filter(line => line.startsWith('data:')).map(line => JSON.parse(line.slice(5)))
}
test('parallel deltas retain split names, ID-only continuations and ordered arguments', async () => {
  const events = await convert([
    [{ id: 'a', index: 0, function: { name: 'workspace_' } }],
    [{ id: 'b', index: 1, function: { name: 'grep', arguments: '{"pattern":' } }],
    [{ id: 'a', function: { name: 'read', arguments: { path: 'a.md' } } }],
    [{ id: 'b', function: { arguments: '"hello"}' } }],
  ])
  assert.deepEqual(events.filter(e => e.content_block).map(e => [e.index, e.content_block.id, e.content_block.name]),
    [[0, 'a', 'workspace_read'], [1, 'b', 'grep']])
  const args = [0, 1].map(idx => events.filter(e => e.index === idx).map(e => e.delta?.partial_json ?? '').join(''))
  assert.deepEqual(args.map(s => JSON.parse(s)), [{ path: 'a.md' }, { pattern: 'hello' }])
})
test('distinct IDs without indices never merge and ambiguous fragments are rejected', async () => {
  const calls = ['one', 'two'].map(id => [{ id, function: { name: 'grep', arguments: '{}' } }])
  assert.deepEqual((await convert(calls)).filter(e => e.content_block).map(e => e.content_block.id), ['one', 'two'])
  await assert.rejects(convert([...calls, [{ function: { arguments: 'oops' } }]]), /Ambiguous/)
  await assert.rejects(convert([[{ id: 'a', index: 0 }], [{ id: 'b', index: 0 }]]), /Conflicting/)
})

test('late provider IDs are retained and invalid arguments never become empty calls', async () => {
  const events = await convert([
    [{ index: 0, function: { name: 'read', arguments: '{' } }],
    [{ index: 0, id: 'late', function: { arguments: '}' } }],
  ])
  assert.equal(events.find(e => e.content_block).content_block.id, 'late')
  await assert.rejects(convert([[{ index: 0, function: { name: 'read', arguments: 3 } }]]), /Invalid tool arguments/)
})

test('reasoning snapshots append only new bytes within a block and preserve repeated deltas', async () => {
  const phrase = '思考🙂'.repeat(4000)
  const choices = [
    { delta: { reasoning_content: phrase } },
    { delta: { reasoning_content: phrase } },
    { message: { reasoning_content: phrase + phrase } },
    { message: { reasoning_content: phrase + phrase + '结束' } },
    { delta: { content: '正文' } },
    { message: { reasoning: phrase } },
  ]
  const data = choices.map(choice => 'data: ' + JSON.stringify({ choices: [choice] }) + '\n\n')
  const response = new Response(data.join('') + 'data: [DONE]\n\n', { headers: { 'content-type': 'text/event-stream' } })
  const metrics = []
  const text = await createAnthropicSseFromOpenAiResponse(response, 'model', { onReasoningMetrics: m => metrics.push(m) }).text()
  const parts = text.split('\n').filter(line => line.startsWith('data:')).map(line => JSON.parse(line.slice(5)))
    .filter(event => event.delta?.type === 'thinking_delta').map(event => event.delta.thinking)
  assert.deepEqual(parts, [phrase, phrase, '结束', phrase])
  assert.equal(metrics.at(-1).bytes, Buffer.byteLength(parts.join('')))
})
