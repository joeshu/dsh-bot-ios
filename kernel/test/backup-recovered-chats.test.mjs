import test from 'node:test'
import assert from 'node:assert/strict'
import { DatabaseSync } from 'node:sqlite'
import { BackupRecoveredChats, normalizeBackupChats } from '../runtime/backup-recovered-chats.mjs'

const chat = (title) => ({ title, messages: [
  { role: 'user', text: '示例正文', timestamp: 1760000000000, unknown: 'drop' },
  { role: 'assistant', text: '回复', timestamp: 1760000000001 },
] })
test('imports text copies exactly and never repeats a confirmed backup', () => {
  const db = new DatabaseSync(':memory:')
  try {
    const store = new BackupRecoveredChats(db)
    const first = store.importBatch('a'.repeat(64), [chat('甲'), chat('乙')])
    assert.deepEqual(first, { duplicate: false, sessionCount: 2, messageCount: 4 })
    const later = store.importBatch('a'.repeat(64), [chat('甲'), chat('乙')])
    assert.equal(later.duplicate, true)
    const list = store.list()
    assert.equal(list.length, 2)
    const messages = store.read(list.find((row) => row.title === '甲').id)
    assert.equal(messages.at(0).text, '示例正文')
    assert.equal(messages.at(0).timestamp, 1760000000000)
    assert.ok(!('unknown' in messages.at(0)))
    assert.throws(() => normalizeBackupChats([{ title: 'invalid', messages: [{ role: 'tool', text: 'ignored', timestamp: 0 }] }]))
  } finally { db.close() }
})

test('a mid-import SQLite write failure rolls back the entire batch and its receipt', () => {
  const db = new DatabaseSync(':memory:')
  try {
    const store = new BackupRecoveredChats(db)
    store.ensureTables()
    db.exec(`CREATE TRIGGER test_fail BEFORE INSERT ON backup_imported_chats
      WHEN NEW.title = 'failure' BEGIN SELECT RAISE(ABORT, 'simulated disk failure'); END;`)
    assert.throws(() => store.importBatch('b'.repeat(64), [chat('valid first'), chat('failure')]))
    assert.equal(store.list().length, 0)
    assert.equal(db.prepare('SELECT count(*) AS n FROM backup_import_batches').get().n, 0)
    db.exec('DROP TRIGGER test_fail')
    assert.equal(store.importBatch('b'.repeat(64), [chat('valid first')]).duplicate, false)
  } finally { db.close() }
})
