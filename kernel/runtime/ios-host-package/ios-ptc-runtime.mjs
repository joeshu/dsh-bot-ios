import crypto from 'node:crypto'
import net from 'node:net'
import { Worker } from 'node:worker_threads'
import { fileURLToPath } from 'node:url'
import {
  PtcInspectableValue,
  PtcRuntime,
  RESERVED_BINDING_GLOBALS,
  RESERVED_BINDING_WORDS,
  RESERVED_ERROR_MEMBERS,
} from '@deepseek-ai/dsh-ptc-runtime'
import { iosHost } from './index.mjs'

// The installed @deepseek-ai/dsh-ptc-runtime 0.2.3-alpha.2 no longer exports
// DUNDER_MEMBER or RESERVED_BINDING_WORDS: upstream renamed the latter to
// RESERVED_BINDING_WORDS and dropped the dunder export. DUNDER_MEMBER is the
// local equivalent — a dunder member name is `__<name>__`.
const DUNDER_MEMBER = /^__.*__$/
import { acquireIOSPythonWorker } from './python-worker-gate.mjs'

const PYTHON_RUNTIME_DIRECTORY = fileURLToPath(new URL('../../../python-runtime/', import.meta.url))
const MAX_PROGRAM_CHARACTERS = 16_000
const MAX_PROGRAM_BYTES = 64_000
const MAX_OUTPUT_CHARACTERS = 32_000
const MAX_BRIDGE_BYTES = 256_000
const MAX_BINDING_VALUE_BYTES = 96_000
const MAX_BINDING_CALLS = 60
const MAX_TIMEOUT_MS = 120_000
const DEFAULT_TIMEOUT_MS = 90_000
const MAX_JSON_DEPTH = 100

function unwrapBindingResult(value) {
  return value instanceof PtcInspectableValue ? value.value : value
}

function formatPtcOutputBlocks(logsText, hasValue = false, value = undefined) {
  const blocks = []
  const trimmedLogs = typeof logsText === 'string' ? logsText.slice(0, MAX_OUTPUT_CHARACTERS) : ''
  if (trimmedLogs) blocks.push({ type: 'text', text: trimmedLogs })
  if (hasValue) {
    let serialized = ''
    try {
      serialized = typeof value === 'string' ? value : JSON.stringify(value, null, 2)
    } catch {
      serialized = String(value)
    }
    if (serialized && !trimmedLogs.includes(serialized)) {
      const remaining = Math.max(0, MAX_OUTPUT_CHARACTERS - trimmedLogs.length - (trimmedLogs ? 1 : 0))
      if (remaining > 0) {
        blocks.push({ type: 'text', text: (trimmedLogs ? '\n' : '') + serialized.slice(0, remaining) })
      }
    }
  }
  return blocks
}

function isJsonValue(value, depth = 0, ancestors = new Set()) {
  if (depth > MAX_JSON_DEPTH) return false
  if (value === null || typeof value === 'string' || typeof value === 'boolean') return true
  if (typeof value === 'number') return Number.isFinite(value)
  if (typeof value !== 'object' || ancestors.has(value)) return false
  ancestors.add(value)
  let valid
  if (Array.isArray(value)) {
    valid = value.every((item) => isJsonValue(item, depth + 1, ancestors))
  } else {
    const prototype = Object.getPrototypeOf(value)
    valid = (prototype === Object.prototype || prototype === null)
      && Object.keys(value).every((key) => isJsonValue(value[key], depth + 1, ancestors))
  }
  ancestors.delete(value)
  return valid
}

function jsonByteLength(value) {
  try { return Buffer.byteLength(JSON.stringify(value), 'utf8') } catch { return Infinity }
}

