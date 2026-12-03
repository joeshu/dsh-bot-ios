/**
 * Batch 3 — Feature 4: Backup & Restore Manager (Integrity SHA-256 + Optional AES-256-GCM Encryption)
 *
 * Packages sessions, memories, settings, and knowledge base into a single portable
 * `.dsbotbackup` JSON/encrypted envelope, validates version & SHA-256 integrity before
 * restore, previews the supported contents, and records only acknowledged saves.
 *
 * SECURITY: Optional encryption passphrase is never stored in backup history; on iOS
 * it lives exclusively in `KeychainBridge`.
 */

import { createCipheriv, createDecipheriv, createHash, randomBytes, randomUUID, scryptSync } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import path from 'node:path'

let DatabaseSync = null
try { ({ DatabaseSync } = await import('node:sqlite')) } catch { DatabaseSync = null }

export const BACKUP_SCHEMA_VERSION = 2
export const MAX_BACKUP_BYTES = 4 * 1024 * 1024
const KDF_OPTIONS = Object.freeze({ N: 16384, r: 8, p: 1, maxmem: 32 * 1024 * 1024 })
const MIN_SALT_BYTES = 16
const NONCE_BYTES = 12
const TAG_BYTES = 16
const MAX_PASSPHRASE_BYTES = 1024
const PENDING_EXPORT_TTL_MS = 30 * 60_000
const MAX_PENDING_EXPORTS = 16
const FORMAT_ERROR = 'Invalid backup format.'
const SIZE_ERROR = 'Backup exceeds the 4 MiB limit.'
const AUTH_ERROR = 'Backup could not be authenticated. Check the passphrase and file.'
const SHA256 = /^[a-f0-9]{64}$/u

function sha256Hex(str) {
  return createHash('sha256').update(str, 'utf8').digest('hex')
}

function checkSize(text) {
  if (Buffer.byteLength(text, 'utf8') > MAX_BACKUP_BYTES) throw new RangeError(SIZE_ERROR)
}

function parseJSON(text) {
  try { return JSON.parse(text) } catch { throw new Error(FORMAT_ERROR) }
}

function isObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
}

function passphraseForEncryption(passphrase) {
  if (typeof passphrase !== 'string' || !passphrase.trim() ||
      Buffer.byteLength(passphrase, 'utf8') > MAX_PASSPHRASE_BYTES) {
    throw new Error('An encryption passphrase of 1–1024 UTF-8 bytes is required.')
  }
  return passphrase
}

function normalizedBody(value, version) {
  if (!isObject(value) || !Array.isArray(value.sessions) || !Array.isArray(value.memories) ||
      !isObject(value.settings) || !Array.isArray(value.knowledgeDocs)) throw new Error(FORMAT_ERROR)
  const sessionArchives = version === 2 ? value.sessionArchives : []
  if (!Array.isArray(sessionArchives)) throw new Error(FORMAT_ERROR)
  for (const row of sessionArchives) {
    if (!isObject(row) || typeof row.title !== 'string' || !Array.isArray(row.messages)) throw new Error(FORMAT_ERROR)
  }
  return { sessions: value.sessions, sessionArchives, memories: value.memories,
    settings: value.settings, knowledgeDocs: value.knowledgeDocs }
}

function bodyCounts(data) {
  return {
    sessions: data.sessions.length,
    sessionArchives: data.sessionArchives.length,
    memories: data.memories.length,
    knowledgeDocs: data.knowledgeDocs.length,
    settingsKeys: Object.keys(data.settings).length,
  }
}

function aadForVersion(version) {
  return Buffer.from(`dsbotbackup:v${version}:encrypted`, 'utf8')
}

function decodeBase64(value, length, max = length) {
  if (typeof value !== 'string' || !value.length || value.length > Math.ceil(max / 3) * 4) throw new Error(FORMAT_ERROR)
  const bytes = Buffer.from(value, 'base64')
  if ((length !== null && bytes.length !== length) || bytes.length > max ||
      bytes.length === 0 || bytes.toString('base64') !== value) throw new Error(FORMAT_ERROR)
  return bytes
}

function encryptPayload(plaintext, passphrase) {
  const salt = randomBytes(MIN_SALT_BYTES)
  const iv = randomBytes(NONCE_BYTES)
  const key = scryptSync(passphrase, salt, 32, KDF_OPTIONS)
  try {
    const cipher = createCipheriv('aes-256-gcm', key, iv, { authTagLength: TAG_BYTES })
    cipher.setAAD(aadForVersion(BACKUP_SCHEMA_VERSION))
    const encrypted = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()])
    return {
      algorithm: 'aes-256-gcm', kdf: 'scrypt',
      saltBase64: salt.toString('base64'), ivBase64: iv.toString('base64'),
      authTagBase64: cipher.getAuthTag().toString('base64'), ciphertextBase64: encrypted.toString('base64'),
    }
  } finally { key.fill(0) }
}

