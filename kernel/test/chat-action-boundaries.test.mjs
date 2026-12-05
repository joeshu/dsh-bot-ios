import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const chat = readFileSync(new URL('../../ios/Sources/UI/ChatView.swift', import.meta.url), 'utf8');
function section(start, end) {
  const from = chat.indexOf(start);
  const to = chat.indexOf(end, from + start.length);
  assert.ok(from >= 0 && to > from, `Missing source region: ${start}`);
  return chat.slice(from, to);
}

// SwiftUI wiring checks only: execution of the native UI still requires Xcode.
test('smart action persistence excludes private and truncated history, with a second private guard at dispatch', () => {
  const cards = section('MessageFooterActionBar(', 'private func messageBody(');
  assert.match(cards, /onSaveMemory: host\.smartActionCardsEnabled && !liveBot\.isPrivate && msg\.historyPreview != true/);
  assert.match(cards, /onSaveFile: host\.smartActionCardsEnabled && !liveBot\.isPrivate && msg\.historyPreview != true/);
  const memory = section('private func saveAssistantSummaryToMemory(', 'private func saveAssistantContentToWorkspace(');
  assert.ok(memory.indexOf('guard !isLocked, !liveBot.isPrivate') < memory.indexOf('Task {'));
  assert.match(memory, /"botId": botId/);
  const receipt = memory.slice(memory.indexOf('"layer": "delta"'));
  assert.ok(receipt.indexOf('composerGeneration == generation') < receipt.indexOf('actionStatus ='));
});

test('tool provisioning lives in the drawer and uses its fixed topic scope', () => {
  assert.doesNotMatch(chat, /IntentRecommendationBar\(/);
  const drawer = readFileSync(new URL('../../ios/Sources/UI/SessionToolsDrawerView.swift', import.meta.url), 'utf8');
  const install = drawer.slice(drawer.indexOf('@MainActor private func mutatePackage'));
  assert.match(install, /provisionSessionToolReceipt\(sessionId: sessionId,/);
  assert.match(install, /refreshProvisionerReadiness\(sessionId: sessionId\)/);
  assert.doesNotMatch(install, /sessionId: activeSessionId/);
});

test('saving a reply uses the current host workspace and collision-resistant names, reporting IO errors', () => {
  const save = section('private func saveAssistantContentToWorkspace(', 'private var sessionStatisticsView:');
  assert.match(save, /host\.workspace\.appendingPathComponent\("files"/);
  assert.match(save, /UUID\(\)\.uuidString/);
  assert.doesNotMatch(save, /try\?|defaultWorkspace|timeIntervalSince1970/);
  assert.match(save, /catch \{\s*actionStatus = "保存到工作区失败/);
});
