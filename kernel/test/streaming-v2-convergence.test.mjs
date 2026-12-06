import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { ChatStreamRelay } from '../runtime/chat-stream-relay.mjs'
import {
  anthropicToOpenAiRequest,
  createAnthropicSseFromOpenAiResponse,
  ensureAnthropicStreamComplete,
  installCustomEndpointCompatFetch,
} from '../runtime/ios-openai-compat-adapter.mjs'

const REPO_ROOT = fileURLToPath(new URL('../..', import.meta.url))
const readRepoFile = (relPath) => readFileSync(join(REPO_ROOT, relPath), 'utf8')

test('Streaming Engine v2: ChatStreamRelay adapts pacing above 32 KiB and resets cleanly on turn rollover', () => {
  let now = 0
  let nextHandle = 1
  const scheduled = []
  const cancelled = []
  const frames = []

  const relay = new ChatStreamRelay(
    (turnId, delta) => frames.push({ turnId, at: now, ...delta }),
    {
      clock: () => now,
      schedule: (fn, delay) => {
        const handle = nextHandle++
        scheduled.push({ handle, at: now + delay, delay, fn })
        return handle
      },
      cancel: (handle) => cancelled.push(handle),
    }
  )

  // Initial delta emits immediately and advances clock within normal 33ms / 384-char budget.
  relay.append('turn-1', 'content', 'A'.repeat(100))
  assert.equal(frames.length, 1)
  assert.equal(frames[0].content.length, 100)

  // Under 32,768 chars, hitting 384 buffered chars forces immediate flush at normal budget.
  now += 10
  relay.append('turn-1', 'content', 'B'.repeat(300))
  assert.equal(frames.length, 1) // scheduled because 300 < 384 and 10 < 33ms
  assert.equal(scheduled.at(-1).delay, 23)
  now += 5
  relay.append('turn-1', 'content', 'C'.repeat(90))
  assert.equal(frames.length, 2)
  assert.equal(frames[1].content, 'B'.repeat(300) + 'C'.repeat(90))

  // Cross 32,768 emitted chars so relay switches to 48ms / 768-char long-turn mode.
  now += 40
  const large = 'X'.repeat(33_000)
  relay.append('turn-1', 'content', large)
  const countAfterLarge = frames.length
  assert.ok(countAfterLarge >= 3)

  now += 10
  relay.append('turn-1', 'content', 'Y'.repeat(400))
  // In long-turn mode (>= 32,768 chars), 400 < 768 and 10 < 48ms so it coalesces with 38ms remaining delay.
  assert.equal(frames.length, countAfterLarge)
  assert.equal(scheduled.at(-1).delay, 38)

  now += 10
  relay.append('turn-1', 'content', 'Z'.repeat(380))
  // 400 + 380 = 780 >= 768 forces immediate long-turn flush.
  assert.equal(frames.length, countAfterLarge + 1)
  assert.equal(frames[countAfterLarge].content, 'Y'.repeat(400) + 'Z'.repeat(380))
  assert.equal(frames.map((f) => f.content).join(''), 'A'.repeat(100) + 'B'.repeat(300) + 'C'.repeat(90) + large + 'Y'.repeat(400) + 'Z'.repeat(380))

  // Turning over to a new turnId resets adaptive counters back to 33ms / 384 chars.
  now += 5
  const countBeforeTurn2 = frames.length
  relay.append('turn-2', 'content', 'start')
  assert.equal(frames.length, countBeforeTurn2 + 1)
  now += 10
  relay.append('turn-2', 'content', 'N'.repeat(100))
  assert.equal(scheduled.at(-1).delay, 23)
  relay.flush('turn-2', true)
  assert.equal(frames.at(-1).turnId, 'turn-2')
  assert.ok(cancelled.length >= 1)
})

