import { projectChatDeltas } from './ipc-protocol.mjs'

const CHAT_DELTA_INTERVAL_MS = 33

/**
 * Per-agent, single-turn wire relay. The clock and scheduler are injected in
 * tests. A stale timer or a rollover can never emit the previous turn's text.
 */
export class ChatStreamRelay {
  #turn
  #kind
  #pieces = []
  #length = 0
  #timer = null
  #index = 0
  #lastEmission = -Infinity
  #emittedChars = 0

  constructor(emit, {
    clock = () => performance.now(),
    schedule = setTimeout, cancel = clearTimeout,
  } = {}) {
    this.emit = emit
    this.clock = clock
    this.schedule = schedule
    this.cancel = cancel
  }

  #intervalMs() {
    return this.#emittedChars >= 32_768 ? 48 : CHAT_DELTA_INTERVAL_MS
  }

  #batchThreshold() {
    return this.#emittedChars >= 32_768 ? 768 : 384
  }

  append(turnId, kind, text) {
    if ((kind !== 'content' && kind !== 'reasoning') || typeof text !== 'string' || !text.length || !turnId) return
    if (this.#turn !== turnId) {
      this.discard()
      this.#index = 0
      this.#lastEmission = -Infinity
      this.#emittedChars = 0
      this.#turn = turnId
    }
    if (this.#length && this.#kind !== kind) this.flush(turnId)
    this.#kind = kind
    this.#pieces.push(text)
    this.#length += text.length
    const now = this.clock()
    const intervalMs = this.#intervalMs()
    if (this.#length >= this.#batchThreshold() || now - this.#lastEmission >= intervalMs) {
      this.flush(turnId)
    } else if (this.#timer === null) {
      const token = {}
      this.#timer = token
      const delay = Math.max(0, intervalMs - (now - this.#lastEmission))
      token.handle = this.schedule(() => {
        if (this.#timer === token) this.flush(turnId)
      }, delay)
    }
  }

  watermark(turnId) {
    return this.#turn === turnId ? this.#index : 0
  }

  flush(turnId, final = false) {
    if (this.#turn !== turnId) return 0
    if (this.#timer !== null) {
      this.cancel(this.#timer.handle)
      this.#timer = null
    }
    if (!this.#length) return this.#index
    const value = this.#pieces.join('')
    const kind = this.#kind
    this.#pieces = []
    this.#length = 0
    this.#lastEmission = this.clock()
    this.#emittedChars += value.length
    for (const fragment of projectChatDeltas(kind === 'content' ? value : '', kind === 'reasoning' ? value : '')) {
      this.emit(turnId, {
        ...fragment, streamVersion: 1, deltaIndex: ++this.#index, ...(final ? { final: true } : {}),
      })
    }
    return this.#index
  }

  discard() {
    if (this.#timer !== null) this.cancel(this.#timer.handle)
    this.#timer = null
    this.#pieces = []
    this.#length = 0
    this.#turn = undefined
    this.#kind = undefined
    this.#emittedChars = 0
  }
}
