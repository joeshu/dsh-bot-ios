// Keep status projection consistent in live notifications, history and the detail sheet.
const TEXT_ENVELOPE_TOOLS = new Set(['python_exec', 'node_exec', 'terminal_exec', 'js_eval'])

/// Temporarily removes every registered tool from a model retry and returns
/// an idempotent disposer so the normal tool set is restored after the turn.
export function installTextOnlyRetryRestriction(agentTools, definitions) {
  const deny = [...new Set((Array.isArray(definitions) ? definitions : [])
    .map((item) => typeof item === 'string' ? item : item?.name)
    .filter((name) => typeof name === 'string' && name.length > 0))]
  if (deny.length === 0) return () => {}
  const dispose = agentTools.restrict({ deny })
  let active = true
  return () => {
    if (!active) return
    active = false
    dispose?.()
  }
}

/** The retry loop reuses the admitted assembly, so enforcement must happen at request construction. */
export function requestToolsForTextOnlyRetry(tools, isTextOnlyRetry) {
  return isTextOnlyRetry ? [] : tools
}

export function toolFailureKind(data, result) {
  const kind = data?.errorKind ?? data?.error?.errorKind ?? data?.meta?.errorKind
  if (typeof kind === 'string' && /^[a-z_]{1,48}$/.test(kind)) return kind
  const text = String(result ?? '').slice(0, 2400)
  if (/超过 IPC 上限|IPC frame exceeds max size|IPC 数据过大/.test(text)) return 'frame_too_large'
  if (/IPC request time(?:out|d out)|IPC channel closed/i.test(text)) return 'transport_unknown'
  if (/MemoryGovernor/.test(text)) return 'memory_pressure'
  if (/Local Python execution timed out/i.test(text)) return 'execution_timeout'
  if (/PermissionError:/.test(text)) return 'permission_denied'
  if (/ModuleNotFoundError:/.test(text)) return 'missing_module'
  if (/\[exit 127\]/.test(text)) return 'command_not_found'
}

export function chatToolOutcome(data = {}, toolName = '') {
  const message = data.message
  const code = String(data.error?.code ?? '')
  if (data.cancelled === true || /^(?:ABORT_ERR|TOOL_ABORTED(?:_BEFORE_DISPATCH)?|CANCELLED)$/.test(code)) {
    return 'cancelled'
  }
  if (data.error || data.isError === true || message?.isError === true) return 'failed'
  // Some native tool wrappers return a failure envelope as ordinary text.
  // Do not interpret arbitrary file/search output, or mere mentions of errors.
  if (TEXT_ENVELOPE_TOOLS.has(toolName)) {
    const exitCode = data.exitCode ?? data.meta?.exitCode
    if (typeof exitCode === 'number' && Number.isInteger(exitCode) && exitCode !== 0) return 'failed'
    const parts = message?.content ?? data.content
    if (Array.isArray(parts)) {
      const firstText = parts.find((part) => part?.type === 'text' && typeof part.text === 'string' && part.text.trim())
      const firstLine = (firstText?.text ?? '').trimStart().split('\n', 1)[0]
      if (/^Tool failed:\s*IPC error \(-\d+\):(?:\s|$)/i.test(firstLine) ||
          /^\[Python Error \(exit -?[1-9]\d*\)\](?:\s|$)/i.test(firstLine) ||
          /^Traceback \(most recent call last\):\s*$/.test(firstLine) ||
          /^\[exit -?[1-9]\d*\](?:\s|$)/i.test(firstLine)) return 'failed'
    }
  }
  return 'completed'
}

// Raw provider IDs can repeat; durable call sequence numbers cannot repeat in a session.
export function chatToolID(sequence, { orphan = false } = {}) {
  return Number.isSafeInteger(sequence) && sequence >= 0
    ? (orphan ? 'dsh-tool-result-' : 'dsh-tool-') + sequence
    : undefined
}

