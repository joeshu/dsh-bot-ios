import test from 'node:test'
import assert from 'node:assert/strict'
import { capabilityCatalogPage } from '../runtime/capability-catalog.mjs'

test('actual session declarations override global/factory descriptions without granting execution', () => {
  const page = capabilityCatalogPage({ factories: [{ name: 'python_exec' }],
    globalDefinitions: [{ name: 'read', description: 'global' }],
    sessionDefinitions: [{ name: 'read', description: 'session' }],
    dynamicTools: [{ name: 'remote', deferred: true }] })
  assert.equal(page.totalCount, 3)
  assert.equal(page.tools.find(t => t.name === 'read').registration, 'session')
  assert.equal(page.tools.find(t => t.name === 'python_exec').registration, 'on-demand')
  assert.equal(page.tools.find(t => t.name === 'remote').deferred, true)
  assert.equal(page.tools.some(t => 'authorized' in t || 'executable' in t), false)
})
test('pages cover the complete sorted catalog without truncating larger plugin inventories', () => {
  const definitions = Array.from({ length: 245 }, (_, i) => ({ name: `tool_${String(i).padStart(3, '0')}` }))
  const first = capabilityCatalogPage({ globalDefinitions: definitions })
  const second = capabilityCatalogPage({ globalDefinitions: definitions, cursor: first.nextCursor })
  const last = capabilityCatalogPage({ globalDefinitions: definitions, cursor: second.nextCursor })
  assert.equal(first.tools.length, 100)
  assert.equal(new Set([...first.tools, ...second.tools, ...last.tools].map(t => t.name)).size, 245)
  assert.equal(last.nextCursor, undefined)
  assert.throws(() => capabilityCatalogPage({ globalDefinitions: definitions.slice(1), cursor: first.nextCursor }), /改变/)
})
test('malformed cursors fail closed and private callers can provide a strictly scoped catalog', () => {
  assert.throws(() => capabilityCatalogPage({ cursor: 'not-json' }))
  const privatePage = capabilityCatalogPage({ sessionDefinitions: [{ name: 'local' }] })
  assert.deepEqual(privatePage.tools.map(t => t.name), ['local'])
  assert.equal(privatePage.tools[0].source, '当前话题工具上下文')
})

test('querying the full catalog finds tools beyond the first page', () => {
  const definitions = Array.from({ length: 245 }, (_, i) => ({ name: `tool_${String(i).padStart(3, '0')}` }))
  const result = capabilityCatalogPage({ globalDefinitions: definitions, query: 'TOOL_244' })
  assert.equal(result.totalCount, 1)
  assert.equal(result.tools[0].name, 'tool_244')
  assert.equal(result.nextCursor, undefined)
})
