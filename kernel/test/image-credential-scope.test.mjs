import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { isImageGenCredentialRef } from '../runtime/ios-host-package/credentials.mjs'

test('named image keys are bounded and cannot reach generic account names', () => {
  for (const ref of ['OPENAI_COMPAT_API_KEY','DSH_IMAGE_GEN_OPENAI_COMPAT_KEY','DSH_IMAGE_GEN_OPENAI_COMPAT_KEY_WORK']) {
    assert.equal(isImageGenCredentialRef(ref), true)
  }
  for (const ref of ['__proto__','DEEPSEEK_API_KEY','DSH_IMAGE_GEN_OPENAI_COMPAT_KEY_',
    'DSH_IMAGE_GEN_OPENAI_COMPAT_KEY_test','DSH_IMAGE_GEN_OPENAI_COMPAT_KEY_/SECRET',
    'DSH_IMAGE_GEN_OPENAI_COMPAT_KEY_' + 'A'.repeat(65), undefined]) {
    assert.equal(isImageGenCredentialRef(ref), false)
  }
  const host = readFileSync(new URL('../../ios/Sources/Runtime/LocalAgentHost.swift', import.meta.url), 'utf8')
  assert.match(host, /guard isImageRef\(ref\) else \{ return \["value": ""\] \}/)
  assert.match(host, /if value.isEmpty, ref == "DSH_IMAGE_GEN_OPENAI_COMPAT_KEY" \{[\s\S]*?imagegen:OPENAI_COMPAT_API_KEY/)
})
