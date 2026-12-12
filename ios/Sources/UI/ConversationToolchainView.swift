import SwiftUI

/// Only these fixed probes may be run directly. User commands go through Bot policy.
struct EnvironmentTool: Identifiable, Hashable {
    let id: String
    let purpose: String
    let package: String?
    let python: Bool
    let probe: String

    init(_ id: String, _ purpose: String, _ package: String?, python: Bool = false, _ probe: String) {
        self.id = id
        self.purpose = purpose
        self.package = package
        self.python = python
        self.probe = probe
    }

    static let catalog: [Self] = [
        .init("jq", "查询 JSON", "jq", "printf '%s' '{\"ready\":true}' | jq -e .ready"),
        .init("rg", "全文检索", "ripgrep", "rg --version"),
        .init("sqlite3", "查询 SQLite", "sqlite", "sqlite3 :memory: 'select 6*7;'"),
        .init("file", "识别文件类型", "file", "file /bin/sh"),
        .init("git", "本地版本管理", "git", "git --version"),
        .init("tree", "查看目录树", "tree", "tree --version"),
        .init("r2", "iSH · radare2 反汇编与函数反编译 · ARM64 伪代码", "radare2",
              "r2 -N -q -a arm -b 64 -e scr.color=0 -c 'wx 00040091c0035fd6; s 0; af; pdc' malloc://8"),
        .init("macholib", "原生 Python · Mach-O 架构与加载命令 · 包含 altgraph", "macholib", python: true,
              """
              import tempfile, struct
              from macholib.MachO import MachO
              with tempfile.NamedTemporaryFile() as f:
                  f.write(struct.pack('<8I', 0xfeedfacf, 0x100000c, 0, 1, 0, 0, 0, 0))
                  f.flush()
                  if MachO(f.name).headers[0].header.cputype != 0x100000c:
                      raise ValueError('Unexpected CPU type')
              print('Mach-O 64 · ARM64')
              """),
        .init("python", "原生 Python · 替代 iSH 中的 python3", nil, python: true, "import sys; print(sys.version)"),
        .init("plistlib", "解析 XML 和二进制 plist", nil, python: true, "import plistlib; print(plistlib.loads(plistlib.dumps({'ok': True})))"),
        .init("zipfile", "读取 ZIP 和 IPA 文件", nil, python: true, "import zipfile; print(zipfile.ZipFile.__name__)"),
        .init("pypdf", "读取和合并 PDF", "pypdf", python: true, "import pypdf; print(pypdf.__version__)"),
        .init("tabulate", "生成表格", "tabulate", python: true, "import tabulate; print(tabulate.tabulate([[1, 2]]))"),
        .init("openpyxl", "读写 Excel · 包含 et-xmlfile", "openpyxl", python: true, "import openpyxl; print(openpyxl.Workbook().active.title)"),
        .init("qrcode", "生成二维码矩阵", "qrcode", python: true, "import qrcode; q=qrcode.QRCode(); q.add_data('ok'); print(len(q.get_matrix()))")
    ]

    var isBinaryTool: Bool { id == "r2" || id == "macholib" }

    var wheelNames: [String] {
        guard python, let package else { return [] }
        switch package {
        case "openpyxl": return ["et-xmlfile", package]
        case "macholib": return ["altgraph", package]
        default: return [package]
        }
    }

