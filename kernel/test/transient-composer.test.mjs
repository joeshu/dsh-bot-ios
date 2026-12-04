import { existsSync, readFileSync } from 'node:fs'
import assert from 'node:assert/strict'
import test from 'node:test'

const file = (path) => new URL('../../ios/Sources/' + path, import.meta.url)
const read = (path) => readFileSync(file(path), 'utf8')
const chat = ['UI/ChatView.swift', 'UI/ChatCockpitHeaderView.swift', 'UI/ChatComposerBarView.swift', 'UI/ChatHistoryCoordinator.swift', 'UI/ChatScrollAnchorController.swift'].map(read).join('\n')
const host = read('Runtime/LocalAgentHost.swift')
const settings = read('Runtime/AppSettings.swift')

test('composer text is not saved as a draft or read from an earlier view', () => {
  assert.equal(existsSync(file('Runtime/DraftStore.swift')), false)
  assert.doesNotMatch(host + chat + settings, /DraftStore|draftInput|setDraftInput|dsbot\.draft\./)
  const reset = chat.slice(chat.indexOf('private func clearComposerForNewContext'), chat.indexOf('private func lockPrivateConversation'))
  assert.match(reset, /composerGeneration = UUID\(\)[\s\S]*?input = ""/)
  assert.match(reset, /attachmentsBySession\.removeAll\(\)/)
  assert.match(reset, /referencesBySession\.removeAll\(\)/)
})

test('negative send receipt preserves the active input and delayed callbacks cannot clear another composer', () => {
  const send = chat.slice(chat.indexOf('let payload = outgoingMessageText(text)'), chat.indexOf('func attachMarkedImage'))
  const failed = send.slice(send.indexOf('guard await host.sendMessage'), send.indexOf('guard activeSessionId == sessionId, composerGeneration'))
  assert.match(failed, /消息未提交/)
  assert.doesNotMatch(failed, /input = ""/)
  assert.match(send, /guard activeSessionId == sessionId, composerGeneration == generation else \{ return \}\s*if input == raw \{ input = "" \}/)
})

test('received response recovery and app-internal commands are not composer drafts or OS shortcuts', () => {
  assert.match(host, /InterruptedTurnCheckpointStore\.write/)
  const continuation = chat.slice(chat.indexOf('func fillContinuationPrompt'), chat.indexOf('func runCompactCommand'))
  assert.match(continuation, /guard input\.trimmingCharacters/)
  assert.doesNotMatch(continuation, /sendMessage\(/)
  assert.match(chat, /ChatSessionMenu\.spotlightQueryToken\(input\)/)
  assert.match(chat, /ChatSessionMenu\.spotlightGroups\(/)
  const summary = chat.split('case .summarize:')[1].split('case .showCommands:')[0]
  assert.match(summary, /input = ChatSessionMenu\.summaryPrompt/)
  assert.doesNotMatch(summary, /sendMessage|enqueueMessage/)
  assert.match(chat, /guard !ChatSessionMenu\.isPaletteTrigger\(input\),/)
  assert.match(host, /func executeSlashCommand\(/)
})
