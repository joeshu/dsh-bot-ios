import SwiftUI

/// User-facing categories classify declarations; they never assert execution grants.
enum CapabilityCategory: String, CaseIterable, Identifiable {
    case files = "文件与知识", web = "网页与资料", development = "计算与开发"
    case memory = "记忆与角色", tasks = "任务与自动化", collaboration = "团队与协作", other = "扩展与连接"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .files: return "folder"
        case .web: return "globe"
        case .development: return "terminal"
        case .memory: return "brain"
        case .tasks: return "calendar"
        case .collaboration: return "person.2"
        case .other: return "puzzlepiece.extension"
        }
    }
    static func category(for name: String) -> Self {
        let name = name.lowercased()
        if ["schedule", "job_", "todo", "plan"].contains(where: name.contains) { return .tasks }
        if ["browser", "web_", "fetch", "search_web"].contains(where: name.contains) { return .web }
        if ["python", "code", "terminal", "javascript", "git_"].contains(where: name.contains) { return .development }
        if ["memory", "persona"].contains(where: name.contains) { return .memory }
        if ["subagent", "team", "group", "question"].contains(where: name.contains) { return .collaboration }
        if ["file", "workspace", "read", "write", "edit", "patch", "search", "knowledge"].contains(where: name.contains) { return .files }
        return .other
    }
}

