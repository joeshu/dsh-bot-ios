import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'

const chat = ['ChatView.swift', 'ChatCockpitHeaderView.swift', 'ChatComposerBarView.swift', 'ChatHistoryCoordinator.swift', 'ChatScrollAnchorController.swift'].map(f => readFileSync(new URL(`../../ios/Sources/UI/${f}`, import.meta.url), 'utf8')).join('\n')
const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
const search = readFileSync(new URL('../../ios/Sources/UI/SessionSearchView.swift', import.meta.url), 'utf8')
const entry = readFileSync(new URL('../runtime/dsh-ios-entry.mjs', import.meta.url), 'utf8')

function section(source, start, end) {
  const begin = source.indexOf(start)
  const close = source.indexOf(end, begin + start.length)
  assert.ok(begin >= 0 && close > begin, `Missing source region: ${start}`)
  return source.slice(begin, close)
}

// The Node smoke test exercises actual approval, retry, pagination and persisted
// history over IPC. These assertions protect SwiftUI wiring until device UI tests run.
test('chat status only opens approval and question details when the current topic has a pending request', () => {
  const details = section(chat, 'private var pendingDecisionSheet:', 'private func approvalCard(')
  assert.match(details, /pendingApprovals\.filter \{ \$0\.sessionId == activeSessionId \}/)
  assert.match(details, /approvalReceiptErrors\.contains\(approval\.id\)/)
  assert.match(details, /DSHUserQuestionCard/)
  assert.match(details, /questionReceiptErrors\.contains\(request\.id\)/)
  const answer = section(host, 'public func respondToDSHQuestion', 'public func rpc()')
  assert.match(answer.split('} catch {')[1], /questionReceiptErrors\.insert\(id\)/)
  assert.doesNotMatch(answer.split('} catch {')[1], /pendingDSHQuestions\.removeAll/)
  assert.doesNotMatch(chat, /private var conversationPendingSection:/)
  const status = section(chat, 'private func chatFlowStatus<', 'private func flowStatusRow(')
  assert.match(status, /if approvalCount > 0 \|\| questionCount > 0[\s\S]*?EmptyView\(\)/)
  const dock = section(chat, 'BottomApprovalDockView(', 'chatFlowStatus')
  assert.match(dock, /approvals: sessionApprovals/)
  assert.match(dock, /questions: sessionQuestions/)
  assert.match(dock, /onOpenFullSheet: \{[\s\S]*?pendingQuestionFocusID = nil[\s\S]*?activeSheet = \.pendingDecision/)
  const settle = section(host, 'private func settleApproval(', 'private func closeApproval(')
  assert.match(settle, /guard let found = receipt\["found"\] as\? Bool.*\n\s*closeApproval\(id\)/)
  assert.doesNotMatch(settle.split('} catch {')[1], /closeApproval|pendingApprovals\.append/)
})

test('history renders before model-route lookup and does not yank a reader on older pages', () => {
  const loading = section(chat, '.task(id: "\\(isLocked)-\\(activeSessionId)")', '.navigationTitle')
  assert.ok(loading.indexOf('await loadHistory()') < loading.indexOf('await host.resolveSessionModelRoute'))
  assert.match(chat, /defaultScrollAnchor\((?:searching \? nil : )?\.bottom, for: \.initialOffset\)/)
  assert.match(chat, /\.onChange\(of: sessionMessages\.last\?\.id\)/)
  assert.match(chat, /if older \{ followsLiveOutput = false \}/)
  assert.match(chat, /followsLiveOutput = true\n\s*Task \{\n\s*defer .*\n\s*guard await host\.sendMessage\(sessionId: sessionId, text: payload/)
  assert.match(host, /if let pending = historyLoads\[id\] \{\n\s*try await pending\.value/)
})

test('search deep links load a bounded public-history window around the exact result', () => {
  const loader = section(host, 'public func loadSessionHistory(around sequence:', 'private func invalidateChatRepair(')
  assert.match(loader, /bot\(for: address\)\?\.isPrivate == false/)
  assert.match(loader, /"aroundSeq": sequence/)
  assert.match(loader, /contains\(where: \{ \$0\.sequence == sequence \}\)/)
  assert.match(search, /targetSequence: sequence/)
  assert.match(search, /return address\.botID == bot\.id/)
  assert.match(chat, /loadInitialHistoryTarget\(sequence, sessionId: sessionId\)/)
  const page = section(entry, "rpc.handle('session.history.page'", "rpc.handle('schedule.list'")
  assert.match(page, /aroundSeq !== undefined/)
  assert.match(page, /Math\.max\(0, aroundSeq - 150\)/)
  assert.match(page, /Math\.min\(150,/)
})

test('retry distinguishes acknowledged, expired and unconfirmed without regenerating history', () => {
  const status = section(chat, 'private func chatFlowStatus<', 'private func flowStatusRow(')
  const retry = section(host, 'public func retryModelStep', 'public func regenerateLastReply')
  assert.match(status, /host\.retryModelStep\(sessionId: sessionId, requestId: requestId\)/)
  assert.match(status, /submittingRetryIDs\.contains\(requestId\)/)
  assert.match(status, /feedback == \.expired/)
  assert.match(status, /fillContinuationPrompt\(after: previous\)/)
  assert.doesNotMatch(status, /regenerateLastReply\(/)
  assert.match(retry, /accepted \? \.accepted : \.expired/)
  assert.match(retry, /retryFeedbackBySession\[sessionId\] = \.unconfirmed/)
  assert.match(status, /streamErrorsBySession\[sessionId\]/)
  assert.doesNotMatch(host, /lastStreamError|lastErrorSessionId/)
})

test('queue action is visible text and live performance counters moved to details', () => {
  const stream = readFileSync(new URL('../../ios/Sources/UI/ChatStreamingViews.swift', import.meta.url), 'utf8')
  const stats = section(chat, 'private var sessionStatisticsView:', 'func attachMarkedImage')
  assert.match(chat, /Text\("排队发送"\)/)
  assert.match(chat, /accessibilityLabel\("排队发送"\)/)
  assert.match(chat, /queuedComposerRow\(row, position: position \+ 1/)
  assert.match(stats, /LiveChatMetricsRow/)
  assert.doesNotMatch(stream.split('public struct StreamingTurnRow')[1], /StreamingTurnTelemetry\(/)
})

test('stop stays available when a slash command opens during a streaming turn', () => {
  const composer = readFileSync(new URL('../../ios/Sources/UI/ChatComposerBarView.swift', import.meta.url), 'utf8')
  assert.match(composer, /else if host\.isSessionStreaming\(activeSessionId\)\s*\{[\s\S]*?ChatStopButton\(streamMetrics: host\.liveStream\(for: session\)\.liveMetrics\)[\s\S]*?host\.abortActiveTurn\(sessionId: session\)/)
})

test('private conversation text is not copied into persisted automatic topic titles', () => {
  const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
  assert.match(host, /guard bots\.first\(where: \{ \$0\.id == pending\.botID \}\)\?\.isPrivate == false else \{ return \}/)
  assert.match(host, /expectedRevision: pending\.revision/)
})

test('automatic titles use the original draft after acceptance or a committed user receipt', () => {
  const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
  const composer = readFileSync(new URL('../../ios/Sources/UI/ChatComposerBarView.swift', import.meta.url), 'utf8')
  assert.match(composer, /imagePaths: imagePaths, titleText: raw/)
  assert.match(host, /titleText: row\.rawInputText/)
  assert.match(host, /receipt\["status"\] as\? String == "accepted", receipt\["turnId"\] as\? String == turnId\s*\{\s*commitPendingThreadTitle/)
  assert.match(host, /params\["clientTurnId"\] as\? String == turnId\s*\{\s*self\.commitPendingThreadTitle/)
})

test('rejected submissions preserve the captured composer or queued item', () => {
  const send = section(chat, 'let payload = outgoingMessageText(text)', 'func attachMarkedImage')
  assert.match(send, /let sessionId = activeSessionId/)
  assert.ok(send.indexOf('guard await host.sendMessage') < send.indexOf('input = ""'))
  assert.match(send, /attachmentsBySession\[sessionId\]\?\.removeAll/)
  const dispatch = section(host, 'public func sendNextQueuedSubmission', 'public func steerQueuedSubmission')
  assert.match(dispatch, /queueDispatch\.begin\(session: key\)/)
  assert.match(dispatch, /let consumed = await sendMessage/)
  assert.match(dispatch, /let mayRestore = queueDispatch\.finish\(session: key\)/)
  assert.match(dispatch, /if !consumed && mayRestore \{ queuedSubmissionsBySession\[key, default: \[\]\]\.insert\(row, at: 0\)/)
  assert.match(dispatch, /!isQueueSubmissionUnconfirmed\(first\.id\)/)
})

test('steering never cancels or auto-resends the turn when delivery is uncertain', () => {
  const steer = section(host, 'public func steerActiveTurn', '/// Refreshes session summaries')
  assert.match(steer, /"turnId": ctx\.turnId, "requestId": requestId/)
  assert.match(steer, /unconfirmedSteerIDs\[trimmed\] \?\? UUID\(\)\.uuidString/)
  assert.doesNotMatch(steer, /abortActiveTurn|sendMessage\(/)
})

test('queue wiring keeps an uncertain steer out of the automatic send path', () => {
  const steer = section(host, 'public func steerQueuedSubmission', 'private func advanceQueueAfterCompletion')
  assert.match(steer, /if outcome == \.uncertain \{ unconfirmedQueuedSubmissionIDs\.insert\(row\.id\)/)
  assert.match(steer, /resumeDeferredQueueAdvance\(session: key, allow: mayRestore && outcome != \.uncertain\)/)
  const advance = section(host, 'private func advanceQueueAfterCompletion', 'public func clearQueue')
  assert.match(advance, /runtimeGeneration == generation, lastCancelledSessionId != session/)
  assert.match(advance, /deferredQueueAdvances\[session\] = generation/)
  assert.match(chat, /withdrawn\.restoringComposerText\(input\)/)
  assert.match(chat, /rawInputText: input,/)
})

test('switching clears unsent inputs without persisting a hydrated model into the bot default', () => {
  assert.match(chat, /get \{ attachmentsBySession\[activeSessionId\] \?\? \[\] \}/)
  assert.match(chat, /\.onChange\(of: activeSessionId\)[\s\S]*?clearComposerForNewContext\(\)/)
  assert.match(chat, /resolveSessionModelRoute\(sessionId: sessionId, requireExplicit: true\)/)
  assert.doesNotMatch(chat, /\.onChange\(of: selectedModel\).*?\n.*?setBotModel/)
})
