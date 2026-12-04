import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

public typealias SessionsTabView = UnifiedConversationsTabView
public typealias BotRosterTabView = UnifiedConversationsTabView

private enum ConversationFilter: String, CaseIterable, Identifiable {
    case recent = "最近"
    case teams = "团队"
    case groups = "群聊"
    case webSessions = "Web"

    var id: String { rawValue }

    static var visibleCases: [ConversationFilter] {
        allCases
    }

    var icon: String {
        switch self {
        case .recent: return "clock.fill"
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
    @State private var presentedWebSession: WebSessionSummary?
    @State private var pendingDeleteBot: BotProfile?
    @State private var showDeleteConfirm = false
    @State private var pendingDeleteWebSession: WebSessionSummary?
    @State private var showDeleteWebSessionConfirm = false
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

    private var recentTopics: [RecentTopic] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let topics = host.bots.flatMap { bot -> [RecentTopic] in
            let threads = bot.isPrivate ? [threadStore.activeThread(for: bot.id)] : threadStore.threads(for: bot.id)
            return threads.compactMap { thread in
                guard query.isEmpty || bot.name.localizedStandardContains(query)
                    || bot.roleLabel.localizedStandardContains(query)
                    || (!bot.isPrivate && thread.title.localizedStandardContains(query)) else { return nil }
                let date = bot.isPrivate ? Date.distantPast
                    : host.sessionActivityDate(for: thread.sessionId) ?? (thread.isDefault ? .distantPast : thread.createdAt)
                return RecentTopic(bot: bot, thread: thread, activity: date)
            }
        }
        return Array(topics.sorted {
            if $0.thread.isPinned != $1.thread.isPinned { return $0.thread.isPinned }
            if $0.activity != $1.activity { return $0.activity > $1.activity }
            return $0.id < $1.id
        }.prefix(200))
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
            return host.unifiedNavigationV2 ? recentTopics.count : host.bots.count
        case .teams:
            return host.bots.count
        case .groups:
            return host.bots.filter(\.isGroup).count
        case .webSessions:
            return host.webStandaloneSessions.count
        }
    }

