import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'

test('streaming quote confirms its captured text and preserves the current draft', () => {
  const stream = readFileSync(new URL('../../ios/Sources/UI/ChatStreamingViews.swift', import.meta.url), 'utf8')
  const chat = readFileSync(new URL('../../ios/Sources/UI/ChatView.swift', import.meta.url), 'utf8')
  const snapshot = readFileSync(new URL('../../ios/Sources/UI/ChatTextPresentation.swift', import.meta.url), 'utf8')
  assert.match(stream, /let snippet = String\(segment\.prefix\(120\)\)/)
  assert.match(stream, /Label\("引用本段开头"/)
  assert.match(stream, /onSelectToSteer\?\(snippet\)/)
  assert.match(chat, /\.sheet\(item: \$chatTextPresentation\)/)
  assert.match(chat, /ScrollView \{\s*Text\(presentation\.text\)/)
  assert.match(chat, /Button\("插入输入框"\) \{[\s\S]*?presentation\.belongs\(to: activeSessionId, generation: composerGeneration\)/)
  assert.match(chat, /input = presentation\.appendingQuote\(to: input\)/)
  assert.match(chat, /!isLocked, !isPrivateSnapshotShielded/)
  assert.match(chat, /composerGeneration = UUID\(\)\s*chatTextPresentation = nil/)
  assert.match(snapshot, /self\.sessionID == sessionID && composerGeneration == generation/)
  const callback = chat.slice(chat.indexOf('onSelectToSteer: { snippet in'))
  assert.match(callback, /activeSessionId == ownerSession/)
  assert.match(callback, /composerGeneration == quoteComposerGeneration/)
  assert.match(callback, /!isLocked/)
  assert.match(callback, /input = input\.isEmpty \? quoteLine : input \+ "\\n\\n" \+ quoteLine/)
  assert.match(callback, /composerFocused = true/)
  assert.doesNotMatch(chat.slice(chat.indexOf('private func chatTextReader'), chat.indexOf('private func clearComposerForNewContext')), /steerActiveTurn/)
})