test('Streaming Engine v2: OpenAI adapter handles split tool names, cached_tokens, stream_options fallback retry, and timeout/abort', async () => {
  const reqPayload = anthropicToOpenAiRequest({
    model: 'gpt-4o',
    stream: true,
    messages: [{ role: 'user', content: 'hi' }],
  })
  assert.deepEqual(reqPayload.stream_options, { include_usage: true })

  // 1) Split tool_calls name + early arguments + cached_tokens + monotonic blockIndex
  const encoder = new TextEncoder()
  const oaiSseChunks = [
    'data: {"id":"1","model":"gpt-4o","choices":[{"index":0,"delta":{"content":"Let me check."}}]}\n\n',
    // First tool call arrives with arguments BEFORE name completes across two chunks
    'data: {"id":"2","model":"gpt-4o","choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"arguments":"{\\"path\\":"}}]}}]}\n\n',
    'data: {"id":"3","model":"gpt-4o","choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"name":"workspace_"}}]}}]}\n\n',
    'data: {"id":"4","model":"gpt-4o","choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"name":"read","arguments":"\\"README.md\\"}"}}]}}]}\n\n',
    // Second tool call in same turn verifies strictly monotonic blockIndex
    'data: {"id":"5","model":"gpt-4o","choices":[{"index":0,"delta":{"tool_calls":[{"index":1,"id":"call_2","function":{"name":"workspace_list","arguments":"{}"}}]},"finish_reason":"tool_calls"}]}\n\n',
    'data: {"id":"6","model":"gpt-4o","choices":[],"usage":{"prompt_tokens":300,"completion_tokens":45,"prompt_tokens_details":{"cached_tokens":128}}}\n\n',
    'data: [DONE]\n\n',
  ]
  const oaiResponse = new Response(new ReadableStream({
    start(controller) {
      for (const chunk of oaiSseChunks) controller.enqueue(encoder.encode(chunk))
      controller.close()
    },
  }), { status: 200, headers: { 'content-type': 'text/event-stream' } })

  const convertedText = await createAnthropicSseFromOpenAiResponse(oaiResponse, 'gpt-4o').text()
  const events = convertedText
    .split('\n\n')
    .filter(Boolean)
    .map((block) => {
      const dataLine = block.split('\n').find((l) => l.startsWith('data:'))
      return dataLine ? JSON.parse(dataLine.slice(5).trim()) : null
    })
    .filter(Boolean)

  const starts = events.filter((e) => e.type === 'content_block_start')
  assert.equal(starts.length, 3)
  assert.deepEqual(starts.map((s) => s.index), [0, 1, 2])
  assert.equal(starts[0].content_block.type, 'text')
  assert.equal(starts[1].content_block.type, 'tool_use')
  assert.equal(starts[1].content_block.name, 'workspace_read')
  assert.equal(starts[2].content_block.name, 'workspace_list')

  const call1ArgDeltas = events
    .filter((e) => e.type === 'content_block_delta' && e.index === 1 && e.delta?.type === 'input_json_delta')
    .map((e) => e.delta.partial_json)
    .join('')
  assert.equal(call1ArgDeltas, '{"path":"README.md"}')

  const msgDelta = events.find((e) => e.type === 'message_delta')
  assert.equal(msgDelta.usage.cache_read_input_tokens, 128)
  assert.equal(msgDelta.usage.input_tokens, 300)

  // 2) stream_options 400 fallback retry via installCustomEndpointCompatFetch
  const origFetch = globalThis.fetch
  const origInstalled = globalThis.__DSBOT_COMPAT_FETCH_INSTALLED__
  const seenCalls = []
  try {
    globalThis.__DSBOT_COMPAT_FETCH_INSTALLED__ = false
    globalThis.fetch = async (url, init) => {
      const href = String(url)
      const parsedBody = init?.body ? JSON.parse(String(init.body)) : null
      seenCalls.push({ href, body: parsedBody })
      if (href.endsWith('/v1/messages')) {
        return new Response(JSON.stringify({ error: { message: 'Unknown path /messages' } }), { status: 404 })
      }
      if (href.endsWith('/v1/chat/completions') && parsedBody?.stream_options) {
        return new Response(JSON.stringify({ error: { message: 'Unrecognized parameter: stream_options' } }), { status: 400 })
      }
      return new Response('data: {"choices":[{"index":0,"delta":{"content":"ok"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n', {
        status: 200,
        headers: { 'content-type': 'text/event-stream' },
      })
    }
    installCustomEndpointCompatFetch({
      getProviderBaseURL: () => 'https://compat-test.example/v1',
      isOfficialBase: () => false,
    })
    const resp = await globalThis.fetch('https://compat-test.example/v1/messages', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': 'sk-test' },
      body: JSON.stringify({ model: 'custom-m', stream: true, messages: [{ role: 'user', content: 'hi' }] }),
    })
    assert.equal(resp.status, 200)
    const bodyText = await resp.text()
    assert.match(bodyText, /"text":"ok"/)
    assert.equal(seenCalls.length, 3)
    assert.ok(seenCalls[1].body.stream_options)
    assert.equal(seenCalls[2].body.stream_options, undefined)
  } finally {
    globalThis.fetch = origFetch
    globalThis.__DSBOT_COMPAT_FETCH_INSTALLED__ = origInstalled
  }

  // 3) Idle timeout & AbortSignal propagation on stalled streams
  const stalledResp = new Response(new ReadableStream({ start() {} }), {
    status: 200,
    headers: { 'content-type': 'text/event-stream' },
  })
  await assert.rejects(
    createAnthropicSseFromOpenAiResponse(stalledResp, 'gpt-4o', { idleTimeoutMs: 25 }).text(),
    /idle timeout/i
  )

  const abortController = new AbortController()
  const abortedResp = new Response(new ReadableStream({ start() {} }), {
    status: 200,
    headers: { 'content-type': 'text/event-stream' },
  })
  const readerPromise = ensureAnthropicStreamComplete(abortedResp, {
    signal: abortController.signal,
    idleTimeoutMs: 5_000,
  }).text()
  setTimeout(() => abortController.abort(), 15)
  await assert.rejects(readerPromise, /AbortError/i)
})

