import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const __dirname = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(__dirname, '..', '..');

function readUI(name) {
  return readFileSync(join(repoRoot, 'ios/Sources/UI', name), 'utf8');
}

test('BOT-CONV-REG-1: DSBotTeamHubView uses direct destination NavigationLinks instead of nested value-based navigationDestination(for:)', () => {
  const room = readUI('DSBotRoomView.swift');
  const start = room.indexOf('public struct DSBotTeamHubView');
  assert.notEqual(start, -1, 'DSBotTeamHubView must exist');
  const end = room.indexOf('struct TeamRetryRow', start);
  assert.notEqual(end, -1, 'TeamRetryRow must follow DSBotTeamHubView');
  const block = room.slice(start, end);

  assert.doesNotMatch(block, /NavigationLink\(value:/, 'DSBotTeamHubView must not use value-based NavigationLink(value:) inside isPresented-pushed stack');
  assert.doesNotMatch(block, /\.navigationDestination\(for:/, 'DSBotTeamHubView must not register nested .navigationDestination(for:)');
  assert.match(block, /DSBotTeamApprovalsView\(team:\s*team\)/, 'Approvals link must push DSBotTeamApprovalsView directly');
  assert.match(block, /DSBotRoomView\(team:\s*team,\s*roomId:\s*room\.id\)/, 'Room link must push DSBotRoomView directly');
  assert.match(block, /TeamBotRoom\(team:\s*team,\s*botId:\s*bot\.id\)/, 'Team Bot link must push TeamBotRoom directly');
});

test('BOT-CONV-REG-2: UnifiedConversationsTabView guards recordSelection to split view and defers .threadChat sheet handoff onto next main-queue turn', () => {
  const conv = readUI('UnifiedConversationsTabView.swift');
  const recStart = conv.indexOf('private func recordSelection(');
  assert.notEqual(recStart, -1, 'recordSelection must exist');
  const recBlock = conv.slice(recStart, recStart + 260);
  assert.match(recBlock, /guard\s+usesSplitView\s+else\s*\{\s*return\s*\}/, 'recordSelection must be a no-op on iPhone compact navigation');

  const sheetStart = conv.indexOf('.sheet(item: $activeSheet, onDismiss:');
  assert.notEqual(sheetStart, -1, 'activeSheet onDismiss handler must exist');
  const sheetBlock = conv.slice(sheetStart, sheetStart + 320);
  assert.match(sheetBlock, /DispatchQueue\.main\.async\s*\{\s*activeSheet\s*=\s*\.threadChat\(/, 'onDismiss handoff to .threadChat must defer one main-queue turn');
});

test('BOT-CONV-REG-3: ChatComposerBarView TextField has full-width/min-height tap-to-focus hit area and tap fallback', () => {
  const cb = readUI('ChatComposerBarView.swift');
  const tfStart = cb.indexOf('TextField(');
  assert.notEqual(tfStart, -1, 'ChatComposerBarView TextField must exist');
  const tfBlock = cb.slice(tfStart, tfStart + 800);
  assert.match(tfBlock, /\.frame\(maxWidth:\s*\.infinity,\s*minHeight:\s*36,\s*alignment:\s*\.leading\)/, 'Composer TextField must have a full-width 36pt min-height hit area');
  assert.match(tfBlock, /\.contentShape\(Rectangle\(\)\)/, 'Composer TextField must set .contentShape(Rectangle())');
  assert.match(tfBlock, /composerFocused\s*=\s*true/, 'Composer TextField tap fallback must focus composer');
});
