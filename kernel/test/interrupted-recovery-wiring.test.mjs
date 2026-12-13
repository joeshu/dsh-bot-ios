import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
const store = readFileSync(new URL('../../ios/Sources/Runtime/InterruptedTurnCheckpointStore.swift', import.meta.url), 'utf8')
const chat = readFileSync(new URL('../../ios/Sources/UI/ChatView.swift', import.meta.url), 'utf8')
const region = (start, end) => host.slice(host.indexOf(start), host.indexOf(end, host.indexOf(start) + 1))

test('a worker interruption retains a bounded checkpoint and never submits a new tool or chat action', () => {
  const finish = region('private func finishTurn(', 'private func registerUINotifications(')
  assert.match(finish, /if runtimeInterrupted \|\| resumable \{[\s\S]*?force: true, interrupted: true/)
  assert.match(finish, /if terminalStatus == "completed" \{ retireInterruptedRecovery/)
  assert.doesNotMatch(finish, /chat\.send|regenerateLastReply/)
  const save = region('private func checkpointStreamingDraftIfNeeded(', 'private func retireInterruptedRecovery(')
  assert.match(save, /guard ctx.dispatchStarted/)
  assert.match(save, /ctx\.recoveryContent\.snapshot\(maxBytes: ctx\.streamState\.contentByteCount - ctx\.durability\.content\)/)
  assert.match(save, /ctx\.recoveryReasoning\.snapshot\(maxBytes: ctx\.streamState\.reasoningByteCount - ctx\.durability\.reasoning\)/)
  assert.match(save, /guard !profile.isPrivate else \{ return \}[\s\S]*?InterruptedTurnCheckpointStore.write/)
  assert.match(store, /\.atomic, \.completeFileProtectionUntilFirstUserAuthentication/)
  assert.match(chat, /let sessionId = activeSessionId[\s\S]*?host\.interruptedRecoveryMessage\(for: sessionId\)/)
})

test('cold recovery does not consume the checkpoint and applies the original session scope', () => {
  const restore = region('private func restoreInterruptedStreamingDraftIfNeeded()', 'private func rememberInterruptedRecovery(')
  assert.match(restore, /guard resolveAddress\(record\.sessionId\) != nil else \{ continue \}/)
  assert.match(restore, /guard record\.task != nil \|\| !record\.content\.isEmpty \|\| !record\.reasoning\.isEmpty else \{[\s\S]*?removeItem\(at: url\)[\s\S]*?continue\s+\}/)
  assert.match(restore, /rememberInterruptedRecovery\(record, at: url\)/)
  const remember = region('private func rememberInterruptedRecovery(', 'private func uncommittedTail(')
  assert.match(remember, /let address = resolveAddress\(record\.sessionId\)/)
  assert.match(remember, /let sessionId = address\.canonicalSessionId/)
  assert.match(remember, /recoveryFiles\[sessionId/)
  assert.match(region('public func clearSession(', 'private func deleteDSHSession('), /retireInterruptedRecovery\(for: target\)/)
})

test('native support export keeps a bounded event ring and works while the worker is down', () => {
  const record = region('private func recordRuntimeEvidence(', 'public func exportDiagnosticsSupportBundle(')
  assert.match(record, /Array\(evidence\.suffix\(16\)\)/)
  const exportBody = region('public func exportDiagnosticsSupportBundle(', 'public func scaffoldLocalPlugin(')
  assert.doesNotMatch(exportBody, /channel\?|request\(|\.lastStreamError|\.sessionId/)
  assert.match(exportBody, /"appBuild"/)
})
