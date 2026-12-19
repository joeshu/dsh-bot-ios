import { createHash } from 'node:crypto'
import { ChatToolCalls, chatToolOutcome } from './chat-tool-outcome.mjs'

function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical)
  if (!value || typeof value !== 'object') return value
  return Object.fromEntries(Object.keys(value).sort().map(k => [k, canonical(value[k])]))
}

function fingerprint(name, args) {
  if (typeof args === 'string') {
    try { args = JSON.parse(args) } catch {}
  }
  if (args && typeof args === 'object' && !Array.isArray(args)) {
    args = { ...args }
    delete args.purpose
  }
  return createHash('sha256').update(JSON.stringify([name, canonical(args)])).digest('hex')
}

const inspect = new Set(['read', 'workspace_read', 'ls', 'grep', 'glob', 'workspace_list', 'workspace_search'])
const textOf = blocks => typeof blocks === 'string' ? blocks : Array.isArray(blocks)
  ? blocks.filter(b => b?.type === 'text').map(b => b.text).join('') : ''

// Use only the scoped DSH event log. No client-supplied tool results or grants.
export function recoverTask(events, checkpoint) {
  if (!checkpoint?.messageID || !checkpoint.latestID) throw new Error('恢复点缺少消息标识。')
  const users = events.filter(e => e.type === 'user/message' && (!e.data.source || e.data.source.kind === 'user'))
  const anchor = users.find(e => e.seq === checkpoint.sequence && e.data.id === checkpoint.messageID)
  if (!anchor) throw new Error('恢复点与当前历史不匹配，请核对历史后重新说明任务。')
  const latest = users.at(-1)
  if (latest.data.id !== checkpoint.latestID) throw new Error('话题已有新消息，已停止恢复旧任务。')
  const end = events.findLast(e => e.type === 'turn/end')
  if (end?.seq > latest.seq && end.data?.reason?.kind === 'completed') {
    const answer = events.findLast(e => e.type === 'assistant/message' && e.seq > latest.seq)
    if (textOf(answer?.data?.message?.content).trim()) throw new Error('历史已有最终答复，请先核对结果。')
  }
  const tracker = new ChatToolCalls()
  const receipts = new Map()
  const files = new Set()
  let progress = ''
  let plan = []
  for (const event of events) {
    if (event.seq <= anchor.seq) continue
    const data = event.data
    if (event.type === 'assistant/message') {
      progress = textOf(data.message?.content).trim().slice(-900) || progress
    } else if (event.type === 'tool/call') {
      tracker.add(event)
      let args = data.arguments
      if (typeof args === 'string') { try { args = JSON.parse(args) } catch {} }
      const file = args?.path ?? args?.file_path ?? args?.filePath
      if (typeof file === 'string') files.add(file.slice(0, 200))
      receipts.set(event.seq, { name: data.name, key: fingerprint(data.name, args), state: 'unknown' })
    } else if (event.type === 'tool/result') {
      const call = tracker.take(event)
      const item = receipts.get(call?.seq)
      if (item) {
        item.state = chatToolOutcome(data, item.name)
        if (item.name === 'todo_write' && item.state === 'completed') {
          let args = call.data.arguments
          if (typeof args === 'string') { try { args = JSON.parse(args) } catch {} }
          if (Array.isArray(args?.todos)) plan = args.todos
            .filter(t => ['pending', 'in_progress'].includes(t?.status))
            .map(t => [t.status, String(t.content).slice(0, 160)])
        }
      }
    }
  }
  const latestOutcome = new Map(), pending = [], done = []
  for (const [seq, item] of receipts) {
    const label = [seq, String(item.name).slice(0, 80), item.state]
    if (item.state === 'completed') {
      latestOutcome.set(item.key, 'completed')
      done.push(label)
    } else {
      latestOutcome.set(item.key, 'uncertain')
      pending.push(label)
    }
  }
  const goal = textOf(anchor.data.content)
  const context = {
    goal: goal.length > 3200 ? goal.slice(0, 2200) + '…' + goal.slice(-1000) : goal,
    updates: users.filter(u => u.seq > anchor.seq).map(u => textOf(u.data.content).split('\n[任务恢复记录]')[0]).filter(t => !/^(继续|继续任务)$/.test(t)).slice(-4).map(t => t.slice(-400)),
    progress, remainingSteps: plan.slice(0, 24), remainingCount: plan.length, files: [...files].slice(-16), completed: done.length, recent: done.slice(-16),
    pendingCount: pending.length, pending: pending.slice(-16)
  }
  return {
    context,
    check(name, args) {
      if (inspect.has(name)) return
      const key = fingerprint(name, args)
      const outcome = latestOutcome.get(key)
      if (outcome === 'uncertain') return '最近一次相同调用失败或结果未确认，请先只读核验，禁止原样重放。'
      if (outcome === 'completed') return '已完成相同调用，请读取现有结果，不要重复执行。'
    },
    requiresApproval: name => !inspect.has(name)
  }
}

// Count consecutive reasoning without a text/tool boundary, with bounded memory.
export class ReasoningGuard {
  count = 0
  tail = ''
  observe(text) {
    this.count += text.length
    this.tail = (this.tail + text).slice(-4096)
    if (this.count >= 48000) return '长时间仅有思考，没有正文或工具进展，已暂停。'
    if (this.tail.length >= 1536 && this.count >= (this.nextCheck ?? 0)) {
      this.nextCheck = this.count + 256
      const sample = this.tail.slice(-192)
      const earlier = this.tail.slice(0, -192)
      if (sample.trim().length >= 80 && earlier.split(sample).length >= 5) return '检测到重复推理，已暂停。'
    }
  }
}
