import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'

const chat = ['ChatView.swift', 'ChatHistoryCoordinator.swift', 'ChatScrollAnchorController.swift'].map(f => readFileSync(new URL(`../../ios/Sources/UI/${f}`, import.meta.url), 'utf8')).join('\n')
const order = readFileSync(new URL('../../ios/Sources/UI/ChatTimelineOrdering.swift', import.meta.url), 'utf8')

test('transcript delegates to a deterministic sequence-preserving projection', () => {
  assert.match(chat, /transcriptProjection\.snapshot\(/)
  assert.match(order, /ChatTimelineOrdering\.ordered\(all\)/)
  assert.match(order, /durable\.sort/)
  assert.match(order, /comparableTime = max\(comparableTime, key\.timestamp\)/)
  assert.match(chat, /cache: !liveBot\.isPrivate/)
})

test('pagination and reopen use a message anchor, and private chats keep no shared position', () => {
  assert.match(chat, /older \? \(visibleReaderMessageID \?\? sessionMessages\.first\?\.id\)/)
  assert.match(chat, /pendingSearchMessageID == nil && !liveBot\.isPrivate\n\s*\? ChatPublicReadingPositions\.shared\.anchor/)
  assert.match(chat, /restoreReader\(using: proxy\)/)
  assert.match(chat, /proxy\.scrollTo\(anchor, anchor: \.top\)/)
  assert.match(chat, /guard activeSessionId == targetId, !followsLiveOutput, !liveBot\.isPrivate/)
  assert.match(chat, /guard !restoringReaderPosition, pendingReaderMessageID == nil/)
  assert.match(chat, /top: candidate\.top/)
  assert.match(chat, /scrollPosition\.correct\(by: candidate\.top - restore\.top\)/)
  assert.match(chat, /guard pendingTailScroll == nil/)
})