function pythonBindings(bindings) {
  if (!Array.isArray(bindings) || bindings.length > 8) throw new TypeError('PTC bindings must be an array with at most eight namespaces.')
  const occupiedGlobals = new Set()
  return bindings.map((namespace) => {
    if (!namespace || typeof namespace.global !== 'string' || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(namespace.global)
        || RESERVED_BINDING_WORDS.has(namespace.global) || RESERVED_BINDING_GLOBALS.has(namespace.global)
        || !namespace.functions || typeof namespace.functions !== 'object' || Array.isArray(namespace.functions)) {
      throw new TypeError('PTC binding namespace is invalid.')
    }
    if (occupiedGlobals.has(namespace.global)) throw new TypeError('PTC binding namespace globals must be unique.')
    occupiedGlobals.add(namespace.global)
    const names = Object.keys(namespace.functions)
    if (names.length > 512 || names.some((name) => typeof namespace.functions[name] !== 'function')) {
      throw new TypeError('PTC binding functions are invalid.')
    }
    if (namespace.errorClass !== undefined) {
      const error = namespace.errorClass
      if (!error || typeof error.name !== 'string' || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(error.name)
          || RESERVED_BINDING_WORDS.has(error.name) || RESERVED_BINDING_GLOBALS.has(error.name)
          || typeof error.memberNameProperty !== 'string' || !error.memberNameProperty
          || RESERVED_ERROR_MEMBERS.has(error.memberNameProperty) || DUNDER_MEMBER.test(error.memberNameProperty)) {
        throw new TypeError('PTC binding error class is invalid.')
      }
      if (occupiedGlobals.has(error.name)) throw new TypeError('PTC binding error class names must be unique and separate from namespaces.')
      occupiedGlobals.add(error.name)
    }
    return {
      global: namespace.global,
      names,
      ...(namespace.errorClass ? { errorClass: { name: namespace.errorClass.name, memberNameProperty: namespace.errorClass.memberNameProperty } } : {}),
    }
  })
}

function failure(kind, message, logs = '') {
  const clippedLogs = logs ? logs.slice(0, MAX_OUTPUT_CHARACTERS) : ''
  return {
    output: clippedLogs ? [{ type: 'text', text: clippedLogs }] : [],
    logs: clippedLogs ? [clippedLogs] : [],
    error: { kind, message: String(message).slice(0, 4_000) },
  }
}