    private func previewText(for bot: BotProfile) -> String {
        if bot.isPrivate { return "私密会话 · 需要 Face ID / 密码解锁" }
        let activeAddr = threadStore.activeAddress(for: bot.id)
        if host.isSessionStreaming(activeAddr.canonicalSessionId) || host.isBotStreaming(bot.id) {
            return "正在生成回复…"
        }
        if let last = host.sessionPreview(for: activeAddr.canonicalSessionId), !last.isEmpty {
            return last
        }
        if let rootLast = host.sessionPreview(for: bot.id), !rootLast.isEmpty {
            return rootLast
        }
        return bot.roleLabel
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
        .sheet(item: $activeSheet) { sheet in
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
                            DispatchQueue.main.async {
                                activeSheet = .threadChat(target, chosenThread.address)
                            }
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
                    .buttonStyle(DSPressableButtonStyle(scale: 0.985))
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
                Section {
                    if recentTopics.isEmpty {
                        emptyStateSection
                    } else {
                        ForEach(recentTopics) { topic in recentTopicRow(topic) }
                    }
                } header: {
                    conversationSectionHeader(
                        "最近话题",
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
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                ForEach(ConversationFilter.visibleCases) { item in
                    Button {
                        selectFilter(item)
                    } label: {
                        if filter == item {
                            Label(item.rawValue, systemImage: "checkmark")
                        } else {
                            Label(item.rawValue, systemImage: item.icon)
                        }
                    }
                }
            } label: {
                HStack(spacing: DS.Space.s4) {
                    Text(filter.rawValue)
                        .dsFont(.navTitle)
                        .foregroundStyle(DS.Color.inkPrimary)
                    Image(systemName: "chevron.down")
                        .dsFont(.navMeta)
                        .foregroundStyle(DS.Color.inkSecondary)
                }
            }
            .accessibilityLabel("切换对话筛选视图")
        }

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
                            activeSheet = .threadChat(mainBot, thread.address)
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
        } else if filter == .recent {
            conversationEmptyCard(
                icon: "clock.arrow.circlepath",
                title: "暂无最近话题",
                subtitle: "新建智能体或在主智能体中开启新话题后，最近活跃会话将展示在此处。",
                actionTitle: "新建智能体"
            ) {
                activeSheet = .create(.standard)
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

    private func recentTopicRow(_ topic: RecentTopic) -> some View {
        let bot = topic.bot
        let thread = topic.thread
        let pending = host.pendingApprovals.filter { $0.sessionId == thread.sessionId }.count
            + host.pendingDSHQuestions.filter { $0.sessionId == thread.sessionId }.count
        let isSelectedInSplit = usesSplitView && splitActiveBot?.id == bot.id
            && (splitSelectedAddress?.canonicalSessionId ?? threadStore.activeSessionId(for: bot.id)) == thread.sessionId
        return Group {
            if usesSplitView {
                Button {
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
                } label: {
                    recentTopicRowLabel(topic: topic, bot: bot, thread: thread, pending: pending, selected: false)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                .simultaneousGesture(TapGesture().onEnded {
                    DSHaptics.impact(.soft)
                    recordSelection(botId: bot.id, address: thread.address)
                })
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
    }

    private func recentTopicRowLabel(topic: RecentTopic, bot: BotProfile, thread: BotThread, pending: Int, selected: Bool) -> some View {
        HStack(spacing: DS.Space.s12) {
            DSBotAvatar(initials: bot.name, color: DS.Style.botAvatarColor(bot), isPrivate: bot.isPrivate, size: 44)
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                HStack(spacing: DS.Space.xs) {
                    Text(bot.isPrivate ? bot.name : (thread.isDefault ? bot.name : thread.title))
                        .dsFont(.intentTitle)
                        .foregroundStyle(selected ? DS.Color.accent : DS.Color.inkPrimary)
                        .lineLimit(dynamicType.isAccessibilitySize ? 2 : 1)
                    if thread.isPinned && !bot.isPrivate {
                        Image(systemName: "pin.fill")
                            .dsFont(.navMeta)
                            .foregroundStyle(DS.Color.accent)
                    }
                    Spacer(minLength: DS.Space.s4)
                    if bot.isPrivate {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(DS.Color.statusWarning)
                    } else if pending > 0 {
                        DSStatusBadge("\(pending) 待办", color: DS.Color.statusWarning)
                    } else if host.isSessionStreaming(thread.sessionId) {
                        DSStatusBadge("运行中", color: DS.Color.accent)
                    } else if topic.activity > .distantPast {
                        Text(topic.activity.formatted(date: .omitted, time: .shortened))
                            .dsFont(.navMeta)
                            .foregroundStyle(DS.Color.inkTertiary)
                    }
                }
                if bot.isPrivate {
                    Text("解锁后查看话题内容")
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                } else {
                    Text(thread.isDefault ? "\(bot.name) · 主会话" : bot.name)
                        .dsFont(.navMeta)
                        .foregroundStyle(DS.Color.inkTertiary)
                    Text(host.sessionPreview(for: thread.sessionId) ?? "开始这个话题")
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .lineLimit(dynamicType.isAccessibilitySize ? 3 : 2)
                }
            }
        }
        .frame(minHeight: DS.Space.minTap)
        .padding(.vertical, DS.Space.s4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button {
                DSHaptics.impact(.soft)
                activeSheet = .threads(bot)
            } label: {
                Label("管理此 Bot 的话题", systemImage: "square.stack")
            }
            if !bot.isPrivate {
                Button {
                    DSHaptics.impact(.soft)
                    threadStore.togglePin(botId: bot.id, threadId: thread.id)
                } label: {
                    Label(thread.isPinned ? "取消置顶" : "置顶话题", systemImage: "pin")
                }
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
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                .simultaneousGesture(TapGesture().onEnded {
                    DSHaptics.impact(.soft)
                    recordSelection(botId: bot.id, address: nil)
                })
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
                        activeSheet = .threadChat(bot, thread.address)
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
                            Text(lastDate.formatted(date: .omitted, time: .shortened))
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
                        Button {
                            DSHaptics.impact(.soft)
                            activeSheet = .threads(bot)
                        } label: {
                            HStack(spacing: DS.Space.xxs) {
                                Image(systemName: "text.bubble")
                                    .font(.system(size: 9))
                                Text(threads.count > 1 ? "\(threads.count) 话题" : (activeTitle ?? "话题"))
                                    .dsFont(.navMeta)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .foregroundStyle(DS.Color.accent)
                            .padding(.horizontal, DS.Space.xs)
                            .padding(.vertical, 2)
                            .background(DS.Color.accentSoft, in: Capsule())
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.94))
                        .accessibilityLabel("切换或管理 \(bot.name) 的子话题")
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
