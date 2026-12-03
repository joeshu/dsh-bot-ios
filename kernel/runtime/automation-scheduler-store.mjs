/**
 * Batch 2 — Feature 3: Automation & Scheduled Task Store
 *
 * Manages recurring/one-shot Agent tasks, Today / This-Week agenda computation,
 * execution history (success/failure + output summary), retry, toggle/delete,
 * and unread failure notifications.
 */

import { randomUUID } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import path from 'node:path'

let DatabaseSync = null
try {
  ({ DatabaseSync } = await import('node:sqlite'))
} catch {
  DatabaseSync = null
}

const VALID_REPEATS = new Set(['once', 'daily', 'weekdays', 'weekly'])
const VALID_EXECUTION_STATES = new Set(['success', 'failed', 'missed', 'unconfirmed'])
const DAY_MS = 86_400_000

function nextOccurrence(scheduledAt, repeatRule, now) {
  if (repeatRule === 'once') return null
  const original = new Date(scheduledAt)
  const today = new Date(now)
  const dateMarker = (date) => Date.UTC(date.getFullYear(), date.getMonth(), date.getDate())
  const calendarDays = Math.max(0, Math.round((dateMarker(today) - dateMarker(original)) / DAY_MS))
  const period = repeatRule === 'weekly' ? 7 : 1
  let offset = Math.max(period, Math.floor(calendarDays / period) * period)
  // Jump across downtime, then adjust in local calendar time (no fixed-24h drift).
  for (;;) {
    const candidate = new Date(scheduledAt)
    candidate.setDate(original.getDate() + offset)
    if (!Number.isFinite(candidate.getTime())) return null
    const day = candidate.getDay()
    if (candidate.getTime() > now && (repeatRule !== 'weekdays' || (day !== 0 && day !== 6))) {
      return candidate.getTime()
    }
    offset += period
  }
}

export class AutomationSchedulerStore {
  constructor(dbOrPath = ':memory:') {
    this.filePath = typeof dbOrPath === 'string' && dbOrPath !== ':memory:' ? dbOrPath : null
    if (dbOrPath && typeof dbOrPath === 'object' && typeof dbOrPath.prepare === 'function') {
      this.db = dbOrPath
      this.ownsDb = false
    } else if (DatabaseSync) {
      this.db = new DatabaseSync(typeof dbOrPath === 'string' ? dbOrPath : ':memory:')
      this.ownsDb = true
    } else {
      this.db = null
      this.ownsDb = false
    }

    if (this.db) this.#initSqlSchema()
    else this.state = this.#loadFallbackState()
  }

