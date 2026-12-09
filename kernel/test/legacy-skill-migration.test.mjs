import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, mkdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { migrateLegacySkills } from '../runtime/legacy-skill-migration.mjs'

function fixture(t) {
  const workspace = mkdtempSync(join(tmpdir(), 'dsbot-skill-migration-'))
  t.after(() => rmSync(workspace, { recursive: true, force: true }))
  const files = join(workspace, 'files')
  const legacy = join(workspace, 'skills')
  mkdirSync(files)
  mkdirSync(legacy)
  const errors = []
  const run = () => migrateLegacySkills({ workspace, files, sources: [{ id: 'user', directory: legacy }], onError: message => errors.push(message) })
  return { workspace, files, legacy, errors, run }
}

test('migrates complete skills once without restoring deletions or overwriting edits', t => {
  const { files, legacy, run } = fixture(t)
  const bundle = join(legacy, 'weather')
  mkdirSync(join(bundle, 'references'), { recursive: true })
  writeFileSync(join(bundle, 'SKILL.md'), 'original')
  writeFileSync(join(bundle, 'references', 'guide.md'), 'reference')
  writeFileSync(join(legacy, 'flat.md'), 'flat')
  assert.equal(run(), 2)
  const target = join(files, 'skills', 'weather')
  assert.equal(readFileSync(join(target, 'references', 'guide.md'), 'utf8'), 'reference')
  assert.equal(readFileSync(join(files, 'skills', 'flat', 'SKILL.md'), 'utf8'), 'flat')
  writeFileSync(join(target, 'SKILL.md'), 'user edit')
  writeFileSync(join(bundle, 'SKILL.md'), 'later legacy edit')
  rmSync(join(files, 'skills', 'flat'), { recursive: true })
  assert.equal(run(), 0)
  assert.equal(readFileSync(join(target, 'SKILL.md'), 'utf8'), 'user edit')
  assert.throws(() => readFileSync(join(files, 'skills', 'flat', 'SKILL.md')), { code: 'ENOENT' })
})

test('retains existing destinations and isolates failed entries for later retry', t => {
  const { files, legacy, errors, run } = fixture(t)
  mkdirSync(join(files, 'skills', 'existing'), { recursive: true })
  writeFileSync(join(files, 'skills', 'existing', 'SKILL.md'), 'local')
  writeFileSync(join(legacy, 'existing.md'), 'old')
  mkdirSync(join(legacy, 'broken'))
  writeFileSync(join(legacy, 'broken', 'SKILL.md'), 'instructions')
  symlinkSync('/tmp', join(legacy, 'broken', 'external'))
  writeFileSync(join(legacy, 'good.md'), 'good')
  assert.equal(run(), 1)
  assert.equal(errors.length, 1)
  assert.equal(readFileSync(join(files, 'skills', 'existing', 'SKILL.md'), 'utf8'), 'local')
  rmSync(join(legacy, 'broken', 'external'))
  assert.equal(run(), 1)
  assert.equal(readFileSync(join(files, 'skills', 'broken', 'SKILL.md'), 'utf8'), 'instructions')
})

test('an unreadable migration receipt does not recreate removed skills', t => {
  const { workspace, files, legacy, errors, run } = fixture(t)
  writeFileSync(join(legacy, 'removed.md'), 'old')
  writeFileSync(join(workspace, '.skill-migration-v2.json'), 'broken json')
  assert.equal(run(), 0)
  assert.equal(errors.length, 1)
  assert.throws(() => readFileSync(join(files, 'skills', 'removed', 'SKILL.md')), { code: 'ENOENT' })
})

test('rejects a skill destination symlink', t => {
  const { files, legacy, errors, run } = fixture(t)
  writeFileSync(join(legacy, 'old.md'), 'old')
  symlinkSync(tmpdir(), join(files, 'skills'))
  assert.equal(run(), 0)
  assert.equal(errors.length, 1)
})

test('the upstream catalog sees all valid migrated skills and retains invocation policy', async t => {
  const { files, legacy, run } = fixture(t)
  for (let i = 0; i < 25; i++) {
    const name = `skill-${String(i).padStart(2, '0')}`
    writeFileSync(join(legacy, `${name}.md`), `---\nname: ${name}\ndescription: A skill\n${i === 24 ? 'disable-model-invocation: true\n' : ''}---\n\nInstructions`)
  }
  assert.equal(run(), 25)
  const { FileSystemSkillProvider } = await import('../runtime/node_modules/@deepseek-ai/dsh-skill-filesystem/lib/index.js')
  const controller = new AbortController()
  const provider = new FileSystemSkillProvider({ logger: { warn() {} }, get() { return undefined } }, { signal: controller.signal, invalidate() {} }, {
    dshHome: files, agentsHome: files, watch: false,
  })
  try {
    const result = await provider.list({})
    const candidates = Array.isArray(result) ? result : result.candidates
    assert.ok(candidates.some(candidate => candidate.name === 'skill-24'))
    assert.ok(new Set(candidates.map(candidate => candidate.name)).size >= 25)
    const hidden = candidates.find(candidate => candidate.name === 'skill-24')
    assert.equal(hidden.invocation?.modelInvocable, false)
  } finally {
    await provider.dispose()
  }
})

test('a fresh process finishes migration after SIGKILL at the final rename', async () => {
  const { spawnSync } = await import('node:child_process')
  const { mkdtempSync, mkdirSync, existsSync, writeFileSync, readFileSync, rmSync } = await import('node:fs')
  const { join } = await import('node:path')
  const { tmpdir } = await import('node:os')
  const moduleURL = new URL('../runtime/legacy-skill-migration.mjs', import.meta.url).href
  const code = `
    import fs from 'node:fs'
    import { syncBuiltinESMExports } from 'node:module'
    import { join } from 'node:path'
    const [root, phase] = process.argv.slice(1)
    const files = join(root, 'files')
    const destination = join(files, 'skills/sample')
    const rename = fs.renameSync
    fs.renameSync = (from, to) => {
      if (to === destination && phase === 'before') process.kill(process.pid, 'SIGKILL')
      rename(from, to)
      if (to === destination && phase === 'after') process.kill(process.pid, 'SIGKILL')
    }
    syncBuiltinESMExports()
    const { migrateLegacySkills } = await import(${JSON.stringify(moduleURL)})
    migrateLegacySkills({ workspace: root, files, sources: [{ id: 'legacy', directory: join(root, 'legacy') }] })
  `
  for (const point of ['before', 'after']) {
    const root = mkdtempSync(join(tmpdir(), 'dsbot-skill-crash-'))
    try {
      mkdirSync(join(root, 'legacy'))
      writeFileSync(join(root, 'legacy/sample.md'), '# Sample')
      const run = phase => spawnSync(process.execPath, ['--input-type=module', '-e', code, root, phase], { encoding: 'utf8', timeout: 5000 })
      const killed = run(point)
      assert.equal(killed.signal, 'SIGKILL', killed.stderr)
      assert.equal(existsSync(join(root, 'files/skills/sample/SKILL.md')), point === 'after')
      const restarted = run('restart')
      assert.equal(restarted.status, 0, restarted.stderr)
      assert.equal(readFileSync(join(root, 'files/skills/sample/SKILL.md'), 'utf8'), '# Sample')
      assert.equal(JSON.parse(readFileSync(join(root, '.skill-migration-v2.json'), 'utf8'))['["legacy","sample.md"]'], true)
    } finally { rmSync(root, { recursive: true, force: true }) }
  }
})
