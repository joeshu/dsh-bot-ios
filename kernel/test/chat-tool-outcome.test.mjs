import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { ChatToolCalls, chatToolID, toolFailureKind, chatToolOutcome, requestToolsForTextOnlyRetry } from '../runtime/chat-tool-outcome.mjs'
import { deepSeekRequestPolicy } from '../runtime/chat-request-policy.mjs'

const withText = (text) => ({ message: { isError: false, content: [{ type: 'text', text }] } })

test('bridge failure in a nominally successful Python result is displayed as failed', () => {
  const result = withText('Tool failed: IPC error (-32000): Traceback (most recent call last):\nSynthetic failure')
  assert.equal(chatToolOutcome(result, 'python_exec'), 'failed')
  assert.equal(chatToolOutcome(result, 'read'), 'completed', 'file content is not a tool failure envelope')
  assert.equal(chatToolOutcome(withText('Example: Tool failed: IPC error (-32000): ...'), 'python_exec'), 'completed')
  assert.equal(chatToolOutcome(withText('result says there were no errors'), 'python_exec'), 'completed')
})

test('explicit failure, cancellation and actual exit status take precedence over generic output', () => {
  assert.equal(chatToolOutcome({ error: { code: 'TOOL_ABORTED_BEFORE_DISPATCH' } }, 'python_exec'), 'cancelled')
  assert.equal(chatToolOutcome({ message: { isError: true } }, 'read'), 'failed')
  assert.equal(chatToolOutcome({ ...withText('complete'), meta: { exitCode: 1 } }, 'node_exec'), 'failed')
  assert.equal(chatToolOutcome(withText('[exit 0]\nfinished'), 'terminal_exec'), 'completed')
})

