import { randomUUID } from 'node:crypto'
import path from 'node:path'
import { defineTool } from '@deepseek-ai/dsh-tools'
import { iosHost } from './index.mjs'
import { cancelIOSPythonExecution, executeIOSPython, cancelAllIOSPythonExecutions } from './python-execution.mjs'
import { getOptionalService, isPrivateSession, resolveSessionBridgeContext } from './turn-context.mjs'
import { appendArtifactSummary, diffWorkspaceArtifacts, snapshotWorkspaceArtifacts } from './workspace-artifacts.mjs'

export { cancelIOSPythonExecution, executeIOSPython, cancelAllIOSPythonExecutions }

const outputSchema = {
  type: 'object',
  properties: { output: { type: 'string', required: true } },
  additionalProperties: false,
}

function resolveFilesDir() {
  try {
    const base = iosHost()?.workspace || process.env.DS_BOT_WORKSPACE || process.env.DSH_HOME || ''
    if (!base) return ''
    return path.basename(base) === 'files' ? base : path.join(base, 'files')
  } catch {
    return ''
  }
}

export function mountIOSPythonTool(ctx) {
  const remove = ctx.tools.register(defineTool({
    name: 'python_exec',
    description: 'Run in-process native CPython 3.15 (Route C) on iOS with working directory set to the host `files/` folder (`os.getcwd()` / `os.environ["WORKSPACE"]`; note: `/workspace` is iSH-only, not Python). Use tempfile.TemporaryDirectory() for scratch space. Never hardcode /tmp on iOS. Use dt.resolve_path(guest_path), dt.ish_path(host_path), and with dt.scratch_dir() as tmp: for disposable files. Pre-installs pure-Python `dsbot_toolkit` (`import dsbot_toolkit as dt`: `dt.http_request(url, timeout=15)` returns a `dict` with `status`/`body`/`headers`/`ok`, NOT a Response object; `dt.dns_resolve(host, doh=True)` detects iOS VPN Fake-IP 198.18.x.x and supports DoH; `dt.tcp_probe(host, ports, timeout=2.0)` and `dt.dir_probe(base_url, paths, timeout=8)` accept either a single value or list and use seconds for `timeout`, with `timeout_ms` also accepted). Supports persistent pure-Python `site-packages` (`python_pkg`), AST final-expression auto-printing, stateful session REPL (`stateful=true` default, `reset=true` to clear), and outbound HTTP/HTTPS with certificate verification enabled in the toolkit. A certificate error is not proof of a proxy or an outage. Note: executes inside the iOS app sandbox (not restricted by DSH file-tool workspace fences).',
    parameters: {
      purpose: { type: 'string', description: 'Briefly describe the concrete task and target in the user language. Put purpose before code. This label is displayed in the conversation; it is not evidence of success.' },
      code: { type: 'string', required: true, description: 'Python source code, up to 16,000 characters.' },
      timeoutSeconds: { type: 'number', description: 'Optional execution timeout in seconds (5–90, default 45).' },
      stateful: { type: 'boolean', description: 'Keep Python REPL variables across turns in this session (default true).' },
      reset: { type: 'boolean', description: 'Reset this session REPL namespace before running (default false).' },
    },
    output: { schema: outputSchema, render: (_args, value) => [{ type: 'text', text: value.output }] },
    // Allow 60s approval, 30s native queue, 90s execution and RPC overhead.
    timeoutMs: 200_000,
    async execute(args, exec) {
      const { rpc, runtime } = iosHost()
      const session = exec?.agent?.session
      const sessionId = session?.id ?? ''
      const bridgeCtx = resolveSessionBridgeContext(ctx, runtime, session)
      if (bridgeCtx && isPrivateSession(runtime, bridgeCtx.rootSessionId)) {
        throw new Error('私密会话已禁止执行 Python 代码。')
      }
      if (bridgeCtx?.permissionMode === 'readOnly') {
        throw new Error('只读保护模式已拦截 python_exec。')
      }
      const filesDir = resolveFilesDir()
      const beforeArtifacts = snapshotWorkspaceArtifacts(filesDir)
      const rawTimeout = Number(args?.timeoutSeconds ?? 45)
      const timeoutMs = Number.isFinite(rawTimeout)
        ? Math.max(5, Math.min(90, Math.floor(rawTimeout))) * 1_000
        : 45_000
      const stateful = args?.stateful !== false
      const reset = Boolean(args?.reset)
      if (args?.insecureTls === true) throw new Error("TLS certificate verification cannot be disabled by python_exec.")
      const rawCode = String(args?.code ?? '')
      if (!rawCode.trim() || rawCode.length > 16_000 || rawCode.includes('\u0000')) {
        throw new Error('Python source must be non-empty and within 16,000 characters.')
      }
      const code = rawCode

      if (bridgeCtx?.active && !bridgeCtx.active.done) {
        const result = await rpc.request('native.tool.execute', {
          name: 'python_exec',
          args: { ...args, code, timeoutSeconds: Math.floor(timeoutMs / 1000), stateful, reset },
          botId: bridgeCtx.botId,
          sessionId: bridgeCtx.botId,
          turnId: bridgeCtx.turnId,
          isGroup: bridgeCtx.isGroup,
        }, timeoutMs + 25_000 + 10 * 60 * 1000, exec.signal)
        if (result.isError || (Number.isInteger(result.exitCode) && result.exitCode !== 0)) {
          throw Object.assign(new Error(result.output || 'Python execution failed'), { errorKind: result?.errorKind })
        }
        const changed = diffWorkspaceArtifacts(filesDir, beforeArtifacts)
        return { output: appendArtifactSummary(String(result.output ?? ''), changed) }
      }
      const approvalService = getOptionalService(ctx, 'approval')
      const needsApproval = bridgeCtx?.permissionMode !== 'autoReview'
      if (needsApproval) {
        if (!approvalService || typeof approvalService.request !== 'function') {
          throw new Error('Python execution approval service is unavailable.')
        }
        const outcome = await approvalService.request({
          agent: exec.agent,
          toolName: 'python_exec',
          ...(exec.callId ? { callId: exec.callId } : {}),
          reason: `Run native CPython 3.15 code (${code.length} chars)`,
          displayReason: `允许在本机 CPython 3.15 运行以下 Python 代码？代码可访问应用容器文件和网络。\n\n${code}`,
          signal: exec.signal,
        })
        if (outcome !== 'allowed-once' && outcome !== 'allowed-session') {
          throw new Error('User did not approve python_exec')
        }
      }
      const res = await executeIOSPython({
        code,
        botId: bridgeCtx?.botId ?? sessionId,
        turnId: randomUUID(),
        timeoutMs,
        stateful,
        reset,
        signal: exec.signal,
      })
      const changed = diffWorkspaceArtifacts(filesDir, beforeArtifacts)
      return { output: appendArtifactSummary(String(res?.output ?? ''), changed) }
    },
  }))
  ctx.effect(() => () => remove?.(), 'dsbot-ios.python-tool')
}
