import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdir, mkdtemp, readFile, rm, symlink, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { PINS, pinFor, validatePinCatalog, validatePinnedPackage } from '../runtime/ios-host-package/pins.mjs'
import { builtinsRecord, enableBuiltins, readBuiltinsState, setBuiltinUserDisabled } from '../runtime/ios-host-package/builtins.mjs'
import { addSettingsNote, CANVAS_CONTEXT, IMAGE_CONTEXT, dropClosedCanvas, installImageGenNotes, SETTINGS_CONTEXT } from '../runtime/ios-host-package/image-gen-notes.mjs'

async function fixture(run) {
  const directory = await mkdtemp(join(tmpdir(), 'dsbot-lifecycle-'))
  try { await run(directory) } finally { await rm(directory, { recursive: true, force: true }) }
}

test('pin catalog is immutable; exact aliases resolve and unsafe origin refs are refused', () => {
  assert.equal(Object.isFrozen(PINS['ds-bot']), true)
  assert.equal(pinFor('constructor'), undefined)
  assert.equal(pinFor('https://www.github.com/fei2411/DS-BOT.git/releases/tag/v0.3.8').spec, 'ds-bot@0.3.8')
  for (const spec of [
    'https://github.com/Fei2411/ds-bot', 'Fei2411/DS-Bot#main',
    'https://github.com/Fei2411/DS-Bot/tree/v0.3.7', '/profiles/ds-bot-0.3.8.tgz',
  ]) assert.equal(pinFor(spec)?.refused, true, spec)
})

test('only pinned builtins are managed; explicit disable overrides a stale manifest', async () => {
  await fixture(async (directory) => {
    const operations = []
    const manager = { setBundleEnabled: async (...args) => { operations.push(args) } }
    const currentBundles = ['third-party', 'ds-bot']
    await writeFile(builtinsRecord(directory), JSON.stringify({
      autoEnabledOnce: { 'ds-bot': '0.3.8', 'third-party': '1.0.0' },
      userDisabled: { 'ds-bot': true, 'third-party': false },
    }))
    assert.deepEqual(await enableBuiltins(manager, directory, { currentBundles }), ['dsh-image-gen'])
    assert.deepEqual(operations, [['dsh-image-gen', true], ['ds-bot', false]])
    assert.deepEqual(readBuiltinsState(directory).userDisabled, { 'ds-bot': true })
    await assert.rejects(async () => setBuiltinUserDisabled(directory, 'third-party', false), TypeError)
  })
})

test('first-boot and explicit toggles serialize without losing a preference', async () => {
  await fixture(async (directory) => {
    const manager = { setBundleEnabled: async () => {} }
    const one = enableBuiltins(manager, directory)
    const two = setBuiltinUserDisabled(directory, 'dsh-image-gen', true)
    await Promise.all([one, two])
    assert.deepEqual(readBuiltinsState(directory).userDisabled, { 'dsh-image-gen': true })
    assert.deepEqual(await enableBuiltins(manager, directory), [])
  })
})

test('oversized state is quarantined without re-enabling either builtin, including on reboot', async () => {
  await fixture(async (directory) => {
    const file = builtinsRecord(directory)
    const oversized = 'x'.repeat(20_000)
    const warnings = []
    let calls = 0
    const manager = { setBundleEnabled: async () => { calls++ } }
    await writeFile(file, oversized)
    assert.deepEqual(await enableBuiltins(manager, directory, { currentBundles: [], warn: (warning) => warnings.push(warning) }), [])
    assert.equal(warnings.length, 1)
    assert.equal(await readFile(`${file}.quarantine`, 'utf8'), oversized)
    await setBuiltinUserDisabled(directory, 'ds-bot', false)
    assert.deepEqual(await enableBuiltins(manager, directory, { currentBundles: [] }), [])
    assert.equal(calls, 0)
  })
})