    func acceptsOutput(_ output: String) -> Bool {
        guard id == "r2" else { return true }
        return output.contains("{") && output.contains("}") && output.contains("return")
            && output.range(of: #"\bx0\s*(?:\+=|=\s*x0\s*\+)\s*(?:0x0*1|1)\b"#, options: .regularExpression) != nil
    }

    private static let missingCommand = try? NSRegularExpression(
        pattern: #"(?:^|[\s/'"])([a-z0-9_]+): (?:command )?not found\b"#)
    private static let missingModule = try? NSRegularExpression(
        pattern: #"No module named ['"]([a-z0-9_]+)['"]"#)

    static func suggested(_ activity: DSHToolActivity?) -> Set<String> {
        guard let activity, activity.phase == "failed", !activity.wasBlockedByTextOnlyRetry else { return [] }
        let terminal = ["terminal_exec", "terminal_session", "terminal_job_start"].contains(activity.toolName)
        guard terminal || ["python_exec", "python_job_start"].contains(activity.toolName) else { return [] }
        let log = String(activity.result.prefix(2048)) + (activity.result.utf8.count > 2048 ? "\n" + String(activity.result.suffix(2048)) : "")
        let aliases = ["python3": "python", "plutil": "plistlib", "unzip": "zipfile", "et_xmlfile": "openpyxl",
                       "altgraph": "macholib", "otool": "macholib", "radare2": "r2", "rabin2": "r2",
                       "objdump": "r2"]
        let patterns = terminal ? [missingCommand, missingModule] : [missingModule]
        var names = Set<String>()
        for pattern in patterns.compactMap({ $0 }) {
            for match in pattern.matches(in: log, range: NSRange(log.startIndex..., in: log)) {
                guard let range = Range(match.range(at: 1), in: log) else { continue }
                let key = String(log[range])
                let id = aliases[key] ?? key
                if catalog.contains(where: { $0.id == id && (terminal || $0.python) }) { names.insert(id) }
            }
        }
        return names
    }
}

@MainActor
struct ConversationToolchainView: View {
    @ObservedObject var host: LocalAgentHost
    var bot: BotProfile? = nil
    var sessionID: String? = nil
    var onUse: ((String, Bool) async -> Bool)? = nil
    @State private var selected = Set<String>()
    @State private var verified = Set<String>()
    @State private var reports: [String: String] = [:]
    @State private var busy = false
    @State private var notice = ""
    @State private var query = ""
    @State private var plans: [String: String] = [:]
    @State private var details = ""
    @State private var approvedOrigin: [String] = []
    @State private var confirming = false
    @State private var resumeTask = false
    @State private var visible = false
    @Environment(\.scenePhase) private var scene

    private var items: [EnvironmentTool] { EnvironmentTool.catalog.filter { selected.contains($0.id) } }
    private var suggestions: Set<String> {
        guard let sessionID else { return [] }
        return EnvironmentTool.suggested(host.dshToolActivities.last { $0.sessionId == sessionID })
    }
    private var live: BotProfile? { host.bots.first { $0.id == bot?.id } }
    private var available: Bool {
        guard host.state == .ready else { return false }
        guard let sessionID else { return true }
        guard let live, !live.isPrivate, !live.isGroup, live.permissionMode != "readOnly",
              host.customTools, !host.isSessionStreaming(sessionID),
              !host.pendingApprovals.contains(where: { $0.sessionId == sessionID }),
              !host.pendingDSHQuestions.contains(where: { $0.sessionId == sessionID }) else { return false }
        return items.allSatisfy { !live.disabledTools.contains($0.python ? "python_exec" : "terminal_exec") }
    }
    private var missing: [EnvironmentTool] { items.filter { !verified.contains($0.id) && $0.package != nil } }
    private var wheels: [String] {
        missing.flatMap(\.wheelNames)
    }
    private var alpine: [String] { missing.filter { !$0.python }.compactMap(\.package) }
    private var prompt: String {
        let names = items.map { ($0.python ? "python_exec · " : "terminal_exec · ") + $0.id }.joined(separator: "、")
        let guidance = items.contains(where: \.isBinaryTool)
            ? " 对有权分析的文件只做静态读取，不运行目标。先确认格式与架构。macholib 仅解析结构，r2 的 pdc 生成函数伪代码。只使用已选工具，区分伪代码和原始源码。"
            : ""
        return "请使用已验证的会话工具 \(names)。先核对当前进度，避免重复已完成的操作。" + guidance
    }

    var body: some View {
        List {
            Section {
                Label(live.map { "\($0.name) · 当前话题" } ?? "本机共享环境", systemImage: "terminal")
                Text("勾选工具后可运行固定示例。安装会改变共享环境，工具调用仍按各 Bot 的权限审批。iSH 不直接联网。")
                    .font(.footnote).foregroundStyle(.secondary)
                if !available {
                    Text("请等待引擎和会话空闲，检查工具开关与只读限制。私密及群组会话不在此修改共享环境。").font(.footnote)
                }
                if !suggestions.isEmpty {
                    Button("选中本次缺失工具或替代方案") { selected.formUnion(suggestions) }
                        .disabled(busy)
                }
            }
            ForEach(["静态分析与反编译", "iSH · Alpine ARM64", "原生 Python"], id: \.self) { section in
                let tools = EnvironmentTool.catalog.filter { tool in
                    let group = tool.isBinaryTool ? "静态分析与反编译" : (tool.python ? "原生 Python" : "iSH · Alpine ARM64")
                    return group == section && (query.isEmpty || "\(tool.id) \(tool.purpose) \(tool.package ?? "")".localizedCaseInsensitiveContains(query))
                }
                if !tools.isEmpty {
                    Section(section) {
                        ForEach(tools) { tool in toolRow(tool) }
                        if section == "静态分析与反编译" {
                            Text("试用仅分析内置样例。r2 将加一函数转为伪代码，无法恢复原始源码。IPA 可搭配 zipfile 和 plistlib。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !selected.isEmpty {
                Section("已选 \(items.count) 项") {
                    Button("检查并试用所选工具") { run(install: false, shouldResume: false) }
                        .disabled(!available || busy)
                    if !missing.isEmpty {
                        Button("查看安装清单") { prepare() }
                            .disabled(!available || busy || !canInstall)
                        if !canInstall { Text("当前 Bot 已禁用所需包管理工具。") }
                    }
                    if selected.isSubset(of: verified) { handoff }
                }
            }
            if sessionID == nil {
                Section("其他会话能力") {
                    NavigationLink("DSH 插件") { PluginManagerView(host: host) }
                    NavigationLink("本地技能") { SkillsManagerView(host: host) }
                    NavigationLink("MCP 与外部连接器") { ConnectorMarketplaceView(host: host) }
                }
            }
        }
        .navigationTitle("会话工具链")
        .interactiveDismissDisabled(busy)
        .searchable(text: $query, prompt: "命令、包名或用途")
        .safeAreaInset(edge: .bottom) {
            if busy || !notice.isEmpty {
                HStack {
                    if busy { ProgressView() }
                    Text(notice).font(.footnote).lineLimit(4)
                }.padding().frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onChange(of: host.runtimeGeneration) { _ in verified.removeAll(); plans = [:]; confirming = false }
        .sheet(isPresented: $confirming) {
            NavigationStack {
                List {
                    Text(details).font(.footnote.monospaced()).textSelection(.enabled)
                    Text("已安装的软件包会在其他会话中可见。将运行选中的固定示例，验证后方可继续。已有模块如需重新加载，请重启应用。")
                    if onUse != nil {
                        Toggle("验证全部通过后继续原任务", isOn: $resumeTask)
                    }
                    Button("确认安装并验证") { confirming = false; run(install: true, shouldResume: resumeTask) }
                        .disabled(!canInstall || !available || busy)
                }.navigationTitle("确认共享环境变更")
                    .toolbar { Button("取消") { resumeTask = false; confirming = false } }
            }
        }
    }

    private var canInstall: Bool {
        (wheels.isEmpty || live?.disabledTools.contains("python_pkg") != true)
        && (alpine.isEmpty || live?.disabledTools.contains("terminal_session") != true)
    }

    private func toolRow(_ tool: EnvironmentTool) -> some View {
        Button {
            if !selected.insert(tool.id).inserted { selected.remove(tool.id) }
            notice = ""
        } label: {
            HStack {
                Image(systemName: selected.contains(tool.id) ? "checkmark.circle.fill" : "circle")
                VStack(alignment: .leading, spacing: 4) {
                    Text(tool.id).conversationFont(.toolTitle)
                    Text(tool.purpose).font(.footnote).foregroundStyle(.secondary)
                    if let report = reports[tool.id] {
                        Text(report).font(.caption.monospaced()).foregroundStyle(verified.contains(tool.id) ? DS.Color.statusSuccess : DS.Color.statusWarning)
                    }
                }
                Spacer()
                Text(verified.contains(tool.id) ? "已验证" : suggestions.contains(tool.id) ? "推荐" : tool.package == nil ? "内置" : "可选")
                    .font(.caption)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy)
    }

    @ViewBuilder private var handoff: some View {
        if let onUse {
            Button("带入当前会话草稿") { Task { _ = await onUse(prompt, false) } }.disabled(!available || busy)
            Button("使用所选工具继续原任务") { run(install: false, shouldResume: true) }.disabled(!available || busy)
        } else {
            NavigationLink("带入 Bot 会话") {
                List {
                    ForEach(host.bots.filter { !$0.isPrivate && !$0.isGroup }) { target in
                        Section(target.name) {
                            ForEach(BotThreadStore.shared.threads(for: target.id)) { thread in
                                NavigationLink(thread.title) {
                                    ChatView(bot: target, host: host, initialAddress: thread.address, toolDraft: prompt)
                                }
                            }
                        }
                    }
                }.navigationTitle("选择目标话题")
            }.disabled(busy)
        }
    }

    private var checkpoint: [String] {
        guard let sessionID else { return [] }
        return [host.messages(for: sessionID).last?.id ?? "",
                host.dshToolActivities.last { $0.sessionId == sessionID }?.id ?? ""]
    }

    private func prepare() {
        guard available, canInstall, !busy, let rpc = host.rpc() else { return }
        let generation = host.runtimeGeneration
        let origin = checkpoint
        busy = true
        resumeTask = false
        notice = "正在核对安装来源…"
        Task { @MainActor in
            defer { busy = false }
            do {
                var lines = alpine.isEmpty ? [] : ["Alpine \(HostAlpineAPKInstaller.alpineBranch) · 含依赖\n" + alpine.joined(separator: "、")]
                var tokens = [String: String]()
                for name in wheels {
                    let reply = try await rpc.request("workbench.python.prepare", params: ["name": name], timeoutSeconds: 30)
                    guard let token = reply["token"] as? String, let file = reply["filename"] as? String,
                          let hash = reply["sha256"] as? String else { throw IPCFrameError.invalidJSON }
                    tokens[name] = token
                    let size = (reply["size"] as? Int).map { "\($0) B" } ?? "大小未知"
                    lines.append("PyPI · \(file)\n\(size) · SHA-256\n\(hash)")
                }
                guard visible, available, generation == host.runtimeGeneration, origin == checkpoint else {
                    notice = "环境或话题已变化，请重新检查。"
                    return
                }
                approvedOrigin = origin
                plans = tokens
                details = (lines + ["验证示例"] + items.map(\.probe)).joined(separator: "\n\n")
                notice = ""
                confirming = true
            } catch { notice = SecretRedactor.redactCommonTokens(error.localizedDescription) }
        }
    }

    private func run(install: Bool, shouldResume: Bool) {
        guard available, !busy, !items.isEmpty, !install || canInstall else { return }
        let generation = host.runtimeGeneration
        let origin = checkpoint
        guard !install || origin == approvedOrigin else {
            resumeTask = false
            notice = "话题已变化，请重新确认清单。"
            return
        }
        let resume = shouldResume
        resumeTask = false
        let packages = alpine
        let names = wheels
        let tokens = plans
        plans = [:]
        busy = true
        verified.subtract(selected)
        notice = install ? "正在安装已确认的工具…" : "正在检查所选工具…"
        Task { @MainActor in
            defer { busy = false }
            do {
                if install {
                    if !packages.isEmpty {
                        _ = try await HostAlpineAPKInstaller.install(packages: packages,
                            workspaceFilesURL: host.workspace.appendingPathComponent("files", isDirectory: true),
                            sessionID: sessionID ?? "apk-install")
                    }
                    for name in names {
                        guard visible, available, generation == host.runtimeGeneration, let rpc = host.rpc(),
                              let token = tokens[name], live?.disabledTools.contains("python_pkg") != true
                        else { throw CancellationError() }
                        _ = try await rpc.request("workbench.python.install", params: ["name": name, "token": token], timeoutSeconds: 250)
                    }
                }
                for tool in items {
                    guard visible, available, generation == host.runtimeGeneration else { throw CancellationError() }
                    notice = "正在验证 \(tool.id)…"
                    do {
                        let output: String
                        if tool.python {
                            output = try await EmbeddedPythonRunner.shared.execute(code: tool.probe,
                                sessionID: "workbench-tools", turnID: UUID().uuidString, timeoutMilliseconds: 10000)
                        } else {
                            let result = try await ARM64GuestPTYCommandRunner.shared.execute(command: tool.probe,
                                sessionID: "workbench-tools", turnID: UUID().uuidString, timeoutSeconds: tool.id == "r2" ? 30 : 10)
                            guard result.exitCode == 0 else {
                                reports[tool.id] = "退出码 \(result.exitCode) · " + String(SecretRedactor.redactCommonTokens(result.output).suffix(220))
                                continue
                            }
                            output = result.output
                        }
                        guard generation == host.runtimeGeneration else { throw CancellationError() }
                        guard tool.acceptsOutput(output) else {
                            reports[tool.id] = "样例未生成预期的 ARM64 加法伪代码，请检查 r2 的 pdc 支持。"
                            continue
                        }
                        verified.insert(tool.id)
                        let preview = tool.id == "r2" ? output.split(separator: "\n")
                            .filter { !$0.hasPrefix("WARN:") && !$0.hasPrefix("// callconv:") }
                            .joined(separator: "\n") : output
                        reports[tool.id] = String(SecretRedactor.redactCommonTokens(preview).prefix(320))
                    } catch {
                        reports[tool.id] = String(SecretRedactor.redactCommonTokens(error.localizedDescription).suffix(220))
                    }
                }
                guard selected.isSubset(of: verified) else {
                    notice = "部分工具未通过验证，请检查对应结果。"
                    return
                }
                notice = "所选工具已通过验证。"
                if resume, let onUse {
                    guard visible, scene == .active, available, generation == host.runtimeGeneration, checkpoint == origin else {
                        notice = "会话状态已变化，请手动继续。"
                        return
                    }
                    if !(await onUse(prompt + " 请继续原任务。", true)) { notice = "未发送，请返回会话检查状态。" }
                }
            } catch {
                notice = "操作中止，已完成的安装会保留。请重新检查。 " + SecretRedactor.redactCommonTokens(error.localizedDescription)
            }
        }
    }
}
