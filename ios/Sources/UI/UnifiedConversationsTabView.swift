import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

public typealias SessionsTabView = UnifiedConversationsTabView
public typealias BotRosterTabView = UnifiedConversationsTabView

private enum ConversationFilter: String, CaseIterable, Identifiable {
    case recent = "会话"
    case teams = "智能体"
    case groups = "群聊"
    case webSessions = "Web"

    var id: String { rawValue }

    static var visibleCases: [ConversationFilter] {
        allCases
    }

    var icon: String {
        switch self {
        case .recent: return "bubble.left.and.bubble.right.fill"
        case .teams: return "person.2.fill"
        case .groups: return "person.3.fill"
        case .webSessions: return "macwindow"
        }
    }
}

private enum ConversationsActiveSheet: Identifiable {
    case create(CreateBotInitialKind)
    case edit(BotProfile)
    case profile(BotProfile)
    case threads(BotProfile)
    case threadChat(BotProfile, SessionAddress)

    var id: String {
        switch self {
        case .create(let kind): return "create:\(kind.id)"
        case .edit(let bot): return "edit:\(bot.id)"
        case .profile(let bot): return "profile:\(bot.id)"
        case .threads(let bot): return "threads:\(bot.id)"
        case .threadChat(_, let addr): return "chat:\(addr.canonicalSessionId)"
        }
    }
}

/// Unified Tab 1 ("对话"): DS 4.0 hierarchical hub uniting recent topics, bot-grouped teams,
/// multi-agent groups, external conversation import, and standalone Web Workbench sessions.
public struct UnifiedConversationsTabView: View {
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var threadStore = BotThreadStore.shared

    @State private var filter: ConversationFilter = .recent
    @State private var searchText = ""
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var splitSelectedBotId: String? = nil
    @State private var splitSelectedAddress: SessionAddress? = nil
    @State private var showSearch = false
    @State private var activeSheet: ConversationsActiveSheet?
    @State private var pendingThreadChat: (BotProfile, SessionAddress)?
    @State private var presentedWebSession: WebSessionSummary?
    @State private var pendingDeleteBot: BotProfile?
    @State private var showDeleteConfirm = false
    @State private var pendingDeleteWebSession: WebSessionSummary?
    @State private var showDeleteWebSessionConfirm = false
    @State private var selectedBotFilterId: String? = nil
    @State private var pendingDeleteTopic: RecentTopic? = nil
    @State private var showDeleteTopicConfirm = false
    @State private var renamingTopic: RecentTopic? = nil
    @State private var renameTopicText = ""
    @State private var importBanner: String?

    public init(host: LocalAgentHost) {
        self.host = host
    }

    private var pendingCount: Int {
        host.pendingApprovals.count + host.pendingDSHQuestions.count
    }

    private func pendingCount(for botId: String) -> Int {
        let approvalCount = host.pendingApprovals.filter {
            host.resolveAddress($0.sessionId)?.botID == botId
        }.count
        let questionCount = host.pendingDSHQuestions.filter {
            host.resolveAddress($0.sessionId)?.botID == botId
        }.count
        return approvalCount + questionCount
    }

    private func sessionPendingCount(_ sessionId: String) -> Int {
        host.pendingApprovals.filter { $0.sessionId == sessionId }.count
            + host.pendingDSHQuestions.filter { $0.sessionId == sessionId }.count
    }

    private func lastActivityDate(for botId: String) -> Date {
        host.botMaxActivityDate(for: botId) ?? .distantPast
    }

