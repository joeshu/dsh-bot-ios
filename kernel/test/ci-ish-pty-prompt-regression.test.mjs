import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const __dirname = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(__dirname, '..', '..');

test('CI-ISH-PTY-REG-1: NativeRuntimeTests synchronizes multi-line iSH PTY scripts with prompt readiness and isolates stty -echo before sending the script body', () => {
  const src = readFileSync(join(repoRoot, 'ios/Tests/DSBotStandaloneTests/NativeRuntimeTests.swift'), 'utf8');
  assert.match(src, /private\s+static\s+func\s+runISHScriptAfterPrompt\(/, 'runISHScriptAfterPrompt helper must exist');
  assert.match(src, /case\s+waitingInitialPrompt/, 'must wait for initial BusyBox ash prompt');
  assert.match(src, /case\s+waitingPostSttyPrompt\(afterOffset:\s*Int\)/, 'must wait for second prompt after stty -echo');
  assert.match(src, /Data\("stty -echo\\n"\.utf8\)/, 'must send stty -echo alone before script body');
  const callCount = (src.match(/Self\.runISHScriptAfterPrompt\(/g) || []).length;
  assert.ok(callCount >= 4, `expected at least 4 staged script calls to use runISHScriptAfterPrompt, got ${callCount}`);
});

test('CI-ISH-PTY-REG-2: testEmbeddedISHGuestRunsShellOverRealPTYInSimulator retains every security and isolation assertion intact', () => {
  const src = readFileSync(join(repoRoot, 'ios/Tests/DSBotStandaloneTests/NativeRuntimeTests.swift'), 'utf8');
  const requiredTokens = [
    'host-symlink-rejected',
    'message.contains("symbolic link")',
    'DSBOT_ISH_WORKSPACE_SAFE',
    'DSBOT_ISH_ARM64_PTY_OK',
    'DSBOT_PRIVATE_DATA_EXPOSED',
    'DSBOT_SYMLINK_ESCAPE_ALLOWED',
    'DSBOT_ISH_BACKGROUND_PID:',
    'DSBOT_ISH_BACKGROUND_REAPED',
    'rootfsMarkerValue',
    'DSBOT_ISH_NODE_COEXISTS',
    'DSBOT_ISH_BOT_TERMINAL_OK',
    'DSBOT_ISH_WEB_TERMINAL_OK',
    'DSBOT_ISH_CWD_A_/tmp',
    'DSBOT_ISH_CWD_B_/workspace',
  ];
  for (const token of requiredTokens) {
    assert.ok(src.includes(token), `NativeRuntimeTests must preserve security/functional assertion token: ${token}`);
  }
});
