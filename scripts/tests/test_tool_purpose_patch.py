"""Exercise the staged schema through the pinned tools' actual validators."""
import importlib.util
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / 'kernel' / 'runtime'
SOURCE = RUNTIME / 'node_modules/@deepseek-ai/dsh-tool-fs/lib/index.js'
spec = importlib.util.spec_from_file_location('purpose_staging', ROOT / 'scripts/prepare-dsh-runtime.py')
staging = importlib.util.module_from_spec(spec)
spec.loader.exec_module(staging)


class ToolPurposePatchTests(unittest.TestCase):
    def test_dependency_drift_fails_explicitly(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / 'index.js'
            target.write_text('// incompatible dependency')
            with self.assertRaises(SystemExit):
                staging.add_file_tool_purpose(target)

    @unittest.skipUnless(SOURCE.exists() and shutil.which('node'), 'Requires locked runtime dependencies and Node')
    def test_original_validators_and_execution_paths_accept_optional_purpose(self):
        with tempfile.TemporaryDirectory(prefix='.purpose-check-', dir=RUNTIME) as directory:
            target = Path(directory) / 'tool-fs.mjs'
            target.write_bytes(SOURCE.read_bytes())
            staging.add_file_tool_purpose(target)
            first = target.read_bytes()
            staging.add_file_tool_purpose(target)
            self.assertEqual(first, target.read_bytes())
            script = r'''
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
const fsTools = await import(pathToFileURL(process.argv.at(-1)));
const definitions = new Map();
let entered = 0;
const ctx = {
  systemPrompt: { section() {}, getSectionOrder() { return 1 } },
  tools: { register(def) { definitions.set(def.name, def) } },
  fs: { resolve() { entered++; throw new Error('filesystem body reached') } },
  get() { return undefined },
};
fsTools.apply(ctx, { read: true, write: true, edit: true, applyPatch: true,
  readImage: false, readLimit: 2000, readMaxLineLength: 2000,
  readMaxBytes: 51200, readStreamMinSize: 10485760 });
const args = {
  read: {file_path:'a.py'}, write: {file_path:'a.py',content:'new'},
  edit: {file_path:'a.py',old_string:'old',new_string:'new'},
  apply_patch: {input:'*** Begin Patch\n*** Add File: a.py\n+new\n*** End Patch'},
};
for (const [name, tool] of definitions) {
  assert.equal(tool.parameters.properties.purpose.type, 'string');
  assert.ok(!tool.parameters.required.includes('purpose'));
  const exec = {signal:new AbortController().signal};
  await assert.rejects(tool.execute({...args[name],purpose:123}, exec), /purpose/);
  const requiredKey = name === 'apply_patch' ? 'input' : 'file_path';
  await assert.rejects(tool.execute({...args[name], [requiredKey]:123}, exec), new RegExp(requiredKey));
  const before = entered;
  await assert.rejects(tool.execute({...args[name],purpose:'检查本步目标'}, exec));
  assert.ok(entered > before, `${name} must pass validation and enter filesystem resolution`);
  const legacyBefore = entered;
  await assert.rejects(tool.execute(args[name], exec));
  assert.ok(entered > legacyBefore, `${name} must also accept legacy arguments without purpose`);
}
assert.equal(definitions.size, 4);
'''
            result = subprocess.run(['node', '--input-type=module', '-', str(target)],
                           input=script, text=True, cwd=ROOT,
                           capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