/** Builds a restricted stateless CPython 3.15 asyncio bootstrap for iOS PTC loopback execution. */
export function buildNativeCPythonPtcBootstrap({ port, token, bindings, program }) {
  const bindingsJson = JSON.stringify(bindings)
  const programJson = JSON.stringify(program)
  return `
import asyncio as _dsh_asyncio
import builtins as _dsh_builtins
import io as _dsh_io
import json as _dsh_json
import math as _dsh_math
import sys as _dsh_sys
import textwrap as _dsh_textwrap
import traceback as _dsh_traceback

_DSH_PORT = ${Number(port)}
_DSH_TOKEN = ${JSON.stringify(token)}
_DSH_BINDINGS = _dsh_json.loads(${JSON.stringify(bindingsJson)})
_DSH_PROGRAM = _dsh_json.loads(${JSON.stringify(programJson)})
_DSH_ALLOWED_IMPORTS = frozenset({
    'asyncio', 'bisect', 'collections', 'datetime', 'decimal', 'fractions',
    'functools', 'hashlib', 'heapq', 'itertools', 'json', 'math', 'operator',
    'random', 're', 'statistics', 'string', 'textwrap', 'typing', 'uuid',
})
_DSH_SAFE_BUILTINS_NAMES = (
    'abs', 'all', 'any', 'ascii', 'bin', 'bool', 'bytearray', 'bytes', 'callable',
    'chr', 'complex', 'dict', 'divmod', 'enumerate', 'filter', 'float', 'format',
    'frozenset', 'getattr', 'hasattr', 'hash', 'hex', 'id', 'int', 'isinstance',
    'issubclass', 'iter', 'len', 'list', 'map', 'max', 'min', 'next', 'object',
    'oct', 'ord', 'pow', 'print', 'range', 'repr', 'reversed', 'round', 'set',
    'slice', 'sorted', 'str', 'sum', 'tuple', 'type', 'zip',
    'Exception', 'ValueError', 'TypeError', 'KeyError', 'IndexError', 'RuntimeError',
    'AttributeError', 'ZeroDivisionError', 'StopIteration', 'LookupError', 'ArithmeticError',
)

def _dsh_safe_import(name, globals=None, locals=None, fromlist=(), level=0):
    root = str(name).split('.')[0]
    if level != 0 or root not in _DSH_ALLOWED_IMPORTS:
        raise ImportError(f"Module {name!r} is not permitted inside isolated PTC execution.")
    return _dsh_builtins.__import__(name, globals, locals, fromlist, 0)

def _dsh_validate_json(value, depth=0, ancestors=None):
    if ancestors is None:
        ancestors = set()
    if depth > 100:
        raise TypeError("return value exceeds the supported JSON depth")
    if value is None or type(value) in (str, bool):
        return
    if type(value) is int:
        if abs(value) > 9007199254740991:
            raise TypeError("return value contains an integer outside the exact JSON number range")
        return
    if type(value) is float:
        if not _dsh_math.isfinite(value):
            raise TypeError("return value contains a non-finite number")
        return
    if type(value) not in (list, dict):
        raise TypeError(f"return value contains unsupported {type(value).__name__}")
    identity = id(value)
    if identity in ancestors:
        raise TypeError("return value contains a cycle")
    ancestors.add(identity)
    if type(value) is list:
        for item in value:
            _dsh_validate_json(item, depth + 1, ancestors)
    else:
        for key, item in value.items():
            if type(key) is not str:
                raise TypeError("return value object keys must be strings")
            _dsh_validate_json(item, depth + 1, ancestors)
    ancestors.remove(identity)

async def _dsh_ptc_entry():
    reader, writer = await _dsh_asyncio.open_connection('127.0.0.1', _DSH_PORT)
    pending = {}
    next_id = 0

    async def send_msg(obj):
        line = _dsh_json.dumps(obj, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\\n"
        writer.write(line.encode('utf-8'))
        await writer.drain()

    await send_msg({'type': 'auth', 'token': _DSH_TOKEN})

    async def reader_loop():
        while True:
            raw = await reader.readline()
            if not raw:
                for fut in list(pending.values()):
                    if not fut.done():
                        fut.set_exception(RuntimeError('PTC host bridge closed.'))
                pending.clear()
                break
            msg = _dsh_json.loads(raw.decode('utf-8'))
            cid = msg.get('id')
            fut = pending.pop(cid, None)
            if fut is None or fut.done():
                continue
            if msg.get('type') == 'binding.result':
                fut.set_result(msg.get('valueJSON', 'null'))
            else:
                fut.set_exception(RuntimeError(str(msg.get('message', 'Tool call failed.'))))

    reader_task = _dsh_asyncio.create_task(reader_loop())

    async def call_host(namespace, name, args):
        nonlocal next_id
        args_json = _dsh_json.dumps(args, ensure_ascii=False, allow_nan=False, separators=(",", ":"))
        if len(args_json) > 262144:
            raise ValueError('Tool arguments must be JSON under the 256 KiB limit.')
        next_id += 1
        cid = next_id
        fut = _dsh_asyncio.get_running_loop().create_future()
        pending[cid] = fut
        await send_msg({'type': 'binding.call', 'id': cid, 'global': namespace, 'name': name, 'argsJSON': args_json})
        value_json = await fut
        return _dsh_json.loads(value_json)

    def make_error_type(err_name, member):
        def initialize(self, member_name, message):
            Exception.__init__(self, message)
            setattr(self, member, member_name)
        return type(err_name, (Exception,), {'__init__': initialize})

    class _Namespace:
        def __init__(self, ns, names, err_type=None):
            self._ns = ns
            self._names = frozenset(names)
            self._err_type = err_type
        def __getattribute__(self, item):
            if not item.startswith('__'):
                names = object.__getattribute__(self, '_names')
                if item in names:
                    return object.__getattribute__(self, '__getitem__')(item)
            return object.__getattribute__(self, item)
        def __getattr__(self, item):
            return self[item]
        def __getitem__(self, item):
            names = object.__getattribute__(self, '_names')
            ns = object.__getattribute__(self, '_ns')
            err_type = object.__getattribute__(self, '_err_type')
            if item not in names:
                raise AttributeError(f"Tool {item!r} is not available in this run.")
            async def invoke(args=None):
                try:
                    return await call_host(ns, item, args)
                except Exception as exc:
                    if err_type is None or isinstance(exc, err_type):
                        raise
                    raise err_type(item, str(exc)) from exc
            return invoke

    def _dsh_inspect(*values):
        parts = []
        for v in values:
            if isinstance(v, str):
                parts.append(v)
            else:
                try:
                    parts.append(_dsh_json.dumps(v, ensure_ascii=False, indent=2))
                except Exception:
                    parts.append(repr(v))
        if parts:
            print(' '.join(parts))

    safe_builtins = {k: getattr(_dsh_builtins, k) for k in _DSH_SAFE_BUILTINS_NAMES if hasattr(_dsh_builtins, k)}
    safe_builtins['__import__'] = _dsh_safe_import
    sandbox_globals = {
        '__builtins__': safe_builtins,
        '__name__': '__dsbot_ptc__',
        'asyncio': _dsh_asyncio,
        'inspect': _dsh_inspect,
    }
    for b in _DSH_BINDINGS:
        err_spec = b.get('errorClass')
        err_type = None
        if err_spec is not None:
            err_type = make_error_type(err_spec['name'], err_spec['memberNameProperty'])
            sandbox_globals[err_spec['name']] = err_type
        sandbox_globals[b['global']] = _Namespace(b['global'], b['names'], err_type)

    source = _dsh_textwrap.dedent(_DSH_PROGRAM)
    if not source.strip():
        await send_msg({'type': 'completed', 'error': {'kind': 'exception', 'message': 'PTC Python program body is empty.'}})
        reader_task.cancel()
        writer.close()
        return

    fn_source = 'async def __dsh_main__():\\n' + '\\n'.join(('    ' + line if line else '') for line in source.splitlines()) + '\\n'
    out_buf = _dsh_io.StringIO()
    old_out, old_err = _dsh_sys.stdout, _dsh_sys.stderr
    _dsh_sys.stdout = out_buf
    _dsh_sys.stderr = out_buf
    try:
        exec(compile(fn_source, '<dsbot-ptc>', 'exec'), sandbox_globals, sandbox_globals)
        result = await sandbox_globals['__dsh_main__']()
        logs = out_buf.getvalue()[:32000]
        if result is None:
            await send_msg({'type': 'completed', 'hasValue': False, 'logs': logs})
        else:
            _dsh_validate_json(result)
            await send_msg({'type': 'completed', 'hasValue': True, 'value': result, 'logs': logs})
    except BaseException as exc:
        logs = out_buf.getvalue()[:32000]
        detail = _dsh_traceback.format_exc()[-4000:]
        await send_msg({'type': 'completed', 'error': {'kind': 'exception', 'message': detail}, 'logs': logs})
    finally:
        _dsh_sys.stdout = old_out
        _dsh_sys.stderr = old_err
        reader_task.cancel()
        writer.close()
        try:
            await writer.wait_closed()
        except Exception:
            pass

_dsh_asyncio.run(_dsh_ptc_entry())
`
}