test('live, full history and compact timeline use the same outcome function', () => {
  const entry = readFileSync(new URL('../runtime/dsh-ios-entry.mjs', import.meta.url), 'utf8')
  assert.match(entry, /activity\.phase = chatToolOutcome\(data, activity\.toolName\)/)
  assert.match(entry, /const phase = chatToolOutcome\(event\.data, toolName\)/)
  assert.match(entry, /phase: !resultEvent \? 'unknown' : chatToolOutcome\(/)
  const ui = readFileSync(new URL('../../ios/Sources/UI/ChatCardsAndSheets.swift', import.meta.url), 'utf8')
  assert.match(ui, /if allCompleted \{ return "全部执行完成" \}/)
  const chat = readFileSync(new URL('../../ios/Sources/UI/ChatView.swift', import.meta.url), 'utf8')
  assert.match(chat, /conversationScrollRegion\(proxy: proxy, timeline: timeline\)\s*\.safeAreaInset\(edge: \.bottom, spacing: 0\)\s*\{\s*VStack\(spacing: 0\)\s*\{\s*conversationFooterNotices/,
    'the transcript must not reserve a second standalone navigation row')
  const composer = readFileSync(new URL('../../ios/Sources/UI/ChatComposerBarView.swift', import.meta.url), 'utf8')
  assert.match(composer, /jumpTitle: jumpTitle,[\s\S]*?onJumpToLatest: onJumpToLatest/,
    'return-to-latest shares the existing compact metrics row below the composer')
})

test('an already displayed tool is not a second speech boundary when its result arrives', () => {
  const model = readFileSync(new URL('../../ios/Sources/Runtime/AgentModels.swift', import.meta.url), 'utf8')
  const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
  assert.match(model, /guard !callId\.isEmpty, recordedToolCallIDs\.insert\(callId\)\.inserted else \{ return \}/)
  assert.equal(Array.from(model.matchAll(/recordedToolCallIDs\.removeAll\(\)/g)).length, 2)
  assert.match(host, /\$0\.sessionId == sessionId && \$0\.id == activityId/)
  assert.match(host, /else if existingIndex == nil/)
})

test('mixed content and reasoning is not reordered by the Node or native debounce', () => {
  const entry = readFileSync(new URL('../runtime/dsh-ios-entry.mjs', import.meta.url), 'utf8')
  const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
  assert.match(entry, /chunk\.type === 'text-delta'[\s\S]*?deltaRelay\.append\(active\.turnId, 'content', separator \+ chunk\.text\)/)
  assert.match(entry, /chunk\.type === 'reasoning-delta' && chunk\.text\) \{\s*deltaRelay\.append\(active\.turnId, 'reasoning', chunk\.text\)/)
  assert.match(host, /if !reasoningDelta\.isEmpty \{\s*if !ctx\.pendingContentBuffer\.isEmpty \{ self\.flushPendingStreamBuffers/)
  assert.match(host, /if !contentDelta\.isEmpty \{\s*if !ctx\.pendingReasoningBuffer\.isEmpty \{ self\.flushPendingStreamBuffers/)
})

const startCall = (seq, step = 1) => ({ type: 'tool/call', seq, data: { turn: 1, step, callId: 'reused' } })
const finishCall = (seq, step, sourceEventSeqs) => ({
  type: 'tool/result', seq, sourceEventSeqs,
  data: { turn: 1, step, message: { source: { callId: 'reused' } } },
})

test('durable source sequences disambiguate identical tool ids, including reverse completion order', () => {
  const calls = new ChatToolCalls()
  calls.add(startCall(10))
  calls.add(startCall(11))
  assert.equal(calls.take(finishCall(12, 1, [11])).seq, 11)
  assert.equal(calls.take(finishCall(13, 1, [10])).seq, 10)
  assert.equal(calls.size, 0)
  assert.notEqual(chatToolID(10), chatToolID(11))
})

test('an unmatched authoritative source never steals a same-id call; ambiguous legacy results stay unresolved', () => {
  const calls = new ChatToolCalls()
  calls.add(startCall(10))
  calls.add(startCall(11))
  calls.add(startCall(12, 2))
  assert.equal(calls.take(finishCall(13, 1, [9])), undefined)
  assert.equal(calls.take(finishCall(14, 1)), undefined)
  assert.equal(calls.take(finishCall(15, 2)).seq, 12)
  assert.equal(calls.take(finishCall(16, 2, [10])), undefined)
  assert.equal(calls.size, 2)
})

test('tool timeline keeps disk-backed identities when compacting old previews', () => {
  const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
  const model = readFileSync(new URL('../../ios/Sources/UI/ChatCardsAndSheets.swift', import.meta.url), 'utf8')
  assert.match(host, /ctx\.streamState\.recordToolCall\(callId: activityId\)/)
  assert.match(host, /response\["callSequence"\] as\? Int == sequence/)
  assert.match(model, /activities\.prefix\(visibleActivityCount\)/)
  const compaction = host.slice(host.indexOf('private func compactOldToolActivityPayloads'),
    host.indexOf('private func handleDSHApprovalAuditNotification'))
  assert.match(compaction, /callSequence != nil/)
  assert.doesNotMatch(compaction, /removeAll|remove\(at:/)
})

test('history truncation reconciles local rows only after an acknowledged SQLite cutoff', () => {
  const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
  const truncate = host.slice(host.indexOf('private func truncateConfirmedHistory'),
    host.indexOf('/// Updates per-Bot disabled tool names'))
  const ack = truncate.indexOf('response["truncated"] as? Bool == true')
  const cutoff = truncate.indexOf('response["effectiveFromSeq"] as? Int')
  assert.ok(ack > 0 && cutoff > ack && truncate.indexOf('dshToolActivities.removeAll') > cutoff)
})

test('checkpoint ownership follows persisted DSH turn boundaries instead of message IDs', async () => {
  const { createUserMessage } = await import('../runtime/node_modules/@deepseek-ai/dsh-llm/lib/index.js')
  const { CheckpointTurn } = await import('../runtime/chat-tool-outcome.mjs')
  const tracker = new CheckpointTurn()
  const user = createUserMessage({ content: [{ type: 'text', text: 'example' }], source: { kind: 'user' } })
  const steer = createUserMessage({ content: [{ type: 'text', text: 'continue' }], source: { kind: 'user' } })
  const oldCall = { type: 'tool/call', seq: 70, data: { turn: 3 } }
  assert.equal(tracker.observe({ type: 'user/message', seq: 61, data: user }), undefined)
  tracker.observe({ type: 'turn/start', seq: 63, data: { turn: 3 } })
  assert.notEqual(user.id, steer.id)
  assert.equal(tracker.observe({ type: 'user/message', seq: 65, data: user }), 63)
  assert.equal(tracker.observe(oldCall), 63)
  assert.equal(tracker.observe({ type: 'user/message', seq: 75, data: steer }), 63)
  assert.equal(tracker.observe({ type: 'assistant/attempt', seq: 80, data: { turn: 3 } }), 63)
  tracker.observe({ type: 'turn/end', seq: 81, data: { turn: 3 } })
  assert.equal(tracker.observe(oldCall), undefined)
  tracker.observe({ type: 'turn/start', seq: 82, data: { turn: 4 } })
  assert.equal(tracker.sequenceFor(oldCall), undefined)
})

test('SQLite can seed a history page from a distant turn boundary without reading prior messages', async () => {
  const { DatabaseSync } = await import('node:sqlite')
  process.argv.push('--database=:memory:')
  let SQLiteSessionPersistence
  try { ({ SQLiteSessionPersistence } = await import('../runtime/sqlite-session-persistence.mjs')) }
  finally { process.argv.pop() }
  const db = new DatabaseSync(':memory:')
  try {
    db.exec('CREATE TABLE session_events (session_id TEXT, seq INTEGER, event_json TEXT, PRIMARY KEY(session_id, seq))')
    const insert = db.prepare('INSERT INTO session_events VALUES (?, ?, ?)')
    const boundary = { type: 'turn/start', seq: 4, data: { turn: 3 } }
    insert.run('topic', boundary.seq, JSON.stringify(boundary))
    insert.run('other', 100, JSON.stringify({ type: 'turn/end', seq: 100 }))
    insert.run('topic', 200, JSON.stringify({ type: 'assistant/message', seq: 200 }))
    insert.run('topic', 500, JSON.stringify({ type: 'turn/end', seq: 500 }))
    const persistence = Object.create(SQLiteSessionPersistence.prototype)
    persistence.stmt = sql => db.prepare(sql)
    assert.deepEqual(persistence.precedingTurnBoundary('topic', 400), boundary)
    assert.equal(persistence.precedingTurnBoundary('topic', 4), undefined)
    assert.equal(persistence.precedingTurnBoundary('topic', 501).type, 'turn/end')
  } finally { db.close() }
})

test('text-only recovery removes tool declarations from the real retry request', () => {
  const tools = [{ name: 'scoped_tool' }, { name: 'global_tool' }]
  assert.equal(requestToolsForTextOnlyRetry(tools, false), tools)
  assert.deepEqual(requestToolsForTextOnlyRetry(tools, true), [])
  const entry = readFileSync(new URL('../runtime/dsh-ios-entry.mjs', import.meta.url), 'utf8')
  assert.match(entry, /args\[2\] = requestToolsForTextOnlyRetry\(args\[2\], active\?\.retryTextOnly === true\)/)
  assert.match(entry, /name: 'dsbot-ios-text-only-retry-state'[\s\S]*?required: true[\s\S]*?runtime\.activeTurns\.get\(id\)\?\.retryTextOnly/)
  assert.match(entry, /agentCtx\.on\('agent\/request',[\s\S]*?requestPolicy\?\.maxTokens[\s\S]*?return Number\.isSafeInteger\(maxTokens\)/)
  assert.match(entry, /permissionMode,\s*requestPolicy, done: false/)
})

test('DeepSeek reasoning effort is explicit and bounds output on compatible endpoints', () => {
  assert.deepEqual(deepSeekRequestPolicy({ officialEndpoint: true, model: 'deepseek-flash', effort: 'medium' }),
    { reasoningEffort: 'off', maxTokens: 8_192 })
  assert.deepEqual(deepSeekRequestPolicy({ officialEndpoint: true, model: 'deepseek-flash-thinking', effort: 'medium' }),
    { reasoningEffort: 'low', maxTokens: 12_288 })
  assert.deepEqual(deepSeekRequestPolicy({ officialEndpoint: false, model: 'deepseek-v1-flash', effort: 'medium' }),
    { reasoningEffort: 'low', maxTokens: 12_288 })
  assert.deepEqual(deepSeekRequestPolicy({ officialEndpoint: false, model: 'glm-5.2', effort: 'high' }),
    { reasoningEffort: 'high', maxTokens: 16_384 })
})

test('new and resumed sessions start with the same selected tool, reasoning and group policy', () => {
  const entry = readFileSync(new URL('../runtime/dsh-ios-entry.mjs', import.meta.url), 'utf8')
  assert.match(entry, /function setupAgent\([\s\S]*?reasoningEffort = 'medium', disabledTools = \[\], isGroupSession = false, groupContextText = ''\)/)
  assert.match(entry, /setToolsEnabled\(toolsEnabled, subagentEnabled, webSearchEnabled, redteamMode,[\s\S]*?reasoningEffort, disabledTools, isGroupSession, groupContextText\)/)
  assert.match(entry, /reasoningEffort: requestedEffort,[\s\S]*?disabledTools,[\s\S]*?isGroupSession: params\.isGroup === true,[\s\S]*?groupContextText:/)
  assert.match(entry, /active\.setToolsEnabled\(toolsEnabled,[\s\S]*?requestedEffort, disabledTools, params\.isGroup === true/)
})

test('continuation drafts stay short and describe tool success as an unverified receipt', () => {
  const coordinator = readFileSync(new URL('../../ios/Sources/UI/ChatHistoryCoordinator.swift', import.meta.url), 'utf8')
  assert.match(coordinator, /本轮工具回执（仅表示工具返回成功，不能单独证明目标已验证）/)
  assert.match(coordinator, /请先按需核对工具回执与实际状态/)
  assert.doesNotMatch(coordinator, /suffix\(1200\)|prefix\(1600\)/)
  assert.doesNotMatch(coordinator, /已完成检查点（无需重跑）/)
})

test('streaming layout protects compact titles, dark metadata, and separates live speed from session average', () => {
  const chat = readFileSync(new URL('../../ios/Sources/UI/ChatView.swift', import.meta.url), 'utf8')
  const timeline = readFileSync(new URL('../../ios/Sources/UI/ChatTimelineComponents.swift', import.meta.url), 'utf8')
  assert.match(timeline, /minHeight: expanded \? max\(32, cardHeight \+ 4\) : cardHeight\)[\s\S]*?background\(expanded \? Color\.clear : ChatSurface\.thought[\s\S]*?maxWidth: expanded \? \.infinity : nil/)
  assert.match(timeline, /struct CompactToolReceiptLabel[\s\S]*?conversationFont\(\.streamToolTitle\)[\s\S]*?padding\(\.vertical, cardVPad\)[\s\S]*?frame\(minHeight: cardHeight\)[\s\S]*?background\(ChatSurface\.tool/)
  const streaming = readFileSync(new URL('../../ios/Sources/UI/ChatStreamingViews.swift', import.meta.url), 'utf8')
  assert.match(chat, /VStack\(alignment: \.leading, spacing: 4\) \{\s*ForEach\(slices\)/)
  assert.match(streaming, /VStack\(alignment: \.leading, spacing: 4\) \{\s*ForEach\(group\.segments\)/)
  assert.doesNotMatch(chat, /DSMarkdownText\(visible, headingMessageID: part.id\).equatable\(\)\s*\.padding\(\.horizontal/)
  assert.doesNotMatch(streaming, /\.equatable\(\)\s*\.padding\(\.horizontal, DS.Space.sm\)\s*\}\s*case \.toolGroup/)
  const header = readFileSync(new URL('../../ios/Sources/UI/ChatCockpitHeaderView.swift', import.meta.url), 'utf8')
  assert.match(header, /isRunning && horizontalSize != \.compact/)
  assert.match(header, /isRunning, horizontalSize != \.compact, let routed/)
  const design = readFileSync(new URL('../../ios/Sources/UI/DesignSystem.swift', import.meta.url), 'utf8')
  assert.match(design, /userInterfaceStyle == \.dark[\s\S]*?#A3B3C9/)
  assert.ok(streaming.includes('实时 \\(streamMetrics.bytesPerSecond) B/s'))
  assert.ok(streaming.includes('会话均速'))
  assert.doesNotMatch(streaming, /if let rate = metrics\?\.tokensPerSecond \{ return String\(format: "均/)
})

test('tool failure diagnostics preserve typed reasons and classify older receipts', () => {
  assert.equal(toolFailureKind({ errorKind: 'missing_module' }, 'IPC request timeout'), 'missing_module')
  assert.equal(toolFailureKind({}, '[exit 127]\npython: not found'), 'command_not_found')
  assert.equal(toolFailureKind({}, 'IPC channel closed'), 'transport_unknown')
  assert.equal(toolFailureKind({}, '超过 IPC 上限'), 'frame_too_large')
  assert.equal(toolFailureKind({}, 'File size: 19,563,856 bytes'), undefined)
})
