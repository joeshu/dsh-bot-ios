import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const read = (rel) => readFileSync(new URL(`../../${rel}`, import.meta.url), 'utf8')

const TAB_FILES = [
  'ios/Sources/UI/UnifiedConversationsTabView.swift',
  'ios/Sources/UI/StandaloneViews.swift',
  'ios/Sources/UI/AgentSettingsView.swift',
]

/**
 * Finds any NavigationLink in a List-backed SwiftUI file that directly attaches
 * a custom ButtonStyle (DSPressableButtonStyle) or .simultaneousGesture(TapGesture()),
 * which breaks List cell-selection push navigation on iOS 16–26.
 */
function findBrokenNavigationLinks(src) {
  const lines = src.split('\n')
  const broken = []
  for (let i = 0; i < lines.length; i++) {
    if (!/^\s*NavigationLink\s*\{/.test(lines[i])) continue
    // Track brace balance until NavigationLink's label closure ends
    let depth = 0
    let seenOpen = false
    let endIdx = i
    for (let j = i; j < lines.length; j++) {
      for (const ch of lines[j]) {
        if (ch === '{') { depth++; seenOpen = true }
        else if (ch === '}') { depth-- }
      }
      if (seenOpen && depth === 0) {
        // Check if `} label: {` continues on the same line or next line
        const after = lines[j]
        if (!after.includes('label:')) {
          endIdx = j
          break
        }
      }
    }
    // Inspect immediate modifier lines right after the NavigationLink block
    for (let k = endIdx + 1; k < Math.min(lines.length, endIdx + 6); k++) {
      const trimmed = lines[k].trim()
      if (!trimmed.startsWith('.')) break
      if (trimmed.includes('DSPressableButtonStyle') || trimmed.includes('simultaneousGesture(TapGesture')) {
        broken.push({ line: k + 1, text: trimmed })
      }
    }
  }
  return broken
}

test('TAP-REG-1: No List NavigationLink in any of the 3 root tabs attaches DSPressableButtonStyle or simultaneousGesture(TapGesture)', () => {
  for (const rel of TAB_FILES) {
    const src = read(rel)
    const broken = findBrokenNavigationLinks(src)
    assert.deepEqual(broken, [], `${rel} has NavigationLink(s) with broken custom ButtonStyle or TapGesture: ${JSON.stringify(broken)}`)
  }
})

test('TAP-REG-2: UnifiedConversationsTabView has no nested Button inside botConversationRowLabel and uses race-free onDismiss handoff for BotThreadsSheet', () => {
  const src = read('ios/Sources/UI/UnifiedConversationsTabView.swift')
  const rowLabel = src.slice(src.indexOf('private func botConversationRowLabel('), src.indexOf('private func presentConversationImporter('))
  assert.doesNotMatch(rowLabel, /\bButton\s*\{/, 'botConversationRowLabel must not nest a Button inside the outer NavigationLink/Button')
  assert.match(src, /pendingThreadChat/, 'BotThreadsSheet compact selection must use onDismiss handoff instead of DispatchQueue.main.async race')
  assert.match(src, /\.sheet\(item:\s*\$activeSheet,\s*onDismiss:/, 'activeSheet must wire onDismiss for pendingThreadChat')
})

test('TAP-REG-3: StandaloneViews multi-card Workbench sections use iOS 16.4-compatible navigationDestination(isPresented:) instead of iOS 17-only navigationDestination(item:)', () => {
  const src = read('ios/Sources/UI/StandaloneViews.swift')
  assert.doesNotMatch(src, /\.navigationDestination\(item:/, 'StandaloneViews must stay compatible with iOS 16.4 deploymentTarget')
  assert.match(src, /\.navigationDestination\(\s*isPresented:/, 'StandaloneViews must wire iOS 16.4-compatible navigationDestination(isPresented:) for multi-card Workbench buttons')
  assert.match(src, /private enum WorkbenchCardRoute/, 'StandaloneViews must define programmatic WorkbenchCardRoute for multi-card List rows')
})
