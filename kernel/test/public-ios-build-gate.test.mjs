import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const flow = readFileSync(new URL('../../.github/workflows/ios-ipa-build.yml', import.meta.url), 'utf8')

test('only the intended public main branch stages native build verification', () => {
  assert.match(flow, /kernel-tests:\n\s+if: github\.repository == 'joeshu\/dsh-bot-ios' && github\.ref == 'refs\/heads\/main'/)
  assert.match(flow, /candidate:\n\s+needs: \[kernel-tests, build-security-slice\]\n\s+if: always\(\) && github\.repository == 'joeshu\/dsh-bot-ios' && github\.ref == 'refs\/heads\/main'/)
  assert.match(flow, /Test the native runtime on iOS Simulator/)
  assert.match(flow, /permissions:\n\s+contents: read/)
})

test('successful public CI cannot upload staged IPA, compiled libraries or the guest filesystem', () => {
  const pub = flow.split('- name: Upload public verification (no binaries)')[1].split('  verify-native-python-route-c:')[0]
  assert.match(pub, /success\(\) && github\.event\.repository\.private == false/)
  assert.match(pub, /candidate-verification\.json/)
  assert.match(pub, /rootfs\/base-packages\.json/)
  assert.doesNotMatch(pub, /\.ipa\b|\*|rootfs\.zip|\/libraries\//)
  assert.match(flow, /Upload private candidate after iOS Simulator succeeds\n\s+if: success\(\) && github\.event\.repository\.private == true/)
  assert.match(flow, /if: github\.event\.repository\.private == true\n\s+with:\n\s+name: dsbot-ish-arm64-source-and-build/)
})
