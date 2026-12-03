import { randomUUID } from 'node:crypto'
import {
  closeSync, constants, fstatSync, lstatSync, openSync, readSync,
} from 'node:fs'
import { mkdir, open, rename, rm, writeFile } from 'node:fs/promises'
import { dirname, join, resolve } from 'node:path'
import { PINS } from './pins.mjs'

const roster = Object.entries(PINS).filter(([, pin]) => pin.builtin === true)
const maxBytes = 16 * 1024
const stateVersion = 1
const inFlight = new Map()
const isObject = (value) => value !== null && typeof value === 'object' && !Array.isArray(value)
const isBuiltin = (name) => PINS[name]?.builtin === true

export const builtinsRecord = (profileDir) => join(profileDir, 'builtins.json')
const quarantinePath = (path) => `${path}.quarantine`

function boundedJSON(path) {
  const fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK)
  try {
    const stat = fstatSync(fd)
    if (!stat.isFile() || stat.size > maxBytes) throw new Error('Builtins state is not a small regular file')
    const bytes = Buffer.alloc(maxBytes + 1)
    let length = 0
    while (length < bytes.length) {
      const count = readSync(fd, bytes, length, bytes.length - length, null)
      if (count === 0) break
      length += count
    }
    if (length > maxBytes) throw new Error('Builtins state exceeds size limit')
    try {
      return JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(0, length)))
    } catch {
      throw new Error('Builtins state is not valid UTF-8 JSON')
    }
  } finally {
    closeSync(fd)
  }
}

function collect(raw, validate) {
  const selected = {}
  for (const [name] of roster) {
    if (!Object.hasOwn(raw, name)) continue
    if (!validate(raw[name])) throw new Error(`Invalid builtins state for ${name}`)
    selected[name] = raw[name]
  }
  return selected
}

function readState(profileDir) {
  const path = builtinsRecord(profileDir)
  const state = {
    exists: false, autoEnabledOnce: {}, userDisabled: {}, pendingManifest: {}, rawError: null,
    blocked: false, invalid: false, writeBlocked: false, recordFormat: 'absent',
  }
  try {
    lstatSync(quarantinePath(path))
    state.blocked = true
  } catch (err) {
    if (err.code !== 'ENOENT') {
      state.blocked = true
      state.writeBlocked = true
      state.rawError = 'Cannot inspect builtins quarantine'
    }
  }
  try {
    const raw = boundedJSON(path)
    if (!isObject(raw)) throw new Error('Builtins state must be an object')
    if (Object.hasOwn(raw, 'schemaVersion') && raw.schemaVersion !== stateVersion) {
      return {
        ...state, exists: true, blocked: true, writeBlocked: true, recordFormat: 'unsupported',
        rawError: 'Unsupported builtins record schema',
      }
    }
    if (raw.schemaVersion === stateVersion
      && (!Object.hasOwn(raw, 'autoEnabledOnce') || !Object.hasOwn(raw, 'userDisabled'))) {
      throw new Error('Incomplete versioned builtins state')
    }
    const nested = Object.hasOwn(raw, 'autoEnabledOnce') || Object.hasOwn(raw, 'userDisabled')
    const auto = Object.hasOwn(raw, 'autoEnabledOnce') ? raw.autoEnabledOnce : nested ? {} : raw
    const disabled = Object.hasOwn(raw, 'userDisabled') ? raw.userDisabled : {}
    if (!isObject(auto) || !isObject(disabled)) throw new Error('Invalid builtins state maps')
    const legacy = collect(raw, (version) => typeof version === 'string' && /^[\w.+-]{1,80}$/.test(version))
    const recorded = collect(auto, (version) => typeof version === 'string' && /^[\w.+-]{1,80}$/.test(version))
    state.autoEnabledOnce = { ...legacy, ...recorded }
    state.userDisabled = collect(disabled, (flag) => typeof flag === 'boolean')
    const pending = Object.hasOwn(raw, 'pendingManifest') ? raw.pendingManifest : {}
    if (!isObject(pending)) throw new Error('Invalid pending builtins state')
    state.pendingManifest = collect(pending, (flag) => typeof flag === 'boolean')
    for (const [name, enabled] of Object.entries(state.pendingManifest)) {
      if (state.userDisabled[name] !== !enabled) throw new Error('Pending builtin change does not match explicit preference')
    }
    state.exists = true
    state.recordFormat = raw.schemaVersion === stateVersion ? 'v1' : nested ? 'nested-legacy' : 'flat-legacy'
  } catch (err) {
    if (err.code !== 'ENOENT') {
      state.exists = true
      state.autoEnabledOnce = {}
      state.userDisabled = {}
      state.pendingManifest = {}
      // Treat transient storage errors as read-only, not as corruption.
      const unsafePath = ['ELOOP', 'EISDIR'].includes(err.code)
      state.invalid = !err.code || unsafePath
      state.writeBlocked = state.writeBlocked || !state.invalid
      state.recordFormat = state.invalid ? 'invalid' : 'unreadable'
      state.blocked = true
      state.rawError = err.code ? `Cannot read builtins state (${err.code})` : 'Invalid builtins state'
    }
  }
  if (state.blocked && !state.rawError) state.rawError = 'Automatic builtins changes suspended after state quarantine'
  return state
}