/** Offline Python PTC backend: uses native CPython 3.15 loopback bridge on iOS host, and Pyodide Worker on desktop/CI. */
export class IOSPythonPtcRuntime extends PtcRuntime {
  constructor(ctx) {
    super(ctx)
    this._jobs = new Set()
  }

  // Upstream @deepseek-ai/dsh-tool-executor-ptc 0.2.3-alpha.2 asserts
  // `runtime.language === 'typescript'` inside requireRuntimeLanguage().
  // IOSPtcExecutor reads `executionLanguage` to render Python SDK guidance
  // while letting the upstream nested-call scheduler run cleanly.
  get language() { return 'typescript' }
  get executionLanguage() { return 'python' }
  get isolation() { return process.env.DS_BOT_IOS_HOST === '1' ? 'native-cpython-sandbox' : 'worker-thread' }
  get programFormat() { return 'function-body' }
  get retainsState() { return false }
  get sandboxMode() { return undefined }
  get timeout() { return { defaultMs: DEFAULT_TIMEOUT_MS, maxMs: MAX_TIMEOUT_MS } }
  get executionInstructions() {
    if (process.env.DS_BOT_IOS_HOST === '1') {
      return 'Write the body of an async Python function: top-level `await` and `return` are supported. `asyncio` and pure-compute stdlib modules (`json`, `math`, `re`, `statistics`, `collections`, `itertools`, `datetime`, `decimal`) are available; use `await asyncio.gather(...)` only for independent reads. Print or return a concise JSON-serializable result. Each run executes in an isolated stateless native CPython 3.15 sandbox with no direct file, process, or network access; call only the declared `tools[...]` bindings. Limited to 120 seconds, 16,000 source characters, 32,000 output characters, 60 nested tool calls, and 256 KiB total binding traffic.'
    }
    return 'Write the body of an async Python function: top-level `await` and `return` are supported. `asyncio` is available; use `await asyncio.gather(...)` only for independent reads. Print or return a concise result. Each run starts a fresh offline Python 3.13.2 interpreter with NumPy 2.2.5. Python has no app-file, process, network, or MCP binding; call only the declared `tools[...]` bindings. Each call requires approval and its nested tools keep their own permissions. The Worker is limited to 120 seconds, 256 MiB WebAssembly memory, 16,000 source characters, 32,000 output characters, 60 nested tool calls, and 256 KiB total binding traffic. Interpreter variables are cleared after every run.'
  }

