let activeCount = 0
const MAX_CONCURRENT = 1
const waiters = []
const activeTerminators = new Set()

function nextWaiter() {
  while (waiters.length > 0 && activeCount < MAX_CONCURRENT) {
    const waiter = waiters.shift()
    if (!waiter || waiter.cancelled) continue
    activeCount += 1
    waiter.resolve(makeRelease())
    return
  }
}

function makeRelease() {
  let released = false
  return () => {
    if (released) return
    released = true
    activeCount = Math.max(0, activeCount - 1)
    nextWaiter()
  }
}

export function claimIOSNodeWorker() {
  if (activeCount >= MAX_CONCURRENT) return null
  activeCount += 1
  return makeRelease()
}

export function acquireIOSNodeWorker({ timeoutMs = 20_000, signal } = {}) {
  if (signal?.aborted) return Promise.resolve(null)
  const immediate = claimIOSNodeWorker()
  if (immediate) return Promise.resolve(immediate)
  return new Promise((resolve) => {
    const waiter = { cancelled: false, resolve: finish }
    let timer
    function finish(release) {
      clearTimeout(timer)
      signal?.removeEventListener('abort', abort)
      resolve(release)
    }
    function abort() {
      waiter.cancelled = true
      const idx = waiters.indexOf(waiter)
      if (idx >= 0) waiters.splice(idx, 1)
      finish(null)
    }
    waiters.push(waiter)
    signal?.addEventListener('abort', abort, { once: true })
    timer = setTimeout(abort, timeoutMs)
    timer.unref?.()
  })
}

export function registerActiveNodeWorker(terminator) {
  if (typeof terminator !== 'function') return () => {}
  activeTerminators.add(terminator)
  return () => { activeTerminators.delete(terminator) }
}

export function terminateAllActiveNodeWorkers(reason = 'Jetsam memory relief') {
  const list = Array.from(activeTerminators)
  activeTerminators.clear()
  for (const terminate of list) {
    try { terminate(reason) } catch {}
  }
  return list.length
}
