import { isDeepStrictEqual } from 'node:util'

// dsh-image-gen's pinned Cordis entry. Inspect the mounted fiber, not the
// staged JSON file (which can get rolled back or await a restart).
const strings = new Set([
  'provider', 'googleModel', 'openaiModel', 'openaiCompatModel', 'seedreamModel',
  'dashscopeModel', 'xaiModel', 'zhipuModel', 'comfyuiActiveWorkflow',
  'comfyuiWorkflowJson', 'comfyuiWorkflowName',
])
const endpoints = new Set([
  'googleEndpoint', 'openaiBaseURL', 'openaiCompatBaseURL', 'seedreamBaseURL',
  'dashscopeEndpoint', 'xaiBaseURL', 'zhipuBaseURL', 'comfyuiBaseURL',
])
const selected = new Set([...strings, ...endpoints, 'googleNative', 'comfyuiTimeoutMs', 'comfyuiWorkflows'])

function valueOf(value) {
  return value != null && typeof value.get === 'function' ? value.get() : value
}
function endpoint(value) {
  if (value === '') return true
  try {
    const url = new URL(value)
    return ['http:', 'https:'].includes(url.protocol) && !url.username && !url.password && !url.search && !url.hash
  } catch {
    return false
  }
}

function configProjection(source, keys = selected) {
  const output = {}
  for (const key of keys) {
    const value = valueOf(source?.[key])
    if (strings.has(key) && typeof value === 'string' && value.length <= 32768) output[key] = value
    if (endpoints.has(key) && typeof value === 'string' && value.length <= 4096 && endpoint(value)) output[key] = value
    if (key === 'googleNative' && typeof value === 'boolean') output[key] = value
    if (key === 'comfyuiTimeoutMs' && Number.isSafeInteger(value)) output[key] = value
    if (key === 'comfyuiWorkflows' && Array.isArray(value)) {
      output[key] = value.slice(0, 256).map((row) => {
        const clean = {}
        for (const field of ['name', 'json', 'presetPrompt']) {
          const item = valueOf(row?.[field])
          if (typeof item === 'string' && item.length <= 32768) clean[field] = item
        }
        return clean
      })
    }
  }
  return output
}

export function imageGenRuntimeStatus(entries, { available = true } = {}) {
  const offline = { state: 'unavailable' }
  if (!available) return offline
  try {
    const image = Array.from(entries ?? []).find((entry) =>
      entry.options?.id === 'image-gen' && entry.options?.name === 'dsh-image-gen' &&
      entry.options?.disabled !== true && entry.fiber?.state === 2)
    if (!image?.fiber?.effectiveConfig || typeof image.fiber.resolveConfig !== 'function') return offline
    const raw = image.options.config ?? {}
    const effectiveConfig = configProjection(image.fiber.effectiveConfig)
    // The Loader can retain an invalid raw volatile update while keeping the
    // previous live values. Confirm the live projection before calling it applied.
    const expected = configProjection(image.fiber.resolveConfig(raw))
    if (!isDeepStrictEqual(expected, effectiveConfig)) return offline
    const config = configProjection(raw)
    if (Buffer.byteLength(JSON.stringify({ config, effectiveConfig }), 'utf8') > 96 * 1024) return offline
    return { state: 'active', config, effectiveConfig }
  } catch {
    return offline
  }
}
