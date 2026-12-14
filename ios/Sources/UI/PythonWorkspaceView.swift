import SwiftUI

/// Native CPython 3.15 Interactive Sandbox & Pure-Python PyPI Package Manager.
public struct PythonWorkspaceView: View {
    @ObservedObject var host: LocalAgentHost

    @State private var code: String = """
import sys, os, platform, dsbot_toolkit
print("CPython:", sys.version.split()[0], "Platform:", platform.machine())
print("Workspace:", os.getcwd())
print("Local time:", dsbot_toolkit.local_time())
"""
    @State private var stateful = true
    @State private var isRunning = false
    @State private var outputText = "点击「运行」在本地 CPython 3.15 沙盒执行代码（工作目录自动挂载 /workspace）。"
    @State private var errorText: String?
    @State private var activeTurnId: String?

    @State private var installedPackages: [String] = []
    @State private var packageInput = ""
    @State private var isLoadingPackages = false
    @State private var packageStatusMessage: String?
    @State private var pendingInstallPlan: PreparedPackagePlan?

    private struct PreparedPackagePlan: Identifiable {
        let id = UUID()
        let token: String
        let name: String
        let version: String
        let filename: String
        let sha256: String
        let dependencies: [(name: String, version: String, sha256: String)]
    }

    private let quickTemplates: [(String, String)] = [
        ("环境探针", """
import sys, os, dsbot_toolkit
print("Python:", sys.version.split()[0])
print("CWD:", os.getcwd())
print("Files:", sorted(os.listdir("."))[:12])
"""),
        ("SQLite 查询", """
import sqlite3
conn = sqlite3.connect(":memory:")
conn.execute("CREATE TABLE items (name TEXT, val INT)")
conn.executemany("INSERT INTO items VALUES (?, ?)", [("DSH", 24), ("iSH", 64), ("CPython", 315)])
print(conn.execute("SELECT name, val FROM items ORDER BY val DESC").fetchall())
"""),
        ("生成 SVG", """
svg = '<svg xmlns="http://www.w3.org/2000/svg" width="240" height="80"><rect width="240" height="80" rx="12" fill="#0f172a"/><text x="20" y="48" fill="#38bdf8" font-size="20" font-family="sans-serif">CPython 3.15 Ready</text></svg>'
with open("demo_chart.svg", "w", encoding="utf-8") as f:
    f.write(svg)
print("已写入 /workspace/demo_chart.svg")
""")
    ]

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    DSStatusBadge(
                        EmbeddedPythonRunner.isAvailable ? "CPython 3.15 就绪" : "未链接 Python.xcframework",
                        color: EmbeddedPythonRunner.isAvailable ? DS.Color.statusSuccess : DS.Color.statusWarning
                    )
                    Spacer()
                    Toggle("持久会话变量", isOn: $stateful)
                        .labelsHidden()
                    Text("持久变量")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quickTemplates, id: \.0) { item in
                            Button(item.0) {
                                code = item.1
                            }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(DS.Color.surfaceElevated, in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                }

                TextEditor(text: $code)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(minHeight: 140)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack(spacing: 10) {
                    if isRunning {
                        DSActionButton("中断", icon: "stop.fill", variant: .dangerL2) {
                            cancelExecution()
                        }
                    } else {
                        DSActionButton("运行", icon: "play.fill", variant: .prominent) {
                            runCode(reset: false)
                        }
                        .disabled(!EmbeddedPythonRunner.isAvailable || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    DSActionButton("重置变量 & GC", icon: "arrow.counterclockwise", variant: .glass) {
                        Task {
                            await EmbeddedPythonRunner.shared.triggerMemoryRelief(clearSessions: true)
                            outputText = "[已清空工作台 REPL 命名空间并触发 CPython GC]"
                            errorText = nil
                        }
                    }
                }
            } header: {
                Text("原生 Python 3.15 交互沙盒")
            }

            Section("执行输出") {
                Text(outputText)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let errorText, !errorText.isEmpty {
                    Text(errorText)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(DS.Color.statusDanger)
                        .textSelection(.enabled)
                }
            }

            Section {
                HStack(spacing: 8) {
                    TextField("输入纯 Python 包名（如 pyyaml、openpyxl、tabulate）", text: $packageInput)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("解析安装") {
                        Task { await prepareInstall(name: packageInput.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isLoadingPackages || packageInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let packageStatusMessage {
                    Text(packageStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if installedPackages.isEmpty {
                    Text("尚未安装第三方纯 Python 包（支持自动解析 ≤8 个纯轮子传递依赖，安装后免重启直接 import）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(installedPackages, id: \.self) { dist in
                        HStack {
                            Text(dist)
                                .font(.system(size: 13, design: .monospaced))
                            Spacer()
                            Button("卸载", role: .destructive) {
                                let pkgName = dist.split(separator: "-").dropLast().joined(separator: "-")
                                Task { await uninstallPackage(name: pkgName.isEmpty ? dist : pkgName) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(isLoadingPackages)
                        }
                    }
                }
            } header: {
                HStack {
                    Text("已安装纯 Python 包（PyPI）")
                    Spacer()
                    Button {
                        Task { await reloadPackages() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoadingPackages)
                }
            }
        }
        .navigationTitle("Python 沙盒与包管理")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await reloadPackages()
        }
        .alert(
            "确认安装纯 Python 包",
            isPresented: Binding(
                get: { pendingInstallPlan != nil },
                set: { if !$0 { pendingInstallPlan = nil } }
            ),
            presenting: pendingInstallPlan
        ) { plan in
            Button("取消", role: .cancel) { pendingInstallPlan = nil }
            Button("校验 SHA-256 并安装") {
                Task { await confirmInstall(plan) }
            }
        } message: { plan in
            let depsNote = plan.dependencies.isEmpty
                ? ""
                : "\n附加纯 Python 依赖：\(plan.dependencies.map { "\($0.name)==\($0.version)" }.joined(separator: ", "))"
            Text("主包：\(plan.name)==\(plan.version)\n文件：\(plan.filename)\nSHA-256：\(plan.sha256.prefix(24))…\(depsNote)")
        }
    }

    private func runCode(reset: Bool) {
        let turnId = UUID().uuidString
        activeTurnId = turnId
        isRunning = true
        outputText = ""
        errorText = nil
        let ws = host.workspace
        let source = code
        let useStateful = stateful
        Task {
            do {
                let res = try await EmbeddedPythonRunner.shared.executeDetailed(
                    code: source,
                    sessionID: "workbench-python",
                    turnID: turnId,
                    timeoutMilliseconds: 60_000,
                    workspace: ws,
                    stateful: useStateful,
                    resetState: reset,
                    onOutputChunk: { chunk in
                        Task { @MainActor in
                            outputText += chunk
                        }
                    }
                )
                await MainActor.run {
                    if outputText.isEmpty {
                        outputText = res.output.isEmpty ? "(无输出)" : res.output
                    }
                    errorText = res.error
                }
            } catch {
                await MainActor.run {
                    errorText = error.localizedDescription
                }
            }
            await MainActor.run {
                isRunning = false
                if activeTurnId == turnId { activeTurnId = nil }
            }
        }
    }

    private func cancelExecution() {
        guard let turnId = activeTurnId else { return }
        Task {
            await EmbeddedPythonRunner.shared.cancel(sessionID: "workbench-python", turnID: turnId)
        }
    }

    private func reloadPackages() async {
        guard let rpc = host.rpc() else { return }
        isLoadingPackages = true
        defer { isLoadingPackages = false }
        do {
            let reply = try await rpc.request("workbench.python.list", params: [:], timeoutSeconds: 10)
            let list = reply["packages"] as? [String] ?? []
            installedPackages = list
        } catch {
            packageStatusMessage = "读取包列表失败：\(error.localizedDescription)"
        }
    }

    private func prepareInstall(name: String) async {
        guard !name.isEmpty, let rpc = host.rpc() else { return }
        isLoadingPackages = true
        packageStatusMessage = "正在从 PyPI 解析 \(name) 及其纯 Python 依赖…"
        defer { isLoadingPackages = false }
        do {
            let reply = try await rpc.request("workbench.python.prepare", params: ["name": name], timeoutSeconds: 30)
            guard let token = reply["token"] as? String,
                  let resolvedName = reply["name"] as? String,
                  let version = reply["version"] as? String,
                  let filename = reply["filename"] as? String,
                  let sha256 = reply["sha256"] as? String else {
                packageStatusMessage = "PyPI 返回清单不完整。"
                return
            }
            let rawDeps = reply["dependencies"] as? [[String: Any]] ?? []
            let deps: [(name: String, version: String, sha256: String)] = rawDeps.compactMap { item in
                guard let dn = item["name"] as? String,
                      let dv = item["version"] as? String,
                      let ds = item["sha256"] as? String else { return nil }
                return (dn, dv, ds)
            }
            pendingInstallPlan = PreparedPackagePlan(
                token: token,
                name: resolvedName,
                version: version,
                filename: filename,
                sha256: sha256,
                dependencies: deps
            )
            packageStatusMessage = nil
        } catch {
            packageStatusMessage = "解析失败：\(error.localizedDescription)"
        }
    }

    private func confirmInstall(_ plan: PreparedPackagePlan) async {
        guard let rpc = host.rpc() else { return }
        isLoadingPackages = true
        packageStatusMessage = "正在下载并校验 SHA-256 安装 \(plan.name)==\(plan.version)…"
        defer {
            isLoadingPackages = false
            pendingInstallPlan = nil
        }
        do {
            let reply = try await rpc.request(
                "workbench.python.install",
                params: ["name": plan.name, "token": plan.token],
                timeoutSeconds: 250
            )
            let count = reply["installedCount"] as? Int ?? 1
            packageStatusMessage = "已安装 \(plan.name)==\(plan.version)（共 \(count) 个包，免重启立即可 import）。"
            packageInput = ""
            await reloadPackages()
        } catch {
            packageStatusMessage = "安装失败：\(error.localizedDescription)"
        }
    }

    private func uninstallPackage(name: String) async {
        guard let rpc = host.rpc() else { return }
        isLoadingPackages = true
        packageStatusMessage = "正在卸载 \(name)…"
        defer { isLoadingPackages = false }
        do {
            _ = try await rpc.request("workbench.python.uninstall", params: ["name": name], timeoutSeconds: 60)
            packageStatusMessage = "已卸载 \(name)，下次执行自动刷新模块缓存。"
            await reloadPackages()
        } catch {
            packageStatusMessage = "卸载失败：\(error.localizedDescription)"
        }
    }
}
