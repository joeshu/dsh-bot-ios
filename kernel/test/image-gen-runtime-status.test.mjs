import test from 'node:test'
import assert from 'node:assert/strict'
import { imageGenRuntimeStatus } from '../runtime/image-gen-runtime-status.mjs'

const ref = (value) => ({ get: () => value })
function entry(raw, effective = raw) {
  return {
    options: { id: 'image-gen', name: 'dsh-image-gen', config: raw },
    fiber: {
      state: 2,
      effectiveConfig: Object.fromEntries(Object.entries(effective).map(([key, value]) => [key, ref(value)])),
      resolveConfig: value => value,
    },
  }
}

test('reads mounted values, and omits keys outside the native config projection', () => {
  const raw = {
    provider: 'openai', googleNative: false, openaiModel: 'fixture',
    openaiAPIKey: 'not returned', openaiBaseURL: 'https://example.test/v1',
    comfyuiWorkflows: [{ name: 'fixture', json: '{}', alternate: 'not returned' }],
  }
  const { state, config, effectiveConfig } = imageGenRuntimeStatus([entry(raw)])
  assert.equal(state, 'active')
  assert.deepEqual(config, {
    provider: 'openai', googleNative: false, openaiModel: 'fixture',
    openaiBaseURL: 'https://example.test/v1', comfyuiWorkflows: [{ name: 'fixture', json: '{}' }],
  })
  assert.deepEqual(effectiveConfig, config)
})

test('same name alone, recovery startup, and unapplied config do not produce false active status', () => {
  const mounted = entry({ openaiModel: 'new' })
  assert.deepEqual(imageGenRuntimeStatus([mounted], { available: false }), { state: 'unavailable' })
  assert.deepEqual(imageGenRuntimeStatus([entry({ openaiModel: 'new' }, { openaiModel: 'previous' })]), { state: 'unavailable' })
  assert.deepEqual(imageGenRuntimeStatus([{ ...mounted, options: { ...mounted.options, id: 'unrelated-entry' } }]), { state: 'unavailable' })
  assert.deepEqual(imageGenRuntimeStatus([entry({ openaiBaseURL: 'https://example.test/v1' })]).config,
    { openaiBaseURL: 'https://example.test/v1' })
})
