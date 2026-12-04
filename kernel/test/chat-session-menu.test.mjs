import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const read = name => readFileSync(new URL(`../../ios/Sources/${name}`, import.meta.url), 'utf8')

test('title, trajectory sheet and composer have distinct entry points', () => {
  const chat = ['UI/ChatView.swift', 'UI/ChatCockpitHeaderView.swift', 'UI/ChatComposerBarView.swift', 'UI/ChatHistoryCoordinator.swift', 'UI/ChatScrollAnchorController.swift'].map(read).join('\n')
  const navigator = read('UI/ChatTimelineComponents.swift')
  const unified = read('UI/UnifiedConversationsTabView.swift')
  assert.match(chat, /ChatSessionMenu\.toolbar\(in: menuContext\)/)
  assert.match(chat, /ChatSessionMenu\.composer\(in: menuContext\)/)
  assert.match(chat, /conversationReadingPill\(proxy: proxy\)/)
  assert.match(unified, /NavigationSplitView \{/)
  assert.match(chat, /\.sheet\(isPresented: \$showsTrajectory\)/)
  assert.match(chat, /ChatSessionQuickPalette\(/)
  assert.match(chat, /Text\("\/"\)/)
  assert.doesNotMatch(chat, /ChatSessionSubTabBar/)
  assert.match(chat, /Button \{ dispatchSessionAction\(\.topics\) \}/)
  assert.match(chat, /Button \{\n\s*showsQuickCockpitPopover = false\n\s*dispatchSessionAction\(\.model\)/)
  assert.doesNotMatch(navigator, /enabledPlugins|dsh-purge-safe|onOpenBrowser|sendMessage/)
})

test('copy to input and rewrite from here are different actions, both preserve manual send', () => {
  const chat = ['UI/ChatView.swift', 'UI/ChatCockpitHeaderView.swift', 'UI/ChatComposerBarView.swift', 'UI/ChatHistoryCoordinator.swift', 'UI/ChatScrollAnchorController.swift'].map(read).join('\n')
  const message = chat.slice(chat.indexOf('private func messageRow'), chat.indexOf('private func smartActionCardsBar'))
  const copy = message.slice(message.indexOf('if isUser && msg.historyPreview'), message.indexOf('Label("复制到输入框"'))
  assert.match(copy, /input = msg\.content/)
  assert.doesNotMatch(copy, /deleteMessage|sendMessage/)
  assert.match(message, /Button\(role: \.destructive\) \{ requestHistoryChange\(\.editMessage\(msg\.id\)\) \}/)
  const confirm = chat.slice(chat.indexOf('func confirmHistoryChange'), chat.indexOf('func fillContinuationPrompt'))
  assert.match(confirm, /session == activeSessionId/)
  const edit = confirm.slice(confirm.indexOf('case .editMessage'))
  assert.match(edit, /let removed = await host\.deleteMessage/)
  assert.match(edit, /guard removed else/)
  assert.match(edit, /input = input == draftBefore \? original\.content/)
  assert.doesNotMatch(edit, /sendMessage/)
})

test('typed actions route to the same policy before the network path; queued and ordinary sends share content', () => {
  const chat = ['UI/ChatView.swift', 'UI/ChatCockpitHeaderView.swift', 'UI/ChatComposerBarView.swift', 'UI/ChatHistoryCoordinator.swift', 'UI/ChatScrollAnchorController.swift'].map(read).join('\n')
  assert.match(chat, /ChatSessionMenu\.entry\(action, in: sessionMenuContext\(ignoringCommand: fromCommand\)\)/)
  assert.match(chat, /dispatchSessionAction\(action, fromCommand: true\)\s*return/)
  assert.match(chat, /let payload = outgoingMessageText\(rawText\)/)
  assert.match(chat, /let payload = outgoingMessageText\(text\)/)
  assert.match(chat, /referencedBot == nil, !isPlanMode/)
  assert.doesNotMatch(chat, /setRedteamMode|setRedteamPermissions|contextLimit: 128_000/)
})

test('topic removal is explicit and waits for real history acknowledgement', () => {
  const ui = read('UI/ChatSessionTrajectoryAndPlugins.swift')
  const host = read('Runtime/LocalAgentHost.swift')
  const threads = ui.slice(ui.indexOf('struct BotThreadsSheet'))
  assert.match(threads, /\.swipeActions\(edge: \.trailing, allowsFullSwipe: false\)/)
  assert.match(threads, /\.confirmationDialog\(pendingDeletion != nil \? "删除此话题及其记录？"/)
  assert.ok(threads.indexOf('guard await onDeleteSession(target.sessionId)') < threads.indexOf('threadStore.deleteThread(botId: bot.id, threadId: target.id)'))
  const clear = host.slice(host.indexOf('public func clearSession('), host.indexOf('private func deleteDSHSession('))
  assert.match(clear, /receipt\["cleared"\] as\? Bool == true/)
  assert.ok(clear.indexOf('receipt["cleared"]') < clear.indexOf('clearQueue(for: target)'))
})
