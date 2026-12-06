import assert from 'node:assert/strict'
import test from 'node:test'
import { readFileSync } from 'node:fs'

const read = (path) => readFileSync(new URL('../../' + path, import.meta.url), 'utf8')
const chat = read('ios/Sources/UI/ChatView.swift') + '\n' + read('ios/Sources/UI/ChatScrollAnchorController.swift')
const cards = read('ios/Sources/UI/ChatCardsAndSheets.swift') + '\n' + read('ios/Sources/UI/ChatStreamingViews.swift') + '\n' + read('ios/Sources/UI/ChatApprovalDockViews.swift')
const models = read('ios/Sources/Runtime/AgentModels.swift')
const host = read('ios/Sources/Runtime/LocalAgentHost.swift')

test('render parser normalizes a copy while original response remains available', () => {
  assert.match(models, /content \+= delta\s+let renderDelta = StreamingMarkdownPresentation\.normalizeNewlines/)
  assert.match(models, /existing\.append\(delta\)|text: existing \+ delta/)
  assert.match(cards, /StreamingMarkdownPresentation\.classify\(liveTail\)/)
  assert.match(cards, /Text\(verbatim: code\.body\)/)
  assert.match(cards, /UIPasteboard\.general\.string = segmentTextProvider\(\)/)
})

test('current live and durable tools share process cards while old history stays compact', () => {
  assert.match(cards, /case \.toolGroup\(let callIds\):[\s\S]*?ChatParallelToolClusterView\(/)
  assert.match(chat, /timeline\.toolStepNumbers\[activity\.id\] != nil[\s\S]*?ChatTimelineProcessTool\([\s\S]*?ChatTimelineCompactTool\(/)

  const live = cards.slice(cards.indexOf('public struct StreamingTurnRow:'), cards.indexOf('public struct StreamStallNoticeRow:'))
  assert.doesNotMatch(live, /items\.count == 1/)
  assert.match(live, /private var activeTurnActivityFingerprint: Int \{[\s\S]*?hasher\.combine\(item\.id\)[\s\S]*?hasher\.combine\(item\.phase\)/)
  assert.match(live, /\.onChange\(of: activeTurnActivityFingerprint\)/)
})

test('a stale timer cannot flush a newer turn; pending reader intents cancel automatic jumps', () => {
  assert.match(host, /self\.activeTurnsBySession\[sessionId\] === ctx,\s*ctx\.streamFlushEpoch == epoch/)
  assert.match(chat, /value\.translation\.height > abs\(value\.translation\.width\)/)
  assert.match(chat, /pendingSearchMessageID == nil, pendingReaderMessageID == nil,\s*!restoringReaderPosition else/)
})
