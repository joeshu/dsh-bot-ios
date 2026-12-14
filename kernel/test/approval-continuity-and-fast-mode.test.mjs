import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'

const read = (rel) => readFileSync(new URL(`../../${rel}`, import.meta.url), 'utf8')

function sliceBetween(src, startMarker, endMarker) {
  const s = src.indexOf(startMarker)
  assert.ok(s >= 0, `Missing start marker: ${startMarker}`)
  const e = src.indexOf(endMarker, s + startMarker.length)
  assert.ok(e > s, `Missing end marker: ${endMarker}`)
  return src.slice(s, e)
}

test('Task #2: native.tool.execute IPC timeouts include 10-minute approval wait buffer so approving never times out the live turn', () => {
  const pyTool = read('kernel/runtime/ios-host-package/ios-python-tool.mjs')
  const nativeTools = read('kernel/runtime/ios-host-package/native-tools.mjs')

  const pyReq = sliceBetween(pyTool, "rpc.request('native.tool.execute'", 'const changed = diffWorkspaceArtifacts')
  assert.match(pyReq, /timeoutMs \+ 25_000 \+ 10 \* 60 \* 1000/)

  const fetchReq = sliceBetween(nativeTools, "name: 'web_fetch'", 'JSON.parse(result.output)')
  assert.match(fetchReq, /90_000 \+ 10 \* 60 \* 1000/)

  const bridgeReq = sliceBetween(nativeTools, 'const rpcTimeoutMs =', 'return { output: String(result.output')
  assert.match(bridgeReq, /\(name === 'terminal_exec' \? 210_000 : 120_000\) \+ 10 \* 60 \* 1000/)
})

