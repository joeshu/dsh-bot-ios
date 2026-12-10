import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { clipChatPresentationOrder, projectChatCompletion } from '../runtime/ipc-protocol.mjs'
const read = (name) => readFileSync(new URL(`../../ios/Sources/${name}`, import.meta.url), 'utf8')

test('clipped history retains the recorded text/thinking order and counts Unicode scalars safely', () => {
  const parts = [{ kind: 'text', length: 8 }, { kind: 'thinking', length: 4 }, { kind: 'text', length: 12 }]
  assert.deepEqual(clipChatPresentationOrder(parts, 13, 3, 8, 8), [
    { kind: 'text', length: 8 }, { kind: 'thinking', length: 11 }, { kind: 'text', length: 13 },
  ])
  assert.equal(clipChatPresentationOrder(parts, 100, 4), undefined)
  const row = { id: 'a', content: '汉'.repeat(131071) + '🌱', reasoning: '想',
    presentationOrder: [{ kind: 'text', length: 131073 }, { kind: 'thinking', length: 1 }] }
  const preview = projectChatCompletion([row]).assistantMessages[0]
  assert.equal(preview.content.length, 131071)
  assert.deepEqual(preview.presentationOrder, [{ kind: 'text', length: 131071 }, { kind: 'thinking', length: 1 }])
})

test('once committed, the live step promotes exactly once and the end receipt cannot replace it with a shorter preview', () => {
  const host = read('Runtime/LocalAgentHost.swift')
  const ui = ['UI/ChatView.swift', 'UI/ChatHistoryCoordinator.swift', 'UI/ChatScrollAnchorController.swift'].map(read).join('\n')
  assert.match(host, /case "chat.stepCommitted":[\s\S]*?sequence > ctx\.latestPresentationSequence/)
  assert.match(host, /ctx\.streamState\.retireCommittedPresentation\(\)[\s\S]*?chronologicalStreamingSessions\.insert/)
  assert.match(host, /item\.historyPreview == true, var existing = messagesBySession/)
  assert.match(ui, /!host\.chronologicalStreamingSessions\.contains\(activeSessionId\)/)
  assert.match(ui, /if recovery\.showsRetryReceipt \{\s*Label\("已进行文字重试", systemImage: "arrow\.clockwise"\)[\s\S]*?\.foregroundStyle\(DS\.Color\.inkTertiary\)/,
    'a historical retry receipt must remain visible without signaling a current warning')
  assert.doesNotMatch(ui, /模型中断 · 已重试本步/)
  const recovery = read('UI/ChatMessageRecoveryPresentation.swift')
  assert.match(recovery, /needsRecovery && \(!retried \|\| isTail\)/,
    'a retried tail that fails again must retain its recovery affordance')
  assert.match(ui, /手动续写（新回合，不恢复原执行）/)
})

test('trajectory numbers before filtering and the reader uses tool and paragraph anchors', () => {
  const ui = ['UI/ChatView.swift', 'UI/ChatScrollAnchorController.swift'].map(read).join('\n')
  const trajectory = read('UI/ChatSessionTrajectoryAndPlugins.swift')
  const numbering = read('UI/ChatTrajectoryProjection.swift')
  assert.match(trajectory, /ChatTrajectoryProjection\.steps\(activities, numbers: stepNumbers\)\.filter/)
  assert.match(numbering, /activity\.callSequence \?\? \$0\.sequence|\$0\.callSequence \?\? \$0\.sequence/)
  assert.match(ui, /stepNumbers: timeline\.toolStepNumbers/)
  assert.match(ui, /guard let row = timeline\.rows\.first\(where: \{ row in[\s\S]*?case \.tool\(let item\):[\s\S]*?case \.toolBurst\(let items\):[\s\S]*?items\.contains\(where: \{ \$0\.id == activity\.id \}\)/)
  assert.match(ui, /locateTimelineRow\(row\.id, partID: "tool-\\\(activity\.id\)", using: proxy\)/)
  assert.match(ui, /"burst-item-" \+ String\(partID\.dropFirst\(5\)\)/)
  assert.match(read('UI/ChatCardsAndSheets.swift'), /\.id\("burst-item-\\\(activity\.id\)"\)/)
  assert.match(ui, /ChatParagraphReader\.parentMessage\(of: anchor\)/)
  assert.match(ui, /let distance = bottomDistance, distance < 36/)
})