  resolve(request) {
    if (typeof request?.program !== 'string' || !request.program.trim()
        || request.program.length > MAX_PROGRAM_CHARACTERS
        || Buffer.byteLength(request.program, 'utf8') > MAX_PROGRAM_BYTES
        || request.program.includes('\u0000')) {
      throw new TypeError('PTC Python source must be non-empty, contain no NUL, and fit within 16,000 characters.')
    }
    if (request.sandboxPolicy !== undefined) throw new TypeError('This PTC runtime has no direct host-file sandbox or escalation policy.')
    if (request.cwd !== undefined && typeof request.cwd !== 'string') throw new TypeError('PTC working directory must be a string.')
    const requestedTimeout = request.timeoutMs
    if (requestedTimeout !== undefined && requestedTimeout !== null
        && (!Number.isFinite(requestedTimeout) || requestedTimeout <= 0)) {
      throw new TypeError('PTC timeoutMs must be a positive finite number.')
    }
    const timeoutMs = requestedTimeout === null ? MAX_TIMEOUT_MS
      : Math.min(requestedTimeout ?? DEFAULT_TIMEOUT_MS, MAX_TIMEOUT_MS)
    pythonBindings(request.bindings)
    return {
      program: request.program,
      bindings: request.bindings,
      cwd: request.cwd ?? '/',
      timeoutMs,
      ...(request.signal ? { signal: request.signal } : {}),
    }
  }

