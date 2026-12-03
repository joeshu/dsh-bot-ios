import assert from 'node:assert/strict'
import { createCipheriv, createHash, scryptSync } from 'node:crypto'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import test from 'node:test'
import { BackupRestoreManager, MAX_BACKUP_BYTES } from '../runtime/backup-restore-manager.mjs'

const sha = (text) => createHash('sha256').update(text).digest('hex')
const archive = [{
  title: '普通会话',
  messages: [{ role: 'user', text: '你好🙂', timestamp: 1000 },
    { role: 'assistant', text: '这是一条测试消息。', timestamp: 2000 }],
}]

function usingManager(t) {
  const manager = new BackupRestoreManager()
  t.after(() => manager.close())
  return manager
}

test('encrypted is the fail-closed default; plaintext requires an explicit opt-in', (t) => {
  const manager = usingManager(t)
  for (const passphrase of [undefined, '', ' \u3000 ', '甲'.repeat(342)]) {
    assert.throws(() => manager.createBackup({ passphrase }), /encryption passphrase/)
  }
  assert.throws(() => manager.createBackup({ encrypted: 'false' }), /Invalid backup format/)
  assert.throws(() => manager.createBackup({ encrypted: false, passphrase: 'test' }), /cannot include a passphrase/)
  const result = manager.createBackup({ encrypted: false, sessionArchives: archive })
  assert.equal(result.record.destination, 'files')
  assert.equal(result.record.encrypted, false)
  assert.equal(result.record.verifiedSaved, false)
  assert.equal(manager.inspectAndValidateBackup(result.bundleJSON).data.sessionArchives[0].title, archive[0].title)
})

test('v2 authenticated backup preserves UTF-8 data and exact passphrase without exposing plaintext headers', (t) => {
  const manager = usingManager(t)
  const passphrase = ' 保留前后空格 '
  const first = manager.createBackup({ sessionArchives: archive, passphrase })
  const second = manager.createBackup({ sessionArchives: archive, passphrase })
  const encrypted = JSON.parse(first.bundleJSON)
  assert.notEqual(first.bundleJSON, second.bundleJSON)
  assert.notEqual(encrypted.sha256, first.record.sha256)
  assert.notEqual(JSON.parse(second.bundleJSON).sha256, encrypted.sha256)
  assert.doesNotMatch(first.bundleJSON, /普通会话|你好|保留前后空格|sessionArchives|counts/)
  assert.throws(() => manager.inspectAndValidateBackup(first.bundleJSON, { passphrase: passphrase.trim() }), /could not be authenticated/)
  const inspected = manager.inspectAndValidateBackup(first.bundleJSON, { passphrase })
  assert.deepEqual(inspected.data.sessionArchives, archive)
  assert.equal(inspected.overwritePreview.sessionArchives, 1)
  assert.equal(inspected.sha256, first.record.sha256)
})

test('malformed encryption parameters are rejected before decrypting or exposing diagnostic input', (t) => {
  const manager = usingManager(t)
  const passphrase = 'test passphrase'
  const original = manager.createBackup({ passphrase, sessionArchives: archive }).bundleJSON
  for (const [field, value] of Object.entries({
    algorithm: 'unsupported', kdf: 'unknown',
    saltBase64: 'AA==', ivBase64: 'AA==',
    authTagBase64: Buffer.alloc(15).toString('base64'), ciphertextBase64: '%%%!',
  })) {
    const modified = JSON.parse(original)
    modified.payload[field] = value
    modified.sha256 = sha(JSON.stringify(modified.payload))
    assert.throws(() => manager.inspectAndValidateBackup(JSON.stringify(modified), { passphrase }), /^Error: Invalid backup format\.$/)
  }
  const unsupported = JSON.parse(original)
  unsupported.schemaVersion = '2'
  assert.throws(() => manager.inspectAndValidateBackup(JSON.stringify(unsupported)), /Invalid backup format/)
  assert.throws(() => manager.inspectAndValidateBackup('{"content":"fixture" malformed }'), /^Error: Invalid backup format\.$/)
})