test('state symlink is not read, and its target is never rewritten by quarantine or explicit toggle', async () => {
  await fixture(async (directory) => {
    const unrelated = join(directory, 'unrelated')
    await writeFile(unrelated, '{"outside":true}')
    await symlink(unrelated, builtinsRecord(directory))
    assert.ok(readBuiltinsState(directory).rawError)
    const manager = { setBundleEnabled: async () => assert.fail('No automatic state changes') }
    assert.deepEqual(await enableBuiltins(manager, directory), [])
    await setBuiltinUserDisabled(directory, 'ds-bot', true)
    assert.equal(await readFile(unrelated, 'utf8'), '{"outside":true}')
  })
})

test('image context pruning is selective and settings never imply arbitrary attachments or fallback', async () => {
  const openCanvas = { name: CANVAS_CONTEXT, text: 'Image-gen workbench canvas: connected (512x512).' }
  const closedCanvas = { name: 'dsh-image-gen:canvas', text: 'Image-gen workbench canvas: not connected. Open the web workbench.' }
  const unrelated = { name: 'current-ticket', text: 'Image-gen workbench canvas: closed.' }
  const report = { contexts: [closedCanvas, unrelated, openCanvas] }
  addSettingsNote(dropClosedCanvas(report))
  assert.deepEqual(report.contexts, [unrelated, openCanvas])
  report.contexts.push({ name: 'dsh-image-gen:image-defaults', text: 'Default provider: custom' })
  let callback
  installImageGenNotes({
    on(event, handler) {
      assert.equal(event, 'system-prompt/assemble')
      callback = handler
    },
  })
  assert.equal(await callback(report, async () => report), report)
  await callback(report, async () => undefined)
  const notes = report.contexts.filter((entry) => entry.name === SETTINGS_CONTEXT)
  assert.equal(notes.length, 1)
  assert.equal(notes[0].interpolate, false)
  assert.match(notes[0].text, /只用指定提供方.*不擅自回退/)
  assert.match(notes[0].text, /不要把本地路径或外部链接当作附件/)
  report.contexts = report.contexts.filter((entry) => entry.name !== IMAGE_CONTEXT)
  assert.equal(addSettingsNote(report).contexts.some((entry) => entry.name === SETTINGS_CONTEXT), false)
})

test('request normalization never treats nonexact package metadata as a validated pin', () => {
  assert.equal(pinFor('ds-bot@latest').spec, 'ds-bot@0.3.8')
  assert.equal(validatePinnedPackage('ds-bot', '0.3.8').refused, undefined)
  for (const version of ['latest', 'v0.3.8', '0.3.8 ', '^0.3.8', '', undefined, null, 0.38, ['0.3.8']]) {
    assert.equal(validatePinnedPackage('ds-bot', version)?.refused, true, String(version))
  }
  assert.equal(validatePinnedPackage('independent-bundle', '1.0.0'), undefined)
})

test('local-plugin RPC validates staged built-in metadata before attempting dependency resolution', async (t) => {
  let createIOSPluginManager
  try {
    ({ createIOSPluginManager } = await import('../runtime/ios-plugin-manager.mjs'))
  } catch (error) {
    if (error.code !== 'ERR_MODULE_NOT_FOUND') throw error
    return t.skip('requires staged kernel runtime dependencies')
  }
  await fixture(async (directory) => {
    const workspace = join(directory, 'workspace')
    const profileDir = join(directory, 'profile')
    const origin = join(workspace, 'plugin-imports', 'example-bundle')
    const routes = new Map()
    const progress = []
    const rpc = { handle: (method, handler) => routes.set(method, handler), notify: (_method, report) => progress.push(report.stage) }
    await mkdir(origin, { recursive: true })
    await mkdir(profileDir)
    await writeFile(join(origin, 'package.json'), JSON.stringify({ name: 'ds-bot', version: ['0.3.8'] }))
    createIOSPluginManager({
      rpc, workspace, profileDir, installAnchor: join(directory, 'package.json'),
      runtime: { activeAgents: new Map(), activeTurns: new Map() },
      drainAgents: async () => {},
    })
    await assert.rejects(routes.get('plugins.install.local')({ path: origin }), /DS Bot.*0\.3\.8/)
    assert.equal(progress.includes('deps'), false)
  })
})

