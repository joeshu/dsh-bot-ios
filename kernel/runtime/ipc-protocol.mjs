// Length-prefixed JSON-RPC 2.0 protocol over Bare.IPC duplex byte stream.
// Frame layout: [4-byte big-endian uint32 byteLength][UTF-8 JSON payload]

export const IPC_PROTOCOL_VERSION = '1.0.0'
export const MAX_FRAME_BYTES = 16 * 1024 * 1024 // 16 MB hard cap

/**
 * Encode a JSON-RPC message into a length-prefixed Uint8Array frame.
 * @param {object} message
 * @returns {Uint8Array}
 */
export function encodeFrame(message) {
  const json = JSON.stringify(message)
  const payload = Buffer.from(json, 'utf8')
  if (payload.byteLength > MAX_FRAME_BYTES) {
    const error = new RangeError(`IPC frame exceeds max size (${payload.byteLength} > ${MAX_FRAME_BYTES})`)
    error.code = -32041
    error.data = { kind: 'frame_too_large', bytes: payload.byteLength, limit: MAX_FRAME_BYTES }
    throw error
  }
  const frame = Buffer.allocUnsafe(4 + payload.byteLength)
  frame.writeUInt32BE(payload.byteLength, 0)
  payload.copy(frame, 4)
  return frame
}

// The complete replies remain in SQLite. Only bounded previews cross the completion IPC.
const CHAT_DONE_TEXT_LIMIT = 128 * 1024
const CHAT_DONE_ROWS = 64
function safeTextPrefix(value, cap) {
  let end = Math.min(value.length, cap)
  if (end < value.length && end > 0 && /[\uD800-\uDBFF]/.test(value[end - 1])) end -= 1
  return value.slice(0, end)
}

export function* projectChatDeltas(content, reasoning) {
  const limit = 32 * 1024
  let offset = 0
  while (offset < reasoning.length) {
    const part = safeTextPrefix(reasoning.slice(offset, offset + limit + 1), limit)
    offset += part.length
    yield { reasoning: part, content: '' }
  }
  offset = 0
  while (offset < content.length) {
    const part = safeTextPrefix(content.slice(offset, offset + limit + 1), limit)
    offset += part.length
    yield { content: part, reasoning: '' }
  }
}

// Keep chronological span offsets valid when provider text is reduced to a preview.
export function clipChatPresentationOrder(order, textLength, thinkingLength, textSuffix = 0, thinkingSuffix = 0) {
  if (!Array.isArray(order) || order.length > 96) return undefined
  const remaining = { text: textLength, thinking: thinkingLength }
  const result = []
  const last = {}
  for (const part of order) {
    if (!['text', 'thinking'].includes(part?.kind) || !Number.isSafeInteger(part.length) || part.length < 1) return undefined
    const length = Math.min(remaining[part.kind], part.length)
    if (!length) continue
    remaining[part.kind] -= length
    last[part.kind] = result.length
    result.push({ kind: part.kind, length })
  }
  if (remaining.text || remaining.thinking) return undefined
  if (textSuffix && last.text !== undefined) result[last.text].length += textSuffix
  if (thinkingSuffix && last.thinking !== undefined) result[last.thinking].length += thinkingSuffix
  return result
}

export function previewCounts(row, content, reasoning) {
  if (reasoning === row.reasoning) return {}
  // Count Unicode scalars without materializing an array of a long thought.
  let fullReasoningCount = 0
  for (const _ of row.reasoning) fullReasoningCount++
  return { fullReasoningCount, contentTruncated: content !== row.content }
}

export function projectChatCompletion(rows, { includeAggregate = true } = {}) {
  const used = rows.reduce((n, row) => n + row.content.length + row.reasoning.length, 0)
  if (used <= CHAT_DONE_TEXT_LIMIT && rows.length <= CHAT_DONE_ROWS) {
    return {
      assistantMessages: rows,
      ...(includeAggregate ? {
        finalContent: rows.map((r) => r.content).filter(Boolean).join('\n\n'),
        finalReasoning: rows.map((r) => r.reasoning).filter(Boolean).join('\n\n'),
      } : {}),
    }
  }
  let remaining = CHAT_DONE_TEXT_LIMIT
  const previews = []
  for (const row of rows.slice(-CHAT_DONE_ROWS).reverse()) {
    if (remaining <= 0) break
    const content = safeTextPrefix(row.content, remaining)
    remaining -= content.length
    const reasoning = safeTextPrefix(row.reasoning, remaining)
    remaining -= reasoning.length
    previews.push({
      ...row, content, reasoning, ...previewCounts(row, content, reasoning),
      ...(row.presentationOrder ? { presentationOrder: clipChatPresentationOrder(row.presentationOrder, content.length, reasoning.length) } : {}),
      truncated: content.length !== row.content.length || reasoning.length !== row.reasoning.length,
    })
  }
  return { assistantMessages: previews.reverse(), historyTrimmed: true }
}

