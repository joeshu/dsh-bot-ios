import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import test from 'node:test'
import { AutomationSchedulerStore } from '../runtime/automation-scheduler-store.mjs'
import { startAutomationSchedulerLoop } from '../runtime/v4-llm-hooks.mjs'

const maybeDate = (day, hours = 9, minutes = 15) => new Date(2026, 5, day, hours, minutes).getTime()
const makeTask = (store, repeatRule, nextRunAt, extra = {}) => store.createTask({
  title: 'Local fixture', prompt: 'Do not dispatch', repeatRule, nextRunAt, ...extra,
})

test('no executor marks one missed occurrence, keeps history across reopen, and never sends the prompt', async () => {
  const root = mkdtempSync(join(tmpdir(), 'dsbot-automatic-fixture-'))
  const dbPath = join(root, 'agenda.sqlite')
  let store = new AutomationSchedulerStore(dbPath)
  try {
    const now = maybeDate(4)
    const once = makeTask(store, 'once', now - 1)
    const daily = makeTask(store, 'daily', maybeDate(1))
    const legacy = store.recordExecution({ taskId: daily.id, outputSummary: 'Original history', executedAt: maybeDate(2) })
    const loop = startAutomationSchedulerLoop({ automationStore: store, rpc: { notify: () => assert.fail('must not emit any due prompt') } })
    try {
      const rows = await loop.tick(now)
      assert.equal(rows.length, 2)
      assert.ok(rows.every((row) => row.status === 'missed'))
      assert.deepEqual(await loop.tick(now + 60_000), [])
    } finally { loop.stop() }
    store.close()
    store = new AutomationSchedulerStore(dbPath)
    assert.equal(store.listTasks().find((row) => row.id === once.id).enabled, false)
    assert.equal(store.listTasks().find((row) => row.id === daily.id).nextRunAt, maybeDate(5))
    assert.equal(store.listExecutions(daily.id).find((row) => row.id === legacy.id).outputSummary, 'Original history')
    const missed = store.listUnreadFailures()
    assert.equal(missed.length, 2)
    assert.ok(missed.every((row) => row.status === 'missed' && row.errorMessage.includes('本次未执行')))
    store.acknowledgeFailure(missed[0].id)
    assert.equal(store.listUnreadFailures().length, 1)
    const reopened = startAutomationSchedulerLoop({ automationStore: store })
    try { assert.deepEqual(await reopened.tick(now + 120_000), []) } finally { reopened.stop() }
  } finally {
    store.close()
    rmSync(root, { recursive: true, force: true })
  }
})

test('late weekday/weekly slots produce one record per task, preserving the next local scheduled time', async () => {
  const store = new AutomationSchedulerStore()
  const weekday = makeTask(store, 'weekdays', maybeDate(5)) // Friday
  const weekly = makeTask(store, 'weekly', maybeDate(5))
  const loop = startAutomationSchedulerLoop({ automationStore: store })
  try {
    assert.equal((await loop.tick(maybeDate(21, 10))).length, 2) // 16 days later on Sunday
    const tasks = store.listTasks()
    assert.equal(tasks.find((t) => t.id === weekday.id).nextRunAt, maybeDate(22)) // Monday
    assert.equal(tasks.find((t) => t.id === weekly.id).nextRunAt, maybeDate(26)) // Friday
    assert.deepEqual(await loop.tick(maybeDate(21, 11)), [])
  } finally { loop.stop(); store.close() }
})

test('overlapping loops do not re-dispatch an already claimed slot or mistake acceptance for completion', async () => {
  const store = new AutomationSchedulerStore()
  const now = maybeDate(4)
  const task = makeTask(store, 'once', now - 1)
  let resolve
  const callbackResult = new Promise((r) => { resolve = r })
  let calls = 0
  const callback = () => { calls += 1; return callbackResult }
  const first = startAutomationSchedulerLoop({ automationStore: store, onTrigger: callback })
  const second = startAutomationSchedulerLoop({ automationStore: store, onTrigger: callback })
  try {
    const pending = first.tick(now)
    assert.equal(store.listExecutions(task.id)[0].status, 'unconfirmed')
    assert.deepEqual(await second.tick(now), [])
    assert.deepEqual(await first.tick(now), [])
    resolve({ accepted: true })
    assert.equal((await pending)[0].status, 'unconfirmed')
    assert.equal(calls, 1)
    assert.equal(store.listExecutions(task.id).length, 1)
  } finally { first.stop(); second.stop(); store.close() }
})

test('only an actual executor result confirms success; failures keep their own status', async () => {
  const store = new AutomationSchedulerStore()
  const now = maybeDate(4)
  const successful = makeTask(store, 'once', now - 1)
  const exception = makeTask(store, 'once', now - 1)
  const rejected = makeTask(store, 'once', now - 1)
  const loop = startAutomationSchedulerLoop({
    automationStore: store,
    onTrigger(task) {
      if (task.id === successful.id) return { status: 'success', summary: 'Completed local fixture' }
      if (task.id === exception.id) throw Error('local fixture failure')
      return { status: 'failed', errorMessage: 'fixture rejected' }
    },
  })
  try {
    await loop.tick(now)
    const outcome = (t) => store.listExecutions(t.id)[0]
    assert.equal(outcome(successful).status, 'success')
    assert.equal(outcome(successful).outputSummary, 'Completed local fixture')
    assert.equal(outcome(exception).status, 'failed')
    assert.equal(outcome(exception).errorMessage, 'local fixture failure')
    assert.equal(outcome(rejected).status, 'failed')
    assert.equal(outcome(rejected).errorMessage, 'fixture rejected')
  } finally { loop.stop(); store.close() }
})

test('a failed history insert rolls back the occurrence claim', () => {
  const db = new DatabaseSync(':memory:')
  const store = new AutomationSchedulerStore(db)
  const now = maybeDate(4)
  const task = makeTask(store, 'once', now - 1)
  try {
    db.exec("CREATE TRIGGER fixture_fail BEFORE INSERT ON automation_executions BEGIN SELECT RAISE(ABORT, 'fixture history failure'); END;")
    assert.throws(() => store.claimScheduledOccurrence(task, { now }), /fixture history failure/)
    assert.equal(store.listTasks()[0].enabled, true)
    assert.deepEqual(store.listExecutions(task.id), [])
    db.exec('DROP TRIGGER fixture_fail')
    assert.equal(store.claimScheduledOccurrence(task, { now }).status, 'missed')
    assert.equal(store.claimScheduledOccurrence(task, { now }), null)
  } finally { db.close() }
})

test('iOS agenda does not synthesize a successful retry or show unverified legacy rows as success', () => {
  const view = readFileSync(new URL('../../ios/Sources/UI/AutomationAgendaSection.swift', import.meta.url), 'utf8')
  assert.doesNotMatch(view, /recordAutomationExecution|已重新触发失败任务/)
  assert.match(view, /case "missed": return "到期未执行"/)
  assert.match(view, /outputSummary\.hasPrefix\("Triggered scheduled task/)
})