    private var filteredBots: [BotProfile] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: [BotProfile]
        switch filter {
        case .recent:
            base = host.bots.sorted { lhs, rhs in
                let lhsPending = pendingCount(for: lhs.id)
                let rhsPending = pendingCount(for: rhs.id)
                if lhsPending != rhsPending { return lhsPending > rhsPending }
                let lhsStreaming = host.isBotStreaming(lhs.id)
                let rhsStreaming = host.isBotStreaming(rhs.id)
                if lhsStreaming != rhsStreaming { return lhsStreaming }
                let lhsDate = lastActivityDate(for: lhs.id)
                let rhsDate = lastActivityDate(for: rhs.id)
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                if lhs.isMain != rhs.isMain { return lhs.isMain }
                return lhs.name < rhs.name
            }
        case .teams:
            base = host.bots
        case .groups:
            base = host.bots.filter(\.isGroup)
        case .webSessions:
            base = []
        }
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.roleLabel.localizedCaseInsensitiveContains(q)
                || $0.model.localizedCaseInsensitiveContains(q)
                || $0.section.localizedCaseInsensitiveContains(q)
        }
    }

    private struct RecentTopic: Identifiable {
        let bot: BotProfile
        let thread: BotThread
        let activity: Date
        var id: String { thread.sessionId }
    }

    private func threadHasActiveConversation(_ thread: BotThread, bot: BotProfile) -> Bool {
        if bot.isPrivate { return false }
        if !thread.isDefault { return !thread.isArchived }
        if host.hasSessionHistory(thread.sessionId)
            || host.isSessionStreaming(thread.sessionId)
            || !host.queuedSubmissions(for: thread.sessionId).isEmpty
            || sessionPendingCount(thread.sessionId) > 0 {
            return true
        }
        let preview = (host.sessionPreview(for: thread.sessionId) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !preview.isEmpty
    }

    private var allActiveTopics: [RecentTopic] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let topics = host.bots.flatMap { bot -> [RecentTopic] in
            guard !bot.isPrivate else { return [] }
            let threads = threadStore.threads(for: bot.id)
            return threads.compactMap { thread in
                guard threadHasActiveConversation(thread, bot: bot) else { return nil }
                let preview = host.sessionPreview(for: thread.sessionId) ?? ""
                guard query.isEmpty || bot.name.localizedStandardContains(query)
                    || bot.roleLabel.localizedStandardContains(query)
                    || thread.title.localizedStandardContains(query)
                    || preview.localizedStandardContains(query) else { return nil }
                let date = host.sessionActivityDate(for: thread.sessionId) ?? (thread.isDefault ? .distantPast : thread.createdAt)
                return RecentTopic(bot: bot, thread: thread, activity: date)
            }
        }
        return Array(topics.sorted {
            if $0.thread.isPinned != $1.thread.isPinned { return $0.thread.isPinned }
            if $0.activity != $1.activity { return $0.activity > $1.activity }
            return $0.id < $1.id
        }.prefix(200))
    }

    private var botsWithActiveTopics: [BotProfile] {
        var seen = Set<String>()
        var result: [BotProfile] = []
        for topic in allActiveTopics {
            if seen.insert(topic.bot.id).inserted {
                result.append(topic.bot)
            }
        }
        return result
    }

    private var recentTopics: [RecentTopic] {
        guard let botFilter = selectedBotFilterId else { return allActiveTopics }
        return allActiveTopics.filter { $0.bot.id == botFilter }
    }

    private var groupedSections: [(title: String, bots: [BotProfile])] {
        let order = ["核心团队", "默认团队", "协作群聊", "私密空间"]
        var map: [String: [BotProfile]] = [:]
        for bot in filteredBots {
            let key = bot.isPrivate ? "私密空间" : (bot.isGroup ? "协作群聊" : (bot.section.isEmpty ? "默认团队" : bot.section))
            map[key, default: []].append(bot)
        }
        let sortedKeys = map.keys.sorted { lhs, rhs in
            let li = order.firstIndex(of: lhs) ?? Int.max
            let ri = order.firstIndex(of: rhs) ?? Int.max
            if li != ri { return li < ri }
            return lhs < rhs
        }
        return sortedKeys.compactMap { key in
            guard let list = map[key], !list.isEmpty else { return nil }
            return (title: key, bots: list)
        }
    }

    private var filteredWebSessions: [WebSessionSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return host.webStandaloneSessions }
        return host.webStandaloneSessions.filter {
            $0.sessionId.localizedCaseInsensitiveContains(q)
                || $0.lastMessagePreview.localizedCaseInsensitiveContains(q)
        }
    }

    private func filterCount(for item: ConversationFilter) -> Int {
        switch item {
        case .recent:
            return host.unifiedNavigationV2 ? allActiveTopics.count : host.bots.count
        case .teams:
            return host.bots.count
        case .groups:
            return host.bots.filter(\.isGroup).count
        case .webSessions:
            return host.webStandaloneSessions.count
        }
    }

    private func formatRelativeActivity(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return "昨天"
        }
        if let weekAgo = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: Date())), date >= weekAgo {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits))
    }

    private var emptyChildTopics: [(bot: BotProfile, thread: BotThread)] {
        host.bots.flatMap { bot -> [(BotProfile, BotThread)] in
            guard !bot.isPrivate else { return [] }
            return threadStore.threads(for: bot.id).compactMap { thread in
                guard !thread.isDefault,
                      !thread.isPinned,
                      !host.hasSessionHistory(thread.sessionId),
                      !host.isSessionStreaming(thread.sessionId),
                      host.queuedSubmissions(for: thread.sessionId).isEmpty,
                      (host.sessionPreview(for: thread.sessionId) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return nil
                }
                return (bot, thread)
            }
        }
    }

    private func cleanEmptyChildTopics() {
        let targets = emptyChildTopics
        guard !targets.isEmpty else { return }
        for item in targets {
            if splitSelectedAddress?.canonicalSessionId == item.thread.sessionId {
                splitSelectedAddress = nil
            }
            _ = threadStore.deleteThread(botId: item.bot.id, threadId: item.thread.id)
        }
        if let filterId = selectedBotFilterId, !allActiveTopics.contains(where: { $0.bot.id == filterId }) {
            selectedBotFilterId = nil
        }
        importBanner = "已清理 \(targets.count) 个空白子话题。"
        DSHaptics.notify(.success)
    }

    private func liveStreamPreview(for sessionId: String) -> String? {
        guard host.isSessionStreaming(sessionId) else { return nil }
        let stream = host.liveStream(for: sessionId)
        switch stream.phase {
        case .thinking:
            return "正在深度思考…"
        case .preparingTool(let name, _), .toolRunning(let name):
            let label = ToolIntentPresenter.localizedToolBadge(for: name).label
            return "正在执行：\(label)…"
        case .awaitingApproval:
            return "等待审批确认…"
        case .cancelling:
            return "正在停止…"
        case .connecting:
            return "正在连接模型…"
        case .generating:
            let tail = stream.content
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                return String(tail.suffix(80))
            }
            return "正在生成回复…"
        }
    }

    private func previewText(for bot: BotProfile) -> String {
        if bot.isPrivate { return "私密会话 · 需要 Face ID / 密码解锁" }
        let activeAddr = threadStore.activeAddress(for: bot.id)
        if let live = liveStreamPreview(for: activeAddr.canonicalSessionId) {
            return live
        }
        if host.isBotStreaming(bot.id) {
            return "正在生成回复…"
        }
        if let last = host.sessionPreview(for: activeAddr.canonicalSessionId)?
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !last.isEmpty {
            return last
        }
        let role = bot.roleLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !role.isEmpty { return role }
        return "通用智能体"
    }

    private func shortModelLabel(_ model: String) -> String {
        switch model {
        case ModelProvider.defaultModel: return "Flash"
        case ModelProvider.thinkingModel: return "Thinking"
        case "deepseek-v4-pro": return "V4 Pro"
        default:
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count > 16 { return String(trimmed.prefix(15)) + "…" }
            return trimmed.isEmpty ? "默认模型" : trimmed
        }
    }

    private var usesSplitView: Bool {
        horizontalSize == .regular && !dynamicType.isAccessibilitySize
    }

    private var splitActiveBot: BotProfile? {
        if let id = splitSelectedBotId, let found = host.bots.first(where: { $0.id == id }) {
            return found
        }
        return filteredBots.first ?? host.bots.first
    }

    private var splitDetailIdentity: String {
        splitSelectedAddress?.canonicalSessionId ?? splitActiveBot?.id ?? "empty"
    }

    private func selectFilter(_ next: ConversationFilter) {
        DSHaptics.impact(.soft)
        guard filter != next else { return }
        withAnimation(reduceMotion ? nil : DS.Motion.micro) {
            filter = next
        }
    }

    private func recordSelection(botId: String, address: SessionAddress?) {
        guard usesSplitView else { return }
        guard splitSelectedBotId != botId || splitSelectedAddress != address else { return }
        splitSelectedBotId = botId
        splitSelectedAddress = address
    }

    public var body: some View {
        Group {
            if usesSplitView {
                NavigationSplitView {
                    conversationList
                        .listStyle(.sidebar)
                        .scrollContentBackground(.hidden)
                        .background(DS.Color.surfaceGrouped)
                        .refreshable { await host.refreshSessionSummaries() }
                        .navigationTitle("对话")
                        .toolbar { toolbarContent }
                        .navigationSplitViewColumnWidth(min: 272, ideal: 312, max: 360)
                } detail: {
                    NavigationStack {
                        if let activeBot = splitActiveBot {
                            ChatView(bot: activeBot, host: host, initialAddress: splitSelectedAddress)
                                .id(splitDetailIdentity)
                                .transition(.opacity)
                        } else {
                            conversationEmptyDetailView
                        }
                    }
                    .animation(reduceMotion ? nil : DS.Motion.micro, value: splitDetailIdentity)
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                compactBody
            }
        }
        .sheet(item: $activeSheet, onDismiss: {
            if let pending = pendingThreadChat {
                pendingThreadChat = nil
                DispatchQueue.main.async {
                    activeSheet = .threadChat(pending.0, pending.1)
                }
            }
        }) { sheet in
            switch sheet {
            case .create(let kind):
                CreateBotSheet(host: host, initialKind: kind)
            case .edit(let target):
                EditBotSheet(bot: target, host: host)
            case .profile(let target):
                BotProfileSheet(bot: target, host: host)
            case .threads(let target):
                BotThreadsSheet(
                    bot: target,
                    threadStore: threadStore,
                    hasUnsentInput: false,
                    onSelectThread: { chosenThread in
                        threadStore.selectThread(chosenThread)
                        if usesSplitView {
                            withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                                splitSelectedBotId = target.id
                                splitSelectedAddress = chosenThread.address
                            }
                            activeSheet = nil
                        } else {
                            pendingThreadChat = (target, chosenThread.address)
                            activeSheet = nil
                        }
                    },
                    onDeleteSession: { sessionId in
                        await host.clearSession(sessionId)
                    }
                )
            case .threadChat(let bot, let address):
                NavigationStack {
                    ChatView(bot: bot, host: host, initialAddress: address)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("完成") { activeSheet = nil }
                            }
                        }
                }
            }
        }
        .fullScreenCover(item: $presentedWebSession) { session in
            DSHWebUIView(host: host, initialSessionId: session.sessionId)
        }
        .confirmationDialog(
            "确定删除「\(pendingDeleteBot?.name ?? "")」及其全部聊天记录？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                DSHaptics.impact(.medium)
                if let target = pendingDeleteBot {
                    pendingDeleteBot = nil
                    if splitSelectedBotId == target.id || splitSelectedAddress?.botID == target.id {
                        splitSelectedBotId = nil
                        splitSelectedAddress = nil
                    }
                    host.deleteBot(id: target.id)
                }
            }
            Button("取消", role: .cancel) { pendingDeleteBot = nil }
        }
        .confirmationDialog(
            "确定删除 Web 会话「\(pendingDeleteWebSession?.sessionId ?? "")」？此操作会从本地引擎彻底删除会话记录，无法恢复。",
            isPresented: $showDeleteWebSessionConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                DSHaptics.impact(.medium)
                if let target = pendingDeleteWebSession {
                    pendingDeleteWebSession = nil
                    if presentedWebSession?.sessionId == target.sessionId {
                        presentedWebSession = nil
                    }
                    Task {
                        await host.deleteWebSession(target.sessionId)
                    }
                }
            }
            Button("取消", role: .cancel) { pendingDeleteWebSession = nil }
        }
        .confirmationDialog(
            pendingDeleteTopic?.thread.isDefault == true
                ? "确定清空并移除「\(pendingDeleteTopic?.bot.name ?? "")」的主会话记录？"
                : "确定删除会话「\(pendingDeleteTopic?.thread.title ?? "")」？",
            isPresented: $showDeleteTopicConfirm,
            titleVisibility: .visible
        ) {
            Button(pendingDeleteTopic?.thread.isDefault == true ? "清空并移除" : "删除会话", role: .destructive) {
                DSHaptics.impact(.medium)
                if let target = pendingDeleteTopic {
                    pendingDeleteTopic = nil
                    deleteConfirmedTopic(target)
                }
            }
            Button("取消", role: .cancel) { pendingDeleteTopic = nil }
        } message: {
            if let target = pendingDeleteTopic {
                Text("仅删除该会话的聊天记录，不会删除智能体「\(target.bot.name)」或其他话题。")
            }
        }
        .alert("重命名会话", isPresented: Binding(
            get: { renamingTopic != nil },
            set: { if !$0 { renamingTopic = nil } }
        )) {
            TextField("输入新名称", text: $renameTopicText)
            Button("取消", role: .cancel) { renamingTopic = nil }
            Button("保存") {
                if let target = renamingTopic {
                    threadStore.renameThread(botId: target.bot.id, threadId: target.thread.id, title: renameTopicText)
                }
                renamingTopic = nil
            }
            .disabled(renameTopicText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var compactBody: some View {
        NavigationStack {
            conversationList
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .background(DS.Color.surfaceGrouped)
                .refreshable {
                    await host.refreshSessionSummaries()
                }
                .navigationTitle("对话")
                .toolbar { toolbarContent }
        }
    }

    private var conversationEmptyDetailView: some View {
        VStack(spacing: DS.Space.md) {
            conversationEmptyCard(
                icon: "bubble.left.and.bubble.right",
                title: "选择一个对话",
                subtitle: "从左侧选择智能体或话题开始协作，或点击下方新建智能体开始对话。",
                actionTitle: "新建智能体"
            ) {
                activeSheet = .create(.standard)
            }
            .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(DS.Space.lg)
        .background(DS.Color.surfaceGrouped)
    }

    @ViewBuilder
    private var conversationList: some View {
        List {
            // Layer 1: Live Runtime Status + Error/Loading Feedback + Quick-Switch Scope Rail
            Section {
                VStack(spacing: DS.Space.s8) {
                    DSRuntimeStatusBanner(host: host)
                    runtimeStateOverlayCard
                    conversationFilterRail
                }
            }
            .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
            .listRowBackground(Color.clear)

            if let importBanner {
                Section {
                    DSBannerCard(
                        icon: "square.and.arrow.down.fill",
                        tint: DS.Color.accent,
                        message: importBanner,
                        actionTitle: "知道了"
                    ) {
                        DSHaptics.impact(.soft)
                        self.importBanner = nil
                    }
                    .accessibilityAddTraits(.updatesFrequently)
                }
                .listRowInsets(EdgeInsets(top: DS.Space.s4, leading: DS.Space.md, bottom: DS.Space.s4, trailing: DS.Space.md))
                .listRowBackground(Color.clear)
            }

            if pendingCount > 0 {
                Section {
                    NavigationLink {
                        SessionInboxView(host: host)
                    } label: {
                        HStack(spacing: DS.Space.s12) {
                            Image(systemName: "bell.badge.fill")
                                .font(.title3)
                                .foregroundStyle(DS.Color.statusWarning)
                                .frame(width: 34, height: 34)
                                .background(DS.Color.statusWarning.opacity(0.14), in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("有 \(pendingCount) 项待审批或智能体提问")
                                    .dsFont(.intentTitle)
                                    .foregroundStyle(DS.Color.inkPrimary)
                                Text("点击集中处理，避免阻塞正在执行的会话")
                                    .dsFont(.captionRegular)
                                    .foregroundStyle(DS.Color.inkSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: DS.Space.minTap)
                        .padding(.horizontal, DS.Space.s12)
                        .padding(.vertical, DS.Space.xs)
                        .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .strokeBorder(DS.Color.statusWarning.opacity(0.35), lineWidth: DS.Border.hairline)
                        )
                        .dsElevation(.floating)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("有 \(pendingCount) 项待审批或智能体提问，点击集中处理")
                    .listRowInsets(EdgeInsets(top: DS.Space.s4, leading: DS.Space.md, bottom: DS.Space.s4, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                }
            }

            if showSearch {
                Section {
                    HStack(spacing: DS.Space.s8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(DS.Color.inkSecondary)
                        TextField("搜索智能体、职责、模型或 Web 会话", text: $searchText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !searchText.isEmpty {
                            Button {
                                DSHaptics.impact(.soft)
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(DS.Color.inkTertiary)
                            }
                            .buttonStyle(DSPressableButtonStyle(scale: 0.92))
                            .accessibilityLabel("清空搜索关键词")
                        }
                    }
                    .frame(minHeight: DS.Space.minTap)
                } header: {
                    conversationSectionHeader("快速搜索")
                }
            }

            let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if filter == .webSessions {
                webSessionsSection
            } else if filter == .recent && host.unifiedNavigationV2 {
                if botsWithActiveTopics.count >= 2 || selectedBotFilterId != nil {
                    Section {
                        activeBotFilterStrip
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                }
                Section {
                    if recentTopics.isEmpty {
                        emptyStateSection
                    } else {
                        ForEach(recentTopics) { topic in recentTopicRow(topic) }
                    }
                } header: {
                    conversationSectionHeader(
                        "进行中的会话",
                        subtitle: host.activeStreamingSessionIds.isEmpty
                            ? "\(recentTopics.count) 个"
                            : "\(host.activeStreamingSessionIds.count) 个运行中"
                    )
                }
            } else if filter == .teams || !host.unifiedNavigationV2 {
                if groupedSections.isEmpty {
                    Section {
                        emptyStateSection
                    } header: {
                        conversationSectionHeader("团队与智能体")
                    }
                } else {
                    ForEach(groupedSections, id: \.title) { group in
                        Section {
                            ForEach(group.bots) { bot in
                                botConversationRow(bot)
                            }
                        } header: {
                            conversationSectionHeader(group.title, subtitle: "\(group.bots.count) 个")
                        }
                    }
                }
            } else {
                Section {
                    if filteredBots.isEmpty {
                        emptyStateSection
                    } else {
                        ForEach(filteredBots) { bot in
                            botConversationRow(bot)
                        }
                    }
                } header: {
                    conversationSectionHeader(sectionHeaderTitle)
                }
            }

            if !trimmedQuery.isEmpty && filter != .webSessions {
                SessionSearchResults(host: host, query: trimmedQuery)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var conversationFilterRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.xs) {
                ForEach(ConversationFilter.visibleCases) { item in
                    let isSelected = filter == item
                    let count = filterCount(for: item)
                    Button {
                        selectFilter(item)
                    } label: {
                        HStack(spacing: DS.Space.s4) {
                            Image(systemName: item.icon)
                                .dsFont(.navMeta)
                            Text(item.rawValue)
                                .dsFont(isSelected ? .captionSemibold : .captionRegular)
                            if count > 0 {
                                Text("\(count)")
                                    .dsFont(.microBadge)
                                    .foregroundStyle(isSelected ? DS.Color.accent : DS.Color.inkTertiary)
                            }
                        }
                        .foregroundStyle(isSelected ? DS.Color.accent : DS.Color.inkPrimary)
                        .padding(.horizontal, DS.Space.s12)
                        .frame(minHeight: 34)
                        .background(isSelected ? DS.Color.accentSoft : DS.Color.surfaceElevated, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                isSelected ? DS.Color.accent.opacity(0.45) : DS.Color.hairline,
                                lineWidth: isSelected ? 1.0 : DS.Border.hairline
                            )
                        )
                        .dsElevation(.card)
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.96))
                    .accessibilityLabel("筛选：\(item.rawValue)，共 \(count) 项")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, DS.Space.xxs)
            .padding(.vertical, DS.Space.xxs)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                DSHaptics.impact(.soft)
                withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                    showSearch.toggle()
                    if !showSearch { searchText = "" }
                }
            } label: {
                Image(systemName: showSearch ? "magnifyingglass.circle.fill" : "magnifyingglass")
            }
            .accessibilityLabel("搜索对话")

            NavigationLink {
                SessionInboxView(host: host)
            } label: {
                Image(systemName: pendingCount > 0 ? "tray.full.fill" : "tray")
                    .foregroundStyle(pendingCount > 0 ? DS.Color.statusWarning : DS.Color.inkPrimary)
            }
            .accessibilityLabel("待处理收件箱")

            Menu {
                if let mainBot = host.bots.first(where: \.isMain) ?? host.bots.first {
                    Button {
                        let thread = threadStore.createThread(for: mainBot.id)
                        if usesSplitView {
                            splitSelectedBotId = mainBot.id
                            splitSelectedAddress = thread.address
                        } else {
                            DispatchQueue.main.async {
                                activeSheet = .threadChat(mainBot, thread.address)
                            }
                        }
                        DSHaptics.impact(.light)
                    } label: {
                        Label("在「\(mainBot.name)」开启新话题", systemImage: "plus.bubble")
                    }
                }
                Button {
                    DSHaptics.impact(.soft)
                    presentConversationImporter()
                } label: {
                    Label("导入外部对话 (JSON / Markdown)", systemImage: "square.and.arrow.down")
                }
                let emptyCount = emptyChildTopics.count
                if emptyCount > 0 {
                    Button {
                        cleanEmptyChildTopics()
                    } label: {
                        Label("清理空白子话题（\(emptyCount)）", systemImage: "sparkles")
                    }
                }
                Divider()
                Button {
                    DSHaptics.impact(.light)
                    activeSheet = .create(.standard)
                } label: {
                    Label("新建智能体", systemImage: "person.badge.plus")
                }
                Button {
                    DSHaptics.impact(.light)
                    activeSheet = .create(.group)
                } label: {
                    Label("新建协作群聊", systemImage: "person.3.fill")
                }
                // DesignSystem 4.0: Private session creation entry hidden (underlying model retained).
            } label: {
                Image(systemName: "plus.circle.fill")
            }
            .accessibilityLabel("新建或导入对话")
        }
    }

    private var sectionHeaderTitle: String {
        switch filter {
        case .recent:
            let streamingCount = host.activeStreamingSessionIds.count
            return streamingCount > 0 ? "最近对话（\(streamingCount) 个运行中）" : "最近对话（\(filteredBots.count)）"
        case .groups: return "协作群聊（\(filteredBots.count)）"
        default: return "对话列表"
        }
    }

    private func conversationSectionHeader(_ title: String, subtitle: String? = nil) -> some View {
        HStack(spacing: DS.Space.xs) {
            Text(title)
                .dsFont(.captionSemibold)
                .foregroundStyle(DS.Color.inkSecondary)
            if let subtitle {
                Text("· \(subtitle)")
                    .dsFont(.navMeta)
                    .foregroundStyle(DS.Color.inkTertiary)
            }
            Spacer(minLength: 0)
        }
        .textCase(nil)
        .padding(.top, DS.Space.s4)
    }

    @ViewBuilder
    private var runtimeStateOverlayCard: some View {
        if case .failed(let message) = host.state {
            conversationEmptyCard(
                icon: "exclamationmark.triangle.fill",
                title: "运行异常",
                subtitle: message,
                tint: DS.Color.statusDanger,
                actionTitle: "刷新状态"
            ) {
                Task { await host.refreshSessionSummaries() }
            }
        } else if let wsError = host.workspaceError, !wsError.isEmpty {
            conversationEmptyCard(
                icon: "externaldrive.badge.exclamationmark",
                title: "工作区异常",
                subtitle: wsError,
                tint: DS.Color.statusWarning
            )
        } else if (host.state == .starting || host.runtimeRecovering) && host.bots.isEmpty {
            conversationEmptyCard(
                icon: "arrow.triangle.2.circlepath",
                title: host.runtimeRecovering ? "运行环境恢复中…" : "正在加载对话列表…",
                subtitle: "正在同步本地智能体与最近会话记录，请稍候。",
                tint: DS.Color.statusRunning,
                isLoading: true
            )
        }
    }

    private func conversationEmptyCard(
        icon: String,
        title: String,
        subtitle: String,
        tint: Color = DS.Color.inkTertiary,
        isLoading: Bool = false,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.sm) {
                ZStack {
                    Circle()
                        .fill(DS.Color.surface)
                        .frame(width: 34, height: 34)
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: icon)
                            .dsFont(.intentTitle)
                            .foregroundStyle(tint)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .dsFont(.captionSemibold)
                        .foregroundStyle(tint == DS.Color.inkTertiary ? DS.Color.inkSecondary : tint)
                    Text(subtitle)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let actionTitle, let action {
                Button {
                    DSHaptics.impact(.soft)
                    action()
                } label: {
                    Text(actionTitle)
                        .dsFont(.captionSemibold)
                        .foregroundStyle(DS.Color.accent)
                        .padding(.horizontal, DS.Space.s12)
                        .padding(.vertical, DS.Space.xs)
                        .background(DS.Color.accentSoft, in: Capsule())
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.96))
            }
        }
        .padding(DS.Space.sm)
        .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
        )
        .dsElevation(.card)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var emptyStateSection: some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isSearching {
            conversationEmptyCard(
                icon: "magnifyingglass",
                title: "未找到匹配对话",
                subtitle: "尝试更换搜索关键词，或清空筛选查看全部对话。",
                actionTitle: "清空搜索"
            ) {
                searchText = ""
            }
            .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
            .listRowBackground(Color.clear)
        } else if filter == .recent && selectedBotFilterId != nil {
            conversationEmptyCard(
                icon: "line.3.horizontal.decrease.circle",
                title: "该智能体暂无进行中的会话",
                subtitle: "你可以切回查看全部活跃会话，或在「智能体」中直接发起新对话。",
                actionTitle: "查看全部会话"
            ) {
                selectedBotFilterId = nil
            }
            .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
            .listRowBackground(Color.clear)
        } else if filter == .recent {
            conversationEmptyCard(
                icon: "bubble.left.and.bubble.right",
                title: "暂无进行中的会话",
                subtitle: "点击下方开启新对话，或切换到「智能体」管理全部 Bot 角色。",
                actionTitle: "开启新对话"
            ) {
                if let mainBot = host.bots.first(where: \.isMain) ?? host.bots.first {
                    let thread = threadStore.createThread(for: mainBot.id)
                    if usesSplitView {
                        splitSelectedBotId = mainBot.id
                        splitSelectedAddress = thread.address
                    } else {
                        DispatchQueue.main.async {
                            activeSheet = .threadChat(mainBot, thread.address)
                        }
                    }
                } else {
                    activeSheet = .create(.standard)
                }
            }
            .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
            .listRowBackground(Color.clear)
        } else {
            conversationEmptyCard(
                icon: filter == .groups ? "person.3" : "bubble.left.and.bubble.right",
                title: "暂无\(filter.rawValue)对话",
                subtitle: "点击下方或右上角 + 创建智能体、协作群聊或导入外部对话。",
                actionTitle: filter == .groups ? "新建协作群聊" : "新建智能体"
            ) {
                activeSheet = .create(filter == .groups ? .group : .standard)
            }
            .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var webSessionsSection: some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Section {
            if filteredWebSessions.isEmpty {
                conversationEmptyCard(
                    icon: isSearching ? "magnifyingglass" : "globe",
                    title: isSearching ? "未找到匹配的 Web 会话" : "暂无独立的 Web 工作台会话",
                    subtitle: isSearching
                        ? "请调整搜索关键词，或清空筛选查看全部 Web 会话。"
                        : "在「工作台 → Web 工作台」中直接创建的会话会显示在这里，点击可一键续聊。",
                    actionTitle: isSearching ? "清空搜索" : nil,
                    action: isSearching ? { searchText = "" } : nil
                )
                .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                .listRowBackground(Color.clear)
            } else {
                ForEach(filteredWebSessions) { session in
                    Button {
                        DSHaptics.impact(.light)
                        presentedWebSession = session
                    } label: {
                        HStack(spacing: DS.Space.s12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                    .fill(DS.Color.accent.opacity(0.14))
                                    .frame(width: 40, height: 40)
                                Image(systemName: "macwindow")
                                    .foregroundStyle(DS.Color.accent)
                            }
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                HStack {
                                    Text(session.sessionId)
                                        .font(DS.Font.monoFootnote)
                                        .foregroundStyle(DS.Color.inkPrimary)
                                        .lineLimit(dynamicType.isAccessibilitySize ? 2 : 1)
                                    Spacer()
                                    Text(session.lastActivityAt.formatted(date: .omitted, time: .shortened))
                                        .dsFont(.navMeta)
                                        .foregroundStyle(DS.Color.inkTertiary)
                                }
                                Text(session.lastMessagePreview.isEmpty ? "\(session.eventCount) 条事件记录" : session.lastMessagePreview)
                                    .dsFont(.captionRegular)
                                    .foregroundStyle(DS.Color.inkSecondary)
                                    .lineLimit(dynamicType.isAccessibilitySize ? 4 : 2)
                            }
                            Image(systemName: "chevron.right")
                                .dsFont(.captionSemibold)
                                .foregroundStyle(DS.Color.inkTertiary)
                        }
                        .frame(minHeight: DS.Space.minTap)
                        .padding(.vertical, DS.Space.s4)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                    .swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) {
                            DSHaptics.impact(.medium)
                            pendingDeleteWebSession = session
                            showDeleteWebSessionConfirm = true
                        }
                    }
                }
            }
        } header: {
            conversationSectionHeader("Web 工作台独立会话", subtitle: "\(filteredWebSessions.count) 个")
        } footer: {
            Text("私密空间会话已自动隔离，不会出现在 Web 会话列表中。")
                .dsFont(.captionRegular)
                .foregroundStyle(DS.Color.inkTertiary)
        }
    }

    private var activeBotFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.xs) {
                let allSelected = selectedBotFilterId == nil
                Button {
                    DSHaptics.impact(.soft)
                    selectedBotFilterId = nil
                } label: {
                    Text("全部会话")
                        .dsFont(allSelected ? .captionSemibold : .captionRegular)
                        .foregroundStyle(allSelected ? DS.Color.accent : DS.Color.inkSecondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(allSelected ? DS.Color.accentSoft : DS.Color.surface, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                allSelected ? DS.Color.accent.opacity(0.4) : DS.Color.hairline,
                                lineWidth: DS.Border.hairline
                            )
                        )
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.96))

                ForEach(botsWithActiveTopics) { bot in
                    let isSelected = selectedBotFilterId == bot.id
                    let botTopicCount = allActiveTopics.filter { $0.bot.id == bot.id }.count
                    Button {
                        DSHaptics.impact(.soft)
                        selectedBotFilterId = isSelected ? nil : bot.id
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(DS.Style.botAvatarColor(bot))
                                .frame(width: 6, height: 6)
                            Text(bot.name)
                                .dsFont(isSelected ? .captionSemibold : .captionRegular)
                            Text("\(botTopicCount)")
                                .dsFont(.microBadge)
                                .foregroundStyle(isSelected ? DS.Color.accent : DS.Color.inkTertiary)
                        }
                        .foregroundStyle(isSelected ? DS.Color.accent : DS.Color.inkSecondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(isSelected ? DS.Color.accentSoft : DS.Color.surface, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                isSelected ? DS.Color.accent.opacity(0.4) : DS.Color.hairline,
                                lineWidth: DS.Border.hairline
                            )
                        )
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.96))
                }
            }
            .padding(.horizontal, DS.Space.xxs)
            .padding(.vertical, 2)
        }
    }

    private func cleanConversationHeadline(for thread: BotThread, bot: BotProfile) -> String {
        if !thread.isDefault {
            return thread.title
        }
        if let raw = host.sessionPreview(for: thread.sessionId)?
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            if raw.count <= 22 { return raw }
            return String(raw.prefix(21)) + "…"
        }
        return "\(bot.name) 主对话"
    }

    private func archiveTopicFromList(_ topic: RecentTopic) {
        guard !topic.thread.isDefault else { return }
        if splitSelectedAddress?.canonicalSessionId == topic.thread.sessionId {
            splitSelectedAddress = nil
        }
        threadStore.toggleArchive(botId: topic.bot.id, threadId: topic.thread.id)
        if selectedBotFilterId == topic.bot.id && !allActiveTopics.contains(where: { $0.bot.id == topic.bot.id }) {
            selectedBotFilterId = nil
        }
    }

    private func deleteConfirmedTopic(_ topic: RecentTopic) {
        let sid = topic.thread.sessionId
        let botId = topic.bot.id
        let threadId = topic.thread.id
        let isDefault = topic.thread.isDefault
        if splitSelectedAddress?.canonicalSessionId == sid || (isDefault && splitSelectedBotId == botId && splitSelectedAddress == nil) {
            splitSelectedAddress = nil
        }
        Task { @MainActor in
            if host.isSessionStreaming(sid) {
                await host.abortActiveTurn(sessionId: sid)
            }
            guard await host.clearSession(sid) else { return }
            if !isDefault {
                _ = threadStore.deleteThread(botId: botId, threadId: threadId)
            } else if topic.thread.isPinned {
                threadStore.togglePin(botId: botId, threadId: threadId)
            }
            if selectedBotFilterId == botId && !allActiveTopics.contains(where: { $0.bot.id == botId }) {
                selectedBotFilterId = nil
            }
        }
    }

    private func recentTopicRow(_ topic: RecentTopic) -> some View {
        let bot = topic.bot
        let thread = topic.thread
        let pending = sessionPendingCount(thread.sessionId)
        let isSelectedInSplit = usesSplitView && splitActiveBot?.id == bot.id
            && (splitSelectedAddress?.canonicalSessionId ?? threadStore.activeSessionId(for: bot.id)) == thread.sessionId
        return Group {
            if usesSplitView {
                Button {
                    if !bot.isPrivate {
                        Task { try? await host.loadSessionHistory(thread.sessionId) }
                    }
                    withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                        splitSelectedBotId = bot.id
                        splitSelectedAddress = thread.address
                    }
                    threadStore.selectThread(thread)
                    DSHaptics.impact(.light)
                } label: {
                    recentTopicRowLabel(topic: topic, bot: bot, thread: thread, pending: pending, selected: isSelectedInSplit)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                .listRowBackground(isSelectedInSplit ? DS.Color.accentSoft : nil)
            } else {
                NavigationLink {
                    ChatView(bot: bot, host: host, initialAddress: thread.address)
                        .onAppear {
                            recordSelection(botId: bot.id, address: thread.address)
                            if !bot.isPrivate {
                                Task { try? await host.loadSessionHistory(thread.sessionId) }
                            }
                        }
                } label: {
                    recentTopicRowLabel(topic: topic, bot: bot, thread: thread, pending: pending, selected: false)
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: !bot.isPrivate) {
            if !bot.isPrivate {
                Button {
                    DSHaptics.impact(.soft)
                    threadStore.togglePin(botId: bot.id, threadId: thread.id)
                } label: {
                    Label(thread.isPinned ? "取消置顶" : "置顶", systemImage: thread.isPinned ? "pin.slash" : "pin.fill")
                }
                .tint(DS.Color.accent)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                DSHaptics.impact(.medium)
                pendingDeleteTopic = topic
                showDeleteTopicConfirm = true
            } label: {
                Label("删除", systemImage: "trash")
            }
            if !thread.isDefault {
                Button {
                    DSHaptics.impact(.soft)
                    archiveTopicFromList(topic)
                } label: {
                    Label("归档", systemImage: "archivebox")
                }
                .tint(.indigo)
            }
        }
    }

    private func recentTopicRowLabel(topic: RecentTopic, bot: BotProfile, thread: BotThread, pending: Int, selected: Bool) -> some View {
        let isStreaming = host.isSessionStreaming(thread.sessionId)
        let avatarTint = DS.Style.botAvatarColor(bot)
        let headline = cleanConversationHeadline(for: thread, bot: bot)
        let livePreview = isStreaming ? liveStreamPreview(for: thread.sessionId) : nil
        let preview = host.sessionPreview(for: thread.sessionId)?
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: DS.Space.s12) {
            ZStack(alignment: .bottomTrailing) {
                DSBotAvatar(initials: bot.name, color: avatarTint, isPrivate: bot.isPrivate, size: 40)
                if isStreaming {
                    Circle()
                        .fill(DS.Color.statusRunning)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().stroke(DS.Color.canvas, lineWidth: 2))
                } else if thread.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 15, height: 15)
                        .background(DS.Color.accent, in: Circle())
                        .overlay(Circle().stroke(DS.Color.canvas, lineWidth: 1.5))
                }
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: DS.Space.s4) {
                HStack(spacing: DS.Space.xs) {
                    Text(headline)
                        .dsFont(.intentTitle)
                        .foregroundStyle(selected ? DS.Color.accent : DS.Color.inkPrimary)
                        .lineLimit(dynamicType.isAccessibilitySize ? 2 : 1)
                    Spacer(minLength: DS.Space.s4)
                    if pending > 0 {
                        DSStatusBadge("\(pending) 待办", color: DS.Color.statusWarning)
                    } else if isStreaming {
                        DSStatusBadge("运行中", color: DS.Color.accent)
                    } else if topic.activity > .distantPast {
                        Text(formatRelativeActivity(topic.activity))
                            .dsFont(.navMeta)
                            .foregroundStyle(DS.Color.inkTertiary)
                    }
                }
                if let livePreview, !livePreview.isEmpty {
                    Text(livePreview)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.accent)
                        .lineLimit(dynamicType.isAccessibilitySize ? 3 : 1)
                } else if let preview, !preview.isEmpty {
                    Text(preview)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .lineLimit(dynamicType.isAccessibilitySize ? 3 : 1)
                } else {
                    Text(isStreaming ? "正在生成回复…" : "点击继续此会话")
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkTertiary)
                        .lineLimit(1)
                }
                HStack(spacing: DS.Space.xs) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(avatarTint)
                            .frame(width: 5, height: 5)
                        Text(bot.name)
                            .dsFont(.microBadge)
                            .foregroundStyle(DS.Color.inkSecondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DS.Color.surface, in: Capsule())

                    if thread.isDefault {
                        Text("主会话")
                            .dsFont(.microBadge)
                            .foregroundStyle(DS.Color.inkTertiary)
                    }
                }
            }
        }
        .frame(minHeight: DS.Space.minTap)
        .padding(.vertical, DS.Space.s4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if !bot.isPrivate {
                Button {
                    DSHaptics.impact(.soft)
                    threadStore.togglePin(botId: bot.id, threadId: thread.id)
                } label: {
                    Label(thread.isPinned ? "取消置顶" : "置顶会话", systemImage: thread.isPinned ? "pin.slash" : "pin")
                }
                if !thread.isDefault {
                    Button {
                        DSHaptics.impact(.soft)
                        renameTopicText = thread.title
                        renamingTopic = topic
                    } label: {
                        Label("重命名会话", systemImage: "pencil")
                    }
                    Button {
                        DSHaptics.impact(.soft)
                        archiveTopicFromList(topic)
                    } label: {
                        Label("归档会话", systemImage: "archivebox")
                    }
                }
            }
            Button {
                DSHaptics.impact(.soft)
                activeSheet = .threads(bot)
            } label: {
                Label("查看「\(bot.name)」全部话题", systemImage: "square.stack")
            }
            Divider()
            Button(role: .destructive) {
                DSHaptics.impact(.medium)
                pendingDeleteTopic = topic
                showDeleteTopicConfirm = true
            } label: {
                Label(thread.isDefault ? "清空并移除会话" : "删除此会话", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func botConversationRow(_ bot: BotProfile) -> some View {
        let isBotStreaming = host.isBotStreaming(bot.id)
        let botPending = pendingCount(for: bot.id)
        let threads = threadStore.threads(for: bot.id)
        let activeAddr = threadStore.activeAddress(for: bot.id)
        let activeTitle = threadStore.threadTitle(for: activeAddr)

        let isSelectedInSplit = usesSplitView && splitActiveBot?.id == bot.id
        Group {
            if usesSplitView {
                Button {
                    withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                        splitSelectedBotId = bot.id
                        splitSelectedAddress = nil
                    }
                    DSHaptics.impact(.light)
                } label: {
                    botConversationRowLabel(
                        bot: bot,
                        isBotStreaming: isBotStreaming,
                        botPending: botPending,
                        threads: threads,
                        activeTitle: activeTitle,
                        selected: isSelectedInSplit
                    )
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                .listRowBackground(isSelectedInSplit ? DS.Color.accentSoft : nil)
            } else {
                NavigationLink {
                    ChatView(bot: bot, host: host)
                        .onAppear {
                            recordSelection(botId: bot.id, address: nil)
                        }
                } label: {
                    botConversationRowLabel(
                        bot: bot,
                        isBotStreaming: isBotStreaming,
                        botPending: botPending,
                        threads: threads,
                        activeTitle: activeTitle,
                        selected: false
                    )
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: !bot.isPrivate) {
            if !bot.isPrivate {
                Button {
                    let thread = threadStore.createThread(for: bot.id)
                    if usesSplitView {
                        splitSelectedBotId = bot.id
                        splitSelectedAddress = thread.address
                    } else {
                        activeSheet = .threadChat(bot, thread.address)
                    }
                    DSHaptics.impact(.light)
                } label: {
                    Label("新话题", systemImage: "plus.bubble")
                }
                .tint(DS.Color.accent)
            }
        }
        .swipeActions(edge: .trailing) {
            if !bot.isMain {
                Button("删除", role: .destructive) {
                    DSHaptics.impact(.medium)
                    pendingDeleteBot = bot
                    showDeleteConfirm = true
                }
            }
            if !bot.isPrivate {
                Button("编辑") {
                    DSHaptics.impact(.soft)
                    activeSheet = .edit(bot)
                }
                .tint(DS.Color.accent)
            }
        }
        .contextMenu {
            if !bot.isPrivate {
                Button {
                    DSHaptics.impact(.soft)
                    activeSheet = .profile(bot)
                } label: {
                    Label("查看档案与服务商", systemImage: "person.text.rectangle")
                }
                Button {
                    DSHaptics.impact(.soft)
                    activeSheet = .threads(bot)
                } label: {
                    Label("管理子话题（\(threads.count)）", systemImage: "text.bubble")
                }
                Button {
                    DSHaptics.impact(.light)
                    let thread = threadStore.createThread(for: bot.id)
                    if usesSplitView {
                        splitSelectedBotId = bot.id
                        splitSelectedAddress = thread.address
                    } else {
                        DispatchQueue.main.async {
                            activeSheet = .threadChat(bot, thread.address)
                        }
                    }
                } label: {
                    Label("新建子话题", systemImage: "plus.bubble")
                }
                Button {
                    DSHaptics.impact(.soft)
                    activeSheet = .edit(bot)
                } label: {
                    Label("编辑智能体", systemImage: "slider.horizontal.3")
                }
                if host.hasSessionHistory(bot.id) {
                    Button(role: .destructive) {
                        DSHaptics.impact(.medium)
                        let defThread = threads.first(where: \.isDefault) ?? BotThread(id: "default", botId: bot.id, title: "主会话", isDefault: true)
                        pendingDeleteTopic = RecentTopic(bot: bot, thread: defThread, activity: host.sessionActivityDate(for: bot.id) ?? .distantPast)
                        showDeleteTopicConfirm = true
                    } label: {
                        Label("清空主会话记录", systemImage: "eraser")
                    }
                }
            }
            if !bot.isMain {
                if !bot.isPrivate { Divider() }
                Button(role: .destructive) {
                    DSHaptics.impact(.medium)
                    pendingDeleteBot = bot
                    showDeleteConfirm = true
                } label: {
                    Label("删除智能体", systemImage: "trash")
                }
            }
        }
    }

    private func botConversationRowLabel(
        bot: BotProfile,
        isBotStreaming: Bool,
        botPending: Int,
        threads: [BotThread],
        activeTitle: String?,
        selected: Bool
    ) -> some View {
        HStack(spacing: DS.Space.s12) {
            ZStack(alignment: .bottomTrailing) {
                DSBotAvatar(initials: bot.name, color: DS.Style.botAvatarColor(bot), isPrivate: bot.isPrivate, size: 44)
                if isBotStreaming {
                    Circle()
                        .fill(DS.Color.accent)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().stroke(DS.Color.canvas, lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                HStack(spacing: DS.Space.xs) {
                    Text(bot.name)
                        .dsFont(.intentTitle)
                        .foregroundStyle(selected ? DS.Color.accent : DS.Color.inkPrimary)
                        .lineLimit(dynamicType.isAccessibilitySize ? 2 : 1)
                    if bot.isMain {
                        DSStatusBadge("主", color: DS.Color.accent)
                    } else if bot.isPrivate {
                        DSStatusBadge("私密", color: DS.Color.statusWarning, icon: "lock.fill")
                    } else if bot.isGroup {
                        DSStatusBadge("群聊", color: DS.Color.statusSuccess)
                    }
                    Spacer(minLength: DS.Space.s4)
                    if botPending > 0 {
                        DSStatusBadge("\(botPending) 待办", color: DS.Color.statusWarning)
                    } else if isBotStreaming {
                        DSStatusBadge("运行中", color: DS.Color.accent)
                    } else if !bot.isPrivate {
                        let lastDate = lastActivityDate(for: bot.id)
                        if lastDate > .distantPast {
                            Text(formatRelativeActivity(lastDate))
                                .dsFont(.navMeta)
                                .foregroundStyle(DS.Color.inkTertiary)
                        }
                    }
                }

                Text(previewText(for: bot))
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineLimit(dynamicType.isAccessibilitySize ? 3 : 1)

                HStack(spacing: DS.Space.xs) {
                    Text(shortModelLabel(bot.model))
                        .dsFont(.metaMono)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .padding(.horizontal, DS.Space.xs)
                        .padding(.vertical, 2)
                        .background(DS.Color.surface, in: Capsule())

                    if let profileId = bot.providerProfileId,
                       let profile = ProviderProfileStore.shared.profiles.first(where: { $0.id == profileId }) {
                        Text(profile.name)
                            .dsFont(.navMeta)
                            .foregroundStyle(DS.Color.statusThinking)
                            .padding(.horizontal, DS.Space.xs)
                            .padding(.vertical, 2)
                            .background(DS.Color.statusThinking.opacity(0.10), in: Capsule())
                            .lineLimit(1)
                    }

                    if !bot.isPrivate && (threads.count > 1 || activeTitle != nil) {
                        HStack(spacing: DS.Space.xxs) {
                            Image(systemName: "text.bubble")
                                .font(.system(size: 9))
                            Text(threads.count > 1 ? "\(threads.count) 话题" : (activeTitle ?? "话题"))
                                .dsFont(.navMeta)
                                .lineLimit(1)
                        }
                        .foregroundStyle(DS.Color.accent)
                        .padding(.horizontal, DS.Space.xs)
                        .padding(.vertical, 2)
                        .background(DS.Color.accentSoft, in: Capsule())
                    }
                }
            }
        }
        .frame(minHeight: DS.Space.minTap)
        .padding(.vertical, DS.Space.s4)
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func presentConversationImporter() {
        #if canImport(UIKit)
        NativeDocumentPicker.present(contentTypes: [.json, .plainText, .text], allowsMultipleSelection: false) { urls in
            guard let url = urls.first else { return }
            do {
                let bot = try host.importConversation(from: url)
                importBanner = "已导入对话「\(bot.name)」，可直接点击进入继续追问。"
                DSHaptics.notify(.success)
            } catch {
                importBanner = "导入对话失败：\(error.localizedDescription)"
                DSHaptics.notify(.error)
            }
        }
        #endif
    }
}
