import { PtcExecutor } from '@deepseek-ai/dsh-tool-executor-ptc'
import { iosHost } from './index.mjs'

/** PTC executor with a full-source native approval and preset-unload cancellation. */
export class IOSPtcExecutor extends PtcExecutor {
  constructor(ctx, config) {
    super(ctx, config)
    this._transport = undefined
    this._runs = new Set()
    this._seenCallIds = new Map()
    this.ptcMode = config?.ptcMode === 'node-vm' ? 'node-vm' : 'pyodide'
  }

  _disambiguateCallId(sessionId, rawCallId) {
    const key = `${sessionId}:${rawCallId}`
    const count = this._seenCallIds.get(key) ?? 0
    this._seenCallIds.set(key, count + 1)
    if (this._seenCallIds.size > 512) {
      const oldest = this._seenCallIds.keys().next().value
      if (oldest !== undefined) this._seenCallIds.delete(oldest)
    }
    return count === 0 ? rawCallId : `${rawCallId}#r${count}`
  }

  _isPythonRuntime() {
    return this.ctx.get('ptcRuntime')?.executionLanguage === 'python'
  }

  renderSdk(tools) {
    const rendered = super.renderSdk(tools)
    if (!this._isPythonRuntime()) return rendered
    const sdkStart = rendered.indexOf('```ts')
    const declarations = sdkStart >= 0 ? rendered.slice(sdkStart) : rendered
    return [
      '## Writing Python code for run_code',
      '',
      '`run_code` takes two required arguments: `code`, the body of an async Python function (top-level `await` and `return` are supported), and `description`, a short summary of what the program does. The declarations below describe the available `tools` SDK bindings and their JSON argument/result shapes. Only `run_code` can be called directly as a tool; invoke every declared binding from inside Python.',
      '',
      'Inside the Python program:',
      '- Call tools as `await tools.name(args)` — bracket access for hyphenated/exotic names: `await tools["my-tool"](args)`. Pass a JSON-serializable `dict` for `args`.',
      '- A failed tool call raises `ToolCallError`, whose `toolName` identifies the failed tool and whose message explains why — wrap in `try: ... except ToolCallError as e:` to handle and continue.',
      '- Independent read-only calls may overlap under `await asyncio.gather(...)`. Sequence mutating or dependent calls with `await`.',
      '- Output selected results with `print(...)`, `inspect(...)`, or `return <json-value>`. Do NOT call `tools.python_exec` recursively from inside `run_code`; run pure Python computation directly in `run_code`.',
      '',
      'Program-only SDK bindings (TypeScript type signatures show the JSON argument/return shapes):',
      '',
      declarations,
    ].join('\n')
  }

  requirePtcTransport() {
    if (this._transport) return this._transport
    const base = super.requirePtcTransport()
    const wrapper = Object.create(base)
    Object.defineProperty(wrapper, 'description', {
      enumerable: true,
      get: () => {
        if (!this._isPythonRuntime()) return base.description
        const runtime = this.ctx.get('ptcRuntime')
        const instructions = runtime?.executionInstructions || ''
        return `Execute an isolated async Python program against the available DSH tools. Takes two required arguments: \`code\`, the BODY of an async Python function (top-level \`await\` and \`return\` work), and \`description\`, a short summary of what the program does. Call tools as \`await tools.name(args)\` per the declarations in the system prompt. Output selected values with \`print(...)\`, \`inspect(...)\`, or \`return\`.${instructions ? ` ${instructions}` : ''}`
      },
    })
    Object.defineProperty(wrapper, 'parameters', {
      enumerable: true,
      get: () => {
        const schema = base.parameters
        if (!this._isPythonRuntime() || !schema || typeof schema !== 'object') return schema
        return {
          ...schema,
          properties: {
            ...(schema.properties || {}),
            ...(schema.properties?.code
              ? { code: { ...schema.properties.code, description: 'The program: the body of an async Python function (top-level `await` and `return` supported).' } }
              : {}),
          },
        }
      },
    })
    Object.defineProperty(wrapper, 'execute', {
      enumerable: true,
      value: (args, exec) => this._execute(base, args, exec),
    })
    this._transport = wrapper
    return wrapper
  }

  async _execute(base, args, exec) {
    const sessionId = exec?.agent?.session?.id
    if (typeof sessionId !== 'string' || !sessionId) throw new Error('PTC Python requires an Agent session.')
    if (exec.agent.session.header?.parentSession != null) {
      throw new Error('PTC Python is available to the owning Bot/Web session, not delegated agents.')
    }
    if (sessionId.startsWith('ios:')) {
      const { runtime } = iosHost()
      const active = runtime.activeTurns.get(sessionId)
      if (!active || active.done) throw new Error('PTC Python requires an active native iOS Bot turn.')
      if (active.toolsEnabled !== true) throw new Error('PTC Python is disabled because this Bot has disabled tool use.')
    }
    if (typeof args?.code !== 'string' || !args.code.trim() || args.code.length > 16_000
        || Buffer.byteLength(args.code, 'utf8') > 64_000 || args.code.includes('\u0000')) {
      throw new Error('PTC Python code must be non-empty, contain no NUL, and fit within 16,000 characters.')
    }
    if (!exec.callId) throw new Error('PTC Python requires a tool-call ID so its code approval can be audited.')

    const controller = new AbortController()
    const signals = [exec.signal, controller.signal].filter(Boolean)
    const signal = signals.length > 1 ? AbortSignal.any(signals) : controller.signal
    const run = { controller, task: undefined }
    const runs = this._runs ?? (this._runs = new Set())
    const task = (async () => {
      const outcome = await this.ctx.approval.request({
        agent: exec.agent,
        toolName: 'run_code',
        callId: exec.callId,
        reason: '本机隔离 Python PTC 程序需要完整源码审批；嵌套 DSH 工具仍按各自权限单独审批。',
        displayReason: {
          zh: `允许运行本机隔离 Python PTC 程序？该程序可按需调用列出的 DSH 工具；每个文件写入、联网或其他敏感工具仍单独审批。完整代码：\n\n${args.code}`,
          en: `Run this isolated local Python PTC program? It may call the listed DSH tools; file writes, network access, and other sensitive tools require their own approval. Full source:\n\n${args.code}`,
        },
        signal,
      })
      if (outcome !== 'allowed-once') throw new Error(outcome === 'cancelled'
        ? 'PTC Python run approval was cancelled.'
        : 'The user did not approve this PTC Python run.')
      signal.throwIfAborted()
      // Write-time guard against DSH 0.2.3-alpha.2 #14273 (repeated cross-turn PTC subCallId)
      const safeCallId = this._disambiguateCallId(sessionId, String(exec.callId))
      return base.execute(args, { ...exec, callId: safeCallId, signal })
    })()
    run.task = task
    runs.add(run)
    try { return await task } finally { runs.delete(run) }
  }

  async dispose() {
    const runs = this._runs ?? new Set()
    for (const run of runs) run.controller.abort(new Error('PTC executor scope ended.'))
    await Promise.allSettled([...runs].map((run) => run.task))
  }
}

export const name = 'dsbot-ios-ptc-python-executor'
export const inject = ['tools', 'systemPrompt', 'ptcRuntime', 'approval']

export function apply(ctx, config = {}) {
  const executor = new IOSPtcExecutor(ctx, {
    maxSubCallsPerMinute: 30,
    maxParallelSubCalls: 2,
    ...config,
  })
  ctx.tools.setExecutor(executor)
  ctx.effect(() => async () => {
    await executor.dispose()
  }, 'dsbot-ios.ptc-python-executor')
}

export default { name, inject, apply }
