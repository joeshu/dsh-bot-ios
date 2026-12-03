import { createHash } from 'node:crypto'

// A catalog describes observed registrations/factories. It never issues grants.
export function capabilityCatalogPage({ globalDefinitions = [], sessionDefinitions = [], dynamicTools = [], factories = [], cursor, query = '' } = {}) {
  if (typeof query !== 'string' || Array.from(query).length > 120) throw new TypeError('Invalid capability query')
  const needle = query.trim().toLowerCase()
  const byName = new Map()
  function add(definitions, registration, source) {
    for (const definition of definitions) {
      if (typeof definition?.name !== 'string' || !definition.name.trim()) continue
      const name = Array.from(definition.name.trim()).slice(0, 160).join('')
      byName.set(name, {
        name, description: Array.from(String(definition.description ?? '')).slice(0, 400).join(''),
        registration, source, deferred: definition.deferred === true || definition.defer_loading === true,
      })
    }
  }
  add(factories, 'on-demand', 'iOS 内置适配与预设')
  add(globalDefinitions, 'global', '全局工具登记；具体插件归属未提供')
  add(sessionDefinitions, 'session', '当前话题工具上下文')
  add(dynamicTools, 'dynamic', '当前话题动态工具登记')
  const tools = [...byName.values()].filter(item => !needle || (item.name + ' ' + item.description).toLowerCase().includes(needle)).sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0)
  const revision = createHash('sha256').update(JSON.stringify(tools)).digest('hex')
  let offset = 0
  if (cursor !== undefined) {
    if (typeof cursor !== 'string' || cursor.length > 1024) throw new TypeError('Invalid capability cursor')
    let decoded
    try { decoded = JSON.parse(Buffer.from(cursor, 'base64url').toString('utf8')) } catch { throw new TypeError('Invalid capability cursor') }
    if (decoded.revision !== revision) throw new Error('工具登记已改变，请刷新能力清单。')
    if (!Number.isSafeInteger(decoded.offset) || decoded.offset < 0 || decoded.offset > tools.length) throw new TypeError('Invalid capability cursor')
    offset = decoded.offset
  }
  const end = Math.min(tools.length, offset + 100)
  return {
    tools: tools.slice(offset, end), totalCount: tools.length,
    ...(end < tools.length ? { nextCursor: Buffer.from(JSON.stringify({ revision, offset: end })).toString('base64url') } : {}),
  }
}
