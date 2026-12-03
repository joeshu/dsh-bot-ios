import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import test from 'node:test'

const repo = new URL('../../', import.meta.url)
const file = (path) => new URL(path, repo)
const read = (path) => readFileSync(file(path), 'utf8')

test('iOS no longer registers App Intents, Siri phrases or the system shortcut index', () => {
  for (const name of ['AppShortcuts.swift', 'ShortcutIntents.swift']) {
    assert.equal(existsSync(file('ios/Sources/App/' + name)), false)
  }
  const sources = file('ios/Sources/')
  for (const entry of readdirSync(sources, { recursive: true })) {
    if (!entry.endsWith('.swift')) continue
    assert.doesNotMatch(readFileSync(new URL(entry, sources), 'utf8'),
      /import AppIntents|AppShortcutsProvider|DSBotIntentBridge|DSBotShortcuts|ShortcutTargets|shortcut-targets\.json/,
      entry)
  }
  assert.doesNotMatch(read('ios/project.yml'), /com\.apple\.security\.application-groups|group\.io\.github\.dsbot\.shared/)
  assert.doesNotMatch(read('ios/Resources/Info.plist'), /NSSiriUsageDescription|IntentsSupported/)
})

test('standard tab and pulse routes, plus app-internal slash commands, still exist', () => {
  const tabs = read('ios/Sources/UI/StandaloneViews.swift')
  for (const view of ['UnifiedConversationsTabView', 'ToolsHubTabView', 'SettingsAndExploreTabView', 'GlobalBotPulseBar']) {
    assert.ok(tabs.includes(view), view)
  }
  assert.match(tabs, /\.sheet\(item: \$pulseOpenTarget\)/)
  assert.match(read('ios/Sources/Runtime/LocalAgentHost.swift'), /func executeSlashCommand\(/)
  assert.doesNotMatch(read('ios/Sources/Runtime/AppSelfCheckExpandedChecks.swift'), /containerURL\(forSecurityApplicationGroupIdentifier/)
})