test('the 4 MiB byte cap covers both directions and Base64 expansion', (t) => {
  const manager = usingManager(t)
  const contents = [{ title: 'Fixture', messages: [{ text: '啊'.repeat(MAX_BACKUP_BYTES / 3 + 1) }] }]
  assert.throws(() => manager.createBackup({ encrypted: false, sessionArchives: contents }), /4 MiB/)
  assert.throws(() => manager.inspectAndValidateBackup(' '.repeat(MAX_BACKUP_BYTES + 1)), /4 MiB/)
  const base64Boundary = [{ title: 'Fixture', messages: [{ text: 'x'.repeat(3 * 1024 * 1024) }] }]
  assert.throws(() => manager.createBackup({ passphrase: 'fixture', sessionArchives: base64Boundary }), /4 MiB/)
  assert.deepEqual(manager.listHistory(), [])
})

test('legacy padded and encrypted backups retain original v1 verification; archives are not invented', (t) => {
  const manager = usingManager(t)
  const body = { sessions: [{ sessionId: 'legacy' }], memories: [], settings: {}, knowledgeDocs: [] }
  const plaintext = JSON.stringify(body)
  const envelope = { schemaVersion: 1, encrypted: false, sha256: sha(plaintext), payload: body }
  const inspected = manager.inspectAndValidateBackup(JSON.stringify(envelope, null, 2))
  assert.equal(inspected.schemaVersion, 1)
  assert.equal(inspected.overwritePreview.sessionArchives, 0)
  assert.deepEqual(inspected.data.sessionArchives, [])

  const passphrase = 'legacy test passphrase'
  const salt = Buffer.alloc(16, 5)
  const iv = Buffer.alloc(12, 9)
  const key = scryptSync(passphrase, salt, 32)
  const cipher = createCipheriv('aes-256-gcm', key, iv)
  const ciphertext = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()])
  const payload = { algorithm: 'aes-256-gcm', kdf: 'scrypt', saltBase64: salt.toString('base64'),
    ivBase64: iv.toString('base64'), authTagBase64: cipher.getAuthTag().toString('base64'),
    ciphertextBase64: ciphertext.toString('base64') }
  const legacyEncrypted = JSON.stringify({ ...envelope, encrypted: true, payload }, null, 2)
  assert.deepEqual(manager.inspectAndValidateBackup(legacyEncrypted, { passphrase }).data.sessions, body.sessions)
})

test('picker receipts alone make SQLite history durable, idempotent and distinct from legacy history', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'dsbot-backup-test-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const file = join(dir, 'history.sqlite')
  const oldDB = new DatabaseSync(file)
  oldDB.exec(`
    CREATE TABLE backup_history (id TEXT PRIMARY KEY, filename TEXT NOT NULL, destination TEXT NOT NULL,
      encrypted INTEGER NOT NULL, byte_count INTEGER NOT NULL, sha256 TEXT NOT NULL,
      summary_json TEXT NOT NULL, created_at INTEGER NOT NULL);
    INSERT INTO backup_history VALUES ('legacy', 'legacy.dsbotbackup', 'local', 0, 7, 'legacy', '{}', 100);
  `)
  oldDB.close()
  const first = new BackupRestoreManager(file)
  const cancelled = first.createBackup({ encrypted: false }).record
  const kept = first.createBackup({ encrypted: false }).record
  assert.deepEqual(first.listHistory().map((row) => row.verifiedSaved), [false])
  assert.equal(first.discardExport(cancelled.id), true)
  assert.throws(() => first.confirmExport(cancelled.id), /unknown or expired/)
  assert.equal(first.confirmExport(kept.id).verifiedSaved, true)
  assert.equal(first.confirmExport(kept.id).verifiedSaved, true)
  first.close()
  const reopened = new BackupRestoreManager(file)
  try {
    assert.equal(reopened.confirmExport(kept.id).verifiedSaved, true)
    assert.deepEqual(reopened.listHistory().map((row) => row.verifiedSaved), [true, false])
  } finally { reopened.close() }
})

test('unconfirmed exports are bounded; no preparation creates a saved row', (t) => {
  const manager = usingManager(t)
  const oldest = manager.createBackup({ encrypted: false }).record
  for (let i = 0; i < 17; i++) manager.createBackup({ encrypted: false })
  assert.throws(() => manager.confirmExport(oldest.id), /unknown or expired/)
  assert.deepEqual(manager.listHistory(), [])
})
