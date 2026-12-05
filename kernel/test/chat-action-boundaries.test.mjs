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
  const cards = section('private func smartActionCardsBar(', 'private func saveAssistantSummaryToMemory(');
  assert.match(cards, /if !liveBot\.isPrivate && lastAssistant\.historyPreview != true && lastAssistant\.content\.count >= 600/);
  assert.match(cards, /if !liveBot\.isPrivate && lastAssistant\.historyPreview != true && lastAssistant\.content\.contains/);
  const memory = section('private func saveAssistantSummaryToMemory(', 'private func saveAssistantContentToWorkspace(');
  assert.ok(memory.indexOf('guard !isLocked, !liveBot.isPrivate') < memory.indexOf('Task {'));
  assert.match(memory, /"botId": botId/);
  const receipt = memory.slice(memory.indexOf('"layer": "delta"'));
  assert.ok(receipt.indexOf('composerGeneration == generation') < receipt.indexOf('actionStatus ='));
});

test('recommendation provisioning refreshes its captured topic and rejects receipts from abandoned composers', () => {
  const install = section('onTapChip: { chip in', 'onDismiss: {');
  assert.match(install, /let sessionId = activeSessionId/);
  assert.match(install, /let generation = composerGeneration/);
  assert.match(install, /provisionSessionToolReceipt\(sessionId: sessionId,/);
  assert.match(install, /refreshProvisionerReadiness\(sessionId: sessionId\)/);
  const receipt = install.slice(install.indexOf('await host.provisionSessionToolReceipt'));
  assert.ok(receipt.indexOf('activeSessionId == sessionId, composerGeneration == generation') < receipt.indexOf('actionStatus = receipt.message'));
  assert.doesNotMatch(receipt, /sessionId: activeSessionId/);
});

test('saving a reply uses the current host workspace and collision-resistant names, reporting IO errors', () => {
  const save = section('private func saveAssistantContentToWorkspace(', 'private var sessionStatisticsView:');
  assert.match(save, /host\.workspace\.appendingPathComponent\("files"/);
  assert.match(save, /UUID\(\)\.uuidString/);
  assert.doesNotMatch(save, /try\?|defaultWorkspace|timeIntervalSince1970/);
  assert.match(save, /catch \{\s*actionStatus = "保存到工作区失败/);
});
