import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const __dirname = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(__dirname, '..', '..');

test('CI-AUDIO-REG-1: SpeechInputController lazily creates AVAudioEngine only on recording start and makes idle stop() a no-op (prevents AURemoteIO RPC deadlock on headless CI Simulator)', () => {
  const bridge = readFileSync(join(repoRoot, 'ios/Sources/Bridge/DeviceCapabilitiesBridge.swift'), 'utf8');
  const start = bridge.indexOf('public final class SpeechInputController');
  assert.notEqual(start, -1, 'SpeechInputController must exist');
  const block = bridge.slice(start);

  assert.doesNotMatch(block, /private\s+let\s+audioEngine\s*=\s*AVAudioEngine\(\)/, 'SpeechInputController must not eagerly instantiate AVAudioEngine() at ChatView init');
  assert.match(block, /private\s+var\s+audioEngine:\s*AVAudioEngine\?/, 'audioEngine must be optional and instantiated only inside start()');
  assert.match(block, /private\s+lazy\s+var\s+recognizer\s*=/, 'SFSpeechRecognizer must be lazy');
  assert.match(block, /guard\s+wasActive\s+else\s*\{\s*return\s*\}/, 'stop() must return early without touching inputNode or AVAudioSession when idle');
  assert.match(block, /let\s+engine\s*=\s*AVAudioEngine\(\)/, 'start() must allocate AVAudioEngine on demand');
});

test('CI-AUDIO-REG-2: ChatLayoutSnapshotsTests keeps all 8 root pages, 3 variants, and all 4 XCTAssert checks intact while yielding after window teardown', () => {
  const snap = readFileSync(join(repoRoot, 'ios/Tests/DSBotStandaloneTests/ChatLayoutSnapshotsTests.swift'), 'utf8');

  for (const page of ['"conversations"', '"workbench"', '"settings"', '"capabilities"', '"chat-empty"', '"bot-profile"', '"tasks"', '"usage"']) {
    assert.ok(snap.includes(page), `testRootPagesRenderWithNativeNavigation must retain root page ${page}`);
  }
  for (const variant of ['-390-light', '-390-dark-AX5', '-1180-ipad']) {
    assert.ok(snap.includes(variant), `testRootPagesRenderWithNativeNavigation must retain variant ${variant}`);
  }
  assert.match(snap, /XCTAssertTrue\(fit\.width\.isFinite\s*&&\s*fit\.height\.isFinite\)/, 'finite size assertion must remain');
  assert.match(snap, /XCTAssertLessThanOrEqual\(fit\.width,\s*width\s*\+\s*1,\s*name\)/, 'width bound assertion must remain');
  assert.match(snap, /XCTAssertTrue\(controller\.view\.drawHierarchy\(in:\s*controller\.view\.bounds,\s*afterScreenUpdates:\s*true\),\s*name\)/, 'drawHierarchy assertion must remain');
  assert.match(snap, /XCTAssertGreaterThan\(image\.size\.height,\s*44\)/, 'non-empty image height assertion must remain');
  assert.match(snap, /teardownWindow\(\)\s*await\s+Task\.yield\(\)/, 'capture() must settle window teardown before next capture');
});