  #initSqlSchema() {
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS automation_tasks (
        id TEXT PRIMARY KEY,
        bot_id TEXT NOT NULL,
        title TEXT NOT NULL,
        prompt TEXT NOT NULL,
        repeat_rule TEXT NOT NULL DEFAULT 'daily',
        next_run_at INTEGER NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS automation_executions (
        id TEXT PRIMARY KEY,
        task_id TEXT NOT NULL,
        status TEXT NOT NULL,
        output_summary TEXT NOT NULL DEFAULT '',
        error_message TEXT,
        failure_acknowledged INTEGER NOT NULL DEFAULT 0,
        executed_at INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_auto_exec_task ON automation_executions(task_id, executed_at DESC);
    `)
  }

  #fallbackPath() {
    return this.filePath ? `${this.filePath}.automation.json` : null
  }

  #loadFallbackState() {
    const p = this.#fallbackPath()
    if (p && existsSync(p)) {
      try { return JSON.parse(readFileSync(p, 'utf8')) } catch {}
    }
    return { tasks: [], executions: [] }
  }

  #saveFallbackState() {
    const p = this.#fallbackPath()
    if (!p) return
    mkdirSync(path.dirname(p), { recursive: true })
    const tmp = `${p}.tmp.${process.pid}`
    writeFileSync(tmp, JSON.stringify(this.state), 'utf8')
    renameSync(tmp, p)
  }

  close() {
    if (this.ownsDb && this.db && typeof this.db.close === 'function') this.db.close()
    else if (!this.db) this.#saveFallbackState()
  }

  createTask({ id = randomUUID(), botId = 'main', title, prompt, repeatRule = 'daily', nextRunAt = Date.now() + 3600_000, enabled = true }) {
    const cleanTitle = String(title ?? '').trim()
    const cleanPrompt = String(prompt ?? '').trim()
    if (!cleanTitle || !cleanPrompt) throw new Error('Task title and prompt are required')
    const rule = VALID_REPEATS.has(repeatRule) ? repeatRule : 'daily'
    const now = Date.now()
    const rec = {
      id,
      botId: String(botId),
      title: cleanTitle,
      prompt: cleanPrompt,
      repeatRule: rule,
      nextRunAt: Number.isSafeInteger(Number(nextRunAt)) && Number(nextRunAt) > 0 && Number(nextRunAt) <= 8.64e15 ? Number(nextRunAt) : (now + 3600_000),
      enabled: Boolean(enabled),
      createdAt: now,
      updatedAt: now,
    }
    if (this.db) {
      this.db.prepare(`
        INSERT INTO automation_tasks (id, bot_id, title, prompt, repeat_rule, next_run_at, enabled, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      `).run(rec.id, rec.botId, rec.title, rec.prompt, rec.repeatRule, rec.nextRunAt, rec.enabled ? 1 : 0, now, now)
    } else {
      this.state.tasks.push(rec)
      this.#saveFallbackState()
    }
    return rec
  }

  listTasks({ botId = undefined } = {}) {
    const rows = this.db
      ? this.db.prepare(`
          SELECT id, bot_id AS botId, title, prompt, repeat_rule AS repeatRule, next_run_at AS nextRunAt,
            enabled, created_at AS createdAt, updated_at AS updatedAt
          FROM automation_tasks ORDER BY next_run_at ASC
        `).all().map((r) => ({ ...r, enabled: Boolean(r.enabled) }))
      : [...this.state.tasks].sort((a, b) => a.nextRunAt - b.nextRunAt)
    return rows.filter((t) => (botId ? t.botId === botId : true))
  }

  toggleTask(taskId, enabled) {
    const now = Date.now()
    if (this.db) {
      this.db.prepare('UPDATE automation_tasks SET enabled = ?, updated_at = ? WHERE id = ?').run(enabled ? 1 : 0, now, taskId)
    } else {
      const t = this.state.tasks.find((x) => x.id === taskId)
      if (t) { t.enabled = Boolean(enabled); t.updatedAt = now }
      this.#saveFallbackState()
    }
    return { id: taskId, enabled: Boolean(enabled) }
  }

  deleteTask(taskId) {
    if (this.db) {
      this.db.prepare('DELETE FROM automation_executions WHERE task_id = ?').run(taskId)
      return this.db.prepare('DELETE FROM automation_tasks WHERE id = ?').run(taskId).changes > 0
    }
    const before = this.state.tasks.length
    this.state.tasks = this.state.tasks.filter((t) => t.id !== taskId)
    this.state.executions = this.state.executions.filter((e) => e.taskId !== taskId)
    this.#saveFallbackState()
    return this.state.tasks.length < before
  }

  getAgenda({ scope = 'today', now = Date.now(), botId = undefined } = {}) {
    const windowMs = scope === 'week' ? 7 * 24 * 3600_000 : 24 * 3600_000
    const horizon = now + windowMs
    return this.listTasks({ botId }).filter((t) => t.enabled && t.nextRunAt <= horizon)
  }

  recordExecution({ taskId, status = 'success', outputSummary = '', errorMessage = null, executedAt = Date.now() }) {
    const rec = {
      id: randomUUID(),
      taskId: String(taskId),
      status: VALID_EXECUTION_STATES.has(status) ? status : 'unconfirmed',
      outputSummary: String(outputSummary ?? ''),
      errorMessage: errorMessage ? String(errorMessage) : null,
      failureAcknowledged: false,
      executedAt,
    }
    if (this.db) {
      this.db.prepare(`
        INSERT INTO automation_executions (id, task_id, status, output_summary, error_message, failure_acknowledged, executed_at)
        VALUES (?, ?, ?, ?, ?, 0, ?)
      `).run(rec.id, rec.taskId, rec.status, rec.outputSummary, rec.errorMessage, rec.executedAt)
    } else {
      this.state.executions.push(rec)
      this.#saveFallbackState()
    }
    return rec
  }

  // Persist occurrence advancement and its initial result together. A stale or
  // duplicate tick must fail the compare-and-set before any dispatch callback.
  claimScheduledOccurrence(task, { now = Date.now(), executorAvailable = false } = {}) {
    const scheduledAt = Number(task.nextRunAt)
    if (!Number.isSafeInteger(scheduledAt) || scheduledAt <= 0 || scheduledAt > now ||
        !Number.isFinite(new Date(now).getTime()) || !Number.isFinite(new Date(scheduledAt).getTime())) return null
    const next = nextOccurrence(scheduledAt, task.repeatRule, now)
    const record = () => this.recordExecution({
      taskId: task.id,
      status: executorAvailable ? 'unconfirmed' : 'missed',
      errorMessage: executorAvailable ? '没有收到任务执行结果；不要当作已执行。'
        : '任务到期时没有可用执行器；本次未执行。',
      executedAt: now,
    })
    if (this.db) {
      this.db.exec('SAVEPOINT automation_occurrence')
      try {
        const update = this.db.prepare(`
          UPDATE automation_tasks SET next_run_at = ?, enabled = ?, updated_at = ?
          WHERE id = ? AND next_run_at = ? AND repeat_rule = ? AND enabled = 1
        `).run(next ?? scheduledAt, next == null ? 0 : 1, now, task.id, scheduledAt, task.repeatRule)
        const rec = update.changes ? record() : null
        this.db.exec('RELEASE automation_occurrence')
        return rec
      } catch (error) {
        this.db.exec('ROLLBACK TO automation_occurrence; RELEASE automation_occurrence')
        throw error
      }
    }
    const existing = this.state.tasks.find((t) => t.id === task.id)
    if (!existing?.enabled || existing.nextRunAt !== scheduledAt || existing.repeatRule !== task.repeatRule) return null
    const before = { ...existing }
    const executionCount = this.state.executions.length
    Object.assign(existing, { nextRunAt: next ?? scheduledAt, enabled: next != null, updatedAt: now })
    try {
      // recordExecution writes the task and record in one atomic JSON rename.
      return record()
    } catch (error) {
      Object.assign(existing, before)
      this.state.executions.length = executionCount
      throw error
    }
  }

  finishScheduledOccurrence(execId, { status, outputSummary = '', errorMessage = null, now = Date.now() } = {}) {
    if (status !== 'success' && status !== 'failed') return false
    if (this.db) {
      return Boolean(this.db.prepare(`
        UPDATE automation_executions SET status = ?, output_summary = ?, error_message = ?, executed_at = ?
        WHERE id = ? AND status = 'unconfirmed'
      `).run(status, outputSummary, errorMessage, now, execId).changes)
    }
    const rec = this.state.executions.find((e) => e.id === execId)
    if (rec?.status !== 'unconfirmed') return false
    const before = { ...rec }
    Object.assign(rec, { status, outputSummary, errorMessage, executedAt: now })
    try {
      this.#saveFallbackState()
      return true
    } catch (error) {
      Object.assign(rec, before)
      throw error
    }
  }

  listExecutions(taskId = undefined, limit = 40) {
    const rows = this.db
      ? this.db.prepare(`
          SELECT id, task_id AS taskId, status, output_summary AS outputSummary, error_message AS errorMessage,
            failure_acknowledged AS failureAcknowledged, executed_at AS executedAt
          FROM automation_executions ORDER BY executed_at DESC LIMIT ?
        `).all(limit).map((r) => ({ ...r, failureAcknowledged: Boolean(r.failureAcknowledged) }))
      : [...this.state.executions].sort((a, b) => b.executedAt - a.executedAt).slice(0, limit)
    return rows.filter((e) => (taskId ? e.taskId === taskId : true))
  }

  listUnreadFailures() {
    return this.listExecutions(undefined, 100).filter((e) => ['failed', 'missed', 'unconfirmed'].includes(e.status) && !e.failureAcknowledged)
  }

  acknowledgeFailure(execId) {
    if (this.db) {
      this.db.prepare('UPDATE automation_executions SET failure_acknowledged = 1 WHERE id = ?').run(execId)
    } else {
      const e = this.state.executions.find((x) => x.id === execId)
      if (e) e.failureAcknowledged = true
      this.#saveFallbackState()
    }
    return { id: execId, acknowledged: true }
  }
}