test('Streaming Engine v2: Kernel & iOS architecture invariants hold across all edited modules', () => {
  const entry = readRepoFile('kernel/runtime/dsh-ios-entry.mjs')
  const agentModels = readRepoFile('ios/Sources/Runtime/AgentModels.swift')
  const presentation = readRepoFile('ios/Sources/Runtime/StreamingMarkdownPresentation.swift')
  const designSystem = readRepoFile('ios/Sources/UI/DesignSystem.swift')
  const app = readRepoFile('ios/Sources/App/DSBotStandaloneApp.swift')
  const host = readRepoFile('ios/Sources/Runtime/LocalAgentHost.swift')
  const presentationState = readRepoFile('ios/Sources/UI/ChatPresentationState.swift')
  const timeline = readRepoFile('ios/Sources/UI/ChatTimelineOrdering.swift')
  const streamingViews = readRepoFile('ios/Sources/UI/ChatStreamingViews.swift')
  const composer = readRepoFile('ios/Sources/UI/ChatComposerBarView.swift')
  const scrollPos = readRepoFile('ios/Sources/UI/ChatScrollPosition.swift')
  const scrollAnchor = readRepoFile('ios/Sources/UI/ChatScrollAnchorController.swift')
  const chatView = readRepoFile('ios/Sources/UI/ChatView.swift')

  // Kernel invariants (D1, D2, D3, D8)
  assert.match(entry, /active\.needsParagraphBreak && active\.timelinePromotionCapped === true && !chunk\.text\.startsWith\('\\n'\)/)
  assert.match(entry, /rpc\.notify\('chat\.stepPromotionCapped', \{/)
  assert.match(entry, /active\.sentUserSeqs \?\?= new Set\(\)/)
  assert.match(entry, /\.\.\.\(isInitialUser \? \{ clientTurnId: active\.turnId \} : \{ steered: true \}\)/)
  assert.match(entry, /persistedUserMessages\.length > 1 \? \{ userMessages: persistedUserMessages \} : \{\}/)
  assert.match(entry, /return \{ sessionId, startSeq, endSeq, cursor, nextCursor, messages, toolActivities, approvals \}/)

  // Runtime & Markdown FSM invariants (D2, D4, D5, D6)
  assert.match(agentModels, /public final class LiveMetrics: ObservableObject/)
  assert.match(agentModels, /public func performBatchUpdate\(_ updates: \(\) -> Void\)/)
  assert.match(agentModels, /public private\(set\) var hasCommittedStepInTurn: Bool = false/)
  assert.match(agentModels, /existing\.append\(delta\)/)
  assert.match(agentModels, /updateActiveTextControlScan\(with delta: String, insideFence: Bool\)/)
  assert.match(agentModels, /insideFence: wasInsideFence \|\| markdown\.isInsideFence/)
  assert.match(agentModels, /isSetextUnderline\(trimmed\)/)
  assert.match(agentModels, /if currentBlockKind == \.prose && completedLineCount >= 32/)
  assert.match(presentation, /maxLiveCodePreviewLines = 36/)
  assert.match(designSystem, /private final class DSCodeBlockHighlightCache/)
  assert.match(designSystem, /lines\.count > 42/)
  assert.match(designSystem, /Array\(lines\.prefix\(36\)\)/)

  // UI & Scroll & Metrics invariants (D1, D2, D4, D6, D7)
  assert.match(presentationState, /private static func normalizedStepSlice\(/)
  assert.match(timeline, /var activeTurnAllID: String\? = nil/)
  assert.match(timeline, /var cappedAfterSequence: Int\? = nil/)
  assert.match(streamingViews, /let segmentID: String/)
  assert.match(streamingViews, /let hasRunningTurnToolInTimeline: Bool/)
  assert.match(streamingViews, /\.padding\(DS\.Space\.sm\)/)
  assert.match(streamingViews, /struct ChatSessionMetricsButton: View \{\s+@ObservedObject var streamMetrics: StreamingTurnState\.LiveMetrics/)
  assert.match(composer, /struct ChatStopButton: View \{\s+@ObservedObject var streamMetrics: StreamingTurnState\.LiveMetrics/)
  assert.match(scrollPos, /panGestureRecognizer\.addTarget\(self, action: #selector\(handleScrollPan\(_:\)\)\)/)
  assert.doesNotMatch(scrollPos, /\.delegate\s*=/)
  assert.match(scrollAnchor, /!scrollPosition\.isUserInteracting/)
  assert.match(chatView, /\.defaultScrollAnchor\(\.bottom, for: \.sizeChanges\)/)
  assert.match(chatView, /scrollPosition\.onUserScrollUp = \{/)

  // Resilience invariants (D8)
  assert.match(app, /final class BackgroundSuspendLease/)
  assert.match(app, /host\.enterBackgroundWithGrace\(/)
  assert.match(host, /let stallLimitSeconds: TimeInterval = hasRunningTool \? 330 : 90/)
  assert.match(host, /elapsedNs >= flushInterval/)
  assert.match(host, /private func mergePersistedArtifacts\(/)
  assert.match(host, /case "chat\.stepPromotionCapped":/)
  assert.match(host, /!chronologicalStreamingSessions\.contains\(sessionId\) \|\| ctx\.promotionCappedAfterSequence != nil/)
})
