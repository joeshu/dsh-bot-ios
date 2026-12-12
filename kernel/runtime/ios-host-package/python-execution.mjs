import { Worker } from 'node:worker_threads'
import { fileURLToPath } from 'node:url'
import { acquireIOSPythonWorker } from './python-worker-gate.mjs'
import { iosHost } from './index.mjs'

const MAX_CODE_CHARACTERS = 16_000
const MAX_CODE_BYTES = 64_000
const MAX_OUTPUT_CHARACTERS = 32_000
const EXECUTION_TIMEOUT_MS = 45_000
const PYTHON_RUNTIME_DIRECTORY = fileURLToPath(new URL('../../../python-runtime/', import.meta.url))
const executions = new Map()

// CPython counts Unicode code points, JS slice counts UTF-16 code units.
function boundedPythonOutput(value) {
  const text = String(value ?? '')
  if (text.length <= MAX_OUTPUT_CHARACTERS) return text
  let end = 0
  for (let count = 0; end < text.length && count < MAX_OUTPUT_CHARACTERS; count++) {
    end += text.codePointAt(end) > 0xffff ? 2 : 1
  }
  return text.slice(0, end)
}

function executionKey(botId, turnId) {
  return `${botId}\u0000${turnId}`
}

export async function executeIOSPython({ code, botId, turnId, signal, timeoutMs = EXECUTION_TIMEOUT_MS, stateful = true, reset = false }) {
  if (typeof code !== 'string' || !code.trim() || code.length > MAX_CODE_CHARACTERS
      || Buffer.byteLength(code, 'utf8') > MAX_CODE_BYTES || code.includes('\u0000')) {
    throw new TypeError('Python code must be non-empty, contain no NUL, and fit within 16,000 characters.')
  }
  if (typeof botId !== 'string' || !botId || typeof turnId !== 'string' || !turnId) {
    throw new TypeError('Python execution requires an active Bot turn.')
  }
  if (signal?.aborted) {
    throw new Error('Local Python execution was aborted.')
  }
  const boundedTimeoutMs = Number.isFinite(Number(timeoutMs))
    ? Math.max(5_000, Math.min(180_000, Math.floor(Number(timeoutMs))))
    : EXECUTION_TIMEOUT_MS

  const key = executionKey(botId, turnId)
  if (executions.has(key)) throw new Error('This Bot turn already has an active Python execution.')
  const executionAbort = new AbortController()
  const abortQueue = () => executionAbort.abort()
  const waiting = { stop: abortQueue }
  executions.set(key, waiting)
  signal?.addEventListener?.('abort', abortQueue, { once: true })
  let releaseWorkerSlot
  try {
    releaseWorkerSlot = await acquireIOSPythonWorker({ signal: executionAbort.signal, timeoutMs: 30_000 })
  } finally {
    signal?.removeEventListener?.('abort', abortQueue)
    executions.delete(key)
  }
  if (signal?.aborted || executionAbort.signal.aborted) {
    releaseWorkerSlot?.()
    throw new Error('Local Python execution was aborted.')
  }
  if (!releaseWorkerSlot) throw new Error('The local Python runtime is busy with another isolated execution.')

  // Route C (Native Embedded CPython via BeeWare Python.xcframework):
  // On iOS host, invoke the native CPython bridge over IPC first (no WASM/JIT
  // needed). Fall back to the Pyodide worker only on non-iOS/desktop environments.
  if (process.env.DS_BOT_IOS_HOST === '1') {
    let rpc
    try { rpc = iosHost()?.rpc } catch {}
    if (rpc && typeof rpc.request === 'function') {
      let stopped = false
      const job = {
        stop() {
          if (stopped) return
          stopped = true
          // Keep the execution receipt pending until the interpreter releases its slot.
          void rpc.request('native.python.cancel', { botId, turnId }, 5_000).catch(() => {})
        },
      }
      executions.set(key, job)
      const onAbort = () => job.stop()
      signal?.addEventListener?.('abort', onAbort, { once: true })
      try {
        let res
        try {
          res = await rpc.request('native.python.execute', {
            code,
            botId,
            turnId,
            timeoutMs: boundedTimeoutMs,
            stateful: Boolean(stateful),
            reset: Boolean(reset),
          }, boundedTimeoutMs + 40_000 /* native queue + RPC margin */)
        } catch (error) {
          if (stopped || signal?.aborted) throw new Error('Local Python execution was aborted.')
          if (error?.message?.startsWith('IPC request timeout')) job.stop()
          throw error
        }
        if (stopped || signal?.aborted) throw new Error('Local Python execution was aborted.')
        if (res?.error || (Number.isInteger(res?.exitCode) && res.exitCode !== 0)) {
          throw new Error(String(res?.output || res?.error || `Python exited with code ${res.exitCode}`))
        }
        if (!Number.isInteger(res?.exitCode)) throw new Error('原生 Python 未返回退出码，无法确认脚本结果。')
        return { output: boundedPythonOutput(res?.output) }
      } finally {
        signal?.removeEventListener?.('abort', onAbort)
        releaseWorkerSlot()
        if (executions.get(key) === job) executions.delete(key)
      }
    }
  }

  return new Promise((resolve, reject) => {
    let worker
    try {
      worker = new Worker(new URL('./python-worker.mjs', import.meta.url), {
        workerData: { code, runtimeDirectory: PYTHON_RUNTIME_DIRECTORY },
        resourceLimits: { maxOldGenerationSizeMb: 128, maxYoungGenerationSizeMb: 32, stackSizeMb: 4 },
      })
    } catch (error) {
      releaseWorkerSlot()
      reject(error)
      return
    }

    let settled = false
    let timeout
    const job = {
      stop(error) { settle(error) },
    }
    const onAbort = () => settle(new Error('Local Python execution was aborted.'))
    const settle = (error, output) => {
      if (settled) return
      settled = true
      clearTimeout(timeout)
      signal?.removeEventListener?.('abort', onAbort)
      void worker.terminate().catch(() => {}).then(() => {
        releaseWorkerSlot()
        if (executions.get(key) === job) executions.delete(key)
        if (error) reject(error)
        else resolve({ output: String(output ?? '') })
      })
    }

    executions.set(key, job)
    signal?.addEventListener?.('abort', onAbort, { once: true })
    worker.on('message', (message) => {
      if (message?.type !== 'completed') return
      if (message.error) {
        settle(new Error(String(message.output || message.error.message || 'Python execution failed.')))
      } else {
        settle(undefined, message.output)
      }
    })
    worker.once('error', (error) => settle(error))
    worker.once('exit', (code) => {
      if (!settled) settle(new Error(`Local Python worker exited unexpectedly (${code}).`))
    })
    timeout = setTimeout(() => settle(new Error('Local Python execution timed out.')), boundedTimeoutMs)
    timeout.unref?.()
  })
}

export function cancelIOSPythonExecution({ botId, turnId }) {
  const key = executionKey(String(botId ?? ''), String(turnId ?? ''))
  const job = executions.get(key)
  if (!job) return false
  job.stop(new Error('Local Python execution was cancelled.'))
  return true
}

export function cancelAllIOSPythonExecutions() {
  for (const job of executions.values()) job.stop(new Error('Local Python runtime stopped.'))
}
