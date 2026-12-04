import SwiftUI
import UniformTypeIdentifiers
#if DEBUG
import os
#endif
#if canImport(PhotosUI)
import PhotosUI
#endif
#if canImport(UIKit)
import UIKit
#endif

private extension View {
    @ViewBuilder
    func initialChatAnchor(searching: Bool) -> some View {
        if #available(iOS 18.0, *), !searching {
            defaultScrollAnchor(.bottom, for: .initialOffset)
        } else {
            self
        }
    }
}

private struct ChatBottomDistance: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let distance = nextValue() { value = distance }
    }
}

struct ChatVisibleMessage: PreferenceKey {
    static var defaultValue: ChatReadingAnchor? { nil }
    static func reduce(value: inout ChatReadingAnchor?, nextValue: () -> ChatReadingAnchor?) {
        value = ChatReadingAnchor.first(value, nextValue())
    }
}

#if DEBUG
@MainActor
private final class ChatViewportDiagnostics: ObservableObject {
    private static let logger = Logger(subsystem: "io.dsbot", category: "chat-layout")
    private var detector = LayoutLoopGuard()
    private var session: String?

    func sample(_ size: CGSize, session id: String) {
        if session != id {
            detector.reset()
            session = id
        }
        if detector.record(size, at: ProcessInfo.processInfo.systemUptime) {
            // Keep the signal local; don't print a session ID, text, or geometry.
            Self.logger.debug("Chat viewport alternated rapidly")
        }
    }
}
#endif

@MainActor
private final class ChatPublicReadingPositions {
    static let shared = ChatPublicReadingPositions()
    private var ids: [String: String] = [:]
    private var recent: [String] = []
    private var tops: [String: CGFloat] = [:]

    func anchor(for session: String) -> String? { ids[session] }

    func top(for session: String, anchor: String) -> CGFloat? {
        ids[session] == anchor ? tops[session] : nil
    }

    func remember(_ anchor: String?, for session: String, top: CGFloat? = nil) {
        tops[session] = anchor == nil ? nil : top
        recent.removeAll { $0 == session }
        ids[session] = anchor
        if anchor != nil { recent.append(session) }
        if recent.count > 32 {
            let old = recent.removeFirst()
            ids.removeValue(forKey: old)
            tops.removeValue(forKey: old)
        }
    }
}

private enum ChatActiveSheet: Identifiable {
    case botProfile
    case threads
    case sideChat
    case groupWorkspace
    case memory
    case workspaceFiles
    case editBot
    case diagnostics
    case scheduleManager
    case jobsManager
    case referenceChatPicker
    case agentBrowser
    case pluginManager
    case webWorkbench
    case sessionConfig
    case topicSearch
    case tools
    case capabilities
    case tasks
    case branches
    case statistics
    case pendingDecision
    case modelPicker
    case rulesEditor
    case skillsManager
    case terminal
    case history(SessionHistoryPresentation)

    var id: String {
        switch self {
        case .botProfile: return "botProfile"
        case .threads: return "threads"
        case .sideChat: return "sideChat"
        case .groupWorkspace: return "groupWorkspace"
        case .memory: return "memory"
        case .workspaceFiles: return "workspaceFiles"
        case .editBot: return "editBot"
        case .diagnostics: return "diagnostics"
        case .scheduleManager: return "scheduleManager"
        case .jobsManager: return "jobsManager"
        case .referenceChatPicker: return "referenceChatPicker"
        case .agentBrowser: return "agentBrowser"
        case .pluginManager: return "pluginManager"
        case .webWorkbench: return "webWorkbench"
        case .sessionConfig: return "sessionConfig"
        case .topicSearch: return "topicSearch"
        case .tools: return "tools"
        case .capabilities: return "capabilities"
        case .tasks: return "tasks"
        case .branches: return "branches"
        case .statistics: return "statistics"
        case .pendingDecision: return "pendingDecision"
        case .modelPicker: return "modelPicker"
        case .rulesEditor: return "rulesEditor"
        case .skillsManager: return "skillsManager"
        case .terminal: return "terminal"
        case .history(let presentation): return "history-\(presentation.id)"
        }
    }
}

private struct ChatHistoryChange {
    enum Kind {
        case clear, rewind, regenerate, deleteMessage(String), editMessage(String), privateExport
    }

    let kind: Kind
    let sessionID: String
    let lastMessageID: String?
    let topic: String

    var title: String {
        switch kind {
        case .clear: return "清空「\(topic)」？"
        case .rewind: return "撤回「\(topic)」的上一轮？"
        case .regenerate: return "重新生成最新回复？"
        case .deleteMessage: return "删除此处及后续对话？"
        case .editMessage: return "从这里重写？"
        case .privateExport: return "导出私密记录？"
        }
    }

    var explanation: String {
        switch kind {
        case .clear: return "删除当前话题的全部会话记录，其他话题不受影响。"
        case .rewind: return "截断上一轮，将原问题放回输入框，不会自动发送。"
        case .regenerate: return "截断上一轮后重新发送原问题。若只想继续中断的模型步骤，请使用「重试本步」。"
        case .deleteMessage: return "从这条消息起截断会话记录，无法撤销。"
        case .editMessage: return "删除从这条消息开始的历史，把原文放回输入框，不会自动发送。"
        case .privateExport: return "把当前已加载的私密记录交给系统分享表单。取消不会写入文件。"
        }
    }

    var confirmLabel: String {
        switch kind {
        case .clear: return "清空话题"
        case .rewind: return "撤回并回填"
        case .regenerate: return "确认重新生成"
        case .deleteMessage: return "删除此处及后续"
        case .editMessage: return "截断并回填"
        case .privateExport: return "确认导出私密内容"
        }
    }
}

public struct ChatView: View {
    let bot: BotProfile
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var browserController = AgentBrowserController.shared
    @ObservedObject private var threadStore = BotThreadStore.shared
    @ObservedObject private var typography = DSTypographySettings.shared
    private let searchResultMessageID: String?
    private let initialTargetSequence: Int?
    private let initialAddress: SessionAddress?
    @State private var input = ""
    @State private var selectedModel: String
    @State private var showsTrajectory = false
    @State private var trajectoryShowsTools = false
    @State private var showsInspector = false
    @State private var showsTopicSidebar = false
    @State private var conversationWidth: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var trajectoryFullTool: DSHToolActivity?
    @State private var selectedTimelineStepID: String?
    @State private var newProgressWhileReading = false
    @State private var bottomDistance: CGFloat?
    @State private var pendingFollowResume: Task<Void, Never>?
    @State private var dismissedRecommendations = false
    @State private var installingChipIDs: Set<String> = []
    @State private var isPlanMode = false
    @State private var activeSectionTitle = ""
    @State private var isPrivateUnlocked = false
    @State private var historyError: String?
    @Environment(\.accessibilityReduceMotion) private var reduceScrollMotion
    @State private var followsLiveOutput = true
    @State private var transcriptProjection = ChatTranscriptProjection()
    @State private var visibleReaderMessageID: String?
    @State private var pendingReaderMessageID: String?
    @State private var restoringReaderPosition = false
    @State private var pendingTailScroll: Task<Void, Never>?
    @State private var pendingHeadingScroll: Task<Void, Never>?
    @State private var pendingHeadingTarget: DSMarkdownHeadingAnchor?
    @State private var lastTailScrollTime: TimeInterval = -.infinity
    @State private var scrollViewportHeight: CGFloat = 0
    @StateObject private var scrollPosition = ChatScrollPositionController()
    @State private var offsetRestoration: (session: String, anchor: String, top: CGFloat)?
    #if DEBUG
    @StateObject private var viewportDiagnostics = ChatViewportDiagnostics()
    #endif
    @FocusState private var composerFocused: Bool
    @State private var pendingHistoryChange: ChatHistoryChange?
    @State private var historyChangeInFlight: Set<String> = []
    @State private var activeSheet: ChatActiveSheet?
    @State private var spotlightCategory: ChatSessionMenu.SpotlightCategory = .all
    @State private var showsLiveTelemetry = false
    @State private var isLocatingStep = false
    @State private var inspectorTab = 0
    @State private var showsQuickCockpitPopover = false
    private struct ChatReference {
        let bot: BotProfile
        let sourceSessionID: String
    }
    @State private var referencesBySession: [String: ChatReference] = [:]
    @State private var attachmentsBySession: [String: [LocalAgentHost.AttachedWorkspaceFile]] = [:]
    @State private var submittingSessionIDs: Set<String> = []
    private var referencedBot: BotProfile? {
        get { referencesBySession[activeSessionId]?.bot }
        nonmutating set {
            referencesBySession[activeSessionId] = newValue.map { bot in
                ChatReference(bot: bot, sourceSessionID: threadStore.activeSessionId(for: bot.id))
            }
        }
    }
    private var attachedFiles: [LocalAgentHost.AttachedWorkspaceFile] {
        get { attachmentsBySession[activeSessionId] ?? [] }
        nonmutating set { attachmentsBySession[activeSessionId] = newValue.isEmpty ? nil : newValue }
    }
    /// F1: File attachment opened for QuickLook / Markdown / numbered text / image preview.
    @State private var previewAttachment: LocalAgentHost.AttachedWorkspaceFile?
    @State private var selectableCopyMessage: ChatMessageItem?
    #if canImport(PencilKit) && canImport(UIKit)
    /// F4: Attached image opened directly in PencilKit MarkupCanvas.
    @State private var markupAttachment: LocalAgentHost.AttachedWorkspaceFile?
    #endif
    #if canImport(PhotosUI)
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showComposerPhotos = false
    @State private var photoPickerOwner: (session: String, generation: UUID)?
    #endif
    @StateObject private var speechInput = SpeechInputController()
    @State private var actionStatus = ""
    @State private var pendingSearchMessageID: String?
    @State private var didApplyInitialAddress = false
    @State private var didLoadInitialTarget = false
    @State private var currentThreadId: String
    @State private var composerGeneration = UUID()
    @Environment(\.scenePhase) private var chatScenePhase

    @MainActor
    public init(bot: BotProfile, host: LocalAgentHost, targetMessageID: String? = nil,
                targetSequence: Int? = nil, initialAddress: SessionAddress? = nil) {
        self.bot = bot
        self.host = host
        self.searchResultMessageID = targetMessageID
        self.initialTargetSequence = targetSequence
        self.initialAddress = initialAddress
        let resolvedThread = (initialAddress?.botID == bot.id ? initialAddress?.threadID : nil)
            ?? BotThreadStore.shared.activeThread(for: bot.id).id
        let initialSessionId: String
        if let initialAddress, initialAddress.botID == bot.id {
            initialSessionId = initialAddress.canonicalSessionId
        } else {
            initialSessionId = BotThreadStore.shared.activeSessionId(for: bot.id)
        }
        _currentThreadId = State(initialValue: resolvedThread)
        _pendingSearchMessageID = State(initialValue: targetMessageID)
        _selectedModel = State(initialValue: host.sessionBoundRoutes[initialSessionId]?.model ?? host.modelSelection(bot.model))
    }

    private var liveBot: BotProfile {
        host.bots.first(where: { $0.id == bot.id }) ?? bot
    }

    private var activeThread: BotThread {
        let all = threadStore.threads(for: liveBot.id, includeArchived: true)
        return all.first(where: { $0.id == currentThreadId }) ?? threadStore.activeThread(for: liveBot.id)
    }

    private var activeSessionId: String {
        activeThread.sessionId
    }

    private var isPrivateSnapshotShielded: Bool {
        liveBot.isPrivate && chatScenePhase != .active
    }

    private var isLocked: Bool { liveBot.isPrivate && !isPrivateUnlocked }

    private var sessionMessages: [ChatMessageItem] {
        isLocked ? [] : host.messages(for: activeSessionId)
    }

    private var activeStreamingTurnId: String? {
        guard host.isSessionStreaming(activeSessionId),
              !host.chronologicalStreamingSessions.contains(activeSessionId) else { return nil }
        return host.liveStream(for: activeSessionId).turnId
    }

    private var latestOutlineReply: ChatMessageItem? {
        guard let latest = sessionMessages.last(where: { $0.role == "assistant" }),
              latest.historyPreview != true else { return nil }
        return latest
    }