  async _runNativeCPythonBridge(spec, safeBindings, releaseSlot) {
    let rpc
    try { rpc = iosHost()?.rpc } catch {}
    if (!rpc || typeof rpc.request !== 'function') {
      releaseSlot()
      return failure('protocol', 'Native CPython PTC bridge requires an active iOS host RPC channel.')
    }

    const token = crypto.randomBytes(32).toString('hex')
    const turnId = `ptc_${Date.now()}_${crypto.randomBytes(4).toString('hex')}`
    const jobs = this._jobs ?? (this._jobs = new Set())

    return new Promise((resolve) => {
      let settled = false
      let authenticated = false
      let activeSocket = null
      let bindingCalls = 0
      let bridgeBytes = 0
      let logs = ''
      let timer

      const server = net.createServer()
      const job = { stop: (message) => settle(failure('abort', message, logs)) }

      const cleanup = () => {
        clearTimeout(timer)
        spec.signal?.removeEventListener('abort', onAbort)
        try { activeSocket?.destroy() } catch {}
        try { server.close() } catch {}
        jobs.delete(job)
        releaseSlot()
      }
      const settle = (result) => {
        if (settled) return
        settled = true
        cleanup()
        resolve(result)
      }
      const onAbort = () => {
        void rpc.request('native.python.cancel', { botId: 'ptc', turnId }, 5_000).catch(() => {})
        settle(failure('abort', String(spec.signal?.reason ?? 'PTC run cancelled.'), logs))
      }

      server.on('connection', (sock) => {
        if (activeSocket) {
          sock.destroy()
          return
        }
        activeSocket = sock
        sock.on('error', (error) => {
          if (!settled) {
            settle(failure('protocol', `PTC loopback socket error: ${error?.message ?? String(error)}`, logs))
          }
        })
        let buf = ''
        const sendLine = (obj) => {
          if (!sock.destroyed) {
            try { sock.write(`${JSON.stringify(obj)}\n`) } catch {}
          }
        }
        sock.on('data', (chunk) => {
          buf += chunk.toString('utf8')
          if (buf.length > MAX_BRIDGE_BYTES * 2) {
            settle(failure('protocol', 'PTC bridge frame exceeded safety buffer.', logs))
            return
          }
          let nl
          while ((nl = buf.indexOf('\n')) >= 0) {
            const line = buf.slice(0, nl)
            buf = buf.slice(nl + 1)
            if (!line.trim()) continue
            let message
            try { message = JSON.parse(line) } catch {
              settle(failure('protocol', 'Invalid JSON frame from native CPython PTC bridge.', logs))
              return
            }
            if (!authenticated) {
              if (message?.type === 'auth' && message?.token === token) {
                authenticated = true
                continue
              }
              sock.destroy()
              settle(failure('protocol', 'Unauthorized PTC loopback connection rejected.', logs))
              return
            }
            if (message?.type === 'completed') {
              const combined = typeof message.logs === 'string' ? message.logs.slice(0, MAX_OUTPUT_CHARACTERS) : logs
              if (message.error) {
                settle(failure(message.error.kind === 'protocol' ? 'protocol' : 'exception', message.error.message, combined))
              } else if (message.hasValue && !isJsonValue(message.value)) {
                settle(failure('invalid-output', 'PTC Python returned a value outside the lossless JSON contract.', combined))
              } else if (message.hasValue && jsonByteLength(message.value) > MAX_BINDING_VALUE_BYTES) {
                settle(failure('output-limit', 'PTC Python return value exceeds the 96 KiB result limit.', combined))
              } else {
                settle({
                  output: formatPtcOutputBlocks(combined, message.hasValue === true, message.value),
                  logs: combined ? [combined] : [],
                  ...(message.hasValue ? { value: message.value } : {}),
                })
              }
              return
            }
            if (message?.type !== 'binding.call') continue
            bindingCalls += 1
            if (bindingCalls > MAX_BINDING_CALLS) {
              sendLine({ type: 'binding.error', id: message.id, message: 'run_code exceeded the iOS limit of 60 nested tool calls.' })
              continue
            }
            void (async () => {
              try {
                if (message.name === 'python_exec' || message.name === 'python_pkg') {
                  throw new Error(`Cannot invoke ${message.name} recursively from inside a native CPython PTC run (the interpreter is already executing this script). Run the Python computation directly inside run_code instead.`)
                }
                const namespace = spec.bindings.find((candidate) => candidate.global === message.global)
                const binding = namespace && Object.hasOwn(namespace.functions, message.name) ? namespace.functions[message.name] : undefined
                if (typeof binding !== 'function') throw new Error('This tool binding is not available to the current PTC run.')
                if (typeof message.argsJSON !== 'string' || Buffer.byteLength(message.argsJSON, 'utf8') > MAX_BINDING_VALUE_BYTES) {
                  throw new Error('PTC tool arguments must be JSON under the 96 KiB per-call limit.')
                }
                const args = JSON.parse(message.argsJSON)
                if (!isJsonValue(args)) throw new Error('PTC tool arguments must be lossless JSON.')
                const argumentBytes = Buffer.byteLength(message.argsJSON, 'utf8')
                bridgeBytes += argumentBytes
                if (!Number.isFinite(argumentBytes) || bridgeBytes > MAX_BRIDGE_BYTES) {
                  throw new Error('PTC tool calls exceeded the 256 KiB total binding traffic limit.')
                }
                const value = unwrapBindingResult(await binding(args))
                if (!isJsonValue(value)) throw new Error('PTC tool returned a value outside the lossless JSON contract.')
                const valueJSON = JSON.stringify(value)
                const valueBytes = Buffer.byteLength(valueJSON, 'utf8')
                bridgeBytes += valueBytes
                if (!Number.isFinite(valueBytes) || valueBytes > MAX_BINDING_VALUE_BYTES || bridgeBytes > MAX_BRIDGE_BYTES) {
                  throw new Error('PTC tool result exceeded the iOS per-call or total binding traffic limit. Use a narrower search or read smaller files.')
                }
                sendLine({ type: 'binding.result', id: message.id, valueJSON })
              } catch (error) {
                const text = error instanceof Error ? error.message : String(error)
                sendLine({ type: 'binding.error', id: message.id, message: text.slice(0, 4_000) })
              }
            })()
          }
        })
      })

      server.once('error', (error) => settle(failure('protocol', error.message, logs)))
      server.listen(0, '127.0.0.1', () => {
        const addr = server.address()
        const port = typeof addr === 'object' && addr ? addr.port : 0
        if (!port) {
          settle(failure('protocol', 'Failed to bind native CPython PTC loopback port.', logs))
          return
        }
        jobs.add(job)
        timer = setTimeout(() => {
          void rpc.request('native.python.cancel', { botId: 'ptc', turnId }, 5_000).catch(() => {})
          settle(failure('timeout', `PTC Python exceeded its ${spec.timeoutMs / 1_000}-second execution limit.`, logs))
        }, spec.timeoutMs)
        timer.unref?.()
        spec.signal?.addEventListener('abort', onAbort, { once: true })
        if (spec.signal?.aborted) {
          onAbort()
          return
        }

        const bootstrapCode = buildNativeCPythonPtcBootstrap({
          port,
          token,
          bindings: safeBindings,
          program: spec.program,
        })
        void rpc.request('native.python.execute', {
          code: bootstrapCode,
          botId: 'ptc',
          turnId,
          timeoutMs: spec.timeoutMs,
          stateful: false,
          reset: false,
        }, spec.timeoutMs + 15_000).then((res) => {
          if (settled) return
          const detail = res?.error || res?.output || 'Native CPython PTC execution finished without a completion frame.'
          settle(failure('exception', String(detail), logs))
        }).catch((error) => {
          if (settled) return
          settle(failure('worker-exit', error instanceof Error ? error.message : String(error), logs))
        })
      })
    })
  }

