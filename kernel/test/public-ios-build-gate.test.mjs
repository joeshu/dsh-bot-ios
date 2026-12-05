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

test('public main builds publish only the verified IPA; build artifacts stay private', () => {
  const publisher = readFileSync(new URL('../../scripts/publish-ios-unsigned-release.py', import.meta.url), 'utf8')
  assert.doesNotMatch(flow, /github\.event\.repository\.private == false/)
  assert.match(flow, /build-security-slice:\n\s+if: github\.event\.repository\.private == true/)
  assert.match(flow, /Upload assembled NodeMobile 24\.22\.3 XCFramework artifact\n\s+if: github\.event\.repository\.private == true/)
  assert.match(flow, /uses: actions\/upload-artifact@v4\n\s+if: github\.event\.repository\.private == true/)
  assert.match(flow, /uses: actions\/upload-artifact@v4\n\s+if: always\(\) && github\.event\.repository\.private == true/)
  assert.match(flow, /Upload private candidate after iOS Simulator succeeds\n\s+if: success\(\) && github\.event\.repository\.private == true/)
  assert.match(flow, /if: github\.event\.repository\.private == true\n\s+with:\n\s+name: dsbot-ish-arm64-source-and-build/)
  assert.match(flow, /Publish verified unsigned IPA prerelease\n\s+if: success\(\) && github\.repository == 'joeshu\/dsh-bot-ios'/)
  assert.match(publisher, /expected = \{ipa_path\.name\}/)
  assert.match(publisher, /uploaded != expected/)
})
