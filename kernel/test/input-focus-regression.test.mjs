import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const __dirname = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(__dirname, '..', '..');
const uiDir = join(repoRoot, 'ios/Sources/UI');

function readUI(name) {
  return readFileSync(join(uiDir, name), 'utf8');
}

test('INPUT-FOCUS-REG-1: ChatComposerBarView TextField does not attach .onTapGesture or .contentShape interception and keeps native full-width 36pt frame', () => {
  const cb = readUI('ChatComposerBarView.swift');
  const tfStart = cb.indexOf('TextField(');
  assert.notEqual(tfStart, -1, 'ChatComposerBarView TextField must exist');
  const hstackStart = cb.indexOf('HStack(spacing: 2)', tfStart);
  assert.notEqual(hstackStart, -1, 'Composer action HStack must follow TextField');
  const tfBlock = cb.slice(tfStart, hstackStart);

  assert.match(tfBlock, /\.focused\(\$composerFocused\)/, 'TextField must bind $composerFocused');
  assert.match(tfBlock, /\.frame\(maxWidth:\s*\.infinity,\s*minHeight:\s*36,\s*alignment:\s*\.leading\)/, 'TextField must keep native 36pt min-height full-width frame');
  assert.doesNotMatch(tfBlock, /\.onTapGesture\b/, 'TextField must NOT attach .onTapGesture directly (intercepts native UITextView tap/first-responder on iOS)');
  assert.doesNotMatch(tfBlock, /\.contentShape\(Rectangle\(\)\)/, 'TextField must NOT override native UITextView hit-testing with .contentShape(Rectangle())');
  assert.doesNotMatch(tfBlock, /\.disabled\(/, 'TextField itself must NOT be disabled');
});

test('INPUT-FOCUS-REG-2: composerFocused = false is restricted to explicit attachment and full command sheet actions (zero focus-bounce loop)', () => {
  const falseSites = [];
  for (const name of readdirSync(uiDir).sort()) {
    if (!name.endsWith('.swift')) continue;
    const lines = readUI(name).split('\n');
    lines.forEach((line, idx) => {
      if (/composerFocused\s*=\s*false/.test(line)) {
        falseSites.push(`${name}:${idx + 1}`);
      }
    });
  }
  assert.equal(falseSites.length, 2, `Expected exactly 2 explicit composer focus dismissal sites, found: ${falseSites.join(', ')}`);
  assert.ok(falseSites[0].startsWith('ChatComposerBarView.swift:'), `Unexpected composerFocused = false location: ${falseSites[0]}`);
  const chat = readUI('ChatView.swift');
  const explicit = chat.slice(chat.indexOf('onExpandFullSheet: {'), chat.indexOf('onExpandFullSheet: {') + 250);
  assert.match(explicit, /composerFocused = false[\s\S]*?activeSheet = \.commands/);
});

test('INPUT-FOCUS-REG-3: ChatView.onChange(of: composerFocused) does not synchronously block or reset focus', () => {
  const chat = readUI('ChatView.swift');
  const start = chat.indexOf('.onChange(of: composerFocused)');
  assert.notEqual(start, -1, 'ChatView must observe composerFocused');
  const end = chat.indexOf('.onChange(of: measuredApprovalDockHeight)', start);
  assert.notEqual(end, -1, 'measuredApprovalDockHeight observer must follow');
  const block = chat.slice(start, end);

  assert.doesNotMatch(block, /composerFocused\s*=\s*false/, 'onChange(of: composerFocused) must never reset composerFocused to false');
  assert.match(block, /Task\s*\{\s*@MainActor\s+in/, 'onChange(of: composerFocused) must defer tail-scroll asynchronously on @MainActor');
});
