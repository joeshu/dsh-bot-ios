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
            guard let name = row["name"] as? String, !name.isEmpty, seen.insert(name).inserted else { return nil }
            return Self(name: name, description: row["description"] as? String ?? "", deferred: row["deferred"] as? Bool ?? false)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct CapabilityCenterView: View {
    @ObservedObject var host: LocalAgentHost
    var sessionID: String? = nil
    var bot: BotProfile? = nil
    @State private var tools: [SessionToolItem] = []
    @State private var loading = false
    @State private var error: String?
    @State private var revision = 0
    @State private var query = ""
    private var liveBot: BotProfile? { host.bots.first { $0.id == bot?.id } }
    private var privateScope: Bool { bot?.isPrivate == true || liveBot?.isPrivate == true }
    private var filtered: [SessionToolItem] {
        query.isEmpty ? tools : tools.filter { $0.name.localizedStandardContains(query) || $0.description.localizedStandardContains(query) }
    }
    var body: some View {
        List {
            Section("作用范围") {
                Label(sessionID == nil ? "应用能力与配置" : "当前话题的工具登记", systemImage: "scope")
                if let liveBot { LabeledContent("Bot 默认审批", value: liveBot.permissionModeLabel) }
                Text("工具登记、配置与授权分别管理。已声明不等于可执行；执行前仍由当前模式和运行时政策检查。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if sessionID != nil {
                Section {
                    if loading { ProgressView("正在读取当前话题…") }
                    if let error {
                        Text(error).foregroundStyle(.secondary)
                        Button("重新读取") { revision += 1 }
                    } else if !loading && filtered.isEmpty {
                        Text(query.isEmpty ? "当前话题尚无动态工具登记。内置能力及配置见下方。" : "没有匹配的工具。")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(CapabilityCategory.allCases) { category in
                    let items = filtered.filter { CapabilityCategory.category(for: $0.name) == category }
                    if !items.isEmpty {
                        Section {
                            ForEach(items) { item in
                                NavigationLink {
                                    List {
                                        Section("工具声明") {
                                            LabeledContent("名称", value: item.name)
                                            Text(item.description.isEmpty ? "运行时未提供说明。" : item.description)
                                            LabeledContent("登记", value: item.deferred ? "按需加载" : "已声明")
                                            LabeledContent("来源", value: "当前话题运行时；未提供具体插件归属")
                                        }
                                        Section("执行与授权") {
                                            Text("登记读取未执行此工具，也未验证本次调用权限。具体输入、数据范围与授权要求在调用时确定。")
                                            if let liveBot { LabeledContent("默认策略", value: liveBot.permissionModeLabel) }
                                        }
                                    }
                                    .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.name).font(.body.weight(.medium))
                                        Text(item.deferred ? "按需加载 · 调用时检查权限" : "已声明 · 调用时检查权限")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        } header: { Label(category.rawValue, systemImage: category.icon) }
                    }
                }
            }
            if !privateScope {
                Section("文件与知识") {
                    NavigationLink("工作区文件") { WorkspaceFilesView(host: host) }
                    NavigationLink("本地技能") { SkillsManagerView(host: host) }
                    NavigationLink("记忆管理") { MemoryVaultView(host: host, botId: bot?.id ?? "main", allowsSwitchingBot: bot == nil) }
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
                Section("工具与连接") {
                    NavigationLink("插件管理") { PluginManagerView(host: host) }
                    NavigationLink("外部连接器") { ConnectorMarketplaceView(host: host) }
                    Text("插件启用与连接配置并不授予所有工具调用权限。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("计算与开发") {
                    NavigationLink("终端工作区") { TerminalWorkspaceView(host: host) }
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
        .modifier(CapabilitySearchField(enabled: sessionID != nil, query: $query))
        .navigationTitle("能力中心")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if sessionID != nil { ToolbarItem(placement: .primaryAction) {
                Button { revision += 1 } label: { Label("刷新登记", systemImage: "arrow.clockwise") }.disabled(loading)
            } }
        }
        .task(id: "\(sessionID ?? "global"):\(revision)") {
            guard let sessionID else { return }
            loading = true
            error = nil
            do {
                let result = try await SessionToolItem.load(host: host, sessionID: sessionID)
                guard !Task.isCancelled else { return }
                tools = result
            } catch {
                if !Task.isCancelled { self.error = "未能读取当前登记；保留上次读取内容。请确认引擎已就绪。" }
            }
            if !Task.isCancelled { loading = false }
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

private struct CapabilitySearchField: ViewModifier {
    let enabled: Bool
    @Binding var query: String
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.searchable(text: $query, prompt: "筛选当前话题工具") }
        else { content }
    }
}
