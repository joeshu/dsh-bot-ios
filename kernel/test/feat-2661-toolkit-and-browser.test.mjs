import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { execFileSync } from 'node:child_process'

const repoRoot = resolve(import.meta.dirname, '..', '..')
const readRepo = (rel) => readFileSync(resolve(repoRoot, rel), 'utf8')

function extractEmbeddedToolkitPython() {
  const swift = readRepo('ios/Sources/Runtime/EmbeddedPythonRunner.swift')
  assert.match(swift, /toolkitVersionMarker\s*=\s*"# dsbot_toolkit v5"/)
  const marker = '        let source = """\n'
  const start = swift.indexOf(marker)
  assert.notEqual(start, -1, 'dsbot_toolkit multiline source should exist')
  const bodyStart = start + marker.length
  const end = swift.indexOf('\n        """', bodyStart)
  assert.notEqual(end, -1, 'dsbot_toolkit closing delimiter should exist')
  const raw = swift.slice(bodyStart, end)
  return raw
    .split('\n')
    .map((line) => (line.startsWith('        ') ? line.slice(8) : line))
    .join('\n')
    .replaceAll('\\(toolkitVersionMarker)', '# dsbot_toolkit v5')
    .replaceAll('\\\\', '\\')
}

test('dsbot_toolkit v5 executes cleanly in Python with Fake-IP detection, timeout_ms, and scalar ports/paths tolerance', () => {
  const toolkitPy = extractEmbeddedToolkitPython()
  const harness = `
import json, types, socket
ns = {}
exec(${JSON.stringify(toolkitPy)}, ns)

assert ns["_is_fake_ip"]("198.18.1.176") is True
assert ns["_is_fake_ip"]("198.19.255.254") is True
assert ns["_is_fake_ip"]("93.184.216.34") is False
assert ns["_is_fake_ip"]("127.0.0.1") is False
assert ns["_is_fake_ip"]("not-an-ip") is False

assert abs(ns["_resolve_timeout_seconds"](15, 2500) - 2.5) < 1e-6
assert abs(ns["_resolve_timeout_seconds"](None, None, default=8.0) - 8.0) < 1e-6
assert abs(ns["_resolve_timeout_seconds"](5, None) - 5.0) < 1e-6

# Scalar port tolerance (int and numeric string) + timeout_ms keyword
tcp_int = ns["tcp_probe"]("127.0.0.1", 1, timeout_ms=50)
assert tcp_int["checked"] == 1
tcp_str = ns["tcp_probe"]("127.0.0.1", "1", timeout_ms=50)
assert tcp_str["checked"] == 1

# Scalar path tolerance (must NOT iterate characters of "/robots.txt")
dir_res = ns["dir_probe"]("http://127.0.0.1:1", "/robots.txt", timeout_ms=50)
assert dir_res["checked"] == 1

# Mock getaddrinfo returning Fake-IP 198.18.1.176
orig_getaddrinfo = socket.getaddrinfo
try:
    socket.getaddrinfo = lambda host, port, *a, **kw: [
        (socket.AF_INET, socket.SOCK_STREAM, 6, "", ("198.18.1.176", 0))
    ]
    dns_res = ns["dns_resolve"]("example.com", doh=False, timeout_ms=1000)
    assert dns_res["fake_ip_detected"] is True
    assert "198.18.1.176" in dns_res["addresses"]
    assert "doh=True" in dns_res.get("note", "")
finally:
    socket.getaddrinfo = orig_getaddrinfo

# Verify timeout_ms signature on http_request and http_head
import inspect
for fn_name in ("http_request", "http_head", "dir_probe", "tcp_probe", "dns_resolve"):
    sig = inspect.signature(ns[fn_name])
    assert "timeout_ms" in sig.parameters, f"{fn_name} missing timeout_ms"

print(json.dumps({"ok": True}))
`
  const out = execFileSync('python3', ['-c', harness], { encoding: 'utf8' })
  const parsed = JSON.parse(out.trim())
  assert.equal(parsed.ok, true)
})

test('ios-python-tool.mjs documents timeout_ms, scalar/list tolerance, and dns_resolve(doh=True)', () => {
  const src = readRepo('kernel/runtime/ios-host-package/ios-python-tool.mjs')
  assert.match(src, /timeout_ms/)
  assert.match(src, /dns_resolve\(host,\s*doh=True\)/)
  assert.match(src, /tcp_probe/)
  assert.match(src, /dir_probe/)
})

test('native-tools.mjs registers browser_search, browser_forward, browser_reload and ios_runtime_inspect skills.note', () => {
  const src = readRepo('kernel/runtime/ios-host-package/native-tools.mjs')
  assert.match(src, /name:\s*['"]browser_search['"]/)
  assert.match(src, /name:\s*['"]browser_forward['"]/)
  assert.match(src, /name:\s*['"]browser_reload['"]/)
  assert.match(src, /runBrowserAction\(['"]search['"]/)
  assert.match(src, /runBrowserAction\(['"]forward['"]/)
  assert.match(src, /runBrowserAction\(['"]reload['"]/)
  assert.match(src, /registeredCount/)
  assert.match(src, /diskCount/)
  assert.match(src, /dsh-purge-safe/)
})

test('dsh-ios-entry.mjs allowlists and prompts browser_search, browser_forward, browser_reload', () => {
  const src = readRepo('kernel/runtime/dsh-ios-entry.mjs')
  assert.match(src, /'browser_search'/)
  assert.match(src, /'browser_forward'/)
  assert.match(src, /'browser_reload'/)
  assert.match(src, /browser_search.*bing|bing.*browser_search/s)
})

test('Swift browser control, search bar, live Bot banner, labels, and tool toggle group stay wired', () => {
  const controller = readRepo('ios/Sources/Bridge/AgentBrowserController.swift')
  assert.match(controller, /@Published public private\(set\) var isBotActive: Bool = false/)
  assert.match(controller, /func buildSearchURL\(query: String, engine: String = "bing"\)/)
  assert.match(controller, /case "search":/)
  assert.match(controller, /case "forward":/)
  assert.match(controller, /case "reload":/)
  assert.match(controller, /let mutatingOrNavActions: Set<String> = \[[^\]]*"search"[^\]]*"forward"[^\]]*"reload"/)

  const browserView = readRepo('ios/Sources/UI/AgentBrowserView.swift')
  assert.match(browserView, /搜索关键词或输入 HTTPS 网址/)
  assert.match(browserView, /\.keyboardType\(\.webSearch\)/)

  const chatView = readRepo('ios/Sources/UI/ChatView.swift')
  assert.match(chatView, /browserController\.isBotActive/)
  assert.match(chatView, /内置浏览器 · Bot 正在控制页面/)
  assert.match(chatView, /实时查看 \/ 接管/)

  const models = readRepo('ios/Sources/Runtime/AgentModels.swift')
  assert.match(models, /case "browser_search":/)
  assert.match(models, /case "browser_forward":/)
  assert.match(models, /case "browser_reload":/)

  const plugins = readRepo('ios/Sources/UI/ChatSessionTrajectoryAndPlugins.swift')
  const matches = plugins.match(/"browser_search"[\s\S]*?"browser_forward"[\s\S]*?"browser_reload"/g) || []
  assert.ok(matches.length >= 2, 'browser_search/forward/reload should appear in both enable and disable toggle lists')
})