test('failed explicit toggle keeps its intent on disk and recovers against a stale manifest after restart', async () => {
  await fixture(async (directory) => {
    const manifestPath = join(directory, 'manifest.json')
    const startingBundles = ['dsh-image-gen', 'ds-bot']
    await writeFile(manifestPath, JSON.stringify(startingBundles))
    const readBundles = async () => JSON.parse(await readFile(manifestPath, 'utf8'))
    await assert.rejects(setBuiltinUserDisabled(directory, 'ds-bot', true, async () => {
      const record = JSON.parse(await readFile(builtinsRecord(directory), 'utf8'))
      assert.deepEqual(record.pendingManifest, { 'ds-bot': false })
      throw new Error('manifest writer interrupted')
    }), /manifest writer interrupted/)
    assert.deepEqual(await readBundles(), startingBundles)

    const operations = []
    const manager = { setBundleEnabled: async (name, enabled) => {
      operations.push([name, enabled])
      const current = new Set(await readBundles())
      if (enabled) current.add(name)
      else current.delete(name)
      await writeFile(manifestPath, JSON.stringify([...current]))
    } }
    await enableBuiltins(manager, directory, { currentBundles: await readBundles() })
    assert.deepEqual(await readBundles(), ['dsh-image-gen'])
    assert.deepEqual(operations, [['ds-bot', false]])
    assert.equal(readBuiltinsState(directory).userDisabled['ds-bot'], true)
    assert.equal(JSON.parse(await readFile(builtinsRecord(directory), 'utf8')).pendingManifest, undefined)
    await enableBuiltins(manager, directory, { currentBundles: await readBundles() })
    assert.deepEqual(operations, [['ds-bot', false]])
  })
})

test('quarantine recovers only a durably recorded explicit enable, not other automatic enables', async () => {
  await fixture(async (directory) => {
    await writeFile(builtinsRecord(directory), '{')
    await assert.rejects(setBuiltinUserDisabled(directory, 'ds-bot', false, async () => { throw new Error('interrupted') }))
    const operations = []
    const manager = { setBundleEnabled: async (...args) => operations.push(args) }
    assert.deepEqual(await enableBuiltins(manager, directory, { currentBundles: [] }), ['ds-bot'])
    assert.deepEqual(operations, [['ds-bot', true]])
  })
})

test('pin catalog validates an exact schema and unique repositories before exposing any entries', () => {
  const one = { version: '1.2.3', repository: 'acme/One', builtin: true }
  assert.equal(validatePinCatalog({ one }).one.version, '1.2.3')
  assert.throws(() => validatePinCatalog({ one, two: { ...one, repository: 'ACME/ONE' } }), /Duplicate/)
  for (const bad of [
    {}, [], { one: { ...one, builtin: 'true' } }, { one: { ...one, version: 'v1.2.3' } },
    { one: { ...one, version: '1.02.3' } }, { one: { ...one, version: '1.2.3\n' } },
    { one: { ...one, repository: 'https://github.com/acme/One' } },
  ]) assert.throws(() => validatePinCatalog(bad), /catalog/)
})

test('pin request redirects only npm tag/range forms and accepts only unambiguous pinned GitHub releases', () => {
  for (const request of ['ds-bot@latest', 'ds-bot@^0.3.0', 'ds-bot@>=0.3.0 <0.4.0']) {
    assert.equal(pinFor(request)?.spec, 'ds-bot@0.3.8', request)
  }
  for (const request of [
    'ds-bot@https://example.com/archive.tgz', 'ds-bot@v0.3.7', 'ds-bot@^',
    'https://github.com/Fei2411/DS-Bot/blob/readme#v0.3.8',
    'https://github.com/Fei2411/DS-Bot/tree/v0.3.8#v0.3.7',
    'https://github.com/Fei2411/DS-Bot#%ZZ',
    'https://github.com/Fei2411/DS-Bot/commit/v0.3.8',
  ]) assert.equal(pinFor(request)?.refused, true, request)
})