const DESCRIPTION_INTENT_TOOLS = new Set(['run_code', 'python_job_start', 'node_job_start', 'terminal_job_start'])
// Conservative action-only detection, rather than guessing a task from code.
export function isGenericToolIntent(value) {
  const text = String(value ?? '').slice(0, 1024).trim().replace(/[`"'“”「」]/g, '').replace(/[。.!！]+$/, '').replace(/\s+/g, ' ')
  const target = String.raw`(?:[^\s，,；;。]+\.[a-zA-Z0-9]{1,12}|(?:files|src|ios|workspace)/[^\s，,；;。]+)`
  const range = String.raw`(?:\s*[（(]?L?\d+(?:[–—:-]\d+)?[）)]?)?`
  return /^(?:(?:正在)?(?:读取|阅读|查看|写入|创建|修改|更新|编辑|保存|运行|执行|打开|搜索|检索)(?:并(?:分析|查看))?\s*(?:(?:工作区|本地)?(?:文件|脚本|代码|目录)|Python 脚本|JavaScript 脚本)?|(?:read|write|edit|update|run|execute|open|inspect)(?: the)?(?: file| script| code)?)$/i.test(text)
    || new RegExp(String.raw`^(?:正在)?(?:读取|阅读|查看|写入|创建|修改|更新|编辑|保存|运行|执行|打开)(?:并(?:分析|查看))?\s*(?:文件\s*)?${target}${range}$`, 'i').test(text)
    || new RegExp(String.raw`^(?:read|write|edit|update|run|execute|open|inspect)(?: the)?(?: file)?\s+${target}${range}$`, 'i').test(text)
}

function cleanIntent(value) {
  if (typeof value !== 'string') return undefined
  const text = [...value.slice(0, 1024).trim().replace(/\s+/g, ' ')].slice(0, 160).join('')
  return text && !isGenericToolIntent(text) ? text : undefined
}

// Only tool-owned, top-level fields count as a model task declaration.
// The source is explicit: this is a declaration, never proof of task success.
export function assessToolIntent(raw, toolName = '') {
  let args = raw
  if (typeof raw === 'string') {
    try { args = JSON.parse(raw) } catch { return { quality: 'invalid' } }
  }
  if (!args || typeof args !== 'object' || Array.isArray(args)) return { quality: 'missing' }
  const candidates = [args.purpose, ...(DESCRIPTION_INTENT_TOOLS.has(toolName) ? [args.description] : [])]
  const summary = candidates.map(cleanIntent).find(Boolean)
  if (summary) return { quality: 'supplied', intent: { version: 1, summary, source: 'argument' } }
  if (['python_exec', 'python_job_start', 'run_code', 'node_exec', 'node_job_start', 'js_eval', 'terminal_exec', 'terminal_job_start'].includes(toolName)) {
    const code = args.code ?? args.script ?? args.command
    if (typeof code === 'string') {
      const first = code.slice(0, 768).split(/\r?\n/, 1)[0]
      const match = first.match(/^\s*(?:#|\/\/)\s*(?:purpose|目的|用途)\s*[:：]\s*(.+)$/i)
      const comment = cleanIntent(match?.[1])
      if (comment) return { quality: 'supplied', intent: { version: 1, summary: comment, source: 'explicitComment' } }
    }
  }
  return { quality: candidates.some(value => typeof value === 'string' && value.trim()) ? 'generic' : 'missing' }
}

export function toolIntentMetadata(raw, toolName = '') {
  return assessToolIntent(raw, toolName).intent
}

// Aggregated coverage counters: never retain scripts, paths or declaration text.
export class ToolIntentDiagnostics {
  #counts = { total: 0, supplied: 0, generic: 0, missing: 0, invalid: 0 }
  #parseMs = 0
  #maxParseMs = 0
  #links = { total: 0, unresolved: 0 }
  record(raw, toolName) {
    const start = performance.now()
    const assessment = assessToolIntent(raw, toolName)
    const elapsed = performance.now() - start
    this.#counts.total++
    this.#counts[assessment.quality]++
    this.#parseMs += elapsed
    this.#maxParseMs = Math.max(this.#maxParseMs, elapsed)
    return assessment.intent
  }
  recordParentLink(resolved) { this.#links.total++; if (!resolved) this.#links.unresolved++ }
  snapshot() {
    const total = this.#counts.total
    return { ...this.#counts, missingRate: total ? this.#counts.missing / total : 0,
      genericRate: total ? this.#counts.generic / total : 0,
      averageParseMs: total ? this.#parseMs / total : 0, maxParseMs: this.#maxParseMs,
      parentLinks: this.#links.total, unresolvedParentLinks: this.#links.unresolved }
  }
}

// Resolve only exact, unambiguous parent calls in the same open turn. A
// missing parent outside the bounded history page remains explicitly unknown.
export class ToolParentLinks {
  #calls = new Map()
  clear() { this.#calls.clear() }
  resolve(data) {
    const parent = this.#calls.get(data?.parentCallId)
    if (!parent || parent.rootCallId !== data?.rootCallId) return undefined
    return { activityId: parent.activityId, ...(parent.intent ? { summary: parent.intent.summary } : {}) }
  }
  note(event) {
    if (event?.type === 'turn/start' || event?.type === 'turn/end') { this.clear(); return }
    if (!Number.isSafeInteger(event?.seq)) return
    const data = event.data
    const nested = event.type === 'tool/ptc-dispatch-start'
    if (!nested && event.type !== 'tool/call') return
    const callId = nested ? data?.subCallId : data?.callId
    if (!callId || this.#calls.size >= 512) return
    if (this.#calls.has(callId)) { this.#calls.set(callId, null); return }
    this.#calls.set(callId, { activityId: chatToolID(event.seq),
      rootCallId: nested ? data.rootCallId : callId,
      intent: toolIntentMetadata(data.arguments, data.name) })
  }
}

// A streaming JSON field reader. Discards scripts while scanning them, so a
// purpose AFTER a large code string is available without retaining the code.
class DraftFields {
  depth = 0
  inString = false
  escaped = false
  keyExpected = true
  key = ''
  kind = ''
  token = ''
  overflow = false
  fields = Object.create(null)
  push(text) {
    for (const char of text) {
      if (this.inString) {
        if (char === '"' && !this.escaped) {
          if (this.kind && !this.overflow) {
            try {
              const value = JSON.parse('"' + this.token + '"')
              if (this.kind === 'key') this.key = value
              else this.fields[this.key] = value
            } catch { /* wait for a valid complete field */ }
          }
          this.inString = false
          this.kind = ''
        } else {
          if (this.kind && !this.overflow) {
            if (this.token.length < 2048) this.token += char
            else { this.overflow = true; this.token = ''; if (this.kind === 'key') this.key = '' }
          }
          this.escaped = char === '\\' && !this.escaped
        }
        continue
      }
      if (char === '"') {
        this.inString = true
        this.escaped = false
        this.token = ''
        this.overflow = false
        this.kind = this.depth === 1 ? (this.keyExpected ? 'key' :
          (['purpose', 'description', 'file_path', 'path', 'url', 'query', 'pattern'].includes(this.key) ? 'value' : '')) : ''
      } else if (char === '{' || char === '[') {
        this.depth++
      } else if (char === '}' || char === ']') {
        this.depth--
      } else if (this.depth === 1 && char === ':') {
        this.keyExpected = false
      } else if (this.depth === 1 && char === ',') {
        this.keyExpected = true
        this.key = ''
      }
    }
  }
}

export class ToolDraftTracker {
  #rows = new Map()
  #attempt
  #revision = -1
  get size() { return this.#rows.size }
  clear(revision) {
    if (Number.isSafeInteger(revision) && revision < this.#revision) return
    this.#rows.clear(); this.#attempt = undefined
    if (Number.isSafeInteger(revision)) this.#revision = Math.max(this.#revision, revision)
  }
  complete(callId) {
    for (const [key, row] of this.#rows) if (row.callId === callId) this.#rows.delete(key)
  }
  push(frame, now = Date.now()) {
    const chunk = frame?.chunk
    if (!chunk || !['tool-call-delta', 'tool-input-start', 'tool-call-streaming-start', 'tool-input-delta'].includes(chunk.type)) return undefined
    if (Number.isSafeInteger(frame.revision)) {
      if (frame.revision <= this.#revision) return undefined
      this.#revision = frame.revision
    }
    const attempt = frame.attemptId
    if (!attempt) return undefined // Never guess identity for an ambiguous legacy frame.
    if (this.#attempt !== attempt) { this.clear(); this.#attempt = attempt }
    const callId = chunk.id ?? chunk.toolCallId
    const identity = Number.isInteger(chunk.index) ? `block:${chunk.index}` : callId
    if (!identity || String(identity).length > 512) return undefined
    const key = `${attempt}:${identity}`
    let row = this.#rows.get(key)
    const isStart = !row
    if (!row) {
      if (this.#rows.size >= 32) return undefined
      row = { callId, toolName: '', parser: new DraftFields(), argChars: 0, notifiedAt: -Infinity }
      this.#rows.set(key, row)
    }
    if (callId) row.callId = callId
    row.toolName = String(chunk.toolName ?? chunk.name ?? row.toolName).slice(0, 256)
    const delta = String(chunk.argumentsDelta ?? chunk.inputTextDelta ?? chunk.argsTextDelta ?? '')
    row.argChars += delta.length
    row.parser.push(delta)
    if (!row.toolName || (!isStart && now - row.notifiedAt < 120)) return undefined
    row.notifiedAt = now
    const fields = row.parser.fields
    const intent = toolIntentMetadata(fields, row.toolName)
    return { draftId: key, callId: row.callId, toolName: row.toolName, argChars: row.argChars,
      preview: intent?.summary ?? fields.file_path ?? fields.path ?? fields.url ?? fields.query ?? fields.pattern ?? '',
      ...(intent ? { intent } : {}) }
  }
}

function callKey(data, callId) {
  if (!callId || !Number.isSafeInteger(data?.turn) || !Number.isSafeInteger(data?.step)) return undefined
  return JSON.stringify([data.turn, data.step, callId])
}

export class ChatToolCalls {
  #bySeq = new Map()
  #legacyKeys = new Map()

  get size() { return this.#bySeq.size }

  add(event) {
    const seq = event?.seq
    const callId = event?.data?.callId
    if (event?.type !== 'tool/call' || !chatToolID(seq) || !callId || this.#bySeq.has(seq)) return
    const key = callKey(event.data, callId)
    if (key) {
      const rows = this.#legacyKeys.get(key) ?? new Set()
      rows.add(seq)
      this.#legacyKeys.set(key, rows)
    }
    this.#bySeq.set(seq, { event, callId, key })
  }

  take(result) {
    if (result?.type !== 'tool/result') return undefined
    const callId = result.data?.message?.source?.callId
    if (!callId) return undefined
    const explicit = result.sourceEventSeqs
    const key = callKey(result.data, callId)
    const linked = Array.isArray(explicit) && explicit.length > 0
    const pool = linked ? explicit : key ? (this.#legacyKeys.get(key) ?? []) : []
    let match
    for (const seq of pool) {
      const row = this.#bySeq.get(seq)
      if (!row || row.callId !== callId || seq >= result.seq || (key && row.key && key !== row.key)) continue
      // A legacy ID collision is ambiguous; do not guess which tool actually finished.
      if (match) return undefined
      match = row
    }
    if (!match) return undefined
    const seq = match.event.seq
    this.#bySeq.delete(seq)
    if (match.key) {
      const rows = this.#legacyKeys.get(match.key)
      rows?.delete(seq)
      if (rows?.size === 0) this.#legacyKeys.delete(match.key)
    }
    return match.event
  }

  clear() { this.#bySeq.clear(); this.#legacyKeys.clear() }
}

/** Match visible rows to the durable turn/start sequence, including steered user messages. */
export class CheckpointTurn {
  #sequence
  #turn

  observe(event) {
    if (event?.type === 'turn/start') {
      this.#sequence = Number.isSafeInteger(event.seq) ? event.seq : undefined
      this.#turn = event.data?.turn
    } else if (event?.type === 'turn/end') {
      this.#sequence = undefined
      this.#turn = undefined
    }
    return this.sequenceFor(event)
  }

  sequenceFor(event) {
    const turn = event?.data?.turn
    return Number.isSafeInteger(turn) && turn !== this.#turn ? undefined : this.#sequence
  }
}