/**
 * Incremental streaming frame decoder resilient to arbitrary TCP/IPC chunk boundaries.
 */
export class FrameDecoder {
  #header = Buffer.alloc(4)
  #headerBytes = 0
  #length = 0
  #payload
  #received = 0

  // Decode contiguous frames in place. A fragmented payload is copied once,
  // without repeatedly concatenating all previously received chunks.
  push(chunk) {
    const incoming = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk)
    const messages = []
    let offset = 0
    while (offset < incoming.length) {
      if (this.#headerBytes < 4) {
        const count = Math.min(4 - this.#headerBytes, incoming.length - offset)
        incoming.copy(this.#header, this.#headerBytes, offset, offset + count)
        offset += count
        this.#headerBytes += count
        if (this.#headerBytes < 4) break
        const length = this.#header.readUInt32BE(0)
        if (!length || length > MAX_FRAME_BYTES) {
          this.#headerBytes = 0
          throw new RangeError(`Invalid IPC frame length: ${length}`)
        }
        this.#length = length
      }
      const count = Math.min(this.#length - this.#received, incoming.length - offset)
      if (!count) break
      let payload
      if (count === this.#length) {
        payload = incoming.subarray(offset, offset + count)
        offset += count
      } else {
        this.#payload ??= Buffer.allocUnsafe(this.#length)
        incoming.copy(this.#payload, this.#received, offset, offset + count)
        offset += count
        this.#received += count
        if (this.#received < this.#length) break
        payload = this.#payload
      }
      this.#payload = undefined
      this.#received = this.#headerBytes = 0
      messages.push(JSON.parse(payload.toString('utf8')))
    }
    return messages
  }

  get pendingBytes() {
    return this.#headerBytes + this.#received
  }
}

/**
 * Bidirectional JSON-RPC 2.0 endpoint bound to any duplex transport
 * with `write(Uint8Array)` and `on('data', cb)` (such as `Bare.IPC`).
 */
export class IPCRpcEndpoint {
  #transport
  #decoder = new FrameDecoder()
  #nextId = 1
  #pending = new Map()
  #handlers = new Map()
  #notificationListeners = new Set()
  #closeListeners = new Set()
  #closed = false

  /**
   * @param {{ write: (buf: Uint8Array) => void, on: (event: string, fn: Function) => void }} transport
   */
  constructor(transport) {
    this.#transport = transport
    transport.on('data', (chunk) => this.#onData(chunk))
    transport.on('close', () => this.close(new Error('IPC transport closed')))
  }

  /**
   * Register a handler for incoming JSON-RPC requests (`method`).
   * @param {string} method
   * @param {(params: any) => Promise<any> | any} handler
   */
  handle(method, handler) {
    this.#handlers.set(method, handler)
  }

  onClose(listener) {
    if (this.#closed) {
      queueMicrotask(() => listener(new Error('IPC endpoint closed')))
      return () => {}
    }
    this.#closeListeners.add(listener)
    return () => this.#closeListeners.delete(listener)
  }

  /**
   * Subscribe to incoming JSON-RPC notifications (messages without `id`).
   * @param {(method: string, params: any) => void} listener
   * @returns {() => void}
   */
  onNotification(listener) {
    this.#notificationListeners.add(listener)
    return () => this.#notificationListeners.delete(listener)
  }

  /**
   * Send a JSON-RPC request and await the remote result.
   * @param {string} method
   * @param {any} [params]
   * @param {number} [timeoutMs=30000]
   * @returns {Promise<any>}
   */
  request(method, params = {}, timeoutMs = 30_000, signal) {
    if (this.#closed) return Promise.reject(new Error('IPC endpoint is closed'))
    if (signal?.aborted) return Promise.reject(signal.reason ?? new Error('IPC request aborted'))
    const id = this.#nextId++
    return new Promise((resolve, reject) => {
      const abort = () => {
        const entry = this.#pending.get(id)
        if (!entry) return
        clearTimeout(entry.timer)
        signal?.removeEventListener('abort', abort)
        this.#pending.delete(id)
        reject(signal?.reason ?? new Error('IPC request aborted'))
      }
      const timer = setTimeout(() => {
        signal?.removeEventListener('abort', abort)
        this.#pending.delete(id)
        reject(new Error(`IPC request timeout (${timeoutMs}ms): ${method}`))
      }, timeoutMs)
      this.#pending.set(id, { resolve, reject, timer, signal, abort })
      signal?.addEventListener('abort', abort, { once: true })
      try {
        this.#send({ jsonrpc: '2.0', id, method, params })
      } catch (error) {
        clearTimeout(timer)
        signal?.removeEventListener('abort', abort)
        this.#pending.delete(id)
        reject(error)
      }
    })
  }

  /**
   * Send a one-way JSON-RPC notification.
   * @param {string} method
   * @param {any} [params]
   */
  notify(method, params = {}) {
    if (this.#closed) return
    this.#send({ jsonrpc: '2.0', method, params })
  }

  close(reason = new Error('IPC endpoint closed')) {
    if (this.#closed) return
    this.#closed = true
    this.#decoder = new FrameDecoder()
    for (const { reject, timer, signal, abort } of this.#pending.values()) {
      clearTimeout(timer)
      signal?.removeEventListener('abort', abort)
      reject(reason)
    }
    this.#pending.clear()
    for (const listener of this.#closeListeners) {
      try { listener(reason) } catch {}
    }
    this.#closeListeners.clear()
    this.#notificationListeners.clear()
  }

  #send(message) {
    // A shutdown handler may close the endpoint before returning its final reply.
    this.#transport.write(encodeFrame(message))
  }

  #onData(chunk) {
    if (this.#closed) return
    let frames
    try {
      frames = this.#decoder.push(chunk)
    } catch (error) {
      this.close(error)
      return
    }
    for (const msg of frames) {
      if (this.#closed) break
      if (!msg || typeof msg !== 'object' || Array.isArray(msg)) {
        this.close(new Error('Invalid IPC message object'))
        return
      }
      void this.#dispatch(msg).catch(error => this.close(error))
    }
  }

  async #dispatch(msg) {
    // Response to an outbound request
    if (msg.id !== undefined && msg.method === undefined) {
      const entry = this.#pending.get(msg.id)
      if (!entry) return
      clearTimeout(entry.timer)
      entry.signal?.removeEventListener('abort', entry.abort)
      this.#pending.delete(msg.id)
      if (msg.error) {
        const err = new Error(msg.error.message || 'IPC remote error')
        err.code = msg.error.code
        err.data = msg.error.data
        entry.reject(err)
      } else {
        entry.resolve(msg.result)
      }
      return
    }

    // Inbound notification
    if (msg.id === undefined && typeof msg.method === 'string') {
      for (const listener of this.#notificationListeners) {
        try { listener(msg.method, msg.params) } catch {}
      }
      return
    }

    // Inbound request
    if (msg.id !== undefined && typeof msg.method === 'string') {
      const handler = this.#handlers.get(msg.method)
      if (!handler) {
        this.#send({
          jsonrpc: '2.0',
          id: msg.id,
          error: { code: -32601, message: `Method not found: ${msg.method}` },
        })
        return
      }
      try {
        const result = await handler(msg.params ?? {})
        this.#send({ jsonrpc: '2.0', id: msg.id, result: result ?? null })
      } catch (error) {
        if (error?.code === -32041 && error.data?.kind === 'frame_too_large') {
          const label = String(msg.method === 'native.tool.execute' ? msg.params?.name ?? msg.method : msg.method).slice(0, 80)
          this.#send({ jsonrpc: '2.0', id: msg.id, error: {
            code: -32041, data: { ...error.data, method: label },
            message: `${label} 返回 ${error.data.bytes} 字节，超过 IPC 上限 ${MAX_FRAME_BYTES} 字节。请分页读取或保存为文件，先核对执行结果。`,
          } })
          return
        }
        this.#send({
          jsonrpc: '2.0',
          id: msg.id,
          error: {
            code: typeof error?.code === 'number' ? error.code : -32000,
            message: safeTextPrefix(error instanceof Error ? error.message : String(error), 65536),
          },
        })
      }
    }
  }
}
