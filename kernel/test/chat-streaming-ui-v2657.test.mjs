import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'

const ROOT = path.resolve(import.meta.dirname, '..', '..')
const read = (rel) => fs.readFileSync(path.join(ROOT, rel), 'utf8')

test('v2.6.57 Track A: floating composer removes stray Divider, masks left chips, keeps portrait metrics mounted, and aligns FlowStatusCard', () => {
  const composer = read('ios/Sources/UI/ChatComposerBarView.swift')
  const barIdx = composer.indexOf('func composerBar(')
  assert.ok(barIdx > 0)
  const barHead = composer.slice(barIdx, barIdx + 260)
  assert.doesNotMatch(barHead, /\bDivider\(\)/, 'floating composerBar must not render a stray full-width Divider')
  assert.match(composer, /LinearGradient\(/, 'horizontal left action chips must apply a trailing fade mask')
  assert.match(composer, /if !composerFocused \|\| verticalSize != \.compact \{\s*ChatSessionMetricsButton\(/,
    'portrait keyboard focus must keep 22pt metrics strip mounted to avoid composer height jump')

  const statusCard = read('ios/Sources/UI/ChatFlowStatusCard.swift')
  assert.match(statusCard, /\.fill\(\.ultraThinMaterial\)/, 'ChatFlowStatusCard must match floating liquid-glass material')
  assert.match(statusCard, /RoundedRectangle\(cornerRadius:\s*14,\s*style:\s*\.continuous\)/)
})

test('v2.6.57 Track B: interrupted worklog folding, duration/failure focus preview, deduplicated turn summary, exact completed thinking count, and manual streaming fold', () => {
  const ordering = read('ios/Sources/UI/ChatTimelineOrdering.swift')
  assert.match(ordering, /let totalDurationMs: Int/)
  assert.match(ordering, /let unresolvedFailedActivities: \[DSHToolActivity\]/)
  assert.match(ordering, /static func singleWorklogCoversTurn\(/)
  assert.match(ordering, /flushPreamble\(foldIfEligible:\s*!preambleHasRunningTool\(\)\)/)

  const summary = read('ios/Sources/UI/ChatTurnToolSummary.swift')
  assert.match(summary, /var supersededByWorklog: Bool = false/)

  const components = read('ios/Sources/UI/ChatTimelineComponents.swift')
  assert.match(components, /if group\.totalDurationMs > 0 \{/)
  assert.match(components, /if !effectiveExpanded && !group\.unresolvedFailedActivities\.isEmpty/)
  assert.doesNotMatch(components, /if containsFocusedTool \|\| group\.hasUnresolvedFailure \{/,
    'Worklog card must not auto-expand all 10+ steps when unresolved failure can be previewed inline')
  assert.match(components, /Text\(\(isComplete \? "" : "约 "\) \+ ChatThinkingPresentation\.inlineCount\(resolvedCharacterCount\)\)/)

  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift')
  assert.match(streaming, /@State private var manualFoldInCurrentTurn: Bool = false/)
  assert.match(streaming, /收起已完成前序 \\\(foldable\) 步/)
})

test('v2.6.57 Track C & D: phase-aware jump pill, interactive background banner, inter-turn spacing, hub avatars & DSBotRoomView glass dock', () => {
  const composer = read('ios/Sources/UI/ChatComposerBarView.swift')
  assert.match(composer, /case \.thinking: return \("思考中", DS\.Color\.statusThinking\)/)
  assert.match(composer, /case \.preparingTool, \.toolRunning: return \("执行工具", DS\.Color\.statusRunning\)/)

  const chatView = read('ios/Sources/UI/ChatView.swift')
  assert.match(chatView, /@State var dismissedBackgroundStreamingID: String\? = nil/)
  assert.match(chatView, /supersededByWorklog:\s*worklogCoversTurn/)
  assert.match(chatView, /\.padding\(\.top,\s*\(msg\.role == "user" && row\.id != firstRowID/)

  const hub = read('ios/Sources/UI/UnifiedConversationsTabView.swift')
  assert.doesNotMatch(hub, /切换对话筛选视图/, 'duplicate leading filter dropdown must be removed')
  assert.match(hub, /private func liveStreamPreview\(for sessionId: String\) -> String\?/)
  assert.match(hub, /DSBotAvatar\(initials:\s*bot\.name,\s*color:\s*avatarTint,\s*isPrivate:\s*bot\.isPrivate,\s*size:\s*40\)/)

  const room = read('ios/Sources/UI/DSBotRoomView.swift')
  assert.match(room, /\.safeAreaInset\(edge:\s*\.bottom,\s*spacing:\s*0\)/)
  assert.match(room, /\.fill\(\.ultraThinMaterial\)/)
})