function decryptPayload(enc, passphrase, version) {
  if (!isObject(enc) || enc.algorithm !== 'aes-256-gcm' || enc.kdf !== 'scrypt') throw new Error(FORMAT_ERROR)
  const salt = decodeBase64(enc.saltBase64, MIN_SALT_BYTES)
  const iv = decodeBase64(enc.ivBase64, NONCE_BYTES)
  const tag = decodeBase64(enc.authTagBase64, TAG_BYTES)
  const ciphertext = decodeBase64(enc.ciphertextBase64, null, MAX_BACKUP_BYTES)
  let key
  try {
    key = scryptSync(passphrase, salt, 32, KDF_OPTIONS)
    const decipher = createDecipheriv('aes-256-gcm', key, iv, { authTagLength: TAG_BYTES })
    if (version === 2) decipher.setAAD(aadForVersion(version))
    decipher.setAuthTag(tag)
    const plaintext = Buffer.concat([decipher.update(ciphertext), decipher.final()])
    return new TextDecoder('utf-8', { fatal: true }).decode(plaintext)
  } catch { throw new Error(AUTH_ERROR) }
  finally { key?.fill(0) }
}

export class BackupRestoreManager {
  constructor(dbOrPath = ':memory:') {
    this.pendingExports = new Map()
    this.filePath = typeof dbOrPath === 'string' && dbOrPath !== ':memory:' ? dbOrPath : null
    if (dbOrPath && typeof dbOrPath === 'object' && typeof dbOrPath.prepare === 'function') {
      this.db = dbOrPath
      this.ownsDb = false
    } else if (DatabaseSync) {
      this.db = new DatabaseSync(typeof dbOrPath === 'string' ? dbOrPath : ':memory:')
      this.ownsDb = true
    } else {
      this.db = null
      this.ownsDb = false
    }
    if (this.db) this.#initSqlSchema()
    else this.state = this.#loadFallbackState()
  }

