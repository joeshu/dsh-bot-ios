import { strict as assert } from 'node:assert'
import test from 'node:test'
import { mkdtempSync, readFileSync, rmSync, symlinkSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { SkillDistiller, distillPersistedSkills, saveDistilledSkill } from '../runtime/skill-distiller.mjs'

const call = (seq, name, callId) => ({ type: 'tool/call', seq, data: { name, callId, turn: 1, step: 1, arguments: '{"path":"private-value"}' } })
const result = (seq, callSeq, callId, isError = false) => ({ type: 'tool/result', seq, sourceEventSeqs: [callSeq], data: { turn: 1, step: 1, isError, message: { source: { callId } } } })
const turn = (base, failure = false) => [
  { type: 'turn/start', seq: base },
  call(base + 1, 'read_file', 'a'), result(base + 2, base + 1, 'a'),
  call(base + 3, 'write_file', 'b'), result(base + 4, base + 3, 'b', failure),
  { type: 'turn/end', seq: base + 5, data: { reason: { kind: 'completed' } } },
]

test('scans complete nonprivate turns and never carries argument values into candidates', async () => {
  const events = new Map([
    ['ios:public', [...turn(0), ...turn(6), ...turn(12, true), { type: 'turn/start', seq: 18 }, call(19, 'read_file', 'a')]],
    ['ios:public:thread-2', [...turn(0)]],
    ['ios:secret', [...turn(0), ...turn(6)]],
  ])
  const closed = []
  const persistence = {
    list: async () => [...events.keys()].map(id => ({ header: { id }, eventCount: events.get(id).length })),
    flushSession: async () => {},
    stat: async id => ({ eventCount: events.get(id).length }),
    open: async id => ({ read: async (offset, length) => ({ events: events.get(id).slice(offset, offset + length) }), close: async () => { closed.push(id) } }),
  }
  const result = await distillPersistedSkills({ persistence, distiller: new SkillDistiller(), isPrivate: id => id.split(':')[0] === 'secret' })
  assert.equal(result.skills.length, 1)
  assert.equal(result.skills[0].occurrences, 3)
  assert.equal(result.skills[0].sourceSessionCount, 2)
  assert.equal(JSON.stringify(result).includes('private-value'), false)
  assert.deepEqual(closed, ['ios:public', 'ios:public:thread-2'])
})

test('missing or ambiguous results do not form successful chains', () => {
  const complete = turn(0).slice(1, 5)
  const incomplete = complete.filter(event => event.seq !== 4)
  const distiller = new SkillDistiller({ minOccurrences: 1 })
  assert.equal(distiller.distill([{ events: incomplete }]).length, 0)
  const ambiguous = complete.map(event => event.type === 'tool/result' ? { ...event, sourceEventSeqs: [99] } : event)
  assert.equal(distiller.distill([{ events: ambiguous }]).length, 0)
})

test('privacy change while reading removes the trajectory', async () => {
  let isPrivate = false
  const persistence = {
    list: async () => [{ header: { id: 'ios:public' }, eventCount: 12 }],
    flushSession: async () => {}, stat: async () => ({ eventCount: 12 }),
    open: async () => ({ read: async () => { isPrivate = true; return { events: [...turn(0), ...turn(6)] } }, close: async () => {} }),
  }
  const result = await distillPersistedSkills({ persistence, distiller: new SkillDistiller(), isPrivate: () => isPrivate })
  assert.deepEqual(result.skills, [])
})


test('saving creates an editable skill and refuses replacement or a redirected skill root', () => {
  const workspace = mkdtempSync(join(tmpdir(), 'dsbot-skill-'))
  const redirect = mkdtempSync(join(tmpdir(), 'dsbot-skill-redirect-'))
  try {
    const candidate = new SkillDistiller({ minOccurrences: 1 }).distill([{ events: turn(0).slice(1, 5) }])[0]
    const receipt = saveDistilledSkill(workspace, candidate)
    const content = readFileSync(join(workspace, receipt.path), 'utf8')
    assert.match(content, new RegExp(`name: ${candidate.skillId}`))
    assert.match(content, /read_file/)
    assert.doesNotMatch(content, /private-value/)
    assert.throws(() => saveDistilledSkill(workspace, candidate), { code: 'EEXIST' })
    rmSync(join(workspace, 'skills'), { recursive: true })
    symlinkSync(redirect, join(workspace, 'skills'))
    assert.throws(() => saveDistilledSkill(workspace, candidate), /技能目录不可用/)
  } finally {
    rmSync(workspace, { recursive: true, force: true })
    rmSync(redirect, { recursive: true, force: true })
  }
})

test('scoped revalidation ignores unrelated read failures and requires two current sources', async () => {
  const events = new Map([['ios:first', turn(0)], ['ios:second', turn(0)]])
  let hidden
  const persistence = {
    list: async () => ['ios:first', 'ios:second', 'ios:unreadable'].map(id => ({ header: { id } })),
    flushSession: async id => { if (!events.has(id)) throw new Error('unreadable') },
    stat: async id => ({ eventCount: events.get(id).length }),
    open: async id => ({ read: async (offset, length) => ({ events: events.get(id).slice(offset, offset + length) }), close: async () => {} }),
  }
  const options = { persistence, distiller: new SkillDistiller(), isPrivate: id => id === hidden }
  const sources = new Map()
  const initial = await distillPersistedSkills({ ...options, onSources: (id, ids) => sources.set(id, ids) })
  assert.equal(initial.skipped, 1)
  const candidate = initial.skills[0]
  assert.ok(candidate)
  const sourceIDs = sources.get(candidate.skillId)
  const verified = await distillPersistedSkills({ ...options, sourceIDs })
  assert.equal(verified.skipped, 0)
  assert.deepEqual(verified.skills, [candidate])
  hidden = 'second'
  assert.deepEqual((await distillPersistedSkills({ ...options, sourceIDs })).skills, [])
})