export function readBuiltinsState(profileDir) {
  const { exists, autoEnabledOnce, userDisabled, rawError, pendingManifest, recordFormat, blocked } = readState(profileDir)
  return { exists, autoEnabledOnce, userDisabled, rawError, pendingManifest, recordFormat, automaticSuspended: blocked }
}

async function syncDirectory(path) {
  let directory
  try {
    directory = await open(dirname(path), 'r')
    await directory.sync()
  } catch (error) {
    if (!['EINVAL', 'ENOTSUP', 'ENOSYS', 'EBADF'].includes(error?.code)) throw error
  } finally {
    await directory?.close()
  }
}

async function writeState(profileDir, { autoEnabledOnce, userDisabled, pendingManifest }) {
  const path = builtinsRecord(profileDir)
  await mkdir(dirname(path), { recursive: true })
  const scratch = `${path}.${randomUUID()}.tmp`
  const data = { schemaVersion: stateVersion, ...autoEnabledOnce, autoEnabledOnce, userDisabled }
  if (Object.keys(pendingManifest).length) data.pendingManifest = pendingManifest
  try {
    await writeFile(scratch, `${JSON.stringify(data, null, 2)}\n`, { flag: 'wx', mode: 0o600, flush: true })
    await rename(scratch, path)
    await syncDirectory(path)
  } finally {
    await rm(scratch, { force: true })
  }
}

async function quarantine(profileDir) {
  const path = builtinsRecord(profileDir)
  try {
    // Do not follow or copy a corrupt record, and keep quarantine bounded to one slot.
    await rename(path, quarantinePath(path))
    await syncDirectory(path)
  } catch (err) {
    if (err.code !== 'ENOENT') throw err
  }
}

function ordered(profileDir, perform) {
  const key = resolve(profileDir)
  const next = (inFlight.get(key) ?? Promise.resolve()).catch(() => {}).then(perform)
  inFlight.set(key, next)
  return next.finally(() => { if (inFlight.get(key) === next) inFlight.delete(key) })
}

export function setBuiltinUserDisabled(profileDir, name, disabled, applyManifest) {
  if (!isBuiltin(name) || typeof disabled !== 'boolean' || (applyManifest !== undefined && typeof applyManifest !== 'function')) throw new TypeError('Invalid builtin toggle')
  return ordered(profileDir, async () => {
    const state = readState(profileDir)
    if (state.writeBlocked) throw new Error(state.rawError || 'Builtins state is read-only')
    if (state.invalid) {
      await quarantine(profileDir)
      state.autoEnabledOnce = {}
      state.userDisabled = {}
    }
    state.userDisabled[name] = disabled
    delete state.pendingManifest[name]
    if (applyManifest) state.pendingManifest[name] = !disabled
    await writeState(profileDir, state)
    if (applyManifest) {
      await applyManifest()
      delete state.pendingManifest[name]
      await writeState(profileDir, state)
    }
  })
}

export function enableBuiltins(manager, profileDir, options = {}) {
  return ordered(profileDir, async () => {
    const state = readState(profileDir)
    const knownBundles = Array.isArray(options.currentBundles) ? new Set(options.currentBundles) : null
    const report = { enabled: [], reconciled: [], skippedUserDisabled: [], errors: {} }
    const fail = (name, err) => {
      const message = (err instanceof Error ? err.message : String(err)).slice(0, 512)
      report.errors[name] = message
      try { options.warn?.(`${name}: ${message}`) } catch {}
    }
    if (state.invalid && !state.writeBlocked) {
      try { await quarantine(profileDir) } catch (err) { fail('state', err) }
    }
    if (state.blocked && !report.errors.state) fail('state', state.rawError)

    let changed = false
    for (const [name, pin] of roster) {
      const recorded = Object.hasOwn(state.autoEnabledOnce, name)
      const listed = knownBundles?.has(name)
      try {
        if (state.writeBlocked) continue
        if (Object.hasOwn(state.pendingManifest, name) && knownBundles) {
          const intendedEnabled = state.pendingManifest[name]
          if (!intendedEnabled) report.skippedUserDisabled.push(name)
          if (listed !== intendedEnabled) {
            await manager.setBundleEnabled(name, intendedEnabled)
            if (intendedEnabled) {
              report.enabled.push(name)
              if (recorded) report.reconciled.push(name)
            }
          }
          if (intendedEnabled) state.autoEnabledOnce[name] = pin.version
          delete state.pendingManifest[name]
          changed = true
        } else if (state.userDisabled[name] === true) {
          report.skippedUserDisabled.push(name)
          if (listed) await manager.setBundleEnabled(name, false)
        } else if (!state.blocked && listed !== true && (!recorded || listed === false)) {
          await manager.setBundleEnabled(name, true)
          report.enabled.push(name)
          if (recorded) report.reconciled.push(name)
          state.autoEnabledOnce[name] = pin.version
          changed = true
        } else if (!state.blocked && listed && !recorded) {
          state.autoEnabledOnce[name] = pin.version
          changed = true
        }
      } catch (err) {
        fail(name, err)
      }
    }
    if (changed) {
      try { await writeState(profileDir, state) } catch (err) { fail('state', err) }
    }
    try { options.onReport?.(report) } catch {}
    return report.enabled
  })
}
