import Foundation

/// Thread-safe Swift wrapper over `EmbeddedPythonBridge.c` (BeeWare `Python.xcframework`).
/// Provides isolated, bounded, cancellable native ARM64 CPython execution with zero WASM/JIT dependency.
public actor EmbeddedPythonRunner {
    struct ScriptFailure: LocalizedError {
        let exitCode: Int32
        let traceback: String
        let output: String
        var errorDescription: String? {
            let lastLine = traceback.split(separator: "\n").last ?? "Python 执行失败"
            let reason = String(lastLine.prefix(512))
            let hint = reason.contains("PermissionError") && reason.contains("/tmp/")
                ? "\niOS 原生 Python 请使用 tempfile.TemporaryDirectory()，与 iSH 共享文件请使用 WORKSPACE。"
                : ""
            let logs = output.isEmpty ? "" : "\n\n[stdout]\n" + output
            return "[Python Error (exit \(exitCode))]\n\(reason)\(hint)\n\(traceback)\(logs)"
        }
    }

    public static let shared = EmbeddedPythonRunner()

    public static var isAvailable: Bool {
        dsbot_python_runtime_available() == 1
    }

    private struct ActiveKey: Hashable {
        let sessionID: String
        let turnID: String
    }

    private struct WaitingExecution {
        let id: UUID
        let key: ActiveKey
        let continuation: CheckedContinuation<Void, Error>
    }

    private var activeExecution: (id: UUID, key: ActiveKey)?
    private var cancelledTurns = RecentTurnCancellations<ActiveKey>()
    private var waitingExecutions: [WaitingExecution] = []

    private func acquireExecution(id: UUID, key: ActiveKey, isScript: Bool = false) async throws {
        if isScript && cancelledTurns.contains(key) { throw CancellationError() }
        try Task.checkCancellation()
        if activeExecution == nil {
            dsbot_prepare_python_execution()
            activeExecution = (id, key)
            return
        }
        // Package maintenance has its own lifecycle. Only expire queued scripts.
        var timeout: Task<Void, Never>?
        if isScript {
            timeout = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                await self?.expireWaitingScript(id: id)
            }
        }
        defer { timeout?.cancel() }
        try await withCheckedThrowingContinuation { continuation in
            waitingExecutions.append(WaitingExecution(id: id, key: key, continuation: continuation))
        }
    }

    private func expireWaitingScript(id: UUID) {
        guard let index = waitingExecutions.firstIndex(where: { $0.id == id }) else { return }
        waitingExecutions.remove(at: index).continuation.resume(throwing: IPCFrameError.remoteError(
            code: -32000, message: "原生 Python 排队超过 30 秒，脚本尚未启动。请等当前任务完成后再试。"
        ))
    }

    private func releaseExecution(id: UUID) {
        guard activeExecution?.id == id else { return }
        activeExecution = nil
        if !waitingExecutions.isEmpty {
            let next = waitingExecutions.removeFirst()
            dsbot_prepare_python_execution()
            activeExecution = (next.id, next.key)
            next.continuation.resume()
        }
    }

    private func cancelExecution(id: UUID) {
        if let index = waitingExecutions.firstIndex(where: { $0.id == id }) {
            waitingExecutions.remove(at: index).continuation.resume(throwing: CancellationError())
        } else if activeExecution?.id == id {
            dsbot_cancel_python_execution()
        }
    }

    private var cancelledPackageUpdates: [UUID: Date] = [:]

    private var packageWorkerIDs: [UUID: UUID] = [:]
    private var exitedPackageWorkers: Set<UUID> = []

    public func beginPackageUpdate(id: UUID, workerID: UUID? = nil) async throws {
        if cancelledPackageUpdates.removeValue(forKey: id) != nil { throw CancellationError() }
        if let workerID {
            guard !exitedPackageWorkers.contains(workerID) else { throw CancellationError() }
            packageWorkerIDs[id] = workerID
        }
        do {
            try await acquireExecution(id: id, key: ActiveKey(sessionID: "__package_update__", turnID: id.uuidString))
            if let workerID, exitedPackageWorkers.contains(workerID) { throw CancellationError() }
        } catch {
            packageWorkerIDs.removeValue(forKey: id)
            releaseExecution(id: id)
            throw error
        }
    }

    public func retirePackageWorker(_ workerID: UUID) {
        exitedPackageWorkers.insert(workerID)
        let ids = packageWorkerIDs.filter { $0.value == workerID }.map(\.key)
        // Clear queued requests before releasing any active lease.
        let activeID = activeExecution?.id
        for id in ids where id != activeID { endPackageUpdate(id: id) }
        if let activeID, ids.contains(activeID) { endPackageUpdate(id: activeID) }
    }

    public func endPackageUpdate(id: UUID) {
        packageWorkerIDs.removeValue(forKey: id)
        if activeExecution?.id == id {
            releaseExecution(id: id)
        } else if let index = waitingExecutions.firstIndex(where: { $0.id == id }) {
            waitingExecutions.remove(at: index).continuation.resume(throwing: CancellationError())
        } else {
            let now = Date()
            cancelledPackageUpdates = cancelledPackageUpdates.filter { now.timeIntervalSince($0.value) < 600 }
            if cancelledPackageUpdates.count >= 1024, let oldest = cancelledPackageUpdates.min(by: { $0.value < $1.value })?.key {
                cancelledPackageUpdates.removeValue(forKey: oldest)
            }
            cancelledPackageUpdates[id] = now
        }
    }

    public func cancelPackageUpdates() {
        let waitingIDs = waitingExecutions.filter { $0.key.sessionID == "__package_update__" }.map(\.id)
        for id in waitingIDs { endPackageUpdate(id: id) }
        if let active = activeExecution, active.key.sessionID == "__package_update__" {
            endPackageUpdate(id: active.id)
        }
    }

    public func packageDirectory() async throws -> URL {
        let id = UUID()
        try await acquireExecution(id: id, key: ActiveKey(sessionID: "__package_directory__", turnID: id.uuidString))
        defer { releaseExecution(id: id) }
        guard let url = Self.resolvedSitePackagesURL() else {
            throw IPCFrameError.remoteError(code: -32000, message: "无法恢复 Python 软件包目录。")
        }
        return url
    }

    private static func resolvePythonHome() -> (home: String?, missingReason: String?) {
        guard let frameworksURL = Bundle.main.privateFrameworksURL else {
            return (nil, "App Bundle 缺少 PrivateFrameworks 目录。")
        }
        let fw = frameworksURL.appendingPathComponent("Python.framework", isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: fw.path) else {
            return (nil, "App Bundle 中缺少 Frameworks/Python.framework（请确认 Embed optional native Python.xcframework stdlib 构建阶段已执行）。")
        }
        let encodingsInit = fw
            .appendingPathComponent("lib", isDirectory: true)
            .appendingPathComponent("python3.15", isDirectory: true)
            .appendingPathComponent("encodings", isDirectory: true)
            .appendingPathComponent("__init__.py")
        guard fm.fileExists(atPath: encodingsInit.path) else {
            return (nil, "Frameworks/Python.framework 缺少 PEP 730 stdlib（lib/python3.15/encodings/__init__.py），请重新打包包含 stdlib 与 lib-dynload 的 Route C IPA。")
        }
        // m2: 只查 encodings 不够——扩展模块全丢时 encodings 还在，探针纯 Python 能过，
        // import _json/_socket 才会炸；PEP 730 使用 .fwork 重定向到顶层 Frameworks/pyext_*.framework。
        let dynloadDir = fw
            .appendingPathComponent("lib", isDirectory: true)
            .appendingPathComponent("python3.15", isDirectory: true)
            .appendingPathComponent("lib-dynload", isDirectory: true)
        let dynloadContents = (try? fm.contentsOfDirectory(atPath: dynloadDir.path)) ?? []
        guard dynloadContents.contains(where: { $0.hasSuffix(".fwork") || $0.hasSuffix(".so") }) else {
            return (nil, "Frameworks/Python.framework 缺少 PEP 730 lib-dynload 扩展模块（lib/python3.15/lib-dynload/*.fwork），请重新打包包含 68 个扩展模块的 Route C IPA。")
        }
        return (fw.path, nil)
    }

    /// Returns (and creates if needed) the persistent writable pure-Python site-packages directory.
    public static func resolvedSitePackagesURL() -> URL? {
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dsbotDirectory = appSupport.appendingPathComponent("DSBot", isDirectory: true)
        let pythonDirectory = dsbotDirectory.appendingPathComponent("Python", isDirectory: true)
        let dir = pythonDirectory.appendingPathComponent("site-packages", isDirectory: true)
        let backup = URL(fileURLWithPath: dir.path + ".dsbot-backup", isDirectory: true)
        do {
            if !Self.pathExists(dsbotDirectory, fileManager: fm) {
                try fm.createDirectory(at: dsbotDirectory, withIntermediateDirectories: true)
            }
            guard Self.isRegularDirectory(dsbotDirectory, fileManager: fm) else { return nil }
            if !Self.pathExists(pythonDirectory, fileManager: fm) {
                try fm.createDirectory(at: pythonDirectory, withIntermediateDirectories: true)
            }
            guard Self.isRegularDirectory(pythonDirectory, fileManager: fm) else { return nil }

            let retired = URL(fileURLWithPath: backup.path + ".cleanup", isDirectory: true)
            if Self.pathExists(retired, fileManager: fm) { try? fm.removeItem(at: retired) }
            if Self.pathExists(backup, fileManager: fm) {
                guard Self.isRegularDirectory(backup, fileManager: fm) else { return nil }
                if Self.pathExists(dir, fileManager: fm) {
                    guard Self.isRegularDirectory(dir, fileManager: fm) else { return nil }
                    try? fm.moveItem(at: backup, to: retired)
                    if Self.pathExists(retired, fileManager: fm) { try? fm.removeItem(at: retired) }
                } else {
                    try fm.moveItem(at: backup, to: dir)
                }
            }
            let staging = URL(fileURLWithPath: dir.path + ".dsbot-staging", isDirectory: true)
            if Self.pathExists(staging, fileManager: fm) { try? fm.removeItem(at: staging) }
            if !Self.pathExists(dir, fileManager: fm) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            }
            guard Self.isRegularDirectory(dir, fileManager: fm) else { return nil }
            return dir
        } catch {
            return nil
        }
    }

    private static func pathExists(_ url: URL, fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: url.path)) != nil
    }

    private static func isRegularDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    public func execute(
        code: String,
        sessionID: String,
        turnID: String,
        timeoutMilliseconds: Int = 45_000,
        workspace: URL? = nil,
        stateful: Bool = false,
        resetState: Bool = false
    ) async throws -> String {
        let execution = try await executeDetailed(
            code: code,
            sessionID: sessionID,
            turnID: turnID,
            timeoutMilliseconds: timeoutMilliseconds,
            workspace: workspace,
            stateful: stateful,
            resetState: resetState
        )
        if execution.exitCode != 0 || execution.error?.isEmpty == false {
            throw ScriptFailure(exitCode: execution.exitCode, traceback: execution.error ?? "", output: execution.output)
        }
        return execution.output.isEmpty ? "(无输出)" : execution.output
    }

    private final class PythonStreamCallbackBox: @unchecked Sendable {
        let onChunk: @Sendable (String) -> Void
        init(_ onChunk: @escaping @Sendable (String) -> Void) { self.onChunk = onChunk }
    }

    private static let toolkitVerificationLock = NSLock()
    private static var verifiedToolkitPaths: Set<String> = []

    /// Runs Python and returns structured `(output, error, exitCode)` without throwing `-32000`
    /// on normal Python runtime exceptions, so callers can present clean tracebacks instead of
    /// confusing them with IPC bridge crashes.
    public func executeDetailed(
        code: String,
        sessionID: String,
        turnID: String,
        timeoutMilliseconds: Int = 45_000,
        workspace: URL? = nil,
        stateful: Bool = false,
        resetState: Bool = false,
        onOutputChunk: (@Sendable (String) -> Void)? = nil
    ) async throws -> (output: String, error: String?, exitCode: Int32) {
        guard Self.isAvailable else {
            throw IPCFrameError.remoteError(
                code: -32000,
                message: "本机构建未链接原生 Python.xcframework（DSBOT_PYTHON_NATIVE_ENABLED=0）。请按 docs/PYTHON-XCFRAMEWORK-RUNBOOK.md 拉取 BeeWare Python-Apple-support 并启用静态链接。"
            )
        }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, code.utf8.count <= 64_000, !code.unicodeScalars.contains(where: { $0.value == 0 }) else {
            throw IPCFrameError.remoteError(code: -32602, message: "Python 代码不能为空、不能包含 NUL，且不能超过 64 KiB。")
        }
        let resolvedHome = Self.resolvePythonHome()
        guard let pythonHome = resolvedHome.home else {
            throw IPCFrameError.remoteError(
                code: -32000,
                message: resolvedHome.missingReason ?? "App Bundle 中缺少 Python.framework 或 PEP 730 stdlib。"
            )
        }

        let boundedTimeout = Int32(max(1_000, min(timeoutMilliseconds, 180_000)))
        let workspacePath: String = {
            guard let ws = workspace else { return "" }
            let filesDir = ws.appendingPathComponent("files", isDirectory: true)
            try? FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)
            return filesDir.path
        }()
        let statefulFlag: Int32 = stateful ? 1 : 0
        let resetFlag: Int32 = resetState ? 1 : 0

        let key = ActiveKey(sessionID: sessionID, turnID: turnID)
        let requestID = UUID()
        return try await withTaskCancellationHandler {
            try await acquireExecution(id: requestID, key: key, isScript: true)
            defer { releaseExecution(id: requestID) }
            guard !cancelledTurns.contains(key) else { throw CancellationError() }
            try Task.checkCancellation()
            guard let sitePackagesPath = Self.resolvedSitePackagesURL()?.path else {
                throw IPCFrameError.remoteError(code: -32000, message: "无法恢复 Python 软件包目录。")
            }
            Self.ensureToolkitInstalled(sitePackagesPath: sitePackagesPath)

            let lease = await MainActor.run {
                TriEngineMemoryArbiter.shared.requestLease(
                    engine: .nativePython,
                    sessionId: sessionID,
                    requestedMB: 48,
                    priority: .activeTool
                )
            }
            defer {
                if let lease {
                    Task { @MainActor in
                        TriEngineMemoryArbiter.shared.releaseLease(lease.id)
                    }
                }
            }

            return await Task.detached(priority: .userInitiated) {
                let utf8 = Array(code.utf8)
                let box = onOutputChunk.map { PythonStreamCallbackBox($0) }
                let rawCtx: UnsafeMutableRawPointer? = box.map { Unmanaged.passUnretained($0).toOpaque() }
                let streamTrampoline: DSBotPythonStreamCallback? = box == nil ? nil : { chunkPtr, len, ctx in
                    guard let chunkPtr, len > 0, let ctx else { return }
                    let buffer = UnsafeBufferPointer(start: UnsafeRawPointer(chunkPtr).assumingMemoryBound(to: UInt8.self), count: len)
                    let text = String(decoding: buffer, as: UTF8.self)
                    guard !text.isEmpty else { return }
                    let callbackBox = Unmanaged<PythonStreamCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
                    callbackBox.onChunk(text)
                }
                let res = withExtendedLifetime(box) {
                    utf8.withUnsafeBufferPointer { buf -> DSBotPythonResult in
                        pythonHome.withCString { homePtr in
                            workspacePath.withCString { wsPtr in
                                sitePackagesPath.withCString { spPtr in
                                    sessionID.withCString { sidPtr in
                                        dsbot_execute_prepared_python_session_streaming(
                                            UnsafeRawPointer(buf.baseAddress)?.assumingMemoryBound(to: CChar.self),
                                            utf8.count,
                                            boundedTimeout,
                                            homePtr,
                                            wsPtr,
                                            spPtr,
                                            sidPtr,
                                            statefulFlag,
                                            resetFlag,
                                            streamTrampoline,
                                            rawCtx
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                defer { dsbot_free_python_result(res) }
                let outStr = res.output.map { String(cString: $0) } ?? ""
                let errStr = res.error.map { String(cString: $0) }
                return (outStr, errStr, res.exit_code)
            }.value
        } onCancel: {
            Task { await self.cancelExecution(id: requestID) }
        }
    }

    public func cancel(sessionID: String, turnID: String) async {
        let key = ActiveKey(sessionID: sessionID, turnID: turnID)
        if !turnID.isEmpty { cancelledTurns.insert(key) }
        let cancelled = waitingExecutions.filter { $0.key == key }
        waitingExecutions.removeAll { $0.key == key }
        for waiter in cancelled {
            waiter.continuation.resume(throwing: CancellationError())
        }
        if activeExecution?.key == key {
            dsbot_cancel_python_execution()
        }
    }

    /// Best-effort non-blocking GC relief invoked by TriEngineMemoryArbiter under Jetsam pressure.
    public func triggerMemoryRelief(clearSessions: Bool) async {
        guard Self.isAvailable else { return }
        let flag: Int32 = clearSessions ? 1 : 0
        await Task.detached(priority: .utility) {
            dsbot_python_gc(flag)
        }.value
    }

    private static let toolkitVersionMarker = "# dsbot_toolkit v5"

    /// Idempotently writes the pure-Python `dsbot_toolkit.py` helper module into `site-packages/`
    /// so `python_exec` and `python_job_start` have zero-dependency host HTTP/HTTPS, DNS, concurrent
    /// TCP/HTTP probing, `/workspace` path mapping, and local timezone helpers out of the box.
    public static func ensureToolkitInstalled(sitePackagesPath: String) {
        guard !sitePackagesPath.isEmpty else { return }
        toolkitVerificationLock.lock()
        let alreadyVerified = verifiedToolkitPaths.contains(sitePackagesPath)
        toolkitVerificationLock.unlock()
        let targetURL = URL(fileURLWithPath: sitePackagesPath, isDirectory: true)
            .appendingPathComponent("dsbot_toolkit.py")
        if alreadyVerified && FileManager.default.fileExists(atPath: targetURL.path) {
            return
        }
        if let file = try? FileHandle(forReadingFrom: targetURL) {
            defer { try? file.close() }
            let header = Data((toolkitVersionMarker + "\n").utf8)
            if (try? file.read(upToCount: header.count)) == header {
                toolkitVerificationLock.lock()
                verifiedToolkitPaths.insert(sitePackagesPath)
                toolkitVerificationLock.unlock()
                return
            }
        }
        let source = """
        \(toolkitVersionMarker)
        import concurrent.futures
        import datetime
        import ipaddress
        import json
        import os
        import re
        import socket
        import ssl
        import tempfile
        import urllib.error
        import urllib.parse
        import urllib.request

        WORKSPACE = os.environ.get("WORKSPACE") or os.getcwd()

        def _resolve_timeout_seconds(timeout, timeout_ms=None, default=15.0):
            if timeout_ms is not None:
                return float(timeout_ms) / 1000.0
            if timeout is None:
                return float(default)
            return float(timeout)

        def _is_fake_ip(addr):
            try:
                ip = ipaddress.ip_address(str(addr))
                return ip in ipaddress.ip_network("198.18.0.0/15")
            except ValueError:
                return False

        def resolve_path(p="."):
            raw = os.fsdecode(p or ".")
            if raw in ("/workspace", "files"):
                return WORKSPACE
            if raw.startswith("/workspace/"):
                raw = raw[len("/workspace/"):].lstrip("/")
            elif raw.startswith("files/"):
                raw = raw[len("files/"):].lstrip("/")
            return raw if os.path.isabs(raw) else os.path.join(WORKSPACE, raw)

        def ish_path(p="."):
            root = os.path.realpath(WORKSPACE)
            target = os.path.realpath(resolve_path(p))
            if os.path.commonpath((root, target)) != root:
                raise ValueError("Only WORKSPACE files are shared with iSH")
            relative = os.path.relpath(target, root)
            return "/workspace" if relative == "." else "/workspace/" + relative

        def scratch_dir():
            return tempfile.TemporaryDirectory(prefix="dsbot-")

        def local_time():
            return datetime.datetime.now().astimezone().isoformat(timespec="seconds")

        def dns_resolve(host, doh=False, timeout=8, timeout_ms=None):
            target = str(host).strip()
            addrs = []
            try:
                infos = socket.getaddrinfo(target, None)
                addrs = sorted({info[4][0] for info in infos if info and len(info) > 4})
            except Exception as exc:
                if not doh:
                    raise exc
            fake_ip = any(_is_fake_ip(a) for a in addrs)
            result = {"host": target, "addresses": addrs, "fake_ip_detected": fake_ip}
            if fake_ip:
                result["note"] = "Detected RFC 2544 Fake-IP (198.18.0.0/15) from an iOS VPN/proxy tunnel. Pass doh=True to query public DNS-over-HTTPS for authoritative public IPs."
            if doh:
                secs = max(1.0, min(_resolve_timeout_seconds(timeout, timeout_ms, 8.0), 30.0))
                doh_addrs = []
                for endpoint in (
                    f"https://cloudflare-dns.com/dns-query?name={urllib.parse.quote(target)}&type=A",
                    f"https://dns.google/resolve?name={urllib.parse.quote(target)}&type=A",
                ):
                    resp = http_request(endpoint, headers={"Accept": "application/dns-json"}, timeout=secs, max_bytes=32768)
                    if resp.get("ok"):
                        try:
                            payload = json.loads(resp.get("body", "{}"))
                            for ans in payload.get("Answer") or []:
                                data = str(ans.get("data", "")).strip()
                                if ans.get("type") in (1, 28) and data and data not in doh_addrs:
                                    doh_addrs.append(data)
                            if doh_addrs:
                                result["doh_provider"] = urllib.parse.urlsplit(endpoint).hostname
                                break
                        except Exception:
                            pass
                result["doh_addresses"] = doh_addrs
            return result

        def _build_ssl_context():
            cafile = os.environ.get("SSL_CERT_FILE")
            if cafile:
                return ssl.create_default_context(cafile=cafile)
            context = ssl.create_default_context()
            try:
                import certifi
            except ImportError:
                return context
            context.load_verify_locations(cafile=certifi.where())
            return context

        def _has_credentials(headers):
            return any(str(k).lower() in {"authorization", "proxy-authorization", "cookie", "x-api-key", "api-key"}
                       for k in headers)

        class _BlockedRedirect(Exception):
            pass

        class _VerifiedRedirects(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, req, fp, code, msg, headers, newurl):
                source = urllib.parse.urlsplit(req.full_url)
                target = urllib.parse.urlsplit(newurl)
                if target.scheme not in {"http", "https"} or target.username is not None:
                    raise _BlockedRedirect("Unsupported redirect target.")
                if source.scheme == "https" and target.scheme != "https":
                    raise _BlockedRedirect("HTTPS downgrade refused.")
                origin = lambda u: (u.scheme, u.hostname, u.port or (443 if u.scheme == "https" else 80))
                if origin(source) != origin(target) and _has_credentials(dict(req.header_items())):
                    raise _BlockedRedirect("Cross-origin redirect with credentials refused.")
                return super().redirect_request(req, fp, code, msg, headers, newurl)

        def _http_failure(url, kind, error, hint=None):
            out = {"ok": False, "status": 0, "url": str(url), "headers": {}, "body": "",
                   "error": str(error), "error_kind": kind}
            if kind == "tls_certificate":
                out["tls_verify_failed"] = True
            if hint:
                out["hint"] = hint
            return out

        def http_request(url, method="GET", headers=None, data=None, timeout=15, verify=True, max_bytes=262144, timeout_ms=None):
            if verify is not True:
                return _http_failure(url, "tls_verification_required", "TLS verification cannot be disabled in this helper.")
            req_headers = {"User-Agent": "DS-Bot-iOS/2.6 Python-Toolkit"}
            if isinstance(headers, dict):
                req_headers.update(headers)
            try:
                target = urllib.parse.urlsplit(str(url))
                if target.scheme not in {"http", "https"} or not target.hostname or target.username is not None:
                    raise ValueError("Use an HTTP(S) URL with a hostname and without user information.")
                if target.scheme != "https" and _has_credentials(req_headers):
                    raise ValueError("Credential headers require HTTPS.")
                payload = data.encode("utf-8") if isinstance(data, str) else data
                req = urllib.request.Request(str(url), data=payload, headers=req_headers, method=str(method or "GET").upper())
                limit = max(0, min(int(max_bytes), 4 * 1024 * 1024))
                seconds = _resolve_timeout_seconds(timeout, timeout_ms, 15.0)
                if not 0 < seconds <= 90:
                    raise ValueError("HTTP timeout must be greater than 0 and no more than 90 seconds.")
            except (ValueError, TypeError, OverflowError) as exc:
                return _http_failure(url, "invalid_request", exc)
            try:
                context = _build_ssl_context() if target.scheme == "https" else None
            except (OSError, ValueError) as exc:
                return _http_failure(url, "tls_configuration", exc, "Check the configured certificate trust bundle.")
            try:
                opener = urllib.request.build_opener(_VerifiedRedirects(), urllib.request.HTTPSHandler(context=context))
                with opener.open(req, timeout=seconds) as resp:
                    return {
                        "ok": True, "status": resp.status, "url": resp.geturl(),
                        "headers": dict(resp.headers.items()),
                        "body": resp.read(limit).decode("utf-8", errors="replace"),
                    }
            except _BlockedRedirect as exc:
                return _http_failure(url, "redirect_blocked", exc)
            except urllib.error.HTTPError as exc:
                with exc:
                    raw = exc.read(limit)
                    return {
                        "ok": False, "status": exc.code, "url": exc.geturl(),
                        "headers": dict(exc.headers.items()) if exc.headers else {},
                        "body": raw.decode("utf-8", errors="replace"),
                        "error": str(exc), "error_kind": "http_status",
                    }
            except Exception as exc:
                reason = exc.reason if isinstance(exc, urllib.error.URLError) else exc
                if isinstance(reason, ssl.SSLCertVerificationError):
                    return _http_failure(url, "tls_certificate", reason,
                        "Certificate trust or identity verification failed. Check the configured trust roots and server chain; this does not identify a proxy or a network outage.")
                if isinstance(reason, ssl.SSLError):
                    return _http_failure(url, "tls_handshake", reason)
                if isinstance(reason, (TimeoutError, socket.timeout)):
                    return _http_failure(url, "timeout", reason)
                if isinstance(reason, socket.gaierror):
                    return _http_failure(url, "dns", reason)
                return _http_failure(url, "transport", reason)

        def http_head(url, headers=None, timeout=10, verify=True, timeout_ms=None):
            return http_request(url, method="HEAD", headers=headers, timeout=timeout, verify=verify, max_bytes=0, timeout_ms=timeout_ms)

        def dir_probe(base_url, paths, timeout=8, concurrency=10, verify=True, timeout_ms=None):
            base = str(base_url).rstrip("/")
            raw_paths = [paths] if isinstance(paths, (str, bytes)) else list(paths)
            path_list = [("/" + str(p).lstrip("/")) for p in raw_paths if str(p).strip()]
            secs = _resolve_timeout_seconds(timeout, timeout_ms, 8.0)
            def _probe(rel):
                res = http_request(base + rel, method="GET", timeout=secs, verify=verify, max_bytes=8192)
                m = re.search(r"<title[^>]*>(.*?)</title>", res.get("body", ""), re.I | re.S)
                title = re.sub(r"\\s+", " ", m.group(1)).strip()[:120] if m else ""
                row = {"path": rel, "status": res.get("status", 0), "length": len(res.get("body", "")), "title": title}
                if res.get("error_kind"):
                    row["error_kind"] = res["error_kind"]
                return row
            workers = max(1, min(int(concurrency), len(path_list) or 1, 20))
            with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
                rows = list(pool.map(_probe, path_list))
            return {"base_url": base, "checked": len(rows), "hits": [r for r in rows if r["status"] and r["status"] != 404], "results": rows}

        def tcp_probe(host, ports, timeout=2.0, concurrency=20, grab_banner=False, timeout_ms=None):
            raw_ports = [ports] if isinstance(ports, (int, str)) else list(ports)
            port_list = [int(p) for p in raw_ports if 1 <= int(p) <= 65535]
            secs = _resolve_timeout_seconds(timeout, timeout_ms, 2.0)
            def _check(port):
                try:
                    with socket.create_connection((str(host), port), timeout=secs) as sock:
                        banner = ""
                        if grab_banner:
                            sock.settimeout(min(1.0, secs))
                            try:
                                banner = sock.recv(256).decode("utf-8", errors="replace").strip()
                            except Exception:
                                banner = ""
                        return {"port": port, "open": True, "banner": banner}
                except Exception:
                    return None
            open_ports = []
            workers = max(1, min(int(concurrency), len(port_list) or 1, 64))
            with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
                for res in pool.map(_check, port_list):
                    if res:
                        open_ports.append(res)
            open_ports.sort(key=lambda item: item["port"])
            return {"host": str(host), "checked": len(port_list), "open": open_ports}
        """
        try? FileManager.default.createDirectory(atPath: sitePackagesPath, withIntermediateDirectories: true)
        try? source.write(to: targetURL, atomically: true, encoding: .utf8)
    }
}
