// An imported backup is a read-only archive, never an agent session or a memory source.
import { randomUUID } from 'node:crypto'

export const MAX_ARCHIVE_SESSIONS = 100
export const MAX_ARCHIVE_MESSAGES = 12_000
export const MAX_RECOVERED_CHATS = 500
const MAX_RECOVERED_BYTES = 32 * 1024 * 1024
const DIGEST = /^[a-f0-9]{64}$/
const ID = /^[a-f0-9-]{36}$/

export function normalizeBackupChats(rows) {
  if (!Array.isArray(rows) || !rows.length || rows.length > MAX_ARCHIVE_SESSIONS) {
    throw new RangeError('No supported conversation text, or too many sessions')
  }
  let count = 0
  const chats = rows.map((row) => {
    if (!row || typeof row.title !== 'string' || !row.title.trim() || Buffer.byteLength(row.title) > 1024 ||
        !Array.isArray(row.messages) || !row.messages.length) throw new TypeError('Invalid archive session')
    const messages = row.messages.map((message) => {
      if (++count > MAX_ARCHIVE_MESSAGES) throw new RangeError('Archive message limit exceeded')
      if (!message ||
          (message.role !== 'user' && message.role !== 'assistant') ||
          typeof message.text !== 'string' || !message.text.trim() ||
          !Number.isSafeInteger(message.timestamp) || message.timestamp < 0 ||
          message.timestamp > 253402300799999) throw new TypeError('Invalid archived message')
      // Never accept a tool event, executable attachment, settings or session linkage.
      return { role: message.role, text: message.text, timestamp: message.timestamp }
    })
    return { title: row.title, messages }
  })
  return { chats, messageCount: count }
}

export class BackupRecoveredChats {
  constructor(db) { this.db = db }
  ensureTables() {
    if (!this.db || typeof this.db.exec !== 'function') throw new Error('Backup archive unavailable')
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS backup_import_batches (
        digest TEXT PRIMARY KEY,
        imported_at INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS backup_imported_chats (
        id TEXT PRIMARY KEY,
        digest TEXT NOT NULL REFERENCES backup_import_batches(digest) ON DELETE CASCADE,
        title TEXT NOT NULL,
        message_count INTEGER NOT NULL,
        imported_at INTEGER NOT NULL,
        body_json TEXT NOT NULL
      );
    `)
  }

  importBatch(digest, rows) {
    if (typeof digest !== 'string' || !DIGEST.test(digest)) throw new TypeError('Invalid archive digest')
    const { chats, messageCount } = normalizeBackupChats(rows)
    this.ensureTables()
    this.db.exec('BEGIN IMMEDIATE')
    try {
      const duplicate = this.db.prepare('SELECT 1 FROM backup_import_batches WHERE digest = ?').get(digest)
      if (!duplicate) {
        const budget = this.db.prepare(`
          SELECT count(*) AS count, COALESCE(sum(length(CAST(body_json AS BLOB))), 0) AS bytes
          FROM backup_imported_chats
        `).get()
        const bodies = chats.map((chat) => JSON.stringify(chat.messages))
        const incomingBytes = bodies.reduce((sum, body) => sum + Buffer.byteLength(body), 0)
        if (budget.count + chats.length > MAX_RECOVERED_CHATS || budget.bytes + incomingBytes > MAX_RECOVERED_BYTES) {
          throw new RangeError('Archive capacity full')
        }
        const now = Date.now()
        this.db.prepare('INSERT INTO backup_import_batches(digest, imported_at) VALUES (?, ?)').run(digest, now)
        const insert = this.db.prepare(`
          INSERT INTO backup_imported_chats(id, digest, title, message_count, imported_at, body_json)
          VALUES (?, ?, ?, ?, ?, ?)
        `)
        for (const [i, chat] of chats.entries()) {
          insert.run(randomUUID(), digest, chat.title, chat.messages.length, now, bodies[i])
        }
      }
      this.db.exec('COMMIT')
      return { duplicate: Boolean(duplicate), sessionCount: chats.length, messageCount }
    } catch (error) {
      try { this.db.exec('ROLLBACK') } catch {}
      throw error
    }
  }

  list() {
    this.ensureTables()
    return this.db.prepare(`
      SELECT id, title, message_count AS messageCount, imported_at AS importedAt
      FROM backup_imported_chats ORDER BY imported_at DESC, rowid DESC LIMIT ?
    `).all(MAX_RECOVERED_CHATS)
  }

  read(id) {
    if (typeof id !== 'string' || !ID.test(id)) return undefined
    this.ensureTables()
    const row = this.db.prepare('SELECT body_json FROM backup_imported_chats WHERE id = ?').get(id)
    return row && JSON.parse(row.body_json).map((message, index) => ({ id: `${id}-${index}`, ...message }))
  }
}