    public var body: some View {
        Group {
            if isLocked {
                PrivateBotLockOverlay(botName: liveBot.name) { isPrivateUnlocked = true }
            } else {
                conversation
            }
        }
        .environment(\.isPrivateSession, liveBot.isPrivate)
        .environment(\.chatPresentationSession, activeSessionId)
        .overlay {
            if isPrivateSnapshotShielded && !isLocked {
                ZStack {
                    Color(.systemBackground).ignoresSafeArea()
                    VStack(spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(DS.Color.statusWarning)
                        Text("私密会话已遮罩保护")
                            .font(.headline)
                        Text("返回应用后自动恢复显示")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task(id: "\(isLocked)-\(activeSessionId)") {
            if !isLocked {
                let sessionId = activeSessionId
                if let sequence = initialTargetSequence, !didLoadInitialTarget, !liveBot.isPrivate {
                    await loadInitialHistoryTarget(sequence, sessionId: sessionId)
                } else {
                    await loadHistory()
                }
                guard !Task.isCancelled, activeSessionId == sessionId, !isLocked else { return }
                let route = await host.resolveSessionModelRoute(sessionId: sessionId, requireExplicit: true)
                guard !Task.isCancelled, activeSessionId == sessionId else { return }
                selectedModel = host.sessionBoundRoutes[sessionId]?.model
                    ?? route?.model ?? host.modelSelection(liveBot.model)
            }
        }
        .navigationTitle(liveBot.name)
        .onChange(of: liveBot.model) { nextModel in
            if let bound = host.sessionBoundRoutes[activeSessionId] {
                selectedModel = bound.model
            } else {
                selectedModel = host.modelSelection(nextModel)
            }
        }
        .onChange(of: activeSessionId) { nextId in
            activeSheet = nil
            showsTrajectory = false
            trajectoryFullTool = nil
            selectedTimelineStepID = nil
            previewAttachment = nil
            selectableCopyMessage = nil
            offsetRestoration = nil
            #if canImport(PencilKit) && canImport(UIKit)
            markupAttachment = nil
            #endif
            host.visibleChatSessionId = nextId
            clearComposerForNewContext()
            selectedModel = host.sessionBoundRoutes[nextId]?.model ?? host.modelSelection(liveBot.model)
            speechInput.stop()
            isPlanMode = false
            actionStatus = ""
            historyError = nil
        }
        .onChange(of: host.apiBaseURL) { _ in
            if host.sessionBoundRoutes[activeSessionId] == nil {
                selectedModel = host.modelSelection(liveBot.model)
            }
        }
        .onChange(of: speechInput.errorMessage) { err in
            if let err, !err.isEmpty { actionStatus = err }
        }
        .onAppear {
            if !didApplyInitialAddress, let initialAddress, initialAddress.botID == bot.id {
                didApplyInitialAddress = true
                currentThreadId = initialAddress.threadID ?? "default"
                threadStore.selectAddress(initialAddress)
            }
            host.visibleChatSessionId = activeSessionId
        }
        .onDisappear {
            if host.visibleChatSessionId == activeSessionId { host.visibleChatSessionId = nil }
            if liveBot.isPrivate { lockPrivateConversation() }
            else { clearComposerForNewContext() }
        }
        .onChange(of: chatScenePhase) { phase in
            if phase == .background && liveBot.isPrivate { lockPrivateConversation() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if !isLocked {
                ToolbarItem(placement: .principal) { sessionNavigationHeader }
                if horizontalSize == .regular && conversationWidth >= 900 && !dynamicType.isAccessibilitySize {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showsTopicSidebar.toggle()
                            if showsTopicSidebar && conversationWidth < 1180 { showsInspector = false }
                        } label: { Image(systemName: "sidebar.left").font(.system(size: 14, weight: .medium)).frame(width: 36, height: 36) }
                        .keyboardShortcut("\\", modifiers: .command)
                        .accessibilityLabel(showsTopicSidebar ? "收起话题侧栏" : "展开话题侧栏")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showsInspector.toggle()
                            if showsInspector && conversationWidth < 1180 { showsTopicSidebar = false }
                        } label: { Image(systemName: "sidebar.right").font(.system(size: 14, weight: .medium)).frame(width: 36, height: 36) }
                        .keyboardShortcut("i", modifiers: [.command, .option])
                        .accessibilityLabel(showsInspector ? "收起过程侧栏" : "展开过程侧栏")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    let stepBadgeCount = host.dshToolActivities.filter { $0.sessionId == activeSessionId }.count
                    Button {
                        showsTrajectory = true
                        DSHaptics.impact(.soft)
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "list.bullet.indent")
                                .font(.system(size: 14, weight: .medium))
                                .frame(width: 34, height: 34)
                            if stepBadgeCount > 0 {
                                Text("\(min(stepBadgeCount, 99))")
                                    .font(DS.Font.microBadge)
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(DS.Color.accent, in: Capsule())
                                    .offset(x: 4, y: 1)
                            }
                        }
                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                    }
                    .accessibilityLabel("运行轨迹")
                    .accessibilityValue(stepBadgeCount > 0 ? "\(stepBadgeCount) 步" : "暂无步骤")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if dynamicType.isAccessibilitySize {
                            Button { showsQuickCockpitPopover = true } label: {
                                Label("模型与沙盒档位", systemImage: "cpu")
                            }
                        }
                        Button { showsTrajectory = true } label: {
                            Label("运行轨迹", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        }
                        sessionActionGroups(ChatSessionMenu.toolbar(in: menuContext))
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                    }
                    .menuOrder(.fixed)
                    .accessibilityLabel("会话更多操作")
                }
            }
        }
        .sheet(item: $activeSheet) { sheet in
            if isPrivateSnapshotShielded || isLocked {
                Label("私密会话已保护", systemImage: "lock.shield")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemBackground))
            } else {
                sheetContent(for: sheet)
                    .id(activeSessionId)
            }
        }
        .sheet(item: $previewAttachment) { file in
            let url = host.workspaceFileURL(relativePath: file.relativePath)
            let owner = composerGeneration
            let target = activeSessionId
            #if canImport(UIKit)
            CodeEditorPreviewSheet(
                fileURL: url,
                fileName: file.fileName,
                onSaved: {},
                onAnnotatedImage: { marked in
                    guard owner == composerGeneration, target == activeSessionId,
                          !isLocked, !liveBot.isPrivate else { return }
                    attachMarkedImage(marked, sourceName: file.fileName)
                }
            )
            #else
            CodeEditorPreviewSheet(fileURL: url, fileName: file.fileName, onSaved: {})
            #endif
        }
        .sheet(item: $selectableCopyMessage) { msg in
            if isPrivateSnapshotShielded || isLocked {
                Label("私密会话已保护", systemImage: "lock.shield")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemBackground))
            } else {
                SelectableMessageTextSheet(content: msg.content, reasoning: msg.reasoning)
            }
        }
        #if canImport(PencilKit) && canImport(UIKit)
        .fullScreenCover(item: $markupAttachment) { file in
            let url = host.workspaceFileURL(relativePath: file.relativePath)
            let owner = composerGeneration
            let target = activeSessionId
            MarkupCanvas(fileURL: url) { marked in
                guard owner == composerGeneration, target == activeSessionId,
                      !isLocked, !liveBot.isPrivate else { return }
                attachMarkedImage(marked, sourceName: file.fileName)
            }
        }
        #endif
        .confirmationDialog(
            pendingHistoryChange?.title ?? "确认更改会话记录",
            isPresented: Binding(get: { pendingHistoryChange != nil },
                                 set: { if !$0 { pendingHistoryChange = nil } }),
            titleVisibility: .visible,
            presenting: pendingHistoryChange
        ) { request in
            Button(request.confirmLabel, role: .destructive) { confirmHistoryChange(request) }
            Button("取消", role: .cancel) {}
        } message: { request in
            Text(request.explanation)
        }
        #if canImport(PhotosUI)
        .photosPicker(isPresented: $showComposerPhotos, selection: $selectedPhotoItems, maxSelectionCount: 6, matching: .images)
        .onChange(of: selectedPhotoItems) { items in
            handleSelectedPhotoItems(items)
        }
        #endif
    }

    private var menuContext: ChatSessionMenu.Context { sessionMenuContext() }

    private func sessionMenuContext(ignoringCommand: Bool = false) -> ChatSessionMenu.Context {
        let commandOnly = ChatSessionMenu.isPaletteTrigger(input)
            || (ignoringCommand && ChatSessionMenu.commandToken(input) != nil)
        let hasDraft = !attachedFiles.isEmpty || referencedBot != nil
            || (!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !commandOnly)
        #if canImport(PhotosUI)
        let canPickPhotos = true
        #else
        let canPickPhotos = false
        #endif
        #if canImport(UIKit)
        let canUseClipboard = true
        #else
        let canUseClipboard = false
        #endif
        return .init(isPrivate: liveBot.isPrivate, isGroup: liveBot.isGroup,
                     sessionBusy: host.isSessionStreaming(activeSessionId) || historyChangeInFlight.contains(activeSessionId),
                     botBusy: host.isBotStreaming(liveBot.id),
                     hasHistory: !sessionMessages.isEmpty, hasUserTurn: sessionMessages.contains { $0.role == "user" },
                     hasDraft: hasDraft, planEnabled: isPlanMode, canPickPhotos: canPickPhotos,
                     canUseClipboard: canUseClipboard)
    }

    private var sessionNavigationHeader: some View {
        let isRunning = host.isSessionStreaming(activeSessionId)
        return VStack(spacing: 1) {
            HStack(spacing: 5) {
                if isRunning {
                    Button {
                        withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                            showsLiveTelemetry.toggle()
                        }
                        DSHaptics.impact(.soft)
                        if showsLiveTelemetry {
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 3_500_000_000)
                                withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                                    showsLiveTelemetry = false
                                }
                            }
                        }
                    } label: {
                        Circle()
                            .fill(DS.Color.statusRunning)
                            .frame(width: 6, height: 6)
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看实时流式遥测")
                }
                Button { dispatchSessionAction(.topics) } label: {
                    HStack(spacing: 3) {
                        Text(activeThread.isDefault ? liveBot.name : activeThread.title)
                            .font(DS.Font.navTitle)
                            .foregroundStyle(DS.Color.inkPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DS.Color.inkTertiary)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换或新建话题")
                .accessibilityValue(activeThread.title)
            }
            if !dynamicType.isAccessibilitySize {
                Button {
                    showsQuickCockpitPopover = true
                    DSHaptics.impact(.soft)
                } label: {
                    HStack(spacing: 3) {
                        Text(ToolIntentPresenter.shortModelName(selectedModel))
                        Text("·")
                        Text(liveBot.permissionModeLabel)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .font(DS.Font.navMeta)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineLimit(1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("快捷切换本话题模型与沙盒档位")
                .popover(isPresented: $showsQuickCockpitPopover, arrowEdge: .top) {
                    quickCockpitPopoverContent
                }
            }
        }
        .frame(minHeight: DS.Space.minTap)
    }

    private var quickCockpitPopoverContent: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack {
                Text("本话题快捷开关")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(DS.Color.inkPrimary)
                Spacer()
                DSPresetBadge(presetId: liveBot.agentPreset, label: host.agentPresetName(liveBot.agentPreset))
            }
            Divider()
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("当前模型").font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.Color.inkTertiary)
                Button {
                    showsQuickCockpitPopover = false
                    dispatchSessionAction(.model)
                } label: {
                    HStack {
                        Image(systemName: "cpu").font(.system(size: 12)).foregroundStyle(DS.Color.accent)
                        Text(selectedModel.isEmpty ? "选择模型" : selectedModel)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DS.Color.inkPrimary)
                            .lineLimit(1)
                        Spacer()
                        Text("切换").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(DS.Color.accent)
                    }
                    .padding(.horizontal, DS.Space.sm)
                    .frame(minHeight: 38)
                    .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(menuContext.sessionBusy)
            }
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("审批与沙盒档位").font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.Color.inkTertiary)
                let modes: [(String, String)] = [("ask", "标准审批"), ("autoReview", "沙盒免打扰"), ("readOnly", "只读保护")]
                HStack(spacing: DS.Space.xs) {
                    ForEach(modes, id: \.0) { mode in
                        let selected = liveBot.permissionMode == mode.0
                        Button {
                            host.setPermissionMode(sessionId: activeSessionId, mode: mode.0)
                            DSHaptics.impact(.light)
                        } label: {
                            Text(mode.1)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Color.white : DS.Color.inkSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 32)
                                .background(selected ? DS.Color.accent : DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button {
                showsQuickCockpitPopover = false
                dispatchSessionAction(.settings)
            } label: {
                Text("完整模式与审批设置…")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.Color.accent)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .buttonStyle(.plain)
        }
        .padding(DS.Space.md)
        .frame(minWidth: 280, maxWidth: 320)
        .presentationCompactAdaptation(.popover)
    }

    @ViewBuilder
    private func sessionActionGroups(_ groups: [ChatSessionMenu.Group]) -> some View {
        ForEach(groups) { group in
            if let icon = group.submenuIcon {
                Menu {
                    sessionActionButtons(group.entries)
                } label: {
                    Label(group.title, systemImage: icon)
                }
            } else {
                Section(group.title) { sessionActionButtons(group.entries) }
            }
        }
    }

    @ViewBuilder
    private func sessionActionButtons(_ entries: [ChatSessionMenu.Entry]) -> some View {
        ForEach(entries) { item in
            Button(role: item.destructive ? .destructive : nil) {
                dispatchSessionAction(item.action)
            } label: {
                Label(item.title, systemImage: item.icon)
            }
            .disabled(!item.enabled)
            .accessibilityHint(item.disabledReason ?? item.subtitle ?? item.scope)
        }
    }

    private func dispatchSessionAction(_ action: ChatSessionAction, fromCommand: Bool = false) {
        guard !isLocked,
              let entry = ChatSessionMenu.entry(action, in: sessionMenuContext(ignoringCommand: fromCommand)), entry.enabled else {
            actionStatus = "当前话题状态下不可使用此操作。"
            return
        }
        if fromCommand {
            guard ChatSessionMenu.spotlightQueryToken(input) != nil else { return }
            input = ""
        }
        let session = activeSessionId
        let generation = composerGeneration
        switch action {
        case .topics: activeSheet = .threads
        case .model: activeSheet = .modelPicker
        case .branches: activeSheet = .branches
        case .sideChat: activeSheet = .sideChat
        case .settings: activeSheet = .sessionConfig
        case .search: activeSheet = .topicSearch
        case .tools: activeSheet = .tools
        case .capabilities: activeSheet = .capabilities
        case .tasks: activeSheet = .tasks
        case .files: activeSheet = .workspaceFiles
        case .browser: activeSheet = .agentBrowser
        case .plugins: activeSheet = .pluginManager
        case .schedules: activeSheet = .scheduleManager
        case .rules: activeSheet = .rulesEditor
        case .skills: activeSheet = .skillsManager
        case .profile: activeSheet = .botProfile
        case .editBot: activeSheet = .editBot
        case .diagnostics: activeSheet = .diagnostics
        case .statistics: activeSheet = .statistics
        case .compact: runCompactCommand()
        case .export:
            if liveBot.isPrivate {
                requestHistoryChange(.privateExport)
            } else {
                activeSheet = .history(.export)
            }
        case .clear: requestHistoryChange(.clear)
        case .rewind: requestHistoryChange(.rewind)
        case .lock: lockPrivateConversation()
        case .attachFile: presentAttachmentPicker()
        case .attachPhoto:
            #if canImport(PhotosUI)
            photoPickerOwner = (session, generation)
            showComposerPhotos = true
            #endif
        case .attachClipboard: attachClipboardText()
        case .quote: activeSheet = .referenceChatPicker
        case .plan:
            withAnimation(reduceScrollMotion ? nil : .easeInOut(duration: 0.16)) { isPlanMode.toggle() }
            DSHaptics.impact(.light)
        case .summarize:
            input = ChatSessionMenu.summaryPrompt
            composerFocused = true
        case .showCommands:
            if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { input = "/" }
            composerFocused = true
        case .goal:
            if liveBot.isGroup {
                activeSheet = .groupWorkspace
            } else if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                input = "请帮我制定并跟踪以下长期目标：\n"
                composerFocused = true
            }
        case .workbench:
            let title = activeThread.isDefault ? liveBot.name : "\(liveBot.name) · \(activeThread.title)"
            Task {
                await host.ensureSessionWebReady(sessionId: session, title: title)
                guard activeSessionId == session, composerGeneration == generation, !isLocked, !liveBot.isPrivate else { return }
                activeSheet = .webWorkbench
            }
        case .terminal:
            activeSheet = .terminal
        case .trace:
            showsTrajectory = true
        case .reviewTemplate:
            let fileNote = attachedFiles.last.map { "（文件：\($0.fileName)）" } ?? ""
            input = ChatSessionMenu.reviewPrompt + fileNote
            composerFocused = true
        case .fixTemplate:
            input = ChatSessionMenu.fixPrompt
            composerFocused = true
        case .explainTemplate:
            let fileNote = attachedFiles.last.map { "（文件：\($0.fileName)）" } ?? ""
            input = ChatSessionMenu.explainPrompt + fileNote
            composerFocused = true
        }
    }

    private func attachClipboardText() {
        #if canImport(UIKit)
        guard !liveBot.isPrivate, !host.isSessionStreaming(activeSessionId) else { return }
        let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { actionStatus = "剪贴板里没有可附加的文字。"; return }
        guard text.utf8.prefix(262_145).count <= 262_144 else {
            actionStatus = "剪贴板文字超过 256 KiB，请先保存为文件后附加。"
            return
        }
        do {
            let stamp = Int(Date().timeIntervalSince1970)
            let imported = try host.importRawDataToWorkspace(Data(text.utf8), suggestedName: "clipboard_\(stamp).txt")
            attachedFiles.append(imported)
            actionStatus = "已添加剪贴板文本附件。"
            DSHaptics.notify(.success)
        } catch {
            actionStatus = "附加剪贴板失败：\(error.localizedDescription)"
        }
        #endif
    }

    private func requestHistoryChange(_ kind: ChatHistoryChange.Kind) {
        guard !isLocked, !host.isSessionStreaming(activeSessionId),
              !historyChangeInFlight.contains(activeSessionId) else { return }
        pendingHistoryChange = .init(kind: kind, sessionID: activeSessionId,
                                    lastMessageID: sessionMessages.last?.id, topic: activeThread.title)
    }

    private func confirmHistoryChange(_ request: ChatHistoryChange) {
        pendingHistoryChange = nil
        let session = request.sessionID
        guard session == activeSessionId, !isLocked, !host.isSessionStreaming(session),
              sessionMessages.last?.id == request.lastMessageID else {
            actionStatus = "会话状态已经变化，请重新核对后操作。"
            return
        }
        let generation = composerGeneration
        let model = selectedModel
        Task {
            guard activeSessionId == session, composerGeneration == generation, !isLocked,
                  !host.isSessionStreaming(session), sessionMessages.last?.id == request.lastMessageID,
                  historyChangeInFlight.insert(session).inserted else { return }
            defer { historyChangeInFlight.remove(session) }
            switch request.kind {
            case .privateExport:
                performSessionMarkdownExport()
            case .clear:
                let cleared = await host.clearSession(session)
                guard activeSessionId == session, composerGeneration == generation, !isLocked else { return }
                actionStatus = cleared ? "已清空当前话题。" : "未确认清空记录，请刷新核对后再试。"
            case .rewind:
                guard !menuContext.hasDraft else {
                    actionStatus = "输入框还有内容，请先发送或清空，再撤回上一轮。"
                    return
                }
                let draftBefore = input
                let previous = await host.rewindLastTurn(sessionId: session)
                guard activeSessionId == session, composerGeneration == generation, !isLocked else { return }
                if let previous {
                    if input == draftBefore {
                        input = previous
                        actionStatus = "已撤回上一轮并回填原问题，未发送。"
                    } else {
                        // Preserve edits typed while the operation was in flight.
                        input = previous + "\n" + input
                        actionStatus = "已撤回上一轮。原问题放在现有输入内容之前，未发送。"
                    }
                    composerFocused = true
                } else {
                    actionStatus = "未撤回，可能没有可撤回的记录。"
                }
            case .regenerate:
                await host.regenerateLastReply(sessionId: session, model: model)
            case .deleteMessage(let id):
                let removed = await host.deleteMessage(sessionId: session, messageId: id)
                guard activeSessionId == session, composerGeneration == generation, !isLocked else { return }
                if !removed { actionStatus = "未确认删除记录，请刷新并核对后再试。" }
            case .editMessage(let id):
                guard !menuContext.hasDraft,
                      let original = sessionMessages.first(where: { $0.id == id && $0.role == "user" }),
                      original.historyPreview != true else { return }
                let draftBefore = input
                let removed = await host.deleteMessage(sessionId: session, messageId: id)
                guard activeSessionId == session, composerGeneration == generation, !isLocked else { return }
                guard removed else {
                    actionStatus = "没有收到截断回执，输入框未改变。"
                    return
                }
                input = input == draftBefore ? original.content : original.content + "\n" + input
                composerFocused = true
                actionStatus = "原消息已回填，未发送。"
            }
        }
    }

    #if canImport(PhotosUI)
    private func handleSelectedPhotoItems(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let picked = items
        guard let owner = photoPickerOwner, !liveBot.isPrivate, !isLocked,
              owner.session == activeSessionId, owner.generation == composerGeneration else {
            selectedPhotoItems = []
            return
        }
        photoPickerOwner = nil
        let sessionId = owner.session
        let generation = owner.generation
        selectedPhotoItems = []
        Task {
            var added = 0
            var lastError: String?
            for (idx, item) in picked.enumerated() {
                do {
                    if let rawData = try await item.loadTransferable(type: Data.self) {
                        guard composerGeneration == generation, activeSessionId == sessionId, !isLocked else { return }
                        let stamp = Int(Date().timeIntervalSince1970)
                        let seq = idx + 1
                        let name = "photo_\(stamp)_\(seq).jpg"
                        let imported = try host.importRawDataToWorkspace(rawData, suggestedName: name)
                        attachmentsBySession[sessionId, default: []].append(imported)
                        added += 1
                    }
                } catch {
                    lastError = error.localizedDescription
                }
            }
            await MainActor.run {
                guard composerGeneration == generation, activeSessionId == sessionId, !isLocked else { return }
                if added > 0 {
                    actionStatus = added == 1
                        ? "已附加图片：files/\(attachedFiles.last?.relativePath ?? "")"
                        : "已附加 \(added) 张图片到工作区"
                    DSHaptics.notify(.success)
                } else if let lastError {
                    actionStatus = "图片附加失败：\(lastError)"
                    DSHaptics.notify(.error)
                }
            }
        }
    }
    #endif

    @ViewBuilder
    private func sheetContent(for sheet: ChatActiveSheet) -> some View {
        switch sheet {
        case .history(let presentation):
            SessionHistoryDetailView(host: host, bot: liveBot, presentation: presentation, sessionId: activeSessionId)
        case .threads:
            BotThreadsSheet(
                bot: liveBot,
                threadStore: threadStore,
                hasUnsentInput: menuContext.hasDraft,
                onSelectThread: { thread in
                    currentThreadId = thread.id
                    threadStore.selectThread(thread)
                },
                onDeleteSession: { sessionId in await clearThreadSession(sessionId) }
            )
        case .sideChat:
            SideChatSheet(host: host, model: selectedModel, botId: liveBot.id,
                          botName: liveBot.name, isPrivate: liveBot.isPrivate,
                          sessionId: activeSessionId,
                          apiBaseURL: host.sessionBoundRoutes[activeSessionId]?.baseUrl ?? host.effectiveApiBaseURL(for: liveBot))
        case .groupWorkspace:
            GroupWorkspaceSheet(host: host, groupId: bot.id)
        case .memory:
            NavigationStack { MemoryVaultView(host: host, botId: liveBot.id) }
        case .workspaceFiles:
            NavigationStack {
                WorkspaceFilesView(host: host)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("关闭") { activeSheet = nil }
                        }
                    }
            }
        case .editBot:
            EditBotSheet(bot: liveBot, host: host)
        case .botProfile:
            BotProfileSheet(bot: liveBot, host: host, sessionId: activeSessionId)
        case .diagnostics:
            SessionDiagnosticsSheet(host: host, bot: liveBot, sessionId: activeSessionId, selectedModel: selectedModel)
        case .scheduleManager:
            NavigationStack { ScheduleManagerView(host: host, botId: liveBot.id) }
        case .jobsManager:
            NavigationStack { JobsManagerView(host: host, botId: liveBot.id) }
        case .agentBrowser:
            let target = activeSessionId
            let owner = composerGeneration
            AgentBrowserSheet(workspace: host.workspace) { prompt in
                guard owner == composerGeneration, activeSessionId == target,
                      !isLocked, !liveBot.isPrivate else { return }
                let existing = input.trimmingCharacters(in: .whitespacesAndNewlines)
                input = existing.isEmpty ? prompt : input + "\n\n" + prompt
                composerFocused = true
            }
        case .pluginManager:
            NavigationStack {
                PluginManagerView(host: host, sessionId: activeSessionId)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("完成") { activeSheet = nil }
                        }
                    }
            }
        case .webWorkbench:
            DSHWebUIView(host: host, initialSessionId: liveBot.isPrivate ? nil : "ios:\(activeSessionId)")
        case .sessionConfig:
            ChatSessionConfigSheet(host: host, bot: liveBot, selectedModel: selectedModel)
        case .topicSearch:
            let target = activeSessionId
            NavigationStack {
                ChatTopicSearchView(host: host, bot: liveBot, sessionID: target, messages: sessionMessages) { messageID in
                    guard activeSessionId == target, !isLocked else { return }
                    pendingSearchMessageID = messageID
                    activeSheet = nil
                }.toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { activeSheet = nil } } }
            }
        case .capabilities:
            NavigationStack { CapabilityCenterView(host: host, sessionID: activeSessionId, bot: liveBot)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { activeSheet = nil } } } }
        case .tasks:
            NavigationStack { SessionTaskCenterView(host: host, bot: liveBot)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { activeSheet = nil } } } }
        case .tools:
            SessionToolsDrawerView(host: host, sessionId: activeSessionId)
        case .branches:
            BranchView(host: host, rootSessionId: activeSessionId)
        case .statistics:
            sessionStatisticsView
        case .pendingDecision:
            pendingDecisionSheet
        case .modelPicker:
            let target = activeSessionId
            let generation = composerGeneration
            ModelPickerSheet(host: host, sessionId: target, initialModel: selectedModel) { _, newModel in
                guard activeSessionId == target, composerGeneration == generation, !isLocked else { return }
                selectedModel = newModel
            }
        case .terminal:
            NavigationStack {
                TerminalWorkspaceView(host: host)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { activeSheet = nil } } }
            }
        case .rulesEditor:
            SessionRulesEditorSheet(workspace: host.workspace)
        case .skillsManager:
            let owner = composerGeneration
            let target = activeSessionId
            SessionSkillsSheet(workspace: host.workspace) { skillName, skillBody in
                guard owner == composerGeneration, target == activeSessionId,
                      !isLocked, !liveBot.isPrivate, !menuContext.hasDraft else { return }
                let clipped = String(skillBody.prefix(2_500))
                input = "[使用用户 Skill：\(skillName)]\n\(clipped)\n\n请基于以上 Skill 规范帮我："
            }
        case .referenceChatPicker:
            NavigationStack {
                List {
                    let candidates = host.bots.filter { $0.id != liveBot.id && !$0.isPrivate }
                    if candidates.isEmpty {
                        DSEmptyStateView(
                            icon: "quote.bubble",
                            title: "暂无可引用的其他会话",
                            subtitle: "非私密的活跃智能体会话将显示在这里。"
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(candidates) { candidate in
                            let candidateSid = threadStore.activeSessionId(for: candidate.id)
                            Button {
                                referencesBySession[activeSessionId] = ChatReference(bot: candidate, sourceSessionID: candidateSid)
                                activeSheet = nil
                                if host.messages(for: candidateSid).isEmpty {
                                    Task { try? await host.loadSessionHistory(candidateSid) }
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    DSBotAvatar(
                                        initials: candidate.name,
                                        color: DS.Style.botAvatarColor(candidate),
                                        isPrivate: false,
                                        size: 36
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(candidate.name).font(.subheadline.weight(.semibold))
                                        Text("话题：\(threadStore.activeThread(for: candidate.id).title)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle("引用历史对话")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { activeSheet = nil }
                    }
                }
            }
        }
    }

    private func loadHistory(older: Bool = false, using proxy: ScrollViewProxy? = nil) async {
        guard !isLocked else { return }
        let targetId = activeSessionId
        historyError = nil
        if older { followsLiveOutput = false }
        let anchor = older ? (visibleReaderMessageID ?? sessionMessages.first?.id) : nil
        if older, anchor != nil { restoringReaderPosition = true }
        defer {
            if older, activeSessionId == targetId { restoringReaderPosition = false }
        }
        do {
            try await host.loadSessionHistory(targetId, older: older)
            if let proxy, let anchor {
                await Task.yield()
                guard !Task.isCancelled, activeSessionId == targetId, !followsLiveOutput, !isLocked else { return }
                await placeReaderAnchor(anchor, in: targetId, using: proxy)
            }
        } catch is CancellationError {
            return
        } catch {
            if !isLocked, activeSessionId == targetId { historyError = "无法读取会话记录。请重试。" }
        }
    }

    @MainActor
    private func loadInitialHistoryTarget(_ sequence: Int, sessionId: String) async {
        guard !liveBot.isPrivate, activeSessionId == sessionId else { return }
        didLoadInitialTarget = true
        do {
            try await host.loadSessionHistory(around: sequence, sessionId: sessionId)
            if activeSessionId == sessionId { historyError = nil }
        } catch {
            guard !Task.isCancelled, activeSessionId == sessionId else { return }
            didLoadInitialTarget = false
            historyError = "无法定位这条历史消息，请返回上下文后重试。"
        }
    }

    private func clearComposerForNewContext() {
        // Unsent inputs are view-local; a delayed picker or send callback must
        // not restore them into a later composer after switching or leaving.
        composerGeneration = UUID()
        pendingHistoryChange = nil
        #if canImport(PhotosUI)
        photoPickerOwner = nil
        showComposerPhotos = false
        selectedPhotoItems = []
        #endif
        input = ""
        attachmentsBySession.removeAll()
        referencesBySession.removeAll()
    }

    private func lockPrivateConversation() {
        isPrivateUnlocked = false
        clearComposerForNewContext()
        ChatPresentationState.shared.remove(session: activeSessionId)
        showsTrajectory = false
        trajectoryFullTool = nil
        selectedTimelineStepID = nil
        for thread in threadStore.threads(for: liveBot.id, includeArchived: true) {
            ChatPresentationState.shared.remove(session: thread.sessionId)
            ChatPublicReadingPositions.shared.remember(nil, for: thread.sessionId)
            host.discardSessionHistoryCache(thread.sessionId)
            if host.isSessionStreaming(thread.sessionId) {
                Task { await host.abortActiveTurn(sessionId: thread.sessionId) }
            }
        }
        historyError = nil
        activeSheet = nil
        previewAttachment = nil
        selectableCopyMessage = nil
        #if canImport(PencilKit) && canImport(UIKit)
        markupAttachment = nil
        #endif
        speechInput.stop()
        actionStatus = ""
        Task { _ = try? await host.rpc()?.request("device.stopSpeaking") }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            let timeline = transcriptProjection.snapshot(for: .init(
                sessionID: activeSessionId, messages: sessionMessages,
                activities: host.dshToolActivities, approvals: host.dshApprovalAudits,
                activeTurnID: activeStreamingTurnId, showsApprovals: liveBot.permissionMode != "autoReview"
            ), cache: !liveBot.isPrivate)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    if let activeId = host.activeStreamingSessionIds.first(where: { $0 != activeSessionId }),
                       let activeAddress = host.resolveAddress(activeId),
                       let activeBot = host.bot(for: activeAddress) {
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.7)
                            let threadSuffix = (!activeBot.isPrivate ? threadStore.threadTitle(for: activeAddress).map { " · \($0)" } : nil) ?? ""
                            Text("「\(activeBot.isPrivate ? "私密会话" : activeBot.name)\(threadSuffix)」正在后台流式生成中（当前会话可并发发送）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(DS.Color.accent.opacity(0.08))
                    }
                    if !liveBot.isPrivate, !browserController.currentURL.isEmpty,
                       browserController.needsHumanTakeover || browserController.isHumanControlling {
                        let isTakeoverActive = browserController.needsHumanTakeover || browserController.isHumanControlling
                        Button {
                            activeSheet = .agentBrowser
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isTakeoverActive ? (browserController.needsHumanTakeover ? "hand.raised.fill" : "lock.fill") : (browserController.isLoading ? "globe.badge.chevron.backward" : "safari.fill"))
                                    .font(.caption)
                                    .foregroundStyle(isTakeoverActive ? .orange : DS.Color.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(browserController.needsHumanTakeover
                                         ? "内置浏览器 · 需要你手动接管"
                                         : (browserController.isHumanControlling
                                            ? "内置浏览器 · 人工接管中（已暂停 Bot）"
                                            : (browserController.pageTitle.isEmpty ? (URL(string: browserController.currentURL)?.host ?? browserController.currentURL) : browserController.pageTitle)))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if !browserController.lastActionSummary.isEmpty {
                                        Text(browserController.lastActionSummary)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Text(browserController.needsHumanTakeover ? "立即接管" : (browserController.isHumanControlling ? "继续操作" : "查看 / 接管"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(isTakeoverActive ? .orange : DS.Color.accent)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(isTakeoverActive ? Color.orange.opacity(0.14) : DS.Color.surface)
                        }
                        .buttonStyle(.plain)
                    }
                    conversationReadingPill(proxy: proxy)
                    conversationScrollRegion(proxy: proxy, timeline: timeline)

                    conversationFooterNotices
                    if !dismissedRecommendations && !host.isSessionStreaming(activeSessionId)
                       && ChatSessionMenu.spotlightQueryToken(input) == nil && input.count <= 12 {
                        let recChips = host.recommendedCapabilities(
                            prompt: input.isEmpty ? activeSectionTitle : input,
                            sessionMode: liveBot.agentPreset,
                            workspaceExtensions: attachedFiles.map { URL(fileURLWithPath: $0.relativePath).pathExtension }
                        )
                        IntentRecommendationBar(
                            chips: recChips,
                            installingIDs: installingChipIDs,
                            onTapChip: { chip in
                                installingChipIDs.insert(chip.id)
                                actionStatus = "正在为当前会话安装 \(chip.toolName)…"
                                Task {
                                    let receipt = await host.provisionSessionToolReceipt(sessionId: activeSessionId, name: chip.toolName)
                                    installingChipIDs.remove(chip.id)
                                    actionStatus = receipt.message
                                    await host.refreshProvisionerReadiness(sessionId: activeSessionId)
                                    DSHaptics.notify(receipt.succeeded ? .success : .error)
                                }
                            },
                            onDismiss: {
                                dismissedRecommendations = true
                            }
                        )
                    }
                    // Bottom-Docked Approval & Question Dock (thumb zone, zero scroll jump)
                    let sessionApprovals = host.pendingApprovals.filter { $0.sessionId == activeSessionId }
                    let sessionQuestions = host.pendingDSHQuestions.filter { $0.sessionId == activeSessionId }
                    BottomApprovalDockView(
                        approvals: sessionApprovals,
                        questions: sessionQuestions,
                        onRespondApproval: { approval, approved in
                            Task { await host.respondToApproval(id: approval.id, approved: approved) }
                        },
                        onApproveAndTrustSandbox: { approval in
                            Task { await host.approveAndSwitchToAutoReview(id: approval.id) }
                        },
                        onApproveSessionLease: { approval in
                            Task { await host.respondToApprovalWithLease(id: approval.id) }
                        },
                        onSubmitQuestion: { question, answers in
                            Task { await host.respondToDSHQuestion(id: question.id, answers: answers) }
                        },
                        onOpenFullSheet: { activeSheet = .pendingDecision }
                    )
                    .frame(maxWidth: horizontalSize == .regular ? DS.Space.maxReadingWidth : .infinity)
                    chatFlowStatus
                    composerBar
                        .frame(maxWidth: horizontalSize == .regular ? DS.Space.maxReadingWidth : .infinity)
                }

                // Floating top overlays: Tap-to-Peek Live Telemetry & On-Demand Step Locating Pill
                VStack(spacing: DS.Space.xs) {
                    if showsLiveTelemetry && host.isSessionStreaming(activeSessionId) {
                        let stream = host.liveStream(for: activeSessionId)
                        HStack(spacing: DS.Space.xs) {
                            Circle().fill(DS.Color.statusRunning).frame(width: 5, height: 5)
                            StreamingTurnTelemetry(
                                startedAt: stream.startedAt,
                                firstResponseMs: stream.firstResponseMs,
                                outputBytes: stream.contentByteCount,
                                reasoningBytes: stream.reasoningByteCount,
                                bytesPerSecond: stream.bytesPerSecond
                            )
                        }
                        .padding(.horizontal, DS.Space.sm)
                        .frame(height: 26)
                        .dsLiquidGlass(in: Capsule())
                        .onTapGesture {
                            withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) { showsLiveTelemetry = false }
                        }
                        .transition(.opacity)
                    }

                    if isLocatingStep && !timeline.steps.isEmpty {
                        let position = timeline.steps.first { $0.id == selectedTimelineStepID }?.number ?? timeline.steps.count
                        ChatTimelineNavigator(
                            position: position,
                            count: timeline.steps.count,
                            onStep: { ordinal in
                                guard timeline.steps.indices.contains(ordinal - 1) else { return }
                                let step = timeline.steps[ordinal - 1]
                                selectedTimelineStepID = step.id
                                locateTimelineRow(step.targetID, partID: step.id, using: proxy)
                            },
                            onOpenTrajectory: { showsTrajectory = true },
                            onDismiss: { isLocatingStep = false }
                        )
                        .padding(.horizontal, DS.Space.md)
                        .transition(.opacity)
                    }
                }
                .padding(.top, DS.Space.xs)

                // Top-level Spotlight 2.0 Overlay (never clipped by keyboard!)
                if ChatSessionMenu.spotlightQueryToken(input) != nil, composerFocused {
                    VStack {
                        Spacer(minLength: 0)
                        ChatSessionQuickPalette(
                            groups: ChatSessionMenu.spotlightGroups(
                                input: input,
                                category: spotlightCategory,
                                in: sessionMenuContext(ignoringCommand: true)
                            ),
                            onDismiss: {
                                if ChatSessionMenu.spotlightQueryToken(input) != nil { input = "" }
                            },
                            onSelect: { dispatchSessionAction($0, fromCommand: true) },
                            selectedCategory: $spotlightCategory,
                            currentModel: selectedModel,
                            permissionMode: liveBot.permissionMode,
                            permissionModeLabel: liveBot.permissionModeLabel,
                            planEnabled: isPlanMode,
                            toolCount: host.dshToolActivities.filter { $0.sessionId == activeSessionId }.count,
                            stepCount: timeline.steps.count,
                            recentModels: [selectedModel, "deepseek-chat", "deepseek-reasoner"].filter { !$0.isEmpty },
                            recentWorkspaceFiles: attachedFiles.map(\.relativePath),
                            onQuickSelectModel: { model in
                                selectedModel = model
                                if ChatSessionMenu.spotlightQueryToken(input) != nil { input = "" }
                            },
                            onQuickSelectPermission: { mode in
                                host.setPermissionMode(sessionId: activeSessionId, mode: mode)
                                if ChatSessionMenu.spotlightQueryToken(input) != nil { input = "" }
                            },
                            onQuickAttachFile: { _ in
                                if ChatSessionMenu.spotlightQueryToken(input) != nil { input = "" }
                                dispatchSessionAction(.attachFile)
                            }
                        )
                        .frame(maxWidth: horizontalSize == .regular ? DS.Space.maxReadingWidth : .infinity)
                        .padding(.bottom, 62)
                    }
                    .transition(reduceScrollMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sheet(isPresented: $showsTrajectory) {
                if !isLocked && !isPrivateSnapshotShielded {
                    trajectorySheet(using: proxy)
                }
            }
        }
    }

    private func clearThreadSession(_ session: String) async -> Bool {
        guard historyChangeInFlight.insert(session).inserted else { return false }
        defer { historyChangeInFlight.remove(session) }
        return await host.clearSession(session)
    }

    private func conversationScrollRegion(proxy: ScrollViewProxy, timeline: ChatTranscriptProjection.Snapshot) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                if horizontalSize == .regular && geometry.size.width >= 900 && showsTopicSidebar && !dynamicType.isAccessibilitySize {
                    BotThreadsSheet(bot: liveBot, threadStore: threadStore, hasUnsentInput: menuContext.hasDraft,
                        onSelectThread: { thread in
                            currentThreadId = thread.id
                            threadStore.selectThread(thread)
                        }, onDeleteSession: { session in await clearThreadSession(session) }, embedded: true)
                        .frame(width: 280)
                    Divider()
                }
                conversationScrollView(proxy: proxy, timeline: timeline)
                    .id(activeSessionId)
                    .frame(maxWidth: horizontalSize == .regular ? DS.Space.maxReadingWidth : .infinity)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .bottomTrailing) { jumpToLatestRow(proxy: proxy) }
                if horizontalSize == .regular && geometry.size.width >= 900 && showsInspector
                    && (!showsTopicSidebar || geometry.size.width >= 1180) && !dynamicType.isAccessibilitySize {
                    Divider()
                    VStack(spacing: 0) {
                        HStack(spacing: DS.Space.xs) {
                            Picker("侧栏视图", selection: $inspectorTab) {
                                Text("轨迹").tag(0)
                                Text("工具").tag(1)
                                Text("统计").tag(2)
                            }
                            .pickerStyle(.segmented)
                            Button { showsInspector = false } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 12, weight: .semibold))
                                    .frame(width: 32, height: 32)
                            }
                            .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                            .accessibilityLabel("关闭过程侧栏")
                        }
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, DS.Space.xs)
                        Divider()
                        if inspectorTab == 0 {
                            ChatProcessTimelineView(snapshot: timeline) { entry in
                                selectedTimelineStepID = entry.id
                                isLocatingStep = true
                                locateTimelineRow(entry.targetID, partID: entry.partID, using: proxy)
                            }
                        } else if inspectorTab == 1 {
                            SessionToolsDrawerView(host: host, sessionId: activeSessionId)
                        } else {
                            sessionStatisticsView
                        }
                    }
                    .frame(width: 320)
                    .background(DS.Color.canvas)
                }
            }
            .onAppear { conversationWidth = geometry.size.width }
            .onChange(of: geometry.size.width) { width in
                if conversationWidth != width { conversationWidth = width }
                if width < 1180 && showsTopicSidebar && showsInspector { showsInspector = false }
            }
        }
    }

    private func locateTimelineRow(_ target: String, partID: String? = nil, using proxy: ScrollViewProxy) {
        offsetRestoration = nil
        pendingTailScroll?.cancel()
        pendingTailScroll = nil
        pendingFollowResume?.cancel()
        pendingReaderMessageID = nil
        pendingSearchMessageID = nil
        followsLiveOutput = false
        let session = activeSessionId
        proxy.scrollTo(target, anchor: .center)
        guard let partID, partID != target else { return }
        Task { @MainActor in
            await Task.yield()
            guard activeSessionId == session, !isLocked, !followsLiveOutput,
                  selectedTimelineStepID == partID else { return }
            proxy.scrollTo(partID, anchor: .center)
        }
    }

    private func trajectorySheet(using proxy: ScrollViewProxy) -> some View {
        let session = activeSessionId
        let timeline = transcriptProjection.snapshot(for: .init(
            sessionID: session, messages: sessionMessages,
            activities: host.dshToolActivities, approvals: host.dshApprovalAudits,
            activeTurnID: activeStreamingTurnId, showsApprovals: liveBot.permissionMode != "autoReview"
        ), cache: !liveBot.isPrivate)
        let retry: ChatTrajectoryView.RetryAction? = host.retryRequests[session].map { requestID in
            .init(isSubmitting: host.submittingRetryIDs.contains(requestID),
                  receiptUnconfirmed: host.retryFeedbackBySession[session] == .unconfirmed,
                  onRetry: {
                    guard activeSessionId == session, !isLocked, host.retryRequests[session] == requestID,
                          !host.submittingRetryIDs.contains(requestID) else { return }
                    Task { await host.retryModelStep(sessionId: session, requestId: requestID) }
                  })
        }
        let continuation = retry == nil && (host.retryFeedbackBySession[session] == .expired
            || host.runtimeInterruptedSessions.contains(session))
            ? host.interruptedRecoveryMessage(for: session) ?? sessionMessages.last : nil
        return VStack(spacing: 0) {
            HStack {
                Text("运行轨迹").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("关闭") { showsTrajectory = false }.frame(minHeight: 44)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            if host.pendingApprovals.contains(where: { $0.sessionId == session })
                || host.pendingDSHQuestions.contains(where: { $0.sessionId == session }) {
                Button { showsTrajectory = false } label: {
                    Label("有待处理请求 · 返回会话处理", systemImage: "hand.raised")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(DS.Color.statusWarning)
                        .frame(minHeight: 44)
                }
            }
            Picker("记录视图", selection: $trajectoryShowsTools) {
                Text("完整过程").tag(false)
                Text("工具与审批").tag(true)
            }.pickerStyle(.segmented).padding(.horizontal)
            if !trajectoryShowsTools {
                ChatProcessTimelineView(snapshot: timeline) { entry in
                    guard activeSessionId == session, !isLocked else { return }
                    showsTrajectory = false
                    selectedTimelineStepID = entry.id
                    locateTimelineRow(entry.targetID, partID: entry.partID, using: proxy)
                }
            } else {
            ChatTrajectoryView(
                activities: timeline.sessionActivities, audits: timeline.sessionAudits,
                turnCount: timeline.turnCount, stepNumbers: timeline.toolStepNumbers, retry: retry,
                onViewFullTool: { activity in
                    guard activity.sessionId == session, activeSessionId == session, !isLocked else { return }
                    trajectoryFullTool = activity
                }, onLocateTool: { activity in
                    guard activity.sessionId == session, activeSessionId == session, !isLocked else { return }
                    let row = "tool-\(activity.id)"
                    guard timeline.rows.contains(where: { $0.id == row }) else {
                        actionStatus = "该工具尚未进入当前时间线，稍后可重新定位。"
                        showsTrajectory = false
                        return
                    }
                    selectedTimelineStepID = row
                    showsTrajectory = false
                    locateTimelineRow(row, using: proxy)
                }
            )
            }
            if let continuation {
                Button {
                    guard activeSessionId == session, !isLocked, host.retryRequests[session] == nil else { return }
                    showsTrajectory = false
                    fillContinuationPrompt(after: continuation)
                } label: {
                    Label("原执行已结束 · 填入续写提示", systemImage: "text.cursor")
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
        }
        .presentationDetents([.fraction(0.58), .large])
        .presentationDragIndicator(.visible)
        .sheet(item: $trajectoryFullTool) { activity in
            if activeSessionId == session && !isLocked && !isPrivateSnapshotShielded {
                SessionHistoryDetailView(host: host, bot: liveBot, presentation: .tool(activity), sessionId: session)
            }
        }
    }

    private func conversationScrollView(proxy: ScrollViewProxy, timeline: ChatTranscriptProjection.Snapshot) -> some View {
        let targetId = activeSessionId
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Color.clear.frame(height: 1).id("chat_top")
                conversationHeaderSection(proxy: proxy)
                conversationTranscriptSection(proxy: proxy, timeline: timeline)
                conversationPendingSection
                Color.clear.frame(height: 1).id("chat_bottom")
                    .background {
                        GeometryReader { tail in
                            let distance = tail.frame(in: .named("chat-reader-\(targetId)")).maxY - scrollViewportHeight
                            Color.clear.preference(key: ChatBottomDistance.self,
                                                   value: distance.isFinite ? distance : nil)
                        }
                    }
            }
            .padding()
            .background(ChatScrollPositionProbe(controller: scrollPosition))
        }
        .environment(\.openURL, OpenURLAction { url in
            let scheme = (url.scheme ?? "").lowercased()
            if scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "tel" {
                return .systemAction
            }
            if let resolved = host.resolveWorkspaceDocumentURL(from: url) {
                previewAttachment = resolved
                return .handled
            }
            let fallbackName = (url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent)
            if !fallbackName.isEmpty {
                actionStatus = "未在工作区 files/ 找到文档：\(fallbackName)"
            }
            return .handled
        })
        .environment(\.requestedChatHeading, pendingHeadingTarget)
        .onPreferenceChange(DSRenderedHeadingPreference.self) { rendered in
            guard let rendered, rendered == pendingHeadingTarget, activeSessionId == targetId else { return }
            finishHeadingJump(rendered, session: targetId, using: proxy)
        }
        .coordinateSpace(name: "chat-reader-\(targetId)")
        .background {
            GeometryReader { viewport in
                Color.clear
                    .onAppear { updateChatViewport(viewport.size, session: targetId) }
                    .onChange(of: viewport.size) { updateChatViewport($0, session: targetId) }
            }
        }
        .environment(\.chatParagraphReader, ChatParagraphReader(
            target: targetId, viewportHeight: scrollViewportHeight,
            enabled: !followsLiveOutput && !liveBot.isPrivate
        ))
        .onPreferenceChange(ChatBottomDistance.self) { value in
            guard activeSessionId == targetId else { return }
            bottomDistance = value
        }
        .onPreferenceChange(ChatVisibleMessage.self) { candidate in
            guard activeSessionId == targetId, !followsLiveOutput, !liveBot.isPrivate,
                  let candidate else { return }
            if let restore = offsetRestoration, restore.session == targetId, restore.anchor == candidate.id {
                offsetRestoration = nil
                scrollPosition.correct(by: candidate.top - restore.top)
                return
            }
            guard !restoringReaderPosition, pendingReaderMessageID == nil else { return }
            visibleReaderMessageID = candidate.id
            ChatPublicReadingPositions.shared.remember(candidate.id, for: targetId, top: candidate.top)
        }
        .initialChatAnchor(searching: pendingSearchMessageID != nil
            || (!liveBot.isPrivate && ChatPublicReadingPositions.shared.anchor(for: targetId) != nil))
        .scrollDismissesKeyboard(.interactively)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    // Re-engage only from a user scroll toward the bottom, not
                    // from an arriving tool result or a growing live paragraph.
                    guard value.translation.height < -12,
                          abs(value.translation.height) > abs(value.translation.width) else { return }
                    let session = targetId
                    pendingFollowResume?.cancel()
                    pendingFollowResume = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 210_000_000)
                        guard !Task.isCancelled, activeSessionId == session, !isLocked,
                              !showsTrajectory,
                              !restoringReaderPosition, let distance = bottomDistance, distance < 36 else { return }
                        followsLiveOutput = true
                    }
                }
                .onChanged { value in
                    if abs(value.translation.height) > 12, abs(value.translation.height) > abs(value.translation.width) {
                        offsetRestoration = nil
                        pendingFollowResume?.cancel()
                        pendingFollowResume = nil
                        cancelHeadingScroll()
                        if !activeSectionTitle.isEmpty { activeSectionTitle = "" }
                    }
                    if value.translation.height > 12,
                       value.translation.height > abs(value.translation.width),
                       followsLiveOutput {
                        pendingTailScroll?.cancel()
                        pendingTailScroll = nil
                        followsLiveOutput = false
                    }
                }
        )
        .task(id: targetId) {
            bottomDistance = nil
            newProgressWhileReading = false
            pendingTailScroll?.cancel()
            pendingTailScroll = nil
            cancelHeadingScroll()
            activeSectionTitle = ""
            lastTailScrollTime = -.infinity
            restoringReaderPosition = false
            visibleReaderMessageID = nil
            pendingReaderMessageID = pendingSearchMessageID == nil && !liveBot.isPrivate
                ? ChatPublicReadingPositions.shared.anchor(for: targetId) : nil
            followsLiveOutput = pendingSearchMessageID == nil && pendingReaderMessageID == nil
            await Task.yield()
            guard !Task.isCancelled, activeSessionId == targetId else { return }
            if !scrollToSearchResult(using: proxy), !restoreReader(using: proxy) {
                if pendingReaderMessageID != nil && !host.loadingHistoryIDs.contains(targetId)
                    && !sessionMessages.isEmpty {
                    fallBackToLatest(using: proxy)
                } else if followsLiveOutput {
                    requestTailScroll(using: proxy)
                }
            }
        }
        .onChange(of: pendingSearchMessageID) { _ in
            guard activeSessionId == targetId else { return }
            _ = scrollToSearchResult(using: proxy)
        }
        .onChange(of: sessionMessages.last?.id) { _ in
            guard activeSessionId == targetId else { return }
            activeSectionTitle = ""
            if !followsLiveOutput && host.isSessionStreaming(targetId) { newProgressWhileReading = true }
            if !scrollToSearchResult(using: proxy), !restoreReader(using: proxy), followsLiveOutput {
                requestTailScroll(using: proxy)
            }
        }
        .onChange(of: sessionMessages.first?.id) { _ in
            guard activeSessionId == targetId, pendingReaderMessageID != nil else { return }
            _ = restoreReader(using: proxy)
        }
        .onChange(of: host.loadingHistoryIDs.contains(targetId)) { loading in
            guard !loading, activeSessionId == targetId, pendingSearchMessageID == nil,
                  pendingReaderMessageID != nil else { return }
            if !restoreReader(using: proxy) {
                // The bookmarked row may be outside the loaded page or deleted.
                // Fall back to the newest page instead of leaving the user at top.
                fallBackToLatest(using: proxy)
            }
        }
        .onChange(of: timeline.sessionActivities.last?.id) { _ in
            guard activeSessionId == targetId else { return }
            if followsLiveOutput { requestTailScroll(using: proxy) }
            else if host.isSessionStreaming(targetId) { newProgressWhileReading = true }
        }
        .onChange(of: timeline.sessionActivities.lazy.compactMap(\.sequence).max()) { _ in
            if activeSessionId == targetId, !followsLiveOutput, host.isSessionStreaming(targetId) {
                newProgressWhileReading = true
            }
        }
        .onChange(of: followsLiveOutput) { follows in
            if follows {
                newProgressWhileReading = false
                offsetRestoration = nil
            }
            if follows, activeSessionId == targetId, !liveBot.isPrivate {
                pendingReaderMessageID = nil
                visibleReaderMessageID = nil
                ChatPublicReadingPositions.shared.remember(nil, for: targetId)
            }
        }
        .onDisappear {
            if activeSessionId == targetId {
                pendingFollowResume?.cancel()
                pendingFollowResume = nil
                pendingTailScroll?.cancel()
                pendingTailScroll = nil
                cancelHeadingScroll()
            }
            speechInput.stop()
        }
    }

    @ViewBuilder
    private func jumpToLatestRow(proxy: ScrollViewProxy) -> some View {
        if !followsLiveOutput && (!sessionMessages.isEmpty || host.isSessionStreaming(activeSessionId)) {
            Button {
                cancelHeadingScroll()
                activeSectionTitle = ""
                followsLiveOutput = true
                withAnimation(reduceScrollMotion ? nil : .easeOut(duration: 0.2)) {
                    proxy.scrollTo("chat_bottom", anchor: .bottom)
                }
            } label: {
                Label(newProgressWhileReading ? "有新进展 · 回到最新"
                      : host.isSessionStreaming(activeSessionId) ? "回到生成中" : "回到最新",
                      systemImage: "arrow.down")
                    .font(typography.metaCaptionFont.weight(.semibold))
                    .foregroundStyle(DS.Color.accent)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(DS.Color.accent.opacity(0.2), lineWidth: 0.5))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint("跳到底部并继续跟随新回复")
            .padding(.trailing, 18)
            .padding(.bottom, 10)
        }
    }

    private func requestTailScroll(using proxy: ScrollViewProxy, streaming: Bool = false) {
        guard followsLiveOutput, pendingSearchMessageID == nil, pendingReaderMessageID == nil else { return }
        // Coalesce messages, tool receipts, questions and streaming deltas within a frame.
        guard pendingTailScroll == nil else { return }
        let session = activeSessionId
        let elapsed = ProcessInfo.processInfo.systemUptime - lastTailScrollTime
        let delay = !streaming || elapsed >= 0.06 ? 0.016 : max(0.016, 0.06 - elapsed)
        pendingTailScroll = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            pendingTailScroll = nil
            guard activeSessionId == session, followsLiveOutput, !isLocked,
                  pendingSearchMessageID == nil, pendingReaderMessageID == nil,
                  !restoringReaderPosition else { return }
            lastTailScrollTime = ProcessInfo.processInfo.systemUptime
            proxy.scrollTo("chat_bottom", anchor: .bottom)
        }
    }

    private func updateChatViewport(_ size: CGSize, session: String) {
        guard session == activeSessionId else { return }
        if scrollViewportHeight != size.height { scrollViewportHeight = size.height }
        #if DEBUG
        if !liveBot.isPrivate { viewportDiagnostics.sample(size, session: session) }
        #endif
    }

    private func scrollToBottomIfFollowing(proxy: ScrollViewProxy) {
        guard host.isSessionStreaming(activeSessionId) else { return }
        if followsLiveOutput { requestTailScroll(using: proxy, streaming: true) }
        else if !newProgressWhileReading { newProgressWhileReading = true }
    }

    private func fallBackToLatest(using proxy: ScrollViewProxy) {
        pendingReaderMessageID = nil
        followsLiveOutput = true
        requestTailScroll(using: proxy)
    }

    private func hasReaderAnchor(_ anchor: String) -> Bool {
        if anchor.hasPrefix("tool-") {
            return host.dshToolActivities.contains { $0.sessionId == activeSessionId && "tool-\($0.id)" == anchor }
        }
        let entry = readerParentMessage(for: anchor) ?? anchor
        return sessionMessages.contains { $0.id == entry }
    }

    private func readerParentMessage(for anchor: String) -> String? {
        ChatParagraphReader.parentMessage(of: anchor) ?? sessionMessages.first {
            anchor == $0.id + ":thinking" || anchor.hasPrefix($0.id + ":part:")
        }?.id
    }

    @discardableResult
    private func restoreReader(using proxy: ScrollViewProxy) -> Bool {
        guard pendingSearchMessageID == nil, let anchor = pendingReaderMessageID,
              hasReaderAnchor(anchor) else { return false }
        let session = activeSessionId
        pendingReaderMessageID = nil
        followsLiveOutput = false
        restoringReaderPosition = true
        Task { @MainActor in
            await Task.yield()
            guard activeSessionId == session, !isLocked else { return }
            defer { restoringReaderPosition = false }
            guard !followsLiveOutput else { return }
            await placeReaderAnchor(anchor, in: session, using: proxy)
        }
        return true
    }

    @MainActor
    private func placeReaderAnchor(_ anchor: String, in session: String, using proxy: ScrollViewProxy) async {
        if let parent = readerParentMessage(for: anchor) {
            proxy.scrollTo(parent, anchor: .top)
            // Materialize the lazy parent before requesting a nested paragraph.
            try? await Task.sleep(nanoseconds: 45_000_000)
        }
        guard !Task.isCancelled, activeSessionId == session, !followsLiveOutput, !isLocked else { return }
        if !liveBot.isPrivate, let top = ChatPublicReadingPositions.shared.top(for: session, anchor: anchor) {
            offsetRestoration = (session, anchor, top)
        }
        proxy.scrollTo(anchor, anchor: .top)
    }

    @ViewBuilder
    private func conversationHeaderSection(proxy: ScrollViewProxy) -> some View {
        if bot.isPrivate {
            DSBannerCard(
                icon: "lock.shield.fill",
                tint: DS.Color.statusWarning,
                message: "私密会话保存在本机并受 Web API / 导出全链路隔离。发送消息后，当前上下文会发给设置中选定的模型服务。"
            )
        }

        if host.loadingHistoryIDs.contains(activeSessionId) {
            HStack {
                Spacer()
                ProgressView("正在读取持久记录…")
                    .font(.caption)
                Spacer()
            }
            .padding(.vertical, 6)
        } else if let historyError {
            DSBannerCard(
                icon: "exclamationmark.circle.fill",
                tint: DS.Color.statusWarning,
                message: historyError,
                actionTitle: "重试"
            ) {
                if let sequence = initialTargetSequence, !didLoadInitialTarget {
                    let session = activeSessionId
                    Task { await loadInitialHistoryTarget(sequence, sessionId: session) }
                } else {
                    Task { await loadHistory(older: host.hasOlderHistory(activeSessionId), using: proxy) }
                }
            }
        } else if host.hasOlderHistory(activeSessionId) {
            HStack {
                Spacer()
                Button {
                    Task { await loadHistory(older: true, using: proxy) }
                } label: {
                    Label("加载更早记录", systemImage: "clock.arrow.circlepath")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                Spacer()
            }
        }

        if sessionMessages.isEmpty && !host.hasSessionHistory(activeSessionId)
            && !host.loadingHistoryIDs.contains(activeSessionId) && !host.isSessionStreaming(activeSessionId) {
            emptyWelcomeView
        }
    }

    @ViewBuilder
    private func readerGeometry(id: String) -> some View {
        if !followsLiveOutput && !liveBot.isPrivate {
            GeometryReader { row in
                let frame = row.frame(in: .named("chat-reader-\(activeSessionId)"))
                Color.clear.preference(key: ChatVisibleMessage.self,
                    value: ChatReadingAnchor.visible(id, frame: frame, height: scrollViewportHeight))
            }
        }
    }

    @ViewBuilder
    private func conversationTranscriptSection(proxy: ScrollViewProxy, timeline: ChatTranscriptProjection.Snapshot) -> some View {
        let ownerSession = activeSessionId
        ForEach(timeline.rows) { row in
            switch row {
            case .message(let msg):
                messageRow(msg, stepNumbers: timeline.stepNumbers,
                           showsIdentity: timeline.replyChrome.headerIDs.contains(msg.id),
                           showsReplyActions: timeline.replyChrome.footerIDs.contains(msg.id)
                               && !(host.isSessionStreaming(activeSessionId)
                                    && timeline.replyChrome.latestAssistantIDs.contains(msg.id)))
                    .background {
                        if msg.role != "assistant" || msg.content.isEmpty {
                            readerGeometry(id: msg.id)
                        }
                    }
                    .id(msg.id)
            case .tool(let activity):
                ChatTimelineRail(number: timeline.stepNumbers[row.id]) {
                    if timeline.toolStepNumbers[activity.id] != nil {
                        ChatTimelineProcessTool(
                            activity: activity,
                            approval: timeline.linkedAuditsByToolID[activity.id]?.map(\.outcomeLabel).joined(separator: " · "),
                            sessionID: ownerSession,
                            isCurrentTurn: true,
                            onOpen: {
                                guard activeSessionId == ownerSession, activity.sessionId == ownerSession, !isLocked else { return }
                                activeSheet = .history(.tool(activity))
                            },
                            onOpenFile: timelineToolFileAction(for: activity)
                        )
                    } else {
                        ChatTimelineCompactTool(
                            activity: activity,
                            approval: timeline.linkedAuditsByToolID[activity.id]?.map(\.outcomeLabel).joined(separator: " · "),
                            onOpen: {
                                guard activeSessionId == ownerSession, activity.sessionId == ownerSession, !isLocked else { return }
                                activeSheet = .history(.tool(activity))
                            },
                            onOpenFile: timelineToolFileAction(for: activity)
                        )
                    }
                }
                .background { readerGeometry(id: row.id) }
                .id(row.id)
            case .toolBurst(let burst):
                if burst.contains(where: { timeline.toolStepNumbers[$0.id] != nil }) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(burst) { activity in
                            ChatTimelineProcessTool(
                                activity: activity,
                                approval: timeline.linkedAuditsByToolID[activity.id]?.map(\.outcomeLabel).joined(separator: " · "),
                                sessionID: ownerSession,
                                isCurrentTurn: timeline.toolStepNumbers[activity.id] != nil,
                                onOpen: {
                                    guard activeSessionId == ownerSession, activity.sessionId == ownerSession, !isLocked else { return }
                                    activeSheet = .history(.tool(activity))
                                },
                                onOpenFile: timelineToolFileAction(for: activity)
                            )
                        }
                    }
                    .id(row.id)
                } else {
                    DSHToolBurstCard(
                        activities: burst,
                        onViewFull: { activity in
                            guard activeSessionId == ownerSession, activity.sessionId == ownerSession, !isLocked else { return }
                            activeSheet = .history(.tool(activity))
                        },
                        onOpenFile: { path in
                            guard activeSessionId == ownerSession, !isLocked, !liveBot.isPrivate else { return }
                            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
                            if let url = URL(string: encoded), let resolved = host.resolveWorkspaceDocumentURL(from: url) {
                                previewAttachment = resolved
                            } else {
                                actionStatus = "未在工作区 files/ 找到文件：\(path)"
                            }
                        }
                    )
                    .id(row.id)
                }
            case .approval(let audit):
                DSHApprovalAuditCard(audit: audit).id(audit.id)
            }
        }

        if host.isSessionStreaming(activeSessionId) {
            let live = host.liveStream(for: activeSessionId)
            StreamingTurnRow(
                botName: liveBot.name,
                liveStream: live,
                activeTurnActivities: timeline.liveActivities,
                showsOnlyPendingText: host.chronologicalStreamingSessions.contains(activeSessionId),
                showsBotIdentity: !timeline.replyChrome.latestTurnHasAssistant,
                onViewToolFull: { activity in
                    guard activeSessionId == ownerSession, activity.sessionId == ownerSession, !isLocked else { return }
                    activeSheet = .history(.tool(activity))
                },
                onOpenFile: { path in
                    guard activeSessionId == ownerSession, !isLocked, !liveBot.isPrivate else { return }
                    let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
                    if let url = URL(string: encoded), let resolved = host.resolveWorkspaceDocumentURL(from: url) {
                        previewAttachment = resolved
                    } else {
                        actionStatus = "未在工作区 files/ 找到文件：\(path)"
                    }
                }
            ) {
                guard activeSessionId == ownerSession else { return }
                scrollToBottomIfFollowing(proxy: proxy)
            }
        }
    }

    private func timelineToolFileAction(for activity: DSHToolActivity) -> (() -> Void)? {
        guard !liveBot.isPrivate, activity.phase == "completed",
              ["read", "workspace_read", "write", "workspace_write", "edit", "workspace_edit"].contains(activity.toolName),
              let path = activity.fileSummary ?? activity.actionSummary,
              let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: encoded) else { return nil }
        let session = activeSessionId
        return {
            guard session == activeSessionId, !isLocked, !liveBot.isPrivate else { return }
            if let file = host.resolveWorkspaceDocumentURL(from: url) { previewAttachment = file }
            else { actionStatus = "该文件不在当前工作区，或已被移动。" }
        }
    }

    private var pendingDecisionSheet: some View {
        let approvals = host.pendingApprovals.filter { $0.sessionId == activeSessionId }
        let questions = host.pendingDSHQuestions.filter { $0.sessionId == activeSessionId }
        let remaining = approvals.count + questions.count
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let approval = approvals.first {
                        if host.approvalReceiptErrors.contains(approval.id) {
                            Text("未收到审批回执，可重新提交本次决定。")
                                .font(.footnote)
                                .foregroundStyle(DS.Color.statusWarning)
                        }
                        approvalCard(approval).id(approval.id)
                    } else if let request = questions.first {
                        if host.questionReceiptErrors.contains(request.id) {
                            Text("未收到回答回执，原问题仍保留。可再次提交。")
                                .font(.footnote)
                                .foregroundStyle(DS.Color.statusWarning)
                        }
                        DSHUserQuestionCard(request: request) { answers in
                            Task { await host.respondToDSHQuestion(id: request.id, answers: answers) }
                        }
                        .disabled(host.inFlightRequestIDs.contains(request.id)
                            || (host.isSessionStreaming(activeSessionId) && host.liveStream(for: activeSessionId).phase == .cancelling))
                        .id(request.id)
                    } else {
                        Label("本话题没有待处理请求", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(remaining > 0 ? "会话待办（\(remaining)）" : "会话待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { activeSheet = nil } } }
        }
        .onChange(of: remaining) { count in
            if count == 0 { activeSheet = nil }
        }
    }

    private func approvalCard(_ approval: PendingApproval) -> some View {
        DSHPendingApprovalCard(
            approval: approval,
            onRespond: { approved in
                Task { await host.respondToApproval(id: approval.id, approved: approved) }
            },
            onApproveAndTrustSandbox: {
                Task { await host.approveAndSwitchToAutoReview(id: approval.id) }
            },
            onApproveSessionLease: {
                Task { await host.respondToApprovalWithLease(id: approval.id) }
            }
        )
        .disabled(host.inFlightRequestIDs.contains(approval.id)
            || (host.isSessionStreaming(activeSessionId) && host.liveStream(for: activeSessionId).phase == .cancelling))
    }

    @ViewBuilder
    private var conversationPendingSection: some View {
        if host.smartActionCardsEnabled,
           !host.isSessionStreaming(activeSessionId),
           let lastAssistant = sessionMessages.last(where: { $0.role == "assistant" }),
           !lastAssistant.content.isEmpty {
            smartActionCardsBar(for: lastAssistant)
        }
    }

    @ViewBuilder
    private var chatFlowStatus: some View {
        let sessionId = activeSessionId
        let approvalCount = host.pendingApprovals.lazy.filter { $0.sessionId == sessionId }.count
        let questionCount = host.pendingDSHQuestions.lazy.filter { $0.sessionId == sessionId }.count
        let running = host.isSessionStreaming(sessionId)
        let feedback = host.retryFeedbackBySession[sessionId]
        if running && host.liveStream(for: sessionId).phase == .cancelling {
            flowStatusRow("正在停止，等待运行时确认…", icon: "stop.circle", tint: Color.secondary)
        } else if approvalCount > 0 || questionCount > 0 {
            // Handled directly by BottomApprovalDockView above composer (zero duplicate chrome)
            EmptyView()
        } else if host.runtimeRecovering && (running || host.runtimeInterruptedSessions.contains(sessionId)) {
            flowStatusRow("引擎正在恢复，原请求不会自动重发", icon: "arrow.clockwise", tint: DS.Color.statusWarning)
        } else if host.unconfirmedSubmissionSessions.contains(sessionId) {
            flowStatusRow("发送回执未到，请勿重复发送", icon: "clock", tint: DS.Color.statusWarning)
        } else if let requestId = host.retryRequests[sessionId] {
            let submitting = host.submittingRetryIDs.contains(requestId)
            flowStatusRow(
                submitting ? "正在确认重试…" : feedback == .unconfirmed
                    ? "重试回执未到，可核对同一步" : "模型请求中断，可在两分钟内重试本步",
                icon: "arrow.clockwise", tint: DS.Color.statusWarning,
                title: submitting ? nil : "重试本步",
                action: { Task { await host.retryModelStep(sessionId: sessionId, requestId: requestId) } }
            )
        } else if running {
            let liveStream = host.liveStream(for: sessionId)
            // Avoid duplicating "正在思考" when live thinking/tool node is already rendered in transcript
            if liveStream.segments.isEmpty {
                LiveChatFlowRow(stream: liveStream, feedback: feedback,
                    activities: host.dshToolActivities.filter { $0.sessionId == sessionId && $0.turnId == liveStream.turnId })
            }
        } else if feedback == .expired || host.runtimeInterruptedSessions.contains(sessionId)
                    || host.streamErrorsBySession[sessionId] != nil {
            let previous = host.interruptedRecoveryMessage(for: sessionId) ?? sessionMessages.last
            let explanation = feedback == .expired ? "原步骤已失效，请核对后续写"
                : host.runtimeInterruptedSessions.contains(sessionId) ? "本轮已中断，原工具不会重跑"
                : host.streamErrorsBySession[sessionId] ?? "本轮未完成"
            flowStatusRow(explanation, icon: "exclamationmark.triangle", tint: DS.Color.statusWarning,
                          title: previous == nil ? nil : "填入续写提示",
                          action: { fillContinuationPrompt(after: previous) })
        } else if host.deferredChatHistoryRepair[sessionId] != nil {
            flowStatusRow("部分会话历史待补读", icon: "arrow.clockwise", tint: DS.Color.statusWarning,
                          title: "补读历史", action: { host.retryChatHistoryRepair(sessionId) })
        } else if host.lastCancelledSessionId == sessionId {
            flowStatusRow("已停止生成", icon: "stop.circle", tint: Color.secondary)
        } else if let last = sessionMessages.last, last.role == "assistant",
                  last.sequence != nil, last.incomplete != true, last.historyPreview != true {
            flowStatusRow("本轮已完成", icon: "checkmark.circle", tint: DS.Color.statusRunning)
        }
    }

    private func flowStatusRow(_ text: String, icon: String, tint: Color,
                               title: String? = nil, action: (() -> Void)? = nil) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                flowStatusLabel(text, icon: icon)
                flowStatusAction(title, action: action)
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 2) {
                flowStatusLabel(text, icon: icon)
                flowStatusAction(title, action: action)
            }
        }
        .font(.footnote)
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(minHeight: 54)
        .background(tint.opacity(0.08))
    }

    private func flowStatusLabel(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func flowStatusAction(_ title: String?, action: (() -> Void)?) -> some View {
        if let title, let action {
            Button(title, action: action)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 6)
                .frame(minHeight: 44)
                .buttonStyle(.borderless)
        }
    }

    @ViewBuilder
    private var conversationFooterNotices: some View {
        if let budgetWarn = CostBudgetGovernor.shared.activeBudgetWarning {
            DSBannerCard(
                icon: "dollarsign.circle.fill",
                tint: DS.Color.statusWarning,
                message: budgetWarn,
                actionTitle: "知道了"
            ) {
                CostBudgetGovernor.shared.activeBudgetWarning = nil
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        if !actionStatus.isEmpty {
            HStack(spacing: 6) {
                Text(actionStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Button {
                    actionStatus = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(DS.Color.surface.opacity(0.9))
            .clipShape(Capsule())
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 6)
        }
    }

    @ViewBuilder
    private func conversationReadingPill(proxy: ScrollViewProxy) -> some View {
        if let reply = latestOutlineReply {
            let headings = outlineItems(reply)
            if headings.count >= 2 {
                LongReplyReadingPill(
                    currentSection: activeSectionTitle.isEmpty ? "长回复目录" : activeSectionTitle,
                    headings: headings,
                    onJumpTop: {
                        cancelHeadingScroll()
                        followsLiveOutput = false
                        activeSectionTitle = ""
                        withAnimation(reduceScrollMotion ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo(reply.id, anchor: .top)
                        }
                    },
                    onJumpHeading: { heading in jumpToHeading(heading, replyID: reply.id, using: proxy) }
                )
                .padding(.top, 8)
            }
        }
    }

    private func outlineItems(_ reply: ChatMessageItem) -> [MarkdownHeading] {
        let slices = reply.assistantSlices()?.filter { $0.kind == .text }
            ?? [.init(id: reply.id, kind: .text, value: reply.content)]
        return Array(slices.flatMap { part in
            DSMarkdownText.outline(in: DSChatControlText.assistantDisplay(part.value), useSharedCache: !liveBot.isPrivate)
                .map { heading in MarkdownHeading(segmentID: heading.segmentID, level: heading.level,
                                                   title: heading.title, namespace: part.id) }
        }.prefix(64))
    }

    private func cancelHeadingScroll() {
        guard pendingHeadingTarget != nil else { return }
        pendingHeadingScroll?.cancel()
        pendingHeadingScroll = nil
        pendingHeadingTarget = nil
        restoringReaderPosition = false
    }

    private func jumpToHeading(_ heading: MarkdownHeading, replyID: String, using proxy: ScrollViewProxy) {
        cancelHeadingScroll()
        pendingTailScroll?.cancel()
        pendingTailScroll = nil
        pendingReaderMessageID = nil
        followsLiveOutput = false
        restoringReaderPosition = true
        activeSectionTitle = heading.title
        let target = DSMarkdownHeadingAnchor(messageID: heading.namespace ?? replyID, segmentID: heading.segmentID)
        pendingHeadingTarget = target
        let session = activeSessionId
        // Materialize the reply if necessary, then navigate only when SwiftUI
        // reports that its actual nested heading view has been rendered.
        if visibleReaderMessageID != replyID { proxy.scrollTo(replyID, anchor: .top) }
        pendingHeadingScroll = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, activeSessionId == session, pendingHeadingTarget == target else { return }
            // A replaced reply or inaccessible anchor leaves us safely at the
            // reply top rather than falsely highlighting an unvisited section.
            cancelHeadingScroll()
            activeSectionTitle = ""
        }
    }

    private func finishHeadingJump(_ target: DSMarkdownHeadingAnchor, session: String, using proxy: ScrollViewProxy) {
        pendingHeadingScroll?.cancel()
        pendingHeadingScroll = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, activeSessionId == session, pendingHeadingTarget == target else { return }
            defer {
                pendingHeadingScroll = nil
                pendingHeadingTarget = nil
                restoringReaderPosition = false
            }
            guard !isLocked, !followsLiveOutput, latestOutlineReply.map({ target.messageID == $0.id || target.messageID.hasPrefix($0.id + ":part:") }) == true else {
                activeSectionTitle = ""
                return
            }
            withAnimation(reduceScrollMotion ? nil : .easeOut(duration: 0.2)) {
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    @discardableResult
    private func scrollToSearchResult(using proxy: ScrollViewProxy) -> Bool {
        guard let messageID = pendingSearchMessageID,
              sessionMessages.contains(where: { $0.id == messageID }) else { return false }
        let session = activeSessionId
        pendingSearchMessageID = nil
        followsLiveOutput = false
        restoringReaderPosition = true
        Task { @MainActor in
            await Task.yield()
            guard activeSessionId == session, !isLocked else { return }
            defer { restoringReaderPosition = false }
            guard !followsLiveOutput else { return }
            withAnimation(reduceScrollMotion ? nil : .easeInOut(duration: 0.25)) {
                proxy.scrollTo(messageID, anchor: .center)
            }
        }
        return true
    }

    private func fillContinuationPrompt(after message: ChatMessageItem?) {
        guard input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            actionStatus = "输入框已有文字，不会覆盖。"
            return
        }
        if let message, message.role == "assistant" {
            let tail = String(message.content.suffix(1200))
            input = "手动续写（新回合，不恢复原执行）。请根据本会话的记录继续文字回答。已输出片段：\n" + tail
                + "\n请接着回答。如需继续执行工具，请先列出待核实的操作。"
        } else {
            guard let message, message.role == "user" else { return }
            input = "手动续写（新回合，不恢复原执行）。请核对前一轮的进度并继续文字回答。原问题：\n" + String(message.content.prefix(1600))
                + "\n如有工具操作，请先说明其已知结果和仍需确认的事项。"
        }
        composerFocused = true
        actionStatus = "请核对续写提示和已执行的操作，再手动发送。"
    }

    private var starterPrompts: [(icon: String, tint: Color, text: String)] {
        if bot.isGroup {
            return [
                ("target", DS.Color.accent, "先对齐本次群目标并拆解阶段"),
                ("checklist", DS.Color.statusSuccess, "查看当前群待办清单"),
                ("person.2.wave.2", .indigo, "@Architect 帮我审查最新架构"),
            ]
        } else if bot.isPrivate {
            return [
                ("lock.doc.fill", DS.Color.statusWarning, "帮我整理当前私密对话中的备忘要点"),
                ("text.quote", DS.Color.accent, "总结这段敏感文本的要点"),
            ]
        } else if liveBot.agentPreset == "minimal" {
            return [
                ("text.quote", DS.Color.accent, "总结这段文字的主要结论"),
                ("doc.text", .secondary, "阅读文件并解释内容")
            ]
        } else if liveBot.agentPreset == "ptc-python" {
            return [
                ("chart.xyaxis.line", .teal, "用 Python 进行蒙特卡洛模拟并输出统计摘要"),
                ("tablecells", DS.Color.accent, "分析工作区文件并用 Python 处理数据"),
            ]
        } else if liveBot.agentPreset == "cordis" {
            return [
                ("wrench.and.screwdriver", .indigo, "检查当前 DSH 运行时已注册的工具与 Cordis 服务"),
                ("doc.badge.gearshape", DS.Color.accent, "帮我在工作区编写一个示例 SKILL.md 并校验格式"),
            ]
        } else if liveBot.agentPreset == "redteam" {
            return [
                ("shield.lefthalf.filled", DS.Color.statusDanger, "查看当前授权红队演练台的资产与阶段进度"),
                ("list.bullet.clipboard", .orange, "汇总当前演练发现并生成待复核清单"),
            ]
        }
        return [
            ("chart.bar.doc.horizontal", .purple, "用 Python 分析数据并整理统计结果"),
            ("terminal", .teal, "用 Python 或 Alpine 终端检查工作区 files/ 文件"),
            ("sparkles", DS.Color.accent, "帮我拟一份清晰的行动计划与时间表"),
        ]
    }

    private var emptyWelcomeView: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(DS.Style.botAvatarColor(liveBot).opacity(0.14))
                    .frame(width: 74, height: 74)
                DSBotAvatar(
                    initials: liveBot.name,
                    color: DS.Style.botAvatarColor(liveBot),
                    isPrivate: liveBot.isPrivate,
                    size: 58
                )
            }

            VStack(spacing: 4) {
                Text(liveBot.name)
                    .font(typography.headingFont(level: 1))
                Text(liveBot.roleLabel)
                    .font(typography.metaCaptionFont)
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 6) {
                DSPresetBadge(presetId: liveBot.agentPreset, label: host.agentPresetName(liveBot.agentPreset))
                DSStatusBadge(liveBot.permissionModeLabel, color: .secondary, icon: "checkmark.shield")
            }

            VStack(spacing: 8) {
                ForEach(starterPrompts, id: \.text) { item in
                    Button {
                        guard input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        input = item.text
                        composerFocused = true
                        DSHaptics.impact(.light)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(item.tint)
                                .frame(width: 28, height: 28)
                                .background(item.tint.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                            Text(item.text)
                                .font(typography.chatBodyFont)
                                .foregroundColor(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(DS.Color.surface.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    @ViewBuilder
    private func messageRow(_ msg: ChatMessageItem, stepNumbers: [String: Int],
                            showsIdentity: Bool, showsReplyActions: Bool) -> some View {
        let isUser = msg.role == "user"
        VStack(alignment: isUser && host.useBubbleLayout ? .trailing : .leading, spacing: 6) {
            if isUser {
                HStack(spacing: 6) {
                    Text("你").font(typography.metaCaptionFont.weight(.semibold))
                    Text(msg.timestamp.formatted(date: .omitted, time: .shortened)).font(typography.metaCaptionFont)
                }.foregroundStyle(.secondary)
            } else if showsIdentity {
                ChatAssistantIdentity(name: liveBot.name, timestamp: msg.timestamp)
            }

            if msg.incomplete == true && msg.retried != true {
                HStack(spacing: 8) {
                    DSStatusBadge("回复未完成", color: DS.Color.statusWarning, icon: "exclamationmark.circle")
                    if !isUser && !host.isSessionStreaming(activeSessionId) && msg.id == sessionMessages.last?.id {
                        Button {
                            fillContinuationPrompt(after: msg)
                        } label: {
                            Label("填入续写提示", systemImage: "play.circle.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            if !msg.reasoning.isEmpty && msg.assistantSlices() == nil {
                ChatTimelineRail(number: stepNumbers[msg.id + ":thinking"]) {
                    ChatThinkingDisclosure(content: msg.reasoning, presentationID: msg.id + ":thinking",
                                           isCurrentTurn: stepNumbers[msg.id + ":thinking"] != nil)
                }.background { readerGeometry(id: msg.id + ":thinking") }
                 .id(msg.id + ":thinking")
            }

            if msg.historyPreview == true {
                Button {
                    activeSheet = .history(.message(msg))
                } label: {
                    Label("查看完整消息", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                }
            }

            messageBody(msg, isUser: isUser, stepNumbers: stepNumbers)
                .contextMenu {
                    if isUser && msg.historyPreview != true {
                        Button {
                            guard !menuContext.hasDraft else { return }
                            input = msg.content
                            composerFocused = true
                        } label: {
                            Label("复制到输入框", systemImage: "text.cursor")
                        }
                        .disabled(menuContext.hasDraft)
                    }
                    Button {
                        #if canImport(UIKit)
                        UIPasteboard.general.string = msg.content
                        #endif
                        DSHaptics.impact(.light)
                    } label: {
                        Label(msg.historyPreview == true ? "复制预览" : "复制全文", systemImage: "doc.on.doc")
                    }
                    Button {
                        selectableCopyMessage = msg
                    } label: {
                        Label(msg.historyPreview == true ? "选取预览文字" : "自由选字复制", systemImage: "text.cursor")
                    }
                    if msg.historyPreview != true {
                        Button {
                            Task {
                                do {
                                    guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
                                    _ = try await rpc.request("device.speak", params: ["text": msg.content])
                                    actionStatus = ""
                                } catch { actionStatus = error.localizedDescription }
                            }
                        } label: {
                            Label("朗读消息", systemImage: "speaker.wave.2")
                        }
                        if !liveBot.isPrivate {
                            Button {
                                Task {
                                    do {
                                        guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
                                        _ = try await rpc.request("memory.add", params: [
                                            "botId": bot.id, "title": String(msg.content.prefix(24)),
                                            "content": msg.content, "layer": "pinned"
                                        ])
                                        actionStatus = "已存入常驻记忆。"
                                    } catch { actionStatus = error.localizedDescription }
                                }
                            } label: {
                                Label("存入常驻记忆", systemImage: "brain.head.profile")
                            }
                        }
                    }
                    if !host.isSessionStreaming(activeSessionId), msg.sequence != nil {
                        Section("更改历史") {
                            if isUser, msg.historyPreview != true {
                                Button(role: .destructive) { requestHistoryChange(.editMessage(msg.id)) } label: {
                                    Label("从这里重写…", systemImage: "pencil.line")
                                }
                                .disabled(menuContext.hasDraft)
                            }
                            Button(role: .destructive) { requestHistoryChange(.deleteMessage(msg.id)) } label: {
                                Label("删除此处及后续对话…", systemImage: "trash")
                            }
                        }
                    }
                    if !isUser, !host.isSessionStreaming(activeSessionId),
                       msg.incomplete == true, msg.id == sessionMessages.last?.id {
                        Button { fillContinuationPrompt(after: msg) } label: {
                            Label("填入续写提示", systemImage: "play.circle")
                        }
                    }
                }
                .padding(.horizontal, isUser ? (host.useBubbleLayout ? 14 : 4) : 0)
                .padding(.vertical, isUser ? (host.useBubbleLayout ? 11 : 4) : 0)
                .background(
                    host.useBubbleLayout && isUser ? DS.Color.accent.opacity(0.14) : Color.clear
                )
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                        .strokeBorder(
                            host.useBubbleLayout && isUser ? DS.Color.accent.opacity(0.20) : Color.clear,
                            lineWidth: 0.7
                        )
                )

            if msg.retried == true {
                Label("模型中断 · 已重试本步", systemImage: "arrow.clockwise")
                    .font(.footnote)
                    .foregroundStyle(DS.Color.statusWarning)
                    .accessibilityAddTraits(.isHeader)
            }
            if !isUser && !liveBot.isPrivate {
                MessageWorkspaceFileCards(text: msg.content, workspace: host.workspace)
            }
            if !isUser && showsReplyActions {
                MessageFooterActionBar(
                    text: msg.content,
                    timestamp: msg.timestamp,
                    canRegenerate: !host.isSessionStreaming(activeSessionId) && msg.id == sessionMessages.last?.id
                        && msg.incomplete != true && msg.sequence != nil,
                    onRegenerate: { requestHistoryChange(.regenerate) },
                    onSelectCopy: {
                        selectableCopyMessage = msg
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser && host.useBubbleLayout ? .trailing : .leading)
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(searchResultMessageID == msg.id ? DS.Color.accent.opacity(0.10) : .clear)
        }
        .overlay {
            if searchResultMessageID == msg.id {
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .stroke(DS.Color.accent.opacity(0.45), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private func messageBody(_ message: ChatMessageItem, isUser: Bool, stepNumbers: [String: Int]) -> some View {
        if !isUser, let slices = message.assistantSlices() {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(slices) { part in
                    if part.kind == .thinking {
                        ChatTimelineRail(number: stepNumbers[part.id]) {
                            ChatThinkingDisclosure(content: part.value, presentationID: part.id,
                                                   isCurrentTurn: stepNumbers[part.id] != nil)
                        }
                        .background { readerGeometry(id: part.id) }
                        .id(part.id)
                    } else {
                        let visible = DSChatControlText.assistantDisplay(part.value)
                        if !visible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            ChatTimelineRail(number: stepNumbers[part.id]) {
                                DSMarkdownText(visible, headingMessageID: part.id).equatable()
                            }
                            .id(part.id)
                        }
                    }
                }
            }
        } else {
            ChatTimelineRail(number: stepNumbers[message.id]) {
                DSMarkdownText(isUser ? message.content : DSChatControlText.assistantDisplay(message.content),
                               headingMessageID: isUser ? nil : message.id)
                    .equatable()
            }
        }
    }

    @ViewBuilder
    private func smartActionCardsBar(for lastAssistant: ChatMessageItem) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if lastAssistant.content.count >= 600 {
                    Button {
                        saveAssistantSummaryToMemory(lastAssistant.content)
                    } label: {
                        Label("存为记忆", systemImage: "brain")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                }

                if !liveBot.isPrivate && lastAssistant.content.contains("```") {
                    Button {
                        saveAssistantContentToWorkspace(lastAssistant.content)
                    } label: {
                        Label("存为工作区文件", systemImage: "doc.badge.plus")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func saveAssistantSummaryToMemory(_ content: String) {
        Task {
            do {
                guard let rpc = host.rpc() else { return }
                let summary = String(content.prefix(600))
                let title = "对话要点 · \(Date().formatted(date: .abbreviated, time: .shortened))"
                _ = try await rpc.request("memory.add", params: [
                    "botId": liveBot.id,
                    "title": title,
                    "content": summary,
                    "layer": "delta"
                ])
                actionStatus = "已存入 Bot 记忆"
                DSHaptics.notify(.success)
            } catch {
                actionStatus = error.localizedDescription
            }
        }
    }

    private func saveAssistantContentToWorkspace(_ content: String) {
        guard !liveBot.isPrivate else { return }
        let dir = LocalAgentTransport.defaultWorkspace.appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileName = "snippet-\(Int(Date().timeIntervalSince1970)).md"
        let target = dir.appendingPathComponent(fileName, isDirectory: false)
        if (try? content.write(to: target, atomically: true, encoding: .utf8)) != nil {
            actionStatus = "已保存到工作区：files/\(fileName)"
            DSHaptics.notify(.success)
        }
    }

    private func performSessionMarkdownExport() {
        let threadSuffix = activeThread.isDefault ? "" : "（\(activeThread.title)）"
        var lines: [String] = ["# \(liveBot.name)\(threadSuffix) · 会话日志导出", ""]
        for msg in sessionMessages {
            let roleTitle = msg.role == "user" ? "用户" : liveBot.name
            lines.append("## \(roleTitle)")
            if !msg.reasoning.isEmpty {
                lines.append("<details><summary>思考过程</summary>\n\n\(msg.reasoning)\n\n</details>")
            }
            lines.append(msg.content)
            lines.append("")
        }
        let sessionActivities = host.dshToolActivities.filter { $0.sessionId == activeSessionId }
        if !sessionActivities.isEmpty {
            lines.append("## 执行轨迹（\(sessionActivities.count) 步）")
            for (idx, act) in sessionActivities.enumerated() {
                let dur = act.formattedDuration ?? "—"
                lines.append("- **#\(idx + 1) \(act.displayLabel)** (`\(act.phase)`, \(dur)) \(act.fileSummary ?? "")")
            }
        }
        let body = lines.joined(separator: "\n")
        let safeName = liveBot.name.replacingOccurrences(of: "/", with: "_")
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName)-session-\(Int(Date().timeIntervalSince1970)).md")
        guard (try? body.write(to: dest, atomically: true, encoding: .utf8)) != nil else { return }
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let root = scenes.first(where: { $0.activationState == .foregroundActive })?.windows.first(where: \.isKeyWindow)?.rootViewController
            ?? scenes.first?.windows.first?.rootViewController
        var presenter = root
        while let next = presenter?.presentedViewController { presenter = next }
        guard let presenter else {
            try? FileManager.default.removeItem(at: dest)
            return
        }
        let sheet = UIActivityViewController(activityItems: [dest], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = presenter.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
        sheet.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: dest)
        }
        presenter.present(sheet, animated: true)
        #else
        try? FileManager.default.removeItem(at: dest)
        #endif
    }

    private func runCompactCommand() {
        guard !isLocked, !host.isSessionStreaming(activeSessionId), !sessionMessages.isEmpty else { return }
        let targetId = activeSessionId
        let generation = composerGeneration
        actionStatus = "正在执行 DSH 上下文压缩 (/compact)…"
        Task {
            do {
                let output = try await host.executeSlashCommand(sessionId: targetId, commandLine: "/compact")
                guard activeSessionId == targetId, composerGeneration == generation else { return }
                actionStatus = output.isEmpty ? "上下文压缩完成。" : output
                DSHaptics.notify(.success)
            } catch {
                actionStatus = "上下文压缩失败：\(error.localizedDescription)"
                DSHaptics.notify(.error)
            }
        }
    }

    private var composerBar: some View {
        VStack(spacing: 0) {
            Divider()
            if !liveBot.isPrivate, ChatSessionMenu.spotlightQueryToken(input) == nil, let atRange = input.range(of: "@[^\\s@]*$", options: .regularExpression) {
                let mentionQuery = String(input[atRange].dropFirst())
                ChatAtMentionPalette(
                    query: mentionQuery,
                    workspace: host.workspace,
                    bots: host.bots,
                    currentBotId: liveBot.id,
                    onSelectFile: { relPath in
                        guard let current = input.range(of: "@[^\\s@]*$", options: .regularExpression),
                              String(input[current].dropFirst()) == mentionQuery else { return }
                        input.replaceSubrange(current, with: "\(relPath) ")
                    },
                    onSelectBot: { targetBot in
                        guard let current = input.range(of: "@[^\\s@]*$", options: .regularExpression),
                              String(input[current].dropFirst()) == mentionQuery,
                              !isLocked, !liveBot.isPrivate, !targetBot.isPrivate else { return }
                        if liveBot.isGroup {
                            input.replaceSubrange(current, with: "@\(targetBot.name) ")
                        } else {
                            input.removeSubrange(current)
                            let targetSid = threadStore.activeSessionId(for: targetBot.id)
                            referencesBySession[activeSessionId] = ChatReference(bot: targetBot, sourceSessionID: targetSid)
                            if host.messages(for: targetSid).isEmpty {
                                Task { try? await host.loadSessionHistory(targetSid) }
                            }
                        }
                    }
                )
            }
            if isPlanMode {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet.clipboard.fill")
                        .font(.caption)
                        .foregroundStyle(DS.Color.accent)
                    Text("计划模式已开启 · 提示模型先给方案")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(DS.Color.accent)
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { isPlanMode = false }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(DS.Color.accent.opacity(0.09))
            }
            let queuedRows = host.queuedSubmissions(for: activeSessionId)
            let queueBusy = host.isQueueDispatchInFlight(activeSessionId)
            let headUnconfirmed = queuedRows.first.map { host.isQueueSubmissionUnconfirmed($0.id) } ?? false
            if !queuedRows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                            .font(.caption)
                            .foregroundColor(DS.Color.accent)
                        Text(headUnconfirmed
                             ? "待发送队列（\(queuedRows.count)）· 请先核对首条"
                             : (host.isSessionStreaming(activeSessionId)
                                ? "待发送队列（\(queuedRows.count)）· 本轮成功完成后发送"
                                : "待发送队列（\(queuedRows.count)）· 已暂停"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !host.isSessionStreaming(activeSessionId) {
                            Button("发送首条") {
                                let sessionId = activeSessionId
                                followsLiveOutput = true
                                Task { await host.sendNextQueuedSubmission(sessionId: sessionId) }
                            }
                            .disabled(queueBusy || headUnconfirmed || !host.canSendChat || submittingSessionIDs.contains(activeSessionId))
                        }
                    }
                    ForEach(queuedRows) { row in
                        let position = (queuedRows.firstIndex { $0.id == row.id } ?? 0) + 1
                        let needsReview = host.isQueueSubmissionUnconfirmed(row.id)
                        HStack(spacing: 8) {
                            Text("\(position). \(row.preview)")
                                .font(.caption)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if needsReview {
                                Text("未收回执")
                                    .font(.caption2)
                                    .foregroundStyle(DS.Color.statusWarning)
                            }
                            if !row.attachments.isEmpty {
                                Text("📎\(row.attachments.count)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Button("插话") {
                                let sessionId = activeSessionId
                                Task { await host.steerQueuedSubmission(sessionId: sessionId, id: row.id) }
                            }
                            .disabled(queueBusy || needsReview || !host.isSessionStreaming(activeSessionId) || !row.canSteer)
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.bordered)
                            .tint(.orange)
                            Button {
                                if let withdrawn = host.cancelQueuedSubmission(sessionId: activeSessionId, id: row.id) {
                                    input = withdrawn.restoringComposerText(input)
                                    if needsReview {
                                        actionStatus = "插话收件情况未确认。已退回输入框，请核对会话后再发送。"
                                    }
                                    let restoredFiles = withdrawn.attachmentPaths.compactMap { path in
                                        host.resolveWorkspaceDocumentURL(from: host.workspaceFileURL(relativePath: path))
                                    }
                                    for file in restoredFiles where !attachedFiles.contains(where: { $0.relativePath == file.relativePath }) {
                                        attachedFiles.append(file)
                                    }
                                    if restoredFiles.count < withdrawn.attachmentPaths.count {
                                        actionStatus = "部分附件已移出工作区，未能恢复。"
                                    }
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("取消排队并退回输入框")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DS.Color.canvas)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(DS.Color.accent.opacity(0.06))
            }
            if !attachedFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachedFiles) { file in
                            HStack(spacing: 6) {
                                Button {
                                    previewAttachment = file
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: Self.attachmentIcon(for: file.fileName))
                                            .font(.caption)
                                            .foregroundColor(DS.Color.accent)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(file.fileName)
                                                .font(.caption.weight(.medium))
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Text(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file))
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .help("点击预览文件")

                                #if canImport(PencilKit) && canImport(UIKit)
                                if DSBotFileRenderer.isPicture(file.fileName) {
                                    Button {
                                        markupAttachment = file
                                    } label: {
                                        Image(systemName: "pencil.tip.crop.circle")
                                            .font(.caption)
                                            .foregroundColor(DS.Color.accent)
                                    }
                                    .buttonStyle(.plain)
                                    .help("圈图标注")
                                }
                                #endif

                                Button {
                                    attachedFiles.removeAll { $0.id == file.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(DS.Color.canvas)
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                    .stroke(DS.Color.accent.opacity(0.22), lineWidth: 1)
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
                .background(DS.Color.surface.opacity(0.75))
            }
            if let ref = referencedBot {
                HStack(spacing: 8) {
                    Image(systemName: "quote.bubble.fill")
                        .font(.caption)
                        .foregroundColor(.indigo)
                    Text("引用会话：\(ref.name)")
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        referencedBot = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.indigo.opacity(0.08))
            }
            VStack(spacing: 4) {
                TextField(
                    host.isSessionStreaming(activeSessionId) ? "可排队或插话…" : "给 \(liveBot.name) 发消息…",
                    text: $input,
                    axis: .vertical
                )
                .focused($composerFocused)
                .font(typography.composerFont)
                .lineLimit(1...5)
                .padding(.horizontal, 4)
                .padding(.top, 2)

                HStack(spacing: 6) {
                    Menu {
                        sessionActionGroups(ChatSessionMenu.composer(in: menuContext))
                    } label: {
                        Label("添加", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(DS.Color.accent)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .menuOrder(.fixed)
                    .accessibilityLabel("添加到消息或打开写作辅助")
                    Button {
                        guard !isLocked else { return }
                        if ChatSessionMenu.commandToken(input) != nil {
                            if composerFocused { input = "" }
                            else { composerFocused = true }
                        } else if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            input = "/"
                            composerFocused = true
                        }
                    } label: {
                        Text("/").font(.body.weight(.semibold).monospaced())
                            .foregroundStyle(DS.Color.accent)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("会话快捷入口")
                    .disabled(!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              && ChatSessionMenu.commandToken(input) == nil)
                    // 2026-11-30 临时移除聊天输入框麦克风按钮，避免误触系统授权；
                    // 语音朗读等独立入口不受影响。
                    Spacer(minLength: 4)

                    if host.isSessionStreaming(activeSessionId) {
                        let busyText = input.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !submittingSessionIDs.contains(activeSessionId),
                           ChatSessionMenu.exactCommand(input) == nil, !ChatSessionMenu.isPaletteTrigger(input),
                           !busyText.isEmpty || !attachedFiles.isEmpty {
                            Button {
                                let rawText = busyText
                                let queuedReference = referencesBySession[activeSessionId]?.sourceSessionID
                                let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]
                                let imagePaths = attachedFiles
                                    .filter { imageExts.contains(URL(fileURLWithPath: $0.relativePath).pathExtension.lowercased()) }
                                    .map { $0.relativePath }
                                let names = attachedFiles.map { $0.fileName }
                                let paths = attachedFiles.map(\.relativePath)
                                let payload = outgoingMessageText(rawText)
                                if host.enqueueMessage(
                                    sessionId: activeSessionId,
                                    text: payload,
                                    rawInputText: input,
                                    model: selectedModel,
                                    imagePaths: imagePaths,
                                    attachmentPaths: paths,
                                    attachments: names
                                ) != nil {
                                    input = ""
                                    attachedFiles.removeAll()
                                    if referencesBySession[activeSessionId]?.sourceSessionID == queuedReference { referencedBot = nil }
                                }
                            } label: {
                                Label("排队发送", systemImage: "clock.arrow.circlepath")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(DS.Color.accent)
                                    .padding(.horizontal, 6)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityHint("当前回合成功后发送；可以取消排队")

                            if !busyText.isEmpty, attachedFiles.isEmpty, referencedBot == nil, !isPlanMode {
                                Menu {
                                    Button("插话 · 引导当前回合") {
                                        let sessionId = activeSessionId
                                        let owner = composerGeneration
                                        let raw = input
                                        Task {
                                            let steered = await host.steerActiveTurn(sessionId: sessionId, text: busyText)
                                            guard activeSessionId == sessionId, owner == composerGeneration else { return }
                                            if steered {
                                                if input == raw { input = "" }
                                            } else {
                                                actionStatus = "未确认插话，原回合未停止。请核对进度后再操作。"
                                            }
                                        }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .accessibilityLabel("当前回合更多操作")
                            }
                        }
                        let session = activeSessionId
                        ChatStopButton(stream: host.liveStream(for: session)) {
                            Task { await host.abortActiveTurn(sessionId: session) }
                        }
                    } else {
                        let command = ChatSessionMenu.exactCommand(input)
                        let canSend = command.map {
                            ChatSessionMenu.entry($0, in: sessionMenuContext(ignoringCommand: true))?.enabled == true
                        } ?? (host.canSendChat && !ChatSessionMenu.isPaletteTrigger(input)
                            && !submittingSessionIDs.contains(activeSessionId)
                            && !(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachedFiles.isEmpty))
                        Button {
                            speechInput.stop()
                            let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !ChatSessionMenu.isPaletteTrigger(input),
                                  !text.isEmpty || !attachedFiles.isEmpty else { return }
                            if let action = ChatSessionMenu.exactCommand(input) {
                                dispatchSessionAction(action, fromCommand: true)
                                return
                            }
                            let imageExts: Set<String> = ["jpg", "jpeg", "png", "webp", "gif"]
                            let imagePaths = attachedFiles.map(\.relativePath).filter { path in
                                imageExts.contains(URL(fileURLWithPath: path).pathExtension.lowercased())
                            }
                            let payload = outgoingMessageText(text)
                            let sessionId = activeSessionId
                            let generation = composerGeneration
                            let raw = input
                            let sentAttachmentIDs = Set(attachedFiles.map(\.id))
                            let referenceID = referencesBySession[sessionId]?.sourceSessionID
                            let model = selectedModel
                            guard submittingSessionIDs.insert(sessionId).inserted else { return }
                            followsLiveOutput = true
                            Task {
                                defer { submittingSessionIDs.remove(sessionId) }
                                guard await host.sendMessage(sessionId: sessionId, text: payload, model: model, imagePaths: imagePaths) else {
                                    if activeSessionId == sessionId, composerGeneration == generation {
                                        actionStatus = "消息未提交，文字和附件仍在当前输入框。"
                                    }
                                    return
                                }
                                guard activeSessionId == sessionId, composerGeneration == generation else { return }
                                if input == raw { input = "" }
                                attachmentsBySession[sessionId]?.removeAll { sentAttachmentIDs.contains($0.id) }
                                if referencesBySession[sessionId]?.sourceSessionID == referenceID {
                                    referencesBySession.removeValue(forKey: sessionId)
                                }
                            }
                        } label: {
                            Image(systemName: command == nil ? "arrow.up" : "return")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(canSend ? DS.Color.onAccent : .secondary)
                                .frame(width: 30, height: 30)
                                .background(
                                    Circle()
                                        .fill(canSend ? DS.Color.accent : Color.secondary.opacity(0.18))
                                )
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(host.isSessionStreaming(activeSessionId) || historyChangeInFlight.contains(activeSessionId) || !canSend)
                        .accessibilityLabel(command == nil ? "发送消息" : "执行会话指令")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(DS.Color.surface.opacity(0.88))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
            )
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 4)
            .background(DS.Color.canvas)

        }
    }

    private func outgoingMessageText(_ text: String) -> String {
        let plan = isPlanMode ? "[计划模式：请先给出清晰的分步执行计划，待我确认后再执行任何修改操作]\n\n" : ""
        var reference = ""
        if !liveBot.isPrivate, let selected = referencesBySession[activeSessionId],
           let bot = host.bots.first(where: { $0.id == selected.bot.id && !$0.isPrivate }),
           host.resolveAddress(selected.sourceSessionID)?.botID == bot.id {
            let snippet = host.messages(for: selected.sourceSessionID).suffix(6).map { msg in
                "\(msg.role == "user" ? "用户" : bot.name): \(String(msg.content.prefix(600)))"
            }.joined(separator: "\n")
            if !snippet.isEmpty { reference = "[引用历史会话「\(bot.name)」]\n\(snippet)\n\n" }
        }
        let files = attachedFiles.map { $0.promptPrefix() }.joined()
        return plan + reference + files + (text.isEmpty ? "请查看我刚附加的工作区文件。" : text)
    }

    private var sessionStatisticsView: some View {
        NavigationStack {
            List {
                Section("当前话题") {
                    LabeledContent("话题", value: activeThread.title)
                    LabeledContent("模型", value: selectedModel)
                    LabeledContent("已加载轮次", value: String(sessionMessages.filter { $0.role == "user" }.count))
                    LabeledContent("已加载工具步骤", value: String(host.dshToolActivities.filter { $0.sessionId == activeSessionId }.count))
                }
                if host.isSessionStreaming(activeSessionId) {
                    Section("本轮实时指标") {
                        LiveChatMetricsRow(stream: host.liveStream(for: activeSessionId))
                    }
                }
                Section("运行时上报用量") {
                    if let metrics = host.telemetryBySession[activeSessionId], metrics.totalTokens > 0 {
                        LabeledContent("未缓存输入", value: "\(metrics.uncachedInputTokens) tokens")
                        LabeledContent("缓存读取", value: "\(metrics.cacheReadTokens) tokens")
                        LabeledContent("输出", value: "\(metrics.outputTokens) tokens")
                        if let first = metrics.averageTtftMs {
                            LabeledContent("平均首响应", value: "\(first) ms")
                        }
                        if let rate = metrics.tokensPerSecond {
                            LabeledContent("模型输出速率", value: String(format: "%.1f tok/s", rate))
                        }
                    } else {
                        Text("这个话题暂无用量回执，不会按字数估算或显示固定上下文百分比。")
                            .foregroundStyle(.secondary)
                    }
                }
                if host.sessionDiagnosticsEnabled {
                    Section {
                        NavigationLink {
                            SessionDiagnosticsContent(host: host, bot: liveBot, sessionId: activeSessionId,
                                                      selectedModel: selectedModel)
                        } label: {
                            Label("打开详细诊断", systemImage: "waveform.path.ecg")
                        }
                    }
                }
            }
            .navigationTitle("会话统计")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { activeSheet = nil } } }
        }
    }

    #if canImport(UIKit)
    private func attachMarkedImage(_ marked: UIImage, sourceName: String) {
        let stem = (sourceName as NSString).deletingPathExtension
        do {
            let imported = try host.importMarkedImage(marked, preferredStem: stem.isEmpty ? "marked" : stem)
            attachedFiles.append(imported)
            if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                input = "请把红圈标注的位置修改为："
            }
            actionStatus = "已附加圈图标注图片：files/\(imported.relativePath)"
            DSHaptics.notify(.success)
        } catch {
            actionStatus = "保存标注图片失败：\(error.localizedDescription)"
        }
    }
    #endif

    private static func attachmentIcon(for fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "bmp", "tif", "tiff":
            return "photo"
        case "pdf":
            return "doc.richtext"
        case "zip", "tar", "gz", "7z", "rar":
            return "doc.zipper"
        case "swift", "py", "js", "ts", "mjs", "json", "yaml", "yml", "xml", "html", "css", "sh", "sql", "c", "cpp", "go", "rs":
            return "chevron.left.forwardslash.chevron.right"
        case "doc", "docx", "pages", "rtf", "txt", "md", "csv", "xlsx", "pptx":
            return "doc.text"
        default:
            return "paperclip"
        }
    }

    private func presentAttachmentPicker() {
        #if canImport(UIKit)
        guard !isLocked, !liveBot.isPrivate, !host.isSessionStreaming(activeSessionId) else { return }
        let sessionId = activeSessionId
        let generation = composerGeneration
        NativeDocumentPicker.present(allowsMultipleSelection: true) { urls in
            guard !urls.isEmpty, !isLocked, composerGeneration == generation, activeSessionId == sessionId else { return }
            var addedCount = 0
            var lastError: String?
            for url in urls {
                do {
                    let imported = try host.importFileToWorkspace(from: url)
                    if attachmentsBySession[sessionId]?.contains(where: { $0.relativePath == imported.relativePath }) != true {
                        attachmentsBySession[sessionId, default: []].append(imported)
                    }
                    addedCount += 1
                } catch {
                    lastError = error.localizedDescription
                }
            }
            guard activeSessionId == sessionId else { return }
            if addedCount > 0 {
                actionStatus = addedCount == 1
                    ? "已附加：files/\(attachedFiles.last?.relativePath ?? "")"
                    : "已附加 \(addedCount) 个文件到工作区"
                DSHaptics.notify(.success)
            } else if let lastError {
                actionStatus = "附加失败：\(lastError)"
                DSHaptics.notify(.error)
            }
        }
        #else
        showFileImporter = true
        #endif
    }
}


private struct LiveChatFlowRow: View {
    @ObservedObject var stream: StreamingTurnState
    let feedback: LocalAgentHost.StepRetryFeedback?
    let activities: [DSHToolActivity]

    var body: some View {
        Label(title, systemImage: stream.phase.icon)
            .font(.footnote)
            .foregroundStyle(feedback == .expired ? DS.Color.statusWarning : Color.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 54)
            .background(Color.secondary.opacity(0.07))
    }

    private var title: String {
        if case .cancelling = stream.phase { return "正在停止…" }
        if feedback == .expired { return "原步骤已失效，等待本轮结束" }
        let summary = ChatExecutionSummary(streaming: true, phase: stream.phase, tools: activities)
        if summary.runningTools > 0 { return "正在执行工具 · \(summary.runningTools) 项运行中" }
        if summary.unknownTools > 0 { return "工具结果待确认 · \(summary.unknownTools) 项" }
        switch stream.phase {
        case .connecting: return feedback == .accepted ? "重试已接续，等待模型…" : "正在连接…"
        case .thinking: return feedback == .accepted ? "重试已接续，正在思考" : "正在思考"
        case .preparingTool: return "正在准备工具"
        case .toolRunning: return "正在执行工具"
        case .awaitingApproval: return "正在确认审批状态"
        case .generating: return feedback == .accepted ? "重试已接续，正在生成" : "正在生成"
        case .cancelling: return "正在停止…"
        }
    }
}


private struct LiveChatMetricsRow: View {
    @ObservedObject var stream: StreamingTurnState

    var body: some View {
        let generating = stream.phase == .generating
        StreamingTurnTelemetry(startedAt: stream.startedAt, firstResponseMs: stream.firstTokenMs,
                               outputBytes: stream.contentByteCount, reasoningBytes: stream.reasoningByteCount,
                               bytesPerSecond: generating ? stream.bytesPerSecond : 0)
    }
}

private struct ChatStopButton: View {
    @ObservedObject var stream: StreamingTurnState
    let stop: () -> Void

    var body: some View {
        let stopping = stream.phase == .cancelling
        Button(action: stop) {
            Image(systemName: stopping ? "stop.circle" : "stop.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(stopping ? Color.secondary : DS.Color.statusDanger)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(stopping ? "正在停止" : "停止生成")
        .disabled(stopping)
    }
}