  async run(spec) {
    if (spec.signal?.aborted) return failure('abort', String(spec.signal.reason ?? 'PTC run cancelled.'))
    const releaseSlot = await acquireIOSPythonWorker({ signal: spec.signal, timeoutMs: 30_000 })
    if (!releaseSlot) {
      if (spec.signal?.aborted) return failure('abort', String(spec.signal.reason ?? 'PTC run cancelled.'))
      return failure('exception', 'The local Python runtime is busy with another isolated execution; retry after it finishes.')
    }

    let safeBindings
    try { safeBindings = pythonBindings(spec.bindings) } catch (error) {
      releaseSlot()
      return failure('protocol', error instanceof Error ? error.message : String(error))
    }

    if (process.env.DS_BOT_IOS_HOST === '1') {
      return this._runNativeCPythonBridge(spec, safeBindings, releaseSlot)
    }

    const jobs = this._jobs ?? (this._jobs = new Set())

    return new Promise((resolve) => {
      let worker
      let settled = false
      let timer
      let bindingCalls = 0
      let bridgeBytes = 0
      let logs = ''
      let logsTruncated = false
      const job = { stop: (message) => settle(failure('abort', message, logs)) }
      const cleanup = async () => {
        clearTimeout(timer)
        spec.signal?.removeEventListener('abort', onAbort)
        try { await worker?.terminate() } catch { /* worker teardown must not mask its PTC outcome */ }
        jobs.delete(job)
        releaseSlot()
      }
      const settle = (result) => {
        if (settled) return
        settled = true
        void cleanup().then(() => resolve(result))
      }
      const onAbort = () => settle(failure('abort', String(spec.signal?.reason ?? 'PTC run cancelled.'), logs))

      try {
        worker = new Worker(new URL('./ios-ptc-python-worker.mjs', import.meta.url), {
          workerData: { program: spec.program, bindings: safeBindings, runtimeDirectory: PYTHON_RUNTIME_DIRECTORY },
          resourceLimits: { maxOldGenerationSizeMb: 128, maxYoungGenerationSizeMb: 32, stackSizeMb: 4 },
        })
        jobs.add(job)
        worker.on('message', (message) => {
          if (message?.type === 'stdout') {
            const text = String(message.text ?? '')
            const remaining = MAX_OUTPUT_CHARACTERS - logs.length
            if (remaining > 0) logs += text.slice(0, remaining)
            if (text.length > remaining) logsTruncated = true
            return
          }
          if (message?.type === 'completed') {
            const combined = logsTruncated || message.outputTruncated === true
              ? `${logs.slice(0, Math.max(0, MAX_OUTPUT_CHARACTERS - 28))}\n[输出已截断至 32,000 字符]`
              : logs
            if (message.error) settle(failure(message.error.kind === 'protocol' ? 'protocol' : 'exception', message.error.message, combined))
            else if (message.hasValue && !isJsonValue(message.value)) settle(failure('invalid-output', 'PTC Python returned a value outside the lossless JSON contract.', combined))
            else if (message.hasValue && jsonByteLength(message.value) > MAX_BINDING_VALUE_BYTES) settle(failure('output-limit', 'PTC Python return value exceeds the 96 KiB result limit.', combined))
            else {
              settle({
                output: formatPtcOutputBlocks(combined, message.hasValue === true, message.value),
                logs: combined ? [combined] : [],
                ...(message.hasValue ? { value: message.value } : {}),
              })
            }
            return
          }
          if (message?.type !== 'binding.call') return
          bindingCalls += 1
          if (bindingCalls > MAX_BINDING_CALLS) {
            worker.postMessage({ type: 'binding.error', id: message.id, message: 'run_code exceeded the iOS limit of 60 nested tool calls.' })
            return
          }
          void (async () => {
            try {
              const namespace = spec.bindings.find((candidate) => candidate.global === message.global)
              const binding = namespace && Object.hasOwn(namespace.functions, message.name) ? namespace.functions[message.name] : undefined
              if (typeof binding !== 'function') throw new Error('This tool binding is not available to the current PTC run.')
              if (typeof message.argsJSON !== 'string' || Buffer.byteLength(message.argsJSON, 'utf8') > MAX_BINDING_VALUE_BYTES) {
                throw new Error('PTC tool arguments must be JSON under the 96 KiB per-call limit.')
              }
              const args = JSON.parse(message.argsJSON)
              if (!isJsonValue(args)) throw new Error('PTC tool arguments must be lossless JSON.')
              const argumentBytes = Buffer.byteLength(message.argsJSON, 'utf8')
              bridgeBytes += argumentBytes
              if (!Number.isFinite(argumentBytes) || bridgeBytes > MAX_BRIDGE_BYTES) throw new Error('PTC tool calls exceeded the 256 KiB total binding traffic limit.')
              const value = unwrapBindingResult(await binding(args))
              if (!isJsonValue(value)) throw new Error('PTC tool returned a value outside the lossless JSON contract.')
              const valueJSON = JSON.stringify(value)
              const valueBytes = Buffer.byteLength(valueJSON, 'utf8')
              bridgeBytes += valueBytes
              if (!Number.isFinite(valueBytes) || valueBytes > MAX_BINDING_VALUE_BYTES || bridgeBytes > MAX_BRIDGE_BYTES) {
                throw new Error('PTC tool result exceeded the iOS per-call or total binding traffic limit. Use a narrower search or read smaller files.')
              }
              try { worker.postMessage({ type: 'binding.result', id: message.id, valueJSON }) } catch { /* run is already settling */ }
            } catch (error) {
              const text = error instanceof Error ? error.message : String(error)
              try { worker.postMessage({ type: 'binding.error', id: message.id, message: text.slice(0, 4_000) }) } catch { /* run is already settling */ }
            }
          })()
        })
        worker.once('error', (error) => settle(failure('worker-exit', error.message, logs)))
        worker.once('exit', (code) => {
          if (!settled) settle(failure('worker-exit', `Local PTC Python worker exited unexpectedly (${code}).`, logs))
        })
        timer = setTimeout(() => settle(failure('timeout', `PTC Python exceeded its ${spec.timeoutMs / 1_000}-second execution limit.`, logs)), spec.timeoutMs)
        timer.unref?.()
        spec.signal?.addEventListener('abort', onAbort, { once: true })
        if (spec.signal?.aborted) onAbort()
      } catch (error) {
        settle(failure('worker-exit', error instanceof Error ? error.message : String(error), logs))
      }
    })
  }

  async release(_owner) {
    // This provider is intentionally stateless; each run owns a fresh Worker or CPython namespace.
  }

  async dispose() {
    const jobs = this._jobs ?? new Set()
    for (const job of [...jobs]) job.stop('PTC Python runtime stopped.')
    while (jobs.size) await new Promise((resolve) => setTimeout(resolve, 0))
  }
}

export const name = 'dsbot-ios-python-ptc-runtime'
export const inject = []

export function apply(ctx) {
  const runtime = new IOSPythonPtcRuntime(ctx)
  ctx.effect(() => async () => runtime.dispose(), 'dsbot-ios.python-ptc-runtime')
}

export default { name, inject, apply }
