// Exact-topic indexed search. Private topics never enter the shared search index.
export async function searchNativeTopicEvents({ sessionId, query, cursor }, { resolve, isPrivate, engine }) {
  if (typeof query !== 'string' || !query.trim() || Array.from(query).length > 160
    || (cursor !== undefined && (typeof cursor !== 'string' || cursor.length > 8192))) {
    throw new TypeError('Invalid topic search request')
  }
  const id = resolve(sessionId)
  if (!id.startsWith('ios:') || isPrivate(sessionId)) throw new Error('Topic search is unavailable')
  if (!engine || typeof engine.searchEvents !== 'function') throw new Error('Topic search is unavailable')
  const page = await engine.searchEvents({
    sessionId: id, query: query.trim(), limit: 20,
    filters: [{ kind: 'type', values: ['user/message', 'assistant/message'] }, { kind: 'surface', values: ['current'] }],
    ...(cursor === undefined ? {} : { cursor }),
  })
  if (isPrivate(sessionId) || page.session?.id !== id || page.session?.origin === 'subagent') {
    throw new Error('Topic search is unavailable')
  }
  const seen = new Set()
  const results = (Array.isArray(page.items) ? page.items : []).slice(0, 20).flatMap(hit => {
    if (hit.sessionId !== id || hit.surface !== 'current' || !Number.isSafeInteger(hit.seq) || hit.seq < 0 || seen.has(hit.seq)
      || !['user/message', 'assistant/message'].includes(hit.type) || typeof hit.snippet !== 'string') return []
    seen.add(hit.seq)
    return [{ sequence: hit.seq, snippet: Array.from(hit.snippet).slice(0, 600).join(''), eventType: hit.type }]
  })
  return { sessionId, results, ...(typeof page.nextCursor === 'string' && page.nextCursor.length <= 8192 ? { nextCursor: page.nextCursor } : {}) }
}
