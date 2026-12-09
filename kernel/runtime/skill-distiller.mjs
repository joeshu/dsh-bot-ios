import { createHash } from 'node:crypto'
import { lstatSync, mkdirSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { ChatToolCalls, chatToolOutcome } from './chat-tool-outcome.mjs'

function confirmedToolSteps(events) {
  const calls = new ChatToolCalls()
  const legacy = new Map()
  const confirmed = new Map()
  for (const event of events) {
    if (event?.type === 'tool/call') {
      calls.add(event)
      const id = event.data?.callId
      if (id) legacy.set(id, [...(legacy.get(id) ?? []), event])
    } else if (event?.type === 'tool/result') {
      const id = event.data?.message?.source?.callId ?? event.data?.callId
      let call = calls.take(event)
      // Older records may lack sequence and source metadata. Accept only an
      // unambiguous call with an explicit matching result.
      if (!call && !Number.isSafeInteger(event.seq) && legacy.get(id)?.length === 1) {
        call = legacy.get(id)[0]
      }
      if (!call || chatToolOutcome(event.data, String(call.data?.name ?? '')) !== 'completed') continue
      const name = String(call.data?.name ?? '').trim()
      if (!/^[a-zA-Z0-9_.-]{1,80}$/.test(name)) continue
      confirmed.set(call, { tool: name })
    }
  }
  // A failed, missing or ambiguous result breaks the chain.
  if (events.some(event => event?.type === 'tool/call' && !confirmed.has(event))) return []
  return events.filter(event => confirmed.has(event)).map(event => confirmed.get(event))
}

/** Extracts recurring confirmed tool sequences without copying historical values. */
export class SkillDistiller {
  constructor({ minChainLength = 2, minOccurrences = 2 } = {}) {
    this.minChainLength = minChainLength
    this.minOccurrences = minOccurrences
  }

  distill(trajectories = [], { onSources } = {}) {
    const chainStats = new Map()
    for (const trajectory of trajectories) {
      if (!trajectory || trajectory.isPrivate === true) continue
      const steps = trajectory.steps ?? confirmedToolSteps(Array.isArray(trajectory.events) ? trajectory.events : [])
      if (steps.length < this.minChainLength || steps.length > 30) continue
      const signature = steps.map(step => step.tool).join(' → ')
      const key = JSON.stringify(steps)
      let stat = chainStats.get(key)
      if (!stat) {
        stat = { steps, signature, count: 0, sessions: new Set() }
        chainStats.set(key, stat)
      }
      stat.count += 1
      if (trajectory.sessionId) stat.sessions.add(trajectory.sessionId)
    }
    return [...chainStats.entries()].filter(([, stat]) => stat.count >= this.minOccurrences)
      .map(([key, stat]) => {
        const skillId = `trajectory-${createHash('sha256').update(key).digest('hex').slice(0, 16)}`
        onSources?.(skillId, stat.sessions)
        return {
          skillId,
          signature: stat.signature,
          occurrences: stat.count,
          steps: stat.steps,
          sourceSessionCount: stat.sessions.size,
          requiresUserConfirmation: true,
        }
      }).sort((a, b) => b.occurrences - a.occurrences || a.skillId.localeCompare(b.skillId))
  }
}

/** Scan bounded, durable iOS history, excluding private and incomplete turns. */
export async function distillPersistedSkills({ persistence, distiller, isPrivate, sourceIDs, onSources }) {
  const summaries = sourceIDs
    ? [...sourceIDs].map(id => ({ header: { id } }))
    : await persistence.list({ scope: 'ios', orderBy: 'activity', limit: 100 })
  const trajectories = []
  let skipped = 0
  for (const summary of summaries) {
    const id = summary.header?.id
    const botId = typeof id === 'string' && id.startsWith('ios:') ? id.slice(4) : ''
    if (!botId || isPrivate(botId) || summary.header?.origin === 'subagent') continue
    try {
      await persistence.flushSession(id)
      const snapshot = await persistence.stat(id)
      if (!snapshot || snapshot.header?.origin === 'subagent' || isPrivate(botId)) continue
      const start = Math.max(0, snapshot.eventCount - 2000)
      const handle = await persistence.open(id, 'read')
      const sessionTrajectories = []
      let turn
      try {
        for (let offset = start; offset < snapshot.eventCount; offset += 64) {
          if (isPrivate(botId)) break
          const { events } = await handle.read(offset, Math.min(64, snapshot.eventCount - offset))
          for (const event of events) {
            if (event.type === 'turn/start') turn = []
            else if (event.type === 'turn/end') {
              if (turn && event.data?.reason?.kind === 'completed') {
                const steps = confirmedToolSteps(turn)
                if (steps.length >= 2 && steps.length <= 30) sessionTrajectories.push({ sessionId: id, botId, steps })
              }
              turn = undefined
            } else if (turn && (event.type === 'tool/call' || event.type === 'tool/result')) {
              // Do not retain an entire long tool transcript across pages.
              if (turn.length < 120) turn.push(event)
              else turn = undefined
            }
          }
        }
      } finally { await handle.close() }
      if (!isPrivate(botId)) trajectories.push(...sessionTrajectories)
    } catch { skipped += 1 }
  }
  // Privacy may have changed during a scan.
  const skills = distiller.distill(trajectories.filter(item => !isPrivate(item.botId)), { onSources })
    // The UI promises cross-session reuse. Repeated tool chains inside one long
    // conversation are useful history, but are not evidence of cross-session reuse.
    .filter(candidate => candidate.sourceSessionCount >= 2)
  return { skills, skipped, scanned: summaries.length }
}

/** Save an explicit user-approved candidate as an editable workspace skill. */
export function saveDistilledSkill(workspaceFiles, candidate) {
  const skillId = candidate?.skillId
  if (typeof skillId !== 'string' || !/^trajectory-[0-9a-f]{16}$/.test(skillId)
      || !Array.isArray(candidate.steps) || candidate.steps.length < 2 || candidate.steps.length > 30
      || candidate.steps.some(step => !/^[a-zA-Z0-9_.-]{1,80}$/.test(step.tool))) {
    throw new TypeError('Invalid skill candidate.')
  }
  const root = join(workspaceFiles, 'skills')
  mkdirSync(root, { recursive: true })
  if (lstatSync(root).isSymbolicLink() || realpathSync(root) !== join(realpathSync(workspaceFiles), 'skills')) {
    throw new Error('技能目录不可用。')
  }
  const destination = join(root, skillId)
  const steps = candidate.steps.map((step, index) => `${index + 1}. 考虑使用 \`${step.tool}\`。`).join('\n')
  const body = `---\nname: ${skillId}\ndescription: 由已完成的历史工具链提炼的待完善流程模板。\ndisable-model-invocation: true\n---\n\n# 流程模板\n\n以下只记录工具顺序。使用前先核对用户目标、补充具体步骤和参数，并确认各工具的权限与结果。\n\n${steps}\n`
  mkdirSync(destination)
  try {
    writeFileSync(join(destination, 'SKILL.md'), body, { encoding: 'utf8', flag: 'wx' })
  } catch (error) {
    try { rmSync(destination, { recursive: true, force: true }) } catch {}
    throw error
  }
  return { saved: true, skillId, path: `skills/${skillId}/SKILL.md` }
}
