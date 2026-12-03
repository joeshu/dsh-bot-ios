import test from 'node:test'
import assert from 'node:assert/strict'
import { startupPackageId, collectPendingExtensions, newProgressFilter, observeStartupProgress } from '../runtime/startup-progress.mjs'

const wait = name => ({ options: { name }, _initTask: {} })
test('startup progress reports only pending external package names, deduplicated and bounded', () => {
  assert.equal(startupPackageId('@another/pkg/subpath'), '@another/pkg')
  for (const raw of ['file:///tmp/private.mjs', './debugger', 'https://example.com/name', 'bad package', '@scope']) {
    assert.equal(startupPackageId(raw), undefined)
  }
  assert.deepEqual(collectPendingExtensions([
    wait('@deepseek-ai/dsh-web'), wait('@dsbot/dsh-ios-host'), wait('ds-bot'),
    wait('dsh-image-gen'), wait('dsh-purge-safe'),
    wait('external-demo'), wait('external-demo/extension'),
    { options: { name: 'external-two' }, fiber: { inertia: {} } },
    { options: { name: 'done' } }, { options: { name: 'disabled', disabled: true }, _initTask: {} },
  ]), ['external-demo', 'external-two'])
  assert.equal(collectPendingExtensions(Array.from({ length: 300 }, (_, i) => wait('external-' + i))).length, 24)
})

test('only waiting long enough becomes visible, membership updates are emitted once', () => {
  const project = newProgressFilter({ dwellMs: 120 })
  assert.equal(project(['a'], 0), undefined)
  assert.equal(project(['b'], 50), undefined)
  assert.equal(project(['b'], 150), undefined)
  assert.deepEqual(project(['b'], 170), ['b'])
  assert.equal(project(['b'], 500), undefined)
  assert.deepEqual(project([], 510), [])
  assert.equal(project([], 520), undefined)
})

test('loader failure, progress callback exceptions and stopping do not break boot or leave another tick', () => {
  let scheduled = null
  let cancelled = false
  let moment = 100
  let temporaryError = true
  const notices = []
  const stop = observeStartupProgress({
    getLoader: () => {
      if (temporaryError) throw Error('startup fixture')
      return { entries: () => [wait('sample')] }
    },
    onWaiting: (s) => { notices.push(s); throw Error('observer fixture') },
    dwellMs: 100, now: () => moment,
    schedule: fn => { scheduled = fn; return 1 },
    cancel: () => { cancelled = true },
  })
  temporaryError = false
  scheduled()
  moment = 200
  scheduled()
  assert.deepEqual(notices, [['sample']])
  stop()
  stop()
  assert.ok(cancelled)
  moment = 500
  scheduled()
  assert.deepEqual(notices, [['sample'], []])
})

test('abort owns the timer and clears a published list without duplicate notifications', () => {
  const lifecycle = new AbortController()
  const notices = []
  let tick
  let cancels = 0
  let moment = 0
  const done = observeStartupProgress({
    signal: lifecycle.signal, getLoader: () => ({ entries: () => [wait('sample')] }),
    onWaiting: names => notices.push(names), now: () => moment, dwellMs: 20,
    schedule: fn => { tick = fn; return 2 },
    cancel: token => { assert.equal(token, 2); cancels++ },
  })
  moment = 30
  tick()
  lifecycle.abort()
  done()
  tick()
  assert.equal(cancels, 1)
  assert.deepEqual(notices, [['sample'], []])
})

test('a scheduling failure is decorative and clears any reported names', () => {
  const notices = []
  assert.doesNotThrow(() => observeStartupProgress({
    getLoader: () => ({ entries: () => [wait('sample')] }),
    dwellMs: 0, onWaiting: names => notices.push(names),
    schedule: () => { throw new Error('timer fixture') },
  }))
  assert.deepEqual(notices, [['sample'], []])
})