extension SessionToolItem {
    @MainActor static func load(host: LocalAgentHost, sessionID: String) async throws -> [Self] {
        guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
        let generation = host.runtimeGeneration
        let response = try await rpc.request("session.tools.inventory", params: ["sessionId": sessionID], timeoutSeconds: 8)
        try Task.checkCancellation()
        guard generation == host.runtimeGeneration,
              response["sessionId"] as? String == sessionID,
              let rows = response["tools"] as? [[String: Any]] else { throw ModelProviderError.invalidResponse }
        var seen = Set<String>()
        return rows.compactMap { row -> Self? in
            guard let name = row["name"] as? String, !name.isEmpty else { return nil }
            let toolID = row["toolId"] as? String ?? name
            guard seen.insert(toolID).inserted else { return nil }
            return Self(toolID: toolID, name: name,
                        description: row["description"] as? String ?? "",
                        deferred: row["deferred"] as? Bool ?? false,
                        source: row["source"] as? String ?? "session-dynamic",
                        removable: row["removable"] as? Bool ?? false)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct CapabilityCatalogItem: Identifiable {
    let name: String
    let description: String
    let deferred: Bool
    let registration: String
    let source: String
    var id: String { name }
    var registrationLabel: String {
        switch registration {
        case "on-demand": return "按需提供 · 需当前模式支持"
        case "global": return "已在全局登记"
        case "session": return "已在本话题登记"
        case "dynamic": return deferred ? "本话题按需加载" : "本话题动态登记"
        default: return "登记状态未提供"
        }
    }
}

struct CapabilityCenterView: View {
    @ObservedObject var host: LocalAgentHost
    var sessionID: String? = nil
    var bot: BotProfile? = nil
    var onOpenToolchain: (() -> Void)? = nil
    var turnReceipts: [DSHToolActivity] = []
    var openSessionAction: ((ChatSessionAction) -> Void)? = nil
    @State private var rootInstalled: Bool?
    @State private var terminalUsage: String?
    @State private var tools: [CapabilityCatalogItem] = []
    @State private var nextCursor: String?
    @State private var totalCount = 0
    @State private var catalogGeneration: UUID?
    @State private var appendPage = false
    @State private var displayedQuery = ""
    @State private var loading = false
    @State private var error: String?
    @State private var revision = 0
    @State private var query = ""
    private var liveBot: BotProfile? { host.bots.first { $0.id == bot?.id } }
    private var privateScope: Bool { bot?.isPrivate == true || liveBot?.isPrivate == true }
    private struct Request: Hashable {
        let session: String?
        let query: String
        let revision: Int
        let generation: UUID
        let ready: Bool
    }
    private var request: Request {
        .init(session: sessionID, query: String(String.UnicodeScalarView(query.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(120))), revision: revision, generation: host.runtimeGeneration, ready: host.state == .ready)
    }
    private func status(_ item: CapabilityCatalogItem) -> String {
        if liveBot?.disabledTools.contains(item.name) == true { return "此 Bot 已禁用" }
        if let sessionID, host.pendingApprovals.contains(where: { $0.sessionId == sessionID && $0.tool == item.name }) { return "等待本次审批" }
        return item.registrationLabel
    }
    @ViewBuilder
    private func sessionEnvironment(_ session: String) -> some View {
        let calls = turnReceipts.filter { $0.sessionId == session }
        let groups = Dictionary(grouping: calls, by: \.toolName)
        Section("本轮工具记录 · \(calls.count)") {
            if calls.isEmpty { Text("本轮暂无工具记录").foregroundStyle(.secondary) }
            if !groups.isEmpty {
                DisclosureGroup("按工具查看") {
                    ForEach(groups.keys.sorted(), id: \.self) { name in
                        let items = groups[name] ?? []
                        let failed = ChatTurnToolSummary.failedReceipts(items).count
                        let skipped = ChatTurnToolSummary.notExecutedReceipts(items).count
                        LabeledContent {
                            Text("\(items.count) 条" + (failed > 0 ? " · \(failed) 失败" : "") + (skipped > 0 ? " · \(skipped) 未执行" : ""))
                        } label: { Text(name) }
                    }
                }
            }
            if let openSessionAction {
                Button("工具状态与登记") { openSessionAction(.tools) }
                Button("模式与审批") { openSessionAction(.settings) }
            }
        }
        if !privateScope {
            Section("本机运行环境") {
                LabeledContent("DSH · Node", value: host.rpc() != nil ? "已连接" : "未就绪")
                LabeledContent("原生 Python", value: EmbeddedPythonRunner.isAvailable ? "已内置" : "不可用")
                #if DSBOT_ISH_RUNTIME_ENABLED
                LabeledContent("iSH · Alpine ARM64", value: rootInstalled.map { $0 ? "已找到根目录" : "未找到根目录" } ?? "检查中")
                    .task(id: revision) {
                        let installed = await ISHRootfsStore.shared.hasRootDirectory()
                        let slots = await ISHLinuxPTYRuntime.shared.activeSessionTelemetry()
                        let persistent = await ARM64GuestPTYAgentSessions.shared.list(sessionID: session).count
                        guard !Task.isCancelled else { return }
                        rootInstalled = installed
                        terminalUsage = "本话题持久终端 \(persistent) · 全机占用 \(slots.active)/\(slots.max)"
                    }
                if let terminalUsage {
                    Text(terminalUsage).font(.footnote).foregroundStyle(.secondary)
                }
                #else
                LabeledContent("iSH · Alpine ARM64", value: "此构建未启用")
                #endif
                if let openSessionAction {
                    Button("工作区文件") { openSessionAction(.files) }
                    Button("终端工作区") { openSessionAction(.terminal) }
                    Button("内置浏览器") { openSessionAction(.browser) }
                }
                Text("安装和连接配置在工作区共享。可在工具链中验证命令，调用仍需遵守当前话题的审批规则。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    var body: some View {
        List {
            if let sessionID, query.isEmpty {
                sessionEnvironment(sessionID)
            }
            if !privateScope && liveBot?.isGroup != true {
                if let onOpenToolchain {
                    Button("会话工具链 · 安装和试用", action: onOpenToolchain)
                } else if sessionID == nil {
                    NavigationLink("会话工具链") { ConversationToolchainView(host: host) }
                }
            }
            Section("作用范围") {
                Label(sessionID == nil ? "应用能力与配置" : "当前话题的工具登记", systemImage: "scope")
                if let liveBot { LabeledContent("Bot 默认审批", value: liveBot.permissionModeLabel) }
                Text("工具登记、配置与授权分别管理。已声明不等于可执行；执行前仍由当前模式和运行时政策检查。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                if loading { ProgressView("正在读取工具目录…") }
                if let error {
                    Text(error).foregroundStyle(.secondary)
                    Button("刷新清单") { appendPage = false; revision += 1 }
                } else if !loading && tools.isEmpty {
                    Text(query.isEmpty ? "当前范围尚无工具登记。" : "没有匹配的工具。")
                        .foregroundStyle(.secondary)
                }
                if !tools.isEmpty {
                    Text("已加载 \(tools.count) / \(totalCount) 项；登记与本次执行授权分别检查。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(CapabilityCategory.allCases) { category in
                let items = tools.filter { CapabilityCategory.category(for: $0.name) == category }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { item in
                            NavigationLink {
                                List {
                                    Section("工具声明") {
                                        LabeledContent("名称", value: item.name)
                                        Text(item.description.isEmpty ? "运行时未提供说明。" : item.description)
                                        LabeledContent("登记", value: item.registrationLabel)
                                        LabeledContent("来源", value: item.source)
                                    }
                                    Section("执行与授权") {
                                        LabeledContent("当前状态", value: status(item))
                                        Text("工具登记和适配器存在不代表已连接或获准执行。具体输入、数据范围与授权要求在调用时确定。")
                                        if let liveBot { LabeledContent("Bot 默认策略", value: liveBot.permissionModeLabel) }
                                    }
                                }.navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).font(.body.weight(.medium))
                                    Text(status(item)).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: { Label(category.rawValue, systemImage: category.icon) }
                }
            }
            if nextCursor != nil {
                Section { Button("加载更多工具") { appendPage = true; revision += 1 }.disabled(loading) }
            }
            if !privateScope {
                Section("文件与知识") {
                    if openSessionAction == nil { NavigationLink("工作区文件") { WorkspaceFilesView(host: host) } }
                    NavigationLink("本地技能") { SkillsManagerView(host: host) }
                    NavigationLink("记忆管理") { MemoryVaultView(host: host, botId: bot?.id ?? host.bots.first(where: { !$0.isPrivate })?.id ?? "main", allowsSwitchingBot: bot == nil) }
                }
                Section("任务与自动化") {
                    if let bot {
                        NavigationLink("当前 Bot 任务") { SessionTaskCenterView(host: host, bot: bot) }
                    } else {
                        NavigationLink("运行任务") { JobsBotPickerView(host: host) }
                        NavigationLink("定时任务") { ScheduleBotPickerView(host: host) }
                    }
                }
                Section("模型与生成配置") {
                    NavigationLink("模型服务与凭据") { ProviderSettingsView(host: host) }
                    NavigationLink("图像生成配置") { ImageGenSettingsView() }
                    Text("配置完成后，实际可用性仍以模型和运行时的响应为准。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("插件状态与连接") {
                    if !host.builtinPlugins.isEmpty {
                        ForEach(host.builtinPlugins) { plugin in
                            LabeledContent(plugin.name, value: plugin.enabled ? "内置 · 已启用" : "内置 · 已暂停")
                        }
                    }
                    ForEach(host.installedPlugins) { plugin in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(plugin.name).font(.body)
                            Text("\(plugin.version) · \(plugin.enabled ? "已启用" : "未启用") · \(plugin.sourceLabel)")
                                .font(.footnote).foregroundStyle(.secondary)
                            if plugin.enabled != plugin.desiredEnabled { Text("配置等待运行时应用").font(.footnote).foregroundStyle(DS.Color.statusWarning) }
                        }
                    }
                    NavigationLink("插件管理") { PluginManagerView(host: host, sessionId: sessionID ?? "main") }
                    NavigationLink("外部连接器") { ConnectorMarketplaceView(host: host) }
                    Text("插件启用与连接配置并不授予所有工具调用权限。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("计算与开发") {
                    if openSessionAction == nil { NavigationLink("终端工作区") { TerminalWorkspaceView(host: host) } }
                    NavigationLink("Git 变更与 PR") { GitWorktreeTrackerView(host: host) }
                }
            } else {
                Section("私密话题") {
                    Label("共享工作区和扩展管理入口在此隐藏", systemImage: "lock.shield")
                    Text("返回应用工作台管理共享资源。私密正文不会由此传入共享目录。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "搜索全部工具目录")
        .navigationTitle(sessionID == nil ? "能力中心" : "会话环境")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { appendPage = false; revision += 1 } label: { Label("刷新环境与目录", systemImage: "arrow.clockwise") }.disabled(loading)
            }
        }
        .task(id: request) { await load(request) }
    }
    @MainActor private func load(_ key: Request) async {
        guard key == request, !Task.isCancelled else { return }
        if catalogGeneration != key.generation || !key.ready {
            tools = []
            nextCursor = nil
            totalCount = 0
            appendPage = false
            catalogGeneration = key.generation
        }
        guard key.ready else {
            loading = false
            error = "运行环境尚未就绪，连接后会自动刷新。"
            return
        }
        let append = appendPage && displayedQuery == key.query
        appendPage = false
        if displayedQuery != key.query { tools = []; nextCursor = nil; totalCount = 0 }
        displayedQuery = key.query
        loading = true
        error = nil
        do {
            if !key.query.isEmpty && !append { try await Task.sleep(nanoseconds: 250_000_000) }
            guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
            let generation = host.runtimeGeneration
            var params: [String: Any] = ["query": key.query]
            if let sessionID { params["sessionId"] = sessionID }
            if append { params["cursor"] = nextCursor }
            let response = try await rpc.request("capabilities.catalog", params: params, timeoutSeconds: 15)
            try Task.checkCancellation()
            let returnedSession = response["sessionId"] as? String
            guard request == key, generation == host.runtimeGeneration, returnedSession == sessionID,
                  let rows = response["tools"] as? [[String: Any]], let total = response["totalCount"] as? Int else {
                throw ModelProviderError.invalidResponse
            }
            let loaded = rows.compactMap { row -> CapabilityCatalogItem? in
                guard let name = row["name"] as? String else { return nil }
                return CapabilityCatalogItem(name: name, description: row["description"] as? String ?? "",
                    deferred: row["deferred"] as? Bool ?? false, registration: row["registration"] as? String ?? "unknown",
                    source: row["source"] as? String ?? "运行时未提供来源")
            }
            if !append { tools = [] }
            var seen = Set(tools.map(\.name))
            tools += loaded.filter { seen.insert($0.name).inserted }
            totalCount = total
            nextCursor = response["nextCursor"] as? String
            loading = false
        } catch {
            if !Task.isCancelled && request == key {
                self.error = tools.isEmpty ? "未能读取目录，请重试。" : "刷新失败，显示上次读取的内容。"
                loading = false
            }
        }
    }
}

struct SessionTaskCenterView: View {
    @ObservedObject var host: LocalAgentHost
    let bot: BotProfile
    @State private var scheduled = false
    var body: some View {
        VStack(spacing: 0) {
            Picker("任务类型", selection: $scheduled) {
                Text("运行任务").tag(false)
                Text("定时任务").tag(true)
            }.pickerStyle(.segmented).padding()
            if bot.isPrivate {
                Label("私密话题不开放此共享任务入口", systemImage: "lock.shield").padding()
                Spacer()
            } else if scheduled {
                ScheduleManagerView(host: host, botId: bot.id)
            } else {
                JobsManagerView(host: host, botId: bot.id)
            }
        }
        .navigationTitle("任务中心").navigationBarTitleDisplayMode(.inline)
    }
}
