import LocalAuthentication
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 4. 4-Layer Memory & Reversible Journal View (with optional Public Bot Switcher)

public struct MemoryVaultView: View {
    @ObservedObject var host: LocalAgentHost
    let initialBotId: String
    let allowsSwitchingBot: Bool
    @State private var activeBotId: String

    private struct Record: Identifiable {
        let id: String
        let title: String
        let content: String
        let layer: String

        init?(_ raw: [String: Any]) {
            guard let id = raw["journalId"] as? String else { return nil }
            self.id = id
            title = raw["title"] as? String ?? "未命名记忆"
            content = raw["content"] as? String ?? ""
            layer = raw["layer"] as? String ?? ""
        }
    }

    @State private var journal: [Record] = []
    @State private var journalBotId: String?
    @State private var reloadGeneration = UUID()
    @State private var legacy: [Record] = []
    @State private var showsLegacy = false
    @State private var status = ""
    @State private var showAddMemory = false
    @State private var newMemTitle = ""
    @State private var newMemContent = ""
    @State private var newMemLayer = "pinned"
    @State private var searchText = ""
    @State private var layerFilter = "all"
    @State private var pendingUndoRecord: Record?
    @State private var isSavingMemory = false
    @Environment(\.scenePhase) private var phase

    public init(host: LocalAgentHost, botId: String, allowsSwitchingBot: Bool = false) {
        self.host = host
        self.initialBotId = botId
        self.allowsSwitchingBot = allowsSwitchingBot
        let resolvedInitial: String
        if allowsSwitchingBot,
           host.bots.first(where: { $0.id == botId })?.isPrivate == true {
            resolvedInitial = host.bots.first(where: { !$0.isPrivate })?.id ?? "main"
        } else {
            resolvedInitial = botId
        }
        _activeBotId = State(initialValue: resolvedInitial)
    }

    private var publicBots: [BotProfile] {
        host.bots.filter { !$0.isPrivate }
    }

    private var activeBotName: String {
        host.bots.first(where: { $0.id == activeBotId })?.name ?? activeBotId
    }

    private var isBlockedPrivateBot: Bool {
        allowsSwitchingBot && host.bots.first(where: { $0.id == activeBotId })?.isPrivate == true
    }

    private var filteredJournal: [Record] {
        guard !isBlockedPrivateBot, journalBotId == activeBotId else { return [] }
        return journal.filter { row in
            let matchesLayer = layerFilter == "all" || row.layer == layerFilter
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matchesSearch = q.isEmpty || row.title.lowercased().contains(q) || row.content.lowercased().contains(q)
            return matchesLayer && matchesSearch
        }
    }

