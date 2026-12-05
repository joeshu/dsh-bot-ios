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

test('ATTACH-REG-1: NativeDocumentPicker defers presentation, guards isBeingDismissed, handles swipe dismiss, and waits for dismissal before invoking onComplete', () => {
  const ds = readUI('DesignSystem.swift');
  const start = ds.indexOf('public final class NativeDocumentPicker');
  assert.notEqual(start, -1, 'NativeDocumentPicker must exist in DesignSystem.swift');
  const end = ds.indexOf('// MARK: - DesignSystem 3.0', start);
  assert.notEqual(end, -1, 'DesignSystem 3.0 marker must follow NativeDocumentPicker');
  const block = ds.slice(start, end);

  assert.match(block, /UIAdaptivePresentationControllerDelegate/, 'NativeDocumentPicker must conform to UIAdaptivePresentationControllerDelegate');
  assert.match(block, /presentationController\?\.delegate\s*=\s*coordinator/, 'picker.presentationController?.delegate must be wired');
  assert.match(block, /func\s+presentationControllerDidDismiss\(/, 'presentationControllerDidDismiss must clean up activePresenter');
  assert.match(block, /!presented\.isBeingDismissed/, 'topViewController() must skip view controllers currently being dismissed');
  assert.match(block, /DispatchQueue\.main\.async/, 'NativeDocumentPicker must defer presentation/callback onto a clean main-queue turn');
  assert.match(block, /controller\.transitionCoordinator/, 'finish() must await active dismissal transitionCoordinator when present');
  assert.match(block, /controller\.dismiss\(animated:\s*true\)/, 'finish() must explicitly dismiss picker if still presented');
});

test('ATTACH-REG-2: ChatComposerBarView.presentAttachmentPicker clears focus, yields onto a clean @MainActor Task, and preserves session/lock guards', () => {
  const cb = readUI('ChatComposerBarView.swift');
  const start = cb.indexOf('func presentAttachmentPicker()');
  assert.notEqual(start, -1, 'presentAttachmentPicker() must exist');
  const block = cb.slice(start, start + 1800);

  assert.match(block, /composerFocused\s*=\s*false/, 'presentAttachmentPicker() must dismiss keyboard focus before presenting picker');
  assert.match(block, /Task\s*\{\s*@MainActor\s+in/, 'attachment import must run inside an async @MainActor Task after picker dismissal');
  assert.match(block, /await\s+Task\.yield\(\)/, 'attachment import must yield to let UIKit settle post-dismissal hit-testing');
  assert.match(block, /guard\s+!isLocked,\s*composerGeneration\s*==\s*generation,\s*activeSessionId\s*==\s*sessionId/, 'session/generation/lock guards must remain intact');
  assert.doesNotMatch(cb, /\.fileImporter\s*\(/, 'ChatComposerBarView must not introduce .fileImporter(');
});

test('ATTACH-REG-3: IntentRecommendationBar avoids nesting ViewThatFits inside DSGlassContainer (iOS 26 GlassEffectContainer)', () => {
  const st = readUI('SessionToolsDrawerView.swift');
  const start = st.indexOf('public struct IntentRecommendationBar');
  assert.notEqual(start, -1, 'IntentRecommendationBar must exist');
  const end = st.indexOf('public struct SessionToolsDrawerView', start);
  assert.notEqual(end, -1, 'SessionToolsDrawerView must follow IntentRecommendationBar');
  const block = st.slice(start, end);

  assert.doesNotMatch(block, /ViewThatFits\s*\(/, 'IntentRecommendationBar must not nest ViewThatFits inside DSGlassContainer');
  assert.match(block, /ScrollView\(\.horizontal,\s*showsIndicators:\s*false\)/, 'IntentRecommendationBar must use a single horizontal ScrollView');
  assert.match(block, /DSGlassContainer\(/, 'IntentRecommendationBar must preserve DSGlassContainer for Liquid Glass chips');
});
