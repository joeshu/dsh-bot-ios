import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const read = (name) => readFileSync(new URL(`../../ios/Sources/${name}`, import.meta.url), 'utf8')

test('the visible chat uses one snapshot to route settled rows, live tools and trajectory', () => {
  const view = read('UI/ChatView.swift') + '\n' + read('UI/ChatScrollAnchorController.swift')
  assert.match(view, /let timeline = transcriptProjection\.snapshot\(/)
  assert.match(view, /ForEach\(timeline\.rows\)/)
  assert.match(view, /activeTurnActivities: timeline\.liveActivities/)
  assert.match(view, /conversationScrollView\(proxy: proxy, timeline: timeline\)/)
  assert.match(view, /readerGeometry\(id: row\.id\)/)
  assert.match(read('UI/DesignSystem.swift'), /ChatReadingAnchor\.visible\(anchor, frame:/)
})

test('chapter menu and rendered heading use the same namespaced scroll target', () => {
  const view = read('UI/ChatView.swift') + '\n' + read('UI/ChatScrollAnchorController.swift')
  const renderer = read('UI/DesignSystem.swift')
  assert.match(view, /pendingHeadingTarget = target/)
  assert.match(view, /\.onPreferenceChange\(DSRenderedHeadingPreference\.self\)/)
  assert.match(view, /let target = DSMarkdownHeadingAnchor\(messageID: heading\.namespace \?\? replyID, segmentID: heading\.segmentID\)/)
  assert.match(view, /proxy\.scrollTo\(target, anchor: \.top\)/)
  assert.match(renderer, /Color\.clear\.preference\(key: DSRenderedHeadingPreference\.self, value: anchor\)/)
  assert.match(renderer, /let segments = Self\.segments\(for: raw, useSharedCache: !isPrivateSession\)/)
})

test('stream refresh and checkpoint use byte counts without rescanning graphemes or publishing unchanged rate', () => {
  const host = read('Runtime/LocalAgentHost.swift')
  assert.match(host, /streamState\.contentByteCount \+ ctx\.streamState\.reasoningByteCount/)
  assert.match(host, /uptime - ctx\.lastStreamRateSampleUptime >= 1\.0/)
  assert.match(host, /streamState\.bytesPerSecond != speed/)
  const view = read('UI/ChatCardsAndSheets.swift') + '\n' + read('UI/ChatStreamingViews.swift')
  assert.doesNotMatch(view, /liveStream\.(content|reasoning)\.count/)
})

test('process-first timeline expands only the active turn and uses full tool detail cards', () => {
  const components = read('UI/ChatTimelineComponents.swift')
  const view = read('UI/ChatView.swift')
  const stream = read('UI/ChatCardsAndSheets.swift') + '\n' + read('UI/ChatStreamingViews.swift')
  assert.match(components, /presentation\.expanded\(session: session, item: presentationID\)/)
  assert.match(view, /timeline\.toolStepNumbers\[activity\.id\] != nil/)
  assert.match(view, /ChatTimelineProcessTool\(/)
  assert.match(stream, /isCurrentTurn: true/)
  assert.match(stream, /ChatParallelToolClusterView\(/)
})
