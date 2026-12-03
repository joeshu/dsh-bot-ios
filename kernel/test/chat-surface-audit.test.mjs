import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { SessionLifecycleManager } from '../runtime/session-tool-registry.mjs'
import { SessionOrganizerStore } from '../runtime/session-organizer-store.mjs'

const read = name => readFileSync(new URL(`../../ios/Sources/UI/${name}.swift`, import.meta.url), 'utf8')

test('read-only tool inventory neither creates a session nor exposes another session or its schemas', async () => {
  const releasedRefs = []
  const manager = new SessionLifecycleManager({
    onReleaseRef: async (packageRef, sessionId) => releasedRefs.push([packageRef, sessionId]),
  })
  assert.deepEqual(manager.listRegisteredTools('missing'), [])
  assert.equal(manager.getStats().totalSessions, 0)
  const a = manager.getOrCreate('a')
  const b = manager.getOrCreate('b')
  await a.mount({ toolId: 'test-anchor', name: 'anchor', core: true, description: 'reference',
    inputSchema: { type: 'object', properties: { omitted: { type: 'string' } } } }, {})
  await a.mount({ toolId: 'test-dynamic', name: 'dynamic', deferLoading: true, packageRef: 'npm:dynamic' }, {})
  await b.mount({ toolId: 'other', name: 'other' }, {})
  assert.deepEqual(manager.listRegisteredTools('a'), [
    { toolId: 'test-anchor', name: 'anchor', description: 'reference', deferred: false, source: 'session-dynamic', removable: false },
    { toolId: 'test-dynamic', name: 'dynamic', description: '', deferred: true, source: 'session-dynamic', removable: true },
  ])
  await a.unmount('test-dynamic')
  assert.deepEqual(releasedRefs, [['npm:dynamic', 'a']])
  assert.equal(manager.listRegisteredTools('a').length, 1)
  assert.equal(manager.listRegisteredTools('b')[0].name, 'other')
})

test('branch index terminates on cyclic records and caps depth without touching transcript', () => {
  const store = new SessionOrganizerStore(':memory:')
  store.upsertSessionMeta({ sessionId: 'a', parentSessionId: 'b', title: 'A' })
  store.upsertSessionMeta({ sessionId: 'b', parentSessionId: 'a', title: 'B' })
  const cycle = store.getBranchTree('a')
  assert.equal(cycle.sessionId, 'a')
  assert.deepEqual(cycle.children.map(x => x.sessionId), ['b'])
  assert.deepEqual(cycle.children[0].children, [])
  for (let i = 0; i < 42; i += 1) {
    store.upsertSessionMeta({ sessionId: `d${i}`, parentSessionId: i ? `d${i - 1}` : null })
  }
  let depth = 0
  for (let node = store.getBranchTree('d0'); node.children.length; node = node.children[0]) depth += 1
  assert.equal(depth, 32)
  const tree = read('BranchView')
  assert.doesNotMatch(tree, /editMessageAndCreateVersion|forkOrganizedSession|switchMessageVersion|TextField/)
})

test('browser handback only fills its originating composer and does not release manual lock', () => {
  const chat = read('ChatView')
  const n = chat.indexOf('AgentBrowserSheet(workspace:')
  const handback = chat.slice(n, chat.indexOf('case .pluginManager:', n))
  assert.match(handback, /owner == composerGeneration, activeSessionId == target/)
  assert.match(handback, /existing\.isEmpty \? prompt : input \+/)
  assert.doesNotMatch(handback, /sendMessage/)
  assert.doesNotMatch(read('AgentBrowserView'), /clearTakeoverFlag/)
})

test('history next-page failure leaves already loaded detail and continues with the current cursor', () => {
  const history = read('SessionHistoryDetailView')
  const more = history.slice(history.indexOf('private func loadMoreToolRecord'))
  assert.match(more, /!isLoadingMoreToolRecord/)
  assert.match(more, /argumentsFrom: toolArgumentsNext, resultFrom: toolResultNext/)
  assert.match(more, /toolArguments \+= page\.arguments/)
  assert.match(more, /nextPageFailed = true/)
  assert.doesNotMatch(more, /failure = error/)
})

test('topic changes dismiss old sheets; diagnostics use exact topic telemetry', () => {
  const chat = read('ChatView')
  assert.match(chat, /\.onChange\(of: activeSessionId\) \{ nextId in\s+activeSheet = nil\s+showsTrajectory = false\s+trajectoryFullTool = nil\s+selectedTimelineStepID = nil\s+previewAttachment = nil\s+selectableCopyMessage = nil/)
  const diagnostics = read('ExperimentalFeaturesView').split('struct SessionDiagnosticsContent')[1]
  assert.match(diagnostics, /host\.telemetryBySession\[targetSessionId\]/)
  assert.doesNotMatch(diagnostics, /streamFirstTokenMs|estimatedTokens/)
})

test('chat model picker only updates its bound topic; inbox previews never submit approvals', () => {
  const picker = read('ProviderSettingsView').split('public struct ModelPickerSheet')[1]
  assert.match(picker, /bindSessionModel\(\s*sessionId: sessionId/)
  assert.doesNotMatch(picker, /applyModelToAllBots|alsoSetGlobalDefault/)
  const inbox = read('SessionInboxView')
  assert.match(inbox, /initialAddress: item\.address/)
  assert.doesNotMatch(inbox, /respondToApproval/)
})