test('unknown builtin state schemas stay intact and read-only even when the user requests a toggle', async () => {
  await fixture(async (directory) => {
    const record = builtinsRecord(directory)
    const future = '{"schemaVersion":999,"userDisabled":{"ds-bot":true}}'
    await writeFile(record, future)
    let calls = 0
    const manager = { setBundleEnabled: async () => { calls++ } }
    await enableBuiltins(manager, directory, { currentBundles: [] })
    assert.equal(calls, 0)
    assert.equal(readBuiltinsState(directory).recordFormat, 'unsupported')
    assert.equal(readBuiltinsState(directory).automaticSuspended, true)
    await assert.rejects(setBuiltinUserDisabled(directory, 'ds-bot', false), /Unsupported/)
    assert.equal(await readFile(record, 'utf8'), future)
  })
})

test('builtin diagnostics expose only pinned pending changes, and failing observers do not halt boot repair', async () => {
  await fixture(async (directory) => {
    const record = builtinsRecord(directory)
    await writeFile(record, JSON.stringify({
      schemaVersion: 1, autoEnabledOnce: {},
      userDisabled: { 'ds-bot': true, ignored: true },
      pendingManifest: { 'ds-bot': false, ignored: false },
    }))
    const state = readBuiltinsState(directory)
    assert.deepEqual(state.pendingManifest, { 'ds-bot': false })
    assert.equal(state.recordFormat, 'v1')
    assert.equal(state.automaticSuspended, false)
    const operations = []
    await enableBuiltins({
      async setBundleEnabled(name, enabled) {
        if (enabled) throw new Error('pinned install absent')
        operations.push([name, enabled])
      },
    }, directory, {
      currentBundles: ['ds-bot'],
      warn: () => { throw new Error('observer offline') },
      onReport: () => { throw new Error('observer offline') },
    })
    assert.deepEqual(operations, [['ds-bot', false]])
    assert.deepEqual(readBuiltinsState(directory).pendingManifest, {})
  })
})

test('image notes require the exact defaults context and never carry stale or smuggled prompt metadata', async () => {
  const stale = { name: SETTINGS_CONTEXT, text: 'Stale', interpolate: true, legacy: true }
  const unrelated = { name: 'dsh-image-gen:generic-help', text: 'Unrelated image prose.' }
  const blankDefaults = { name: IMAGE_CONTEXT, text: ' ' }
  const assembly = { contexts: [unrelated, blankDefaults, stale] }
  assert.deepEqual(addSettingsNote(assembly).contexts, [unrelated, blankDefaults])
  const liveDefaults = { name: IMAGE_CONTEXT, text: 'Default provider: openai' }
  const frozen = Object.freeze({ contexts: Object.freeze([stale, liveDefaults]) })
  const output = addSettingsNote(frozen)
  assert.equal(frozen.contexts[0], stale)
  assert.equal(output.contexts[0], liveDefaults)
  assert.deepEqual(Object.keys(output.contexts[1]).sort(), ['interpolate', 'name', 'text'])
  assert.equal(addSettingsNote(output).contexts, output.contexts)
})

test('image hook registration is idempotent, disposable across context restart, and does not skip the next handler', async () => {
  const callbacks = new Set()
  const ctx = { on(_name, handler) { callbacks.add(handler); return () => callbacks.delete(handler) } }
  const close = installImageGenNotes(ctx)
  assert.equal(installImageGenNotes(ctx), close)
  assert.equal(callbacks.size, 1)
  let passed = 0
  const original = { contexts: [{ name: IMAGE_CONTEXT, text: 'Default provider: openai' }] }
  const [first] = callbacks
  await first(original, async () => { passed++; return original })
  assert.equal(original.contexts.at(-1).name, SETTINGS_CONTEXT)
  assert.equal(passed, 1)
  close()
  close()
  assert.equal(callbacks.size, 0)
  const secondClose = installImageGenNotes(ctx)
  assert.notEqual(secondClose, close)
  secondClose()
  const untouched = { contexts: [{ name: IMAGE_CONTEXT, text: 'Default provider: openai' }] }
  await first(untouched, async () => untouched)
  assert.equal(untouched.contexts.length, 1)
})