  #initSqlSchema() {
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS backup_history (
        id TEXT PRIMARY KEY,
        filename TEXT NOT NULL,
        destination TEXT NOT NULL,
        encrypted INTEGER NOT NULL DEFAULT 0,
        byte_count INTEGER NOT NULL,
        sha256 TEXT NOT NULL,
        summary_json TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        verified_saved INTEGER NOT NULL DEFAULT 0
      );
    `)
    if (!this.db.prepare('PRAGMA table_info(backup_history)').all().some((col) => col.name === 'verified_saved')) {
      this.db.exec('ALTER TABLE backup_history ADD COLUMN verified_saved INTEGER NOT NULL DEFAULT 0')
    }
  }

  #fallbackPath() { return this.filePath ? `${this.filePath}.backups.json` : null }

  #loadFallbackState() {
    const p = this.#fallbackPath()
    if (p && existsSync(p)) {
      try {
        const state = JSON.parse(readFileSync(p, 'utf8'))
        if (Array.isArray(state.history)) return state
      } catch {}
    }
    return { history: [] }
  }

  #saveFallbackState() {
    const p = this.#fallbackPath()
    if (!p) return
    mkdirSync(path.dirname(p), { recursive: true })
    const tmp = `${p}.tmp.${process.pid}`
    writeFileSync(tmp, JSON.stringify(this.state), 'utf8')
    renameSync(tmp, p)
  }

  close() {
    this.pendingExports.clear()
    if (this.ownsDb && this.db && typeof this.db.close === 'function') this.db.close()
    else if (!this.db) this.#saveFallbackState()
  }

  createBackup({
    sessions = [], sessionArchives = [], memories = [], settings = {}, knowledgeDocs = [],
    destination = 'files', passphrase = null, encrypted = true,
  } = {}) {
    if (destination !== 'files' || typeof encrypted !== 'boolean') throw new Error(FORMAT_ERROR)
    if (encrypted) passphrase = passphraseForEncryption(passphrase)
    else if (passphrase != null && passphrase !== '') throw new Error('Plaintext export cannot include a passphrase.')

    const body = normalizedBody({ sessions, sessionArchives, memories, settings, knowledgeDocs }, BACKUP_SCHEMA_VERSION)
    const plaintext = JSON.stringify(body)
    checkSize(plaintext)
    const checksum = sha256Hex(plaintext)
    const now = Date.now()
    const payload = encrypted ? encryptPayload(plaintext, passphrase) : body
    const envelope = {
      schemaVersion: BACKUP_SCHEMA_VERSION,
      createdAt: new Date(now).toISOString(),
      destination, encrypted,
      sha256: encrypted ? sha256Hex(JSON.stringify(payload)) : checksum,
      payload,
    }
    // The encrypted header exposes neither counts nor a plaintext digest.
    const bundleJSON = JSON.stringify(envelope)
    checkSize(bundleJSON)
    const record = {
      id: randomUUID(),
      filename: `dsh-bot-backup-${now}.dsbotbackup`,
      destination, encrypted, byteCount: Buffer.byteLength(bundleJSON, 'utf8'),
      sha256: checksum, counts: bodyCounts(body), createdAt: now, verifiedSaved: false,
    }
    this.#prunePendingExports(now)
    this.pendingExports.set(record.id, record)
    while (this.pendingExports.size > MAX_PENDING_EXPORTS) {
      this.pendingExports.delete(this.pendingExports.keys().next().value)
    }
    return { record: { ...record, counts: { ...record.counts } }, bundleJSON }
  }

  #prunePendingExports(now) {
    for (const [id, record] of this.pendingExports) {
      if (now - record.createdAt > PENDING_EXPORT_TTL_MS) this.pendingExports.delete(id)
    }
  }

  confirmExport(id) {
    if (typeof id !== 'string' || id.length !== 36) throw new Error('Unknown backup export.')
    this.#prunePendingExports(Date.now())
    const pending = this.pendingExports.get(id)
    if (!pending) {
      const row = this.db
        ? this.db.prepare('SELECT * FROM backup_history WHERE id = ? AND verified_saved = 1').get(id)
        : this.state.history.find((record) => record.id === id && record.verifiedSaved === true)
      if (!row) throw new Error('Backup export is unknown or expired.')
      return this.db ? this.#mapHistoryRow(row) : { ...row, counts: { ...row.counts } }
    }
    const saved = { ...pending, verifiedSaved: true }
    if (this.db) {
      this.db.prepare(`
        INSERT INTO backup_history (id, filename, destination, encrypted, byte_count, sha256, summary_json, created_at, verified_saved)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1)
      `).run(saved.id, saved.filename, saved.destination, saved.encrypted ? 1 : 0,
        saved.byteCount, saved.sha256, JSON.stringify(saved.counts), saved.createdAt)
    } else {
      this.state.history.push(saved)
      try { this.#saveFallbackState() } catch (error) {
        this.state.history.pop()
        throw error
      }
    }
    this.pendingExports.delete(id)
    return { ...saved, counts: { ...saved.counts } }
  }

  discardExport(id) {
    return this.pendingExports.delete(id)
  }

  /**
   * Only the trusted runtime caller should receive decoded data. The UI must
   * get a separate projection containing counts, not raw messages/contents.
   */
  inspectAndValidateBackup(bundleJSON, { passphrase = null } = {}) {
    if (typeof bundleJSON !== 'string') throw new Error(FORMAT_ERROR)
    checkSize(bundleJSON)
    const envelope = parseJSON(bundleJSON)
    if (!isObject(envelope) || (envelope.schemaVersion !== 1 && envelope.schemaVersion !== BACKUP_SCHEMA_VERSION) ||
        typeof envelope.encrypted !== 'boolean' || typeof envelope.sha256 !== 'string' ||
        !SHA256.test(envelope.sha256) || !isObject(envelope.payload)) throw new Error(FORMAT_ERROR)
    const encodedPayload = JSON.stringify(envelope.payload)
    const modernEncrypted = envelope.encrypted && envelope.schemaVersion === 2
    if (modernEncrypted && sha256Hex(encodedPayload) !== envelope.sha256) {
      throw new Error('Backup integrity check failed (SHA-256 mismatch).')
    }
    const plaintext = envelope.encrypted
      ? decryptPayload(envelope.payload, passphraseForEncryption(passphrase), envelope.schemaVersion)
      : encodedPayload
    checkSize(plaintext)
    const actualHash = sha256Hex(plaintext)
    if (!modernEncrypted && actualHash !== envelope.sha256) throw new Error('Backup integrity check failed (SHA-256 mismatch).')
    const data = normalizedBody(parseJSON(plaintext), envelope.schemaVersion)
    return {
      valid: true, schemaVersion: envelope.schemaVersion, encrypted: envelope.encrypted,
      sha256: actualHash, overwritePreview: bodyCounts(data), data,
    }
  }

  #mapHistoryRow(row) {
    return {
      id: row.id, filename: row.filename, destination: row.destination, encrypted: Boolean(row.encrypted),
      byteCount: row.byte_count, sha256: row.sha256, counts: parseJSON(row.summary_json),
      createdAt: row.created_at, verifiedSaved: row.verified_saved === 1,
    }
  }

  listHistory(limit = 20) {
    const count = Number.isSafeInteger(limit) && limit > 0 ? Math.min(limit, 100) : 20
    if (this.db) {
      return this.db.prepare('SELECT * FROM backup_history ORDER BY created_at DESC LIMIT ?')
        .all(count).map((row) => this.#mapHistoryRow(row))
    }
    return [...this.state.history].sort((a, b) => b.createdAt - a.createdAt).slice(0, count)
      .map((row) => ({ ...row, counts: { ...row.counts }, verifiedSaved: row.verifiedSaved === true }))
  }
}