    public var body: some View {
        List {
            if !isBlockedPrivateBot {
                KnowledgeBaseAndTimelineSection(host: host, botId: activeBotId)
                    .id(activeBotId)
            }
            if allowsSwitchingBot && publicBots.count > 1 {
                Section("选择智能体记忆空间") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(publicBots) { bot in
                                let selected = bot.id == activeBotId
                                Button {
                                    activeBotId = bot.id
                                    DSHaptics.impact(.light)
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(selected ? DS.Color.onAccent : DS.Style.botAvatarColor(bot))
                                            .frame(width: 8, height: 8)
                                        Text(bot.name)
                                            .font(.caption.weight(selected ? .semibold : .medium))
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(selected ? DS.Color.accent : DS.Color.surface)
                                    .foregroundStyle(selected ? DS.Color.onAccent : .primary)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    Text("私密智能体的记忆受独立硬件锁保护，请直接从私密会话右上角工作抽屉查看。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Picker("筛选", selection: $layerFilter) {
                    Text("全部 (\(journal.count))").tag("all")
                    Text("常驻 (随对话发送)").tag("pinned")
                    Text("仅本机 (Delta)").tag("delta")
                }
                .pickerStyle(.segmented)
            }

            Section("「\(activeBotName)」的记忆 (\(filteredJournal.count))") {
                if filteredJournal.isEmpty {
                    DSEmptyStateView(
                        icon: "brain.head.profile",
                        title: journal.isEmpty ? "暂无记忆记录" : "无匹配记忆",
                        subtitle: journal.isEmpty ? "你可以点击右上角手动新增常驻或本机记忆，或在长对话中将助手回复一键存入。" : "尝试切换上方分类筛选或清空搜索词。"
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(filteredJournal) { row in
                        HStack(alignment: .top, spacing: 10) {
                            memoryRow(row)
                            Spacer()
                            Button("撤销", role: .destructive) {
                                pendingUndoRecord = row
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            Section("升级前的未归属记忆") {
                if !showsLegacy {
                    Button {
                        Task {
                            let context = LAContext()
                            do {
                                guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "查看升级前的记忆") else { return }
                                showsLegacy = true
                                await reload()
                            } catch { status = "无法验证设备身份。" }
                        }
                    } label: {
                        Label("验证设备身份并查看旧记忆", systemImage: "faceid")
                    }
                } else {
                    Text("选择归属后，这条记忆将移到「\(activeBotName)」。常驻记忆会随请求发给模型服务。")
                        .font(.caption).foregroundStyle(.secondary)
                    if legacy.isEmpty {
                        Text("暂无未归属记忆").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(legacy) { row in
                        HStack {
                            memoryRow(row)
                            Spacer()
                            Button("分配给当前 Bot") {
                                let targetBot = activeBotId
                                Task { await mutate("memory.assign", id: row.id, botId: targetBot) }
                            }
                                .buttonStyle(.bordered)
                                .font(.caption)
                        }
                    }
                }
            }
            if !status.isEmpty { Section("状态") { Text(status).font(.caption) } }
        }
        .searchable(text: $searchText, prompt: "搜索记忆标题或内容")
        .refreshable { await reload() }
        .navigationTitle("记忆中心")
        .onChange(of: phase) { phase in
            if phase == .background { showsLegacy = false; legacy = [] }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAddMemory = true } label: { Label("新增", systemImage: "plus") }
                    .disabled(isBlockedPrivateBot)
            }
        }
        .sheet(isPresented: $showAddMemory) {
            NavigationStack {
                Form {
                    Section("归属智能体：\(activeBotName)") {
                        TextField("记忆标题", text: $newMemTitle)
                        Picker("记忆层级", selection: $newMemLayer) {
                            Text("常驻 · 随聊天自动发送给模型").tag("pinned")
                            Text("手动查阅 · 仅保存在本机").tag("delta")
                        }
                        TextField("记忆内容", text: $newMemContent, axis: .vertical).lineLimit(3...6)
                    }
                    if !status.isEmpty { Text(status).font(.caption) }
                }
                .navigationTitle("新增记忆")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("取消") { showAddMemory = false } }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(isSavingMemory ? "保存中…" : "保存") {
                            guard !isSavingMemory, !isBlockedPrivateBot else { return }
                            let decision = PrivacyGate.evaluateMemoryWrite(title: newMemTitle, content: newMemContent)
                            if case .hardBlock(let reason) = decision {
                                status = "隐私闸门拦截：\(reason)"
                                DSHaptics.notify(.error)
                                return
                            }
                            isSavingMemory = true
                            Task {
                                defer { isSavingMemory = false }
                                do {
                                    guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
                                    _ = try await rpc.request("memory.add", params: [
                                        "botId": activeBotId, "title": newMemTitle, "content": newMemContent, "layer": newMemLayer
                                    ])
                                    newMemTitle = ""
                                    newMemContent = ""
                                    showAddMemory = false
                                    if case .softWarn(let reason) = decision {
                                        status = "已保存（隐私提示：\(reason)）"
                                    } else {
                                        status = ""
                                    }
                                    await reload()
                                } catch { status = error.localizedDescription }
                            }
                        }
                        .disabled(
                            isSavingMemory
                            || isBlockedPrivateBot
                            || newMemTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || newMemContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                    }
                }
            }
        }
        .confirmationDialog(
            "确认撤销这条记忆？",
            isPresented: Binding(
                get: { pendingUndoRecord != nil },
                set: { if !$0 { pendingUndoRecord = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let record = pendingUndoRecord {
                Button("撤销「\(record.title)」", role: .destructive) {
                    let targetBot = activeBotId
                    pendingUndoRecord = nil
                    Task { await mutate("memory.undo", id: record.id, botId: targetBot) }
                }
            }
            Button("取消", role: .cancel) { pendingUndoRecord = nil }
        } message: {
            Text("撤销后该记忆将不再注入后续对话。")
        }
        .task(id: activeBotId) { await reload() }
    }

    private func memoryRow(_ row: Record) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(row.title).font(.subheadline.weight(.semibold))
                DSStatusBadge(
                    row.layer == "pinned" ? "常驻" : "本机",
                    color: row.layer == "pinned" ? DS.Color.accent : .secondary
                )
            }
            Text(row.content)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private func mutate(_ method: String, id: String, botId: String) async {
        do {
            guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
            let result = try await rpc.request(method, params: ["botId": botId, "journalId": id])
            guard activeBotId == botId else { return }
            status = (result["assigned"] as? Bool == true || result["undone"] as? Bool == true) ? "" : "这条记忆已变更。"
            await reload()
        } catch {
            if activeBotId == botId { status = error.localizedDescription }
        }
    }

    private func reload() async {
        let targetBot = activeBotId
        if allowsSwitchingBot,
           host.bots.first(where: { $0.id == targetBot })?.isPrivate == true {
            journal = []
            journalBotId = targetBot
            status = "私密智能体的记忆受独立硬件锁保护，请从私密会话内查看。"
            return
        }
        let generation = UUID()
        reloadGeneration = generation
        do {
            guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
            let current = try await rpc.request("memory.journal", params: ["botId": targetBot])
            guard !Task.isCancelled, reloadGeneration == generation, activeBotId == targetBot else { return }
            journal = (current["records"] as? [[String: Any]] ?? []).compactMap(Record.init)
            journalBotId = targetBot
            if showsLegacy {
                let previous = try await rpc.request("memory.legacy")
                if !Task.isCancelled, reloadGeneration == generation, activeBotId == targetBot, showsLegacy {
                    legacy = (previous["records"] as? [[String: Any]] ?? []).compactMap(Record.init)
                }
            }
        } catch {
            if !Task.isCancelled, reloadGeneration == generation, activeBotId == targetBot {
                status = error.localizedDescription
            }
        }
    }
}

