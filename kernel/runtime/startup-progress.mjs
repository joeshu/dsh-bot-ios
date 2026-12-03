// Local presentation of Cordis loader progress. This module has no authority
// to provision, stop or reconfigure a plugin.
const CORE_NAMESPACES = ['@deepseek-ai/', '@dsbot/']
const PACKAGE_ID = /^(?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*$/
const INBUILT = new Set(['ds-bot', 'dsh-image-gen', 'dsh-purge-safe'])
const LIMITS = { entries: 1024, labels: 24, nameLength: 120 }

export function startupPackageId(entryName) {
  if (typeof entryName !== 'string' || entryName.length > 300 || /^[./~]|:|\\/.test(entryName)) return undefined
  const fields = entryName.split('/')
  const pkg = fields.slice(0, fields[0].startsWith('@') ? 2 : 1).join('/')
  return pkg.length <= LIMITS.nameLength && PACKAGE_ID.test(pkg) ? pkg : undefined
}

export function collectPendingExtensions(entries) {
  if (!iterable(entries)) return []
  const pending = new Set()
  let visited = 0
  for (const entry of entries) {
    if (++visited > LIMITS.entries) break
    if (entry?.options?.disabled === true || !(entry?._initTask || entry?.fiber?.inertia)) continue
    const id = startupPackageId(entry?.options?.name)
    if (!id || INBUILT.has(id) || CORE_NAMESPACES.some((prefix) => id.startsWith(prefix))) continue
    pending.add(id)
  }
  return Array.from(pending).sort().slice(0, LIMITS.labels)
}

function iterable(value) {
  return value != null && typeof value !== 'string' && typeof value[Symbol.iterator] === 'function'
}

export function newProgressFilter({ dwellMs = 300 } = {}) {
  const seen = new Map()
  let previous = ''
  return (pending, time) => {
    const current = new Set(pending)
    for (const label of seen.keys()) if (!current.has(label)) seen.delete(label)
    for (const label of current) if (!seen.has(label)) seen.set(label, time)
    const stillWaiting = [...seen].filter(([, first]) => time - first >= dwellMs).map(([label]) => label).sort()
    const signature = stillWaiting.join('\n')
    if (signature === previous) return undefined
    previous = signature
    return stillWaiting
  }
}

export function observeStartupProgress({ getLoader, onWaiting, signal, intervalMs = 180, dwellMs = 300,
  now = () => performance.now(), schedule = setTimeout, cancel = clearTimeout } = {}) {
  if (typeof getLoader !== 'function' || typeof onWaiting !== 'function' || signal?.aborted) return () => {}
  const filter = newProgressFilter({ dwellMs })
  let stopped = false
  let timer
  let visible = false
  const stop = () => {
    if (stopped) return
    stopped = true
    signal?.removeEventListener('abort', stop)
    if (timer !== undefined) {
      try { cancel(timer) } catch {} // A decorative observer never blocks cleanup.
      timer = undefined
    }
    if (visible) {
      visible = false
      try { onWaiting([]) } catch {}
    }
  }
  const tick = () => {
    if (stopped) return
    try {
      const loader = getLoader()
      const snapshot = collectPendingExtensions(loader?.entries?.())
      const presentation = filter(snapshot, now())
      if (!stopped && presentation !== undefined) {
        visible = presentation.length > 0
        onWaiting(presentation)
      }
    } catch {
      // Progress is decorative; a loader/observer error must never interrupt startup.
    }
    if (!stopped) {
      try {
        timer = schedule(tick, Number.isFinite(intervalMs) ? Math.max(25, intervalMs) : 180)
        timer?.unref?.()
      } catch {
        stop()
      }
    }
  }
  signal?.addEventListener('abort', stop, { once: true })
  tick()
  return stop
}