test('Task #2: switching permissionMode mid-turn updates active turn in place without reconnecting or restarting session', () => {
  const entry = read('kernel/runtime/dsh-ios-entry.mjs')
  const host = read('ios/Sources/Runtime/LocalAgentHost.swift')

  const handler = sliceBetween(entry, "rpc.handle('session.permissionMode.set'", "rpc.handle('user-question.respond'")
  assert.match(handler, /const active = runtime\.activeTurns\.get\(scoped\)/)
  assert.match(handler, /active\.permissionMode = normalized/)
  assert.doesNotMatch(handler, /cancel\(|delete\(scoped\)|restart/)

  const spm = sliceBetween(host, 'public func setPermissionMode(sessionId: String, mode: String)', 'public func setReasoningEffort(')
  assert.match(spm, /"session\.permissionMode\.set"/)
  assert.match(spm, /autoSettlePendingApprovalsForAutoReview\(sessionId:/)
  assert.doesNotMatch(spm, /restartRuntime|abortActiveTurn|channel = nil/)

  const switchFn = sliceBetween(host, 'public func approveAndSwitchToAutoReview(id: String) async', 'private func handleDSHQuestionNotification(')
  assert.match(switchFn, /"session\.permissionMode\.set"/)
  assert.match(switchFn, /autoSettlePendingApprovalsForAutoReview\(sessionId: approval\.sessionId\)/)
  assert.doesNotMatch(switchFn, /restartRuntime|abortActiveTurn|channel = nil/)
})

test('Task #2: interrupted turn continuation injects confirmed checkpointed tool steps while keeping manual-send safety', () => {
  const history = read('ios/Sources/UI/ChatHistoryCoordinator.swift')
  const fn = sliceBetween(history, 'func fillContinuationPrompt(after message: ChatMessageItem?)', 'func performSessionMarkdownExport()')

  assert.match(fn, /本轮工具回执（仅表示工具返回成功，不能单独证明目标已验证）：/)
  assert.doesNotMatch(fn, /无需重跑/)
  assert.match(fn, /本轮曾失败的步骤（请核实是否已恢复）：/)
  assert.match(fn, /ChatContinuationCheckpoint\.toolIDs\(for: message\.checkpointTurn, in: timeline\.sessionActivities\)/)
  assert.match(fn, /timeline\.sessionActivities\.filter \{ toolIDs\.contains\(\$0\.id\) \}/,
    'checkpoint successes must belong to the selected interrupted turn')
  assert.doesNotMatch(fn, /host\.dshToolActivities\.filter \{ \$0\.sessionId == activeSessionId \}/,
    'continuation must not borrow all successes from earlier turns')
  assert.doesNotMatch(fn, /深度思考达到输出长度上限/,
    'reasoning-only output does not prove that the model hit an output limit')
  assert.match(fn, /手动续写（新回合，不恢复原执行）/)
  assert.doesNotMatch(fn, /sendMessage\(/)
})

test('Task #3: autoReview fast mode bypasses non-destructive approvals while preserving default ask mode and destructive guardrails', () => {
  const host = read('ios/Sources/Runtime/LocalAgentHost.swift')
  const dock = read('ios/Sources/UI/ChatApprovalDockViews.swift')

  const notifFn = sliceBetween(host, 'private func handleNativeApprovalNotification(', 'private static func isHighRiskDestructiveApproval(')
  assert.match(notifFn, /if botMode == "autoReview" && !isHighRiskDestructive\s*&& !Self\.requiresExplicitApproval\(approval\) \{[\s\S]*?settleApproval\(approval, approved: true\)[\s\S]*?return/)
  assert.match(notifFn, /requiresExplicitApproval: params\["requiresExplicitApproval"\] as\? Bool == true/)
  const explicitPolicy = sliceBetween(host, 'private static func requiresExplicitApproval(', 'public func approveAndSwitchToAutoReview(')
  assert.match(explicitPolicy, /tool == "python_pkg"/)
  const bulkPolicy = sliceBetween(host, 'private func autoSettlePendingApprovalsForAutoReview(', 'private func handleDSHQuestionNotification(')
  assert.match(bulkPolicy, /!Self\.requiresExplicitApproval\(item\) else \{ continue \}/)
  assert.match(notifFn, /if botMode == "readOnly" && isWriteOrMutate \{/)
  assert.match(dock, /struct BottomApprovalDockView/)
})

test('Task #6: composer left + button uses icon-only chrome without the 添加 text label', () => {
  const composer = read('ios/Sources/UI/ChatComposerBarView.swift')
  const bar = sliceBetween(composer, 'func composerBar(', 'func attachMarkedImage(')

  assert.doesNotMatch(bar, /Label\("添加",\s*systemImage:\s*"plus\.circle\.fill"\)/)
  assert.match(bar, /Image\(systemName:\s*"plus"\)/)
  assert.match(bar, /\.accessibilityLabel\("添加附件或引用"\)/)
})

test('autoReview bypasses recovery, web_search, python_job_start, node_exec, and terminal_job_start while keeping python_pkg explicit', () => {
  const entry = read('kernel/runtime/dsh-ios-entry.mjs')
  const approval = read('kernel/runtime/ios-host-package/approval.mjs')
  const pyJobs = read('kernel/runtime/ios-host-package/ios-python-jobs.mjs')
  const nodeTool = read('kernel/runtime/ios-host-package/ios-node-tool.mjs')
  const termJobs = read('kernel/runtime/ios-host-package/ios-terminal-jobs.mjs')
  const host = read('ios/Sources/Runtime/LocalAgentHost.swift')

  assert.doesNotMatch(entry, /恢复操作参数过长，请拆分后逐项审批/)
  assert.match(entry, /native\?\.permissionMode !== 'autoReview'/)
  assert.match(entry, /\['ask', 'autoReview', 'readOnly'\]\.includes\(params\.permissionMode\)/)
  assert.match(approval, /if \(active\.permissionMode === 'autoReview'\)\s*\{\s*return \{ kind: 'allow' \}\s*\}/)
  assert.match(approval, /requiresExplicitApproval: toolName === 'python_pkg'/)
  assert.match(pyJobs, /bridgeCtx\?\.permissionMode !== 'autoReview'/)
  assert.match(nodeTool, /bridgeCtx\?\.permissionMode !== 'autoReview'/)
  assert.match(termJobs, /assessVirtualTerminalSafety/)
  assert.match(termJobs, /bridgeCtx\?\.permissionMode !== 'autoReview'/)
  assert.doesNotMatch(host, /requiresExplicitApproval \|\| ctx\.restoringTask/)
  assert.doesNotMatch(host, /let trustBypass = botMode == "autoReview" && !ctx\.restoringTask/)
})

test('streaming UI hides duplicate connecting status row, quotes inline into composer, and styles inline code', () => {
  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift')
  const chat = read('ios/Sources/UI/ChatView.swift')
  const design = read('ios/Sources/UI/DesignSystem.swift')
  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift')

  assert.match(streaming, /\.preparingTool where runningReceiptIsVisible,\s*\.connecting where runningReceiptIsVisible:/)
  assert.match(chat, /onSelectToSteer:\s*\{[\s\S]*?composerFocused = true/)
  assert.match(chat, /\.toolbarBackground\(\.ultraThinMaterial, for: \.navigationBar\)/)
  assert.match(chat, /\.safeAreaInset\(edge: \.bottom, spacing: 0\)/)
  assert.match(design, /static func styleInlineMarkdown\(/)
  assert.match(timeline, /maxWidth: expanded \? \.infinity : nil/)
})

test('history re-entry uses 200-event batches, stale-while-revalidate cache, persisted sessionBoundRoutes, and ProcessTool Equatable tracks autoExpandFailure', () => {
  const entry = read('kernel/runtime/dsh-ios-entry.mjs')
  const host = read('ios/Sources/Runtime/LocalAgentHost.swift')
  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift')
  const composer = read('ios/Sources/UI/ChatComposerBarView.swift')
  const palette = read('ios/Sources/UI/ChatSessionQuickPalette.swift')
  const tabs = read('ios/Sources/UI/UnifiedConversationsTabView.swift')

  assert.match(entry, /const batchSize = events\.length === 0 \? 200 :/)
  assert.doesNotMatch(host, /self\.messagesBySession\[changedId\] = nil/)
  assert.match(host, /let prefetchTargets = activityByID/)
  assert.match(host, /persistedSessionRoutesKey = "dsbot\.sessionBoundRoutes\.v1"/)
  assert.match(host, /let canonicalId = resolveAddress\(sessionId\)\?\.canonicalSessionId \?\? sessionId/)
  assert.match(tabs, /host\.loadSessionHistory\(thread\.sessionId\)/)
  assert.match(timeline, /extension ChatTimelineProcessTool: Equatable[\s\S]*?lhs\.autoExpandFailure == rhs\.autoExpandFailure/)
  assert.match(composer, /if !dynamicType\.isAccessibilitySize && !isPlanMode/)
  assert.match(palette, /private var categoryStrip: some View/)
})


