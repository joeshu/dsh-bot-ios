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

extension View {
    @ViewBuilder
    func initialChatAnchor(searching: Bool, followingLive: Bool = false) -> some View {
        if #available(iOS 18.0, *) {
            // Keep a single structural view identity across searching/followingLive changes;
            // branching with `if/else` around ScrollView tears down and recreates UIScrollView
            // at contentOffset = 0 (jumping straight to the top on the first upward swipe).
            defaultScrollAnchor(searching ? nil : .bottom, for: .initialOffset)
                .defaultScrollAnchor(followingLive ? .bottom : nil, for: .sizeChanges)
        } else {
            self
        }
    }
}


enum ChatActiveSheet: Identifiable {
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
    case toolchain, connectors, typography
    case tasks
    case branches
    case statistics
    case pendingDecision
    case modelPicker
    case commands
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
        case .typography: return "typography"
        case .connectors: return "connectors"
        case .toolchain: return "toolchain"
        case .capabilities: return "capabilities"
        case .tasks: return "tasks"
        case .branches: return "branches"
        case .statistics: return "statistics"
        case .pendingDecision: return "pendingDecision"
        case .modelPicker: return "modelPicker"
        case .commands: return "commands"
        case .rulesEditor: return "rulesEditor"
        case .skillsManager: return "skillsManager"
        case .terminal: return "terminal"
        case .history(let presentation): return "history-\(presentation.id)"
        }
    }
}


public struct ChatView: View {
    let bot: BotProfile
    @ObservedObject var host: LocalAgentHost
    @ObservedObject var browserController = AgentBrowserController.shared
    @ObservedObject var threadStore = BotThreadStore.shared
    @ObservedObject var typography = DSTypographySettings.shared
    private let searchResultMessageID: String?
    private let initialTargetSequence: Int?
    private let initialAddress: SessionAddress?
    @State var input = ""
    @State private var dismissedToolHint: String?
    @State var selectedModel: String
    @State var showsTrajectory = false
    @State private var hiddenToolNavigation: String?
    @State var trajectoryShowsTools = false
    @State var showsInspector = false
    @State var showsTopicSidebar = false
    @State var conversationWidth: CGFloat = 0
    // Shared with ChatView extensions split across UI source files.
    @Environment(\.horizontalSizeClass) var horizontalSize
    @Environment(\.verticalSizeClass) var verticalSize
    @Environment(\.dynamicTypeSize) var dynamicType
    @State var trajectoryFullTool: DSHToolActivity?
    @State var selectedTimelineStepID: String?
    @State var toolFocusRequest = UUID()
    @State var newProgressWhileReading = false
    @State var bottomDistance: CGFloat?
    @State var pendingFollowResume: Task<Void, Never>?
    @State var dismissedRecommendations = false
    @State var installingChipIDs: Set<String> = []
    @State var isPlanMode = false
    @State var queueExpanded = false
    @State var dismissedCancelledBannerSession: String? = nil
    @State var activeSectionTitle = ""
    @State var isPrivateUnlocked = false
    @State var historyError: String?
    @State var loadingOlderHistory = false
    @Environment(\.accessibilityReduceMotion) var reduceScrollMotion
    @State var followsLiveOutput = true
    @State var transcriptProjection = ChatTranscriptProjection()
    @State var visibleReaderMessageID: String?
    @State var pendingReaderMessageID: String?
    @State var restoringReaderPosition = false
    @State var pendingTailScroll: Task<Void, Never>?
    @State var pendingHeadingScroll: Task<Void, Never>?
    @State var pendingHeadingTarget: DSMarkdownHeadingAnchor?
    @State var lastTailScrollTime: TimeInterval = -.infinity
    @State var scrollViewportHeight: CGFloat = 0
    @StateObject var scrollPosition = ChatScrollPositionController()
    @State var offsetRestoration: (session: String, anchor: String, top: CGFloat)?
    #if DEBUG
    @StateObject var viewportDiagnostics = ChatViewportDiagnostics()
    #endif
    @FocusState var composerFocused: Bool
    @State var pendingHistoryChange: ChatHistoryChange?
    @State var historyChangeInFlight: Set<String> = []
    @State var activeSheet: ChatActiveSheet?
    @State var commandSearch = ""
    @State var spotlightCategory: ChatSessionMenu.SpotlightCategory = .all
    @State var showsLiveTelemetry = false
    @State var isLocatingStep = false
    @State var inspectorTab = 0
    @State var measuredComposerHeight: CGFloat = 62
    @State var measuredApprovalDockHeight: CGFloat = 0
    @State var recentWorkspaceFilePaths: [String] = []
    @State var quickPaletteSkills: [ChatSessionQuickPalette.QuickSkillOption] = []
    @State var quickPaletteModels: [ChatSessionQuickPalette.QuickModelOption] = []
    @State var dismissedBackgroundStreamingID: String? = nil
    @State var quickPaletteRecentActions: [ChatSessionAction] = ChatSessionQuickPalette.loadRecentActions()
    @StateObject var sessionReadModel = ChatSessionReadModel()
    struct ChatReference {
        let bot: BotProfile
        let sourceSessionID: String
    }
    @State var referencesBySession: [String: ChatReference] = [:]
    @State var attachmentsBySession: [String: [LocalAgentHost.AttachedWorkspaceFile]] = [:]
    @State var submittingSessionIDs: Set<String> = []
    var referencedBot: BotProfile? {
        get { referencesBySession[activeSessionId]?.bot }
        nonmutating set {
            referencesBySession[activeSessionId] = newValue.map { bot in
                ChatReference(bot: bot, sourceSessionID: threadStore.activeSessionId(for: bot.id))
            }
        }
    }
    var attachedFiles: [LocalAgentHost.AttachedWorkspaceFile] {
        get { attachmentsBySession[activeSessionId] ?? [] }
        nonmutating set { attachmentsBySession[activeSessionId] = newValue.isEmpty ? nil : newValue }
    }
    /// F1: File attachment opened for QuickLook / Markdown / numbered text / image preview.
    @State var previewAttachment: LocalAgentHost.AttachedWorkspaceFile?
    @State var selectableCopyMessage: ChatMessageItem?
    @State private var chatTextPresentation: ChatTextPresentation?
    @State private var pendingQuestionFocusID: String?
    #if canImport(PencilKit) && canImport(UIKit)
    /// F4: Attached image opened directly in PencilKit MarkupCanvas.
    @State var markupAttachment: LocalAgentHost.AttachedWorkspaceFile?
    #endif
    #if canImport(PhotosUI)
    @State var selectedPhotoItems: [PhotosPickerItem] = []
    @State var showComposerPhotos = false
    @State var photoPickerOwner: (session: String, generation: UUID)?
    #endif
    @StateObject var speechInput = SpeechInputController()
    @State var actionStatus = ""
    @State var pendingSearchMessageID: String?
    @State var didApplyInitialAddress = false
    @State var didLoadInitialTarget = false
    @State var currentThreadId: String
    @State var composerGeneration = UUID()
    @Environment(\.scenePhase) private var chatScenePhase

    @MainActor
    public init(bot: BotProfile, host: LocalAgentHost, targetMessageID: String? = nil,
                targetSequence: Int? = nil, initialAddress: SessionAddress? = nil, toolDraft: String? = nil) {
        self.bot = bot
        self.host = host
        self.searchResultMessageID = targetMessageID
        self.initialTargetSequence = targetSequence
        self.initialAddress = initialAddress
        _input = State(initialValue: bot.isPrivate ? "" : (toolDraft ?? ""))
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

    var liveBot: BotProfile {
        host.bots.first(where: { $0.id == bot.id }) ?? bot
    }

    var activeThread: BotThread {
        let all = threadStore.threads(for: liveBot.id, includeArchived: true)
        return all.first(where: { $0.id == currentThreadId }) ?? threadStore.activeThread(for: liveBot.id)
    }

    var activeSessionId: String {
        activeThread.sessionId
    }

    var isPrivateSnapshotShielded: Bool {
        liveBot.isPrivate && chatScenePhase != .active
    }

    var isLocked: Bool { liveBot.isPrivate && !isPrivateUnlocked }

    var sessionMessages: [ChatMessageItem] {
        isLocked ? [] : host.messages(for: activeSessionId)
    }

    private var activeStreamingTurnId: String? {
        guard host.isSessionStreaming(activeSessionId),
              !host.chronologicalStreamingSessions.contains(activeSessionId) else { return nil }
        return host.liveStream(for: activeSessionId).turnId
    }

    var currentTimelineSnapshot: ChatTranscriptProjection.Snapshot {
        let streaming = host.isSessionStreaming(activeSessionId)
        let activeTurnAllID = streaming ? host.liveStream(for: activeSessionId).turnId : nil
        let timeline = transcriptProjection.snapshot(for: .init(
            sessionID: activeSessionId, messages: sessionMessages,
            activities: host.dshToolActivities, approvals: host.dshApprovalAudits,
            activeTurnID: activeStreamingTurnId, showsApprovals: liveBot.permissionMode != "autoReview",
            activeTurnAllID: activeTurnAllID,
            cappedAfterSequence: host.promotionCappedAfterSequence(for: activeSessionId)
        ), cache: !liveBot.isPrivate)
        return timeline
    }

    var latestOutlineReply: ChatMessageItem? {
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
            showsLiveTelemetry = false
            isLocatingStep = false
            spotlightCategory = .all
            dismissedRecommendations = false
            installingChipIDs.removeAll()
            activeSectionTitle = ""
            measuredApprovalDockHeight = 0
            sessionReadModel.clearOutline()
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
            sessionReadModel.clearOutline()
            refreshRecentWorkspaceFiles()
        }
        .onDisappear {
            if host.visibleChatSessionId == activeSessionId { host.visibleChatSessionId = nil }
            sessionReadModel.clearOutline()
            if liveBot.isPrivate { lockPrivateConversation() }
            else { clearComposerForNewContext() }
        }
        .onChange(of: chatScenePhase) { phase in
            if phase == .background && liveBot.isPrivate { lockPrivateConversation() }
        }
        .onChange(of: host.state) { nextState in
            guard nextState == .ready, !isLocked else { return }
            let sessionId = activeSessionId
            Task {
                let route = await host.resolveSessionModelRoute(sessionId: sessionId, requireExplicit: true)
                guard activeSessionId == sessionId, !isLocked else { return }
                if let bound = host.sessionBoundRoutes[sessionId]?.model ?? route?.model {
                    selectedModel = bound
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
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
                    Menu {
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
        .sheet(item: $chatTextPresentation) { presentation in
            if !presentation.belongs(to: activeSessionId, generation: composerGeneration)
                || isPrivateSnapshotShielded || isLocked {
                Label("内容已保护", systemImage: "lock.shield")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DS.Color.canvas)
            } else {
                chatTextReader(presentation)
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

    var menuContext: ChatSessionMenu.Context { sessionMenuContext() }

    func sessionMenuContext(ignoringCommand: Bool = false) -> ChatSessionMenu.Context {
        let commandOnly = ChatSessionMenu.isPaletteTrigger(input)
            || (ignoringCommand && ChatSessionMenu.spotlightQueryToken(input) != nil)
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
                     sessionBusy: historyChangeInFlight.contains(activeSessionId),
                     botBusy: host.isBotStreaming(liveBot.id),
                     hasHistory: !sessionMessages.isEmpty, hasUserTurn: sessionMessages.contains { $0.role == "user" },
                     hasDraft: hasDraft, planEnabled: isPlanMode, canPickPhotos: canPickPhotos,
                     canUseClipboard: canUseClipboard,
                     isStreaming: host.isSessionStreaming(activeSessionId))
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
            var failed = 0
            var lastError: String?
            for (idx, item) in picked.enumerated() {
                do {
                    guard let rawData = try await item.loadTransferable(type: Data.self),
                          let jpegData = MemoryGovernor.downsampleImage(data: rawData), !jpegData.isEmpty else {
                        failed += 1
                        lastError = "所选照片无法读取或转换为 JPEG。"
                        continue
                    }
                    guard composerGeneration == generation, activeSessionId == sessionId, !isLocked else { return }
                    let stamp = Int(Date().timeIntervalSince1970)
                    let name = "photo_\(stamp)_\(idx + 1).jpg"
                    let imported = try host.importRawDataToWorkspace(jpegData, suggestedName: name)
                    attachmentsBySession[sessionId, default: []].append(imported)
                    added += 1
                } catch {
                    failed += 1
                    lastError = error.localizedDescription
                }
            }
            await MainActor.run {
                guard composerGeneration == generation, activeSessionId == sessionId, !isLocked else { return }
                if added > 0 {
                    if failed > 0 {
                        actionStatus = "已附加 \(added) 张图片，另有 \(failed) 张失败：\(lastError ?? "请重试。")"
                    } else {
                        actionStatus = added == 1
                            ? "已附加图片：files/\(attachedFiles.last?.relativePath ?? "")"
                            : "已附加 \(added) 张图片到工作区"
                    }
                    DSHaptics.notify(.success)
                } else {
                    actionStatus = "图片附加失败：\(lastError ?? "未能读取所选照片，请重试。")"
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
        case .toolchain:
            let target = activeSessionId
            let owner = composerGeneration
            NavigationStack {
                ConversationToolchainView(host: host, bot: liveBot, sessionID: target, onUse: { prompt, resume in
                    guard owner == composerGeneration, activeSessionId == target, !isLocked,
                          !liveBot.isPrivate, !liveBot.isGroup, !host.isSessionStreaming(target),
                          activeSheet?.id == "toolchain" else { return false }
                    if resume {
                        guard await host.sendMessage(sessionId: target, text: prompt, model: selectedModel) else { return false }
                    } else {
                        input = input.isEmpty ? prompt : input + "\n\n" + prompt
                    }
                    if owner == composerGeneration, activeSessionId == target, activeSheet?.id == "toolchain" { activeSheet = nil }
                    return true
                })
                .id(target)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { activeSheet = nil } } }
            }
        case .typography:
            NavigationStack {
                TypographySettingsView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { activeSheet = nil } } }
            }
        case .memory, .connectors:
            NavigationStack {
                Group {
                    if isLocked || liveBot.isPrivate {
                        Label("内容已保护", systemImage: "lock.shield")
                    } else if sheet.id == "memory" {
                        MemoryVaultView(host: host, botId: liveBot.id, allowsSwitchingBot: false)
                    } else {
                        ConnectorMarketplaceView(host: host)
                    }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { activeSheet = nil } } }
            }
        case .capabilities:
            let target = activeSessionId
            let snapshot = currentTimelineSnapshot
            let receipts = snapshot.navigation.records
            NavigationStack { CapabilityCenterView(host: host, sessionID: activeSessionId, bot: liveBot, onOpenToolchain: {
                guard target == activeSessionId, !isLocked, !liveBot.isPrivate, !liveBot.isGroup else { return }
                activeSheet = .toolchain
            }, turnReceipts: receipts, openSessionAction: { action in
                guard target == activeSessionId, !isLocked else { return }
                dispatchSessionAction(action)
            })
                .id(target)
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
        case .commands:
            NavigationStack {
                List {
                    sessionActionGroups(ChatSessionMenu.spotlightGroups(
                        input: "/" + commandSearch, category: .all,
                        in: sessionMenuContext(ignoringCommand: true)
                    ))
                }
                .searchable(text: $commandSearch, prompt: "搜索会话指令")
                .navigationTitle("全部会话指令")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { activeSheet = nil }
                    }
                }
            }
        case .modelPicker:
            let target = activeSessionId
            let generation = composerGeneration
            ModelPickerSheet(host: host, sessionId: target, initialModel: selectedModel) { _, newModel in
                guard activeSessionId == target, composerGeneration == generation, !isLocked else { return }
                selectedModel = newModel
                actionStatus = "已选择 \(newModel)，下次发送和待发送队列生效。本轮与重试保持原模型。"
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
        if older { loadingOlderHistory = true }
        let anchor = older ? (visibleReaderMessageID ?? sessionMessages.first?.id) : nil
        if older, anchor != nil { restoringReaderPosition = true }
        defer {
            if older, activeSessionId == targetId {
                restoringReaderPosition = false
                loadingOlderHistory = false
            }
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

    private func presentChatText(_ kind: ChatTextPresentation.Kind, text: String,
                                 isComplete: Bool = true, sessionID: String, generation: UUID) {
        guard activeSessionId == sessionID, composerGeneration == generation,
              !isLocked, !isPrivateSnapshotShielded else { return }
        chatTextPresentation = ChatTextPresentation(sessionID: sessionID, composerGeneration: generation,
                                                    kind: kind, text: text, isComplete: isComplete)
    }

    @ViewBuilder
    private func chatTextReader(_ presentation: ChatTextPresentation) -> some View {
        switch presentation.kind {
        case .thinking:
            ChatThinkingReaderSheet(snapshot: ChatThinkingReaderSnapshot(content: presentation.text,
                isComplete: presentation.isComplete, characterCount: presentation.text.count))
        case .generatedText:
            SelectableMessageTextSheet(content: presentation.text, reasoning: "")
        case .quote:
            NavigationStack {
                ScrollView {
                    Text(presentation.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding()
                }
                .navigationTitle("引用本段开头")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { chatTextPresentation = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("插入输入框") {
                            guard presentation.belongs(to: activeSessionId, generation: composerGeneration),
                                  !isLocked, !isPrivateSnapshotShielded else {
                                chatTextPresentation = nil
                                return
                            }
                            input = presentation.appendingQuote(to: input)
                            chatTextPresentation = nil
                            composerFocused = true
                        }
                    }
                }
            }
        }
    }

    private func clearComposerForNewContext() {
        // Unsent inputs are view-local; a delayed picker or send callback must
        // not restore them into a later composer after switching or leaving.
        composerGeneration = UUID()
        chatTextPresentation = nil
        installingChipIDs.removeAll()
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

    func requestLockPrivateConversation() { lockPrivateConversation() }

    private var hasPendingBottomDock: Bool {
        host.pendingApprovals.contains { $0.sessionId == activeSessionId }
            || host.pendingDSHQuestions.contains { $0.sessionId == activeSessionId }
    }

    private func refreshRecentWorkspaceFiles() {
        guard !liveBot.isPrivate else {
            recentWorkspaceFilePaths = []
            return
        }
        let root = host.workspace.appendingPathComponent("files", isDirectory: true)
        Task.detached(priority: .utility) {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                await MainActor.run { recentWorkspaceFilePaths = [] }
                return
            }
            let prefix = root.path + "/"
            var entries: [(path: String, modified: Date)] = []
            while let url = enumerator.nextObject() as? URL {
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                      values.isRegularFile == true else { continue }
                let rel = url.path.replacingOccurrences(of: prefix, with: "")
                guard !rel.isEmpty else { continue }
                entries.append((rel, values.contentModificationDate ?? .distantPast))
                if entries.count >= 128 { break }
            }
            let sorted = entries.sorted { $0.modified > $1.modified }.prefix(12).map(\.path)
            await MainActor.run {
                recentWorkspaceFilePaths = Array(sorted)
            }
        }
    }

    private func refreshQuickPaletteData() {
        quickPaletteRecentActions = ChatSessionQuickPalette.loadRecentActions()
        let workspaceRoot = host.workspace
        let isPrivate = liveBot.isPrivate
        Task.detached(priority: .utility) {
            var foundSkills: [ChatSessionQuickPalette.QuickSkillOption] = []
            if !isPrivate {
                var seen = Set<String>()
                let dirs = [
                    workspaceRoot.appendingPathComponent("files/skills", isDirectory: true),
                    workspaceRoot.appendingPathComponent("skills", isDirectory: true),
                    workspaceRoot.appendingPathComponent("redteam/skills", isDirectory: true),
                ]
                for dir in dirs {
                    guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
                    for item in items {
                        let skillFile = item.hasDirectoryPath ? item.appendingPathComponent("SKILL.md") : item
                        guard skillFile.pathExtension.lowercased() == "md",
                              let text = try? String(contentsOf: skillFile, encoding: .utf8) else { continue }
                        let name = item.hasDirectoryPath ? item.lastPathComponent : item.deletingPathExtension().lastPathComponent
                        guard seen.insert(name.lowercased()).inserted else { continue }
                        let preview = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                        foundSkills.append(.init(
                            id: skillFile.path,
                            name: name,
                            preview: String(preview.prefix(90)),
                            body: text
                        ))
                    }
                }
                foundSkills.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
            await MainActor.run {
                quickPaletteSkills = foundSkills
            }
        }

        Task {
            let providers = await host.listLLMProviders()
            var options: [ChatSessionQuickPalette.QuickModelOption] = []
            var seenKeys = Set<String>()
            for provider in providers {
                for modelName in provider.models where !modelName.isEmpty {
                    let key = "\(provider.id)::\(modelName)"
                    guard seenKeys.insert(key).inserted else { continue }
                    options.append(.init(
                        id: key,
                        providerId: provider.id,
                        providerName: provider.name,
                        model: modelName,
                        models: provider.models
                    ))
                }
            }
            quickPaletteModels = options
        }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            let timeline = currentTimelineSnapshot
            let hasLongReplyOutline = latestOutlineReply.map { outlineItems($0).count >= 2 } ?? false
            let topPill = ChatSessionUIProjection.activeTopPill(
                isLocatingStep: isLocatingStep && timeline.steps.contains { $0.id == selectedTimelineStepID },
                hasSteps: !timeline.steps.isEmpty,
                showsLiveTelemetry: showsLiveTelemetry,
                isStreaming: host.isSessionStreaming(activeSessionId),
                hasOutline: hasLongReplyOutline
            )
            let jumpTitle = jumpToLatestTitle()
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    if let activeId = host.activeStreamingSessionIds.first(where: { $0 != activeSessionId && $0 != dismissedBackgroundStreamingID }),
                       let activeAddress = host.resolveAddress(activeId),
                       let activeBot = host.bot(for: activeAddress) {
                        let sameBotThread = (!activeBot.isPrivate && activeBot.id == liveBot.id)
                            ? threadStore.threads(for: liveBot.id).first(where: { $0.sessionId == activeId })
                            : nil
                        let threadSuffix = (!activeBot.isPrivate ? threadStore.threadTitle(for: activeAddress).map { " · \($0)" } : nil) ?? ""
                        HStack(spacing: 8) {
                            Button {
                                DSHaptics.impact(.soft)
                                if let targetThread = sameBotThread {
                                    currentThreadId = targetThread.id
                                    threadStore.selectThread(targetThread)
                                } else {
                                    activeSheet = .threads
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini).tint(DS.Color.accent)
                                    Text("「\(activeBot.isPrivate ? "私密会话" : activeBot.name)\(threadSuffix)」后台生成中")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(DS.Color.inkPrimary)
                                        .lineLimit(1)
                                    if sameBotThread != nil {
                                        Text("查看")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(DS.Color.accent)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button {
                                DSHaptics.impact(.soft)
                                withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                                    dismissedBackgroundStreamingID = activeId
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(DS.Color.inkTertiary)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("收起后台流式提示")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.Color.accent.opacity(0.22), lineWidth: DS.Border.hairline))
                        .padding(.horizontal, DS.Space.s12)
                        .padding(.vertical, 4)
                    }
                    if !liveBot.isPrivate,
                       browserController.isBotActive
                        || browserController.needsHumanTakeover
                        || browserController.isHumanControlling
                        || (!browserController.currentURL.isEmpty && browserController.isLoading) {
                        let isTakeoverActive = browserController.needsHumanTakeover || browserController.isHumanControlling
                        Button {
                            activeSheet = .agentBrowser
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isTakeoverActive
                                      ? (browserController.needsHumanTakeover ? "hand.raised.fill" : "lock.fill")
                                      : (browserController.isBotActive || browserController.isLoading ? "safari.fill" : "globe"))
                                    .font(.caption)
                                    .foregroundStyle(isTakeoverActive ? DS.Color.statusWarning : DS.Color.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(browserController.needsHumanTakeover
                                         ? "内置浏览器 · 需要你手动接管"
                                         : (browserController.isHumanControlling
                                            ? "内置浏览器 · 人工接管中（已暂停 Bot）"
                                            : (browserController.isBotActive
                                               ? "内置浏览器 · Bot 正在控制页面"
                                               : (browserController.pageTitle.isEmpty ? (URL(string: browserController.currentURL)?.host ?? browserController.currentURL) : browserController.pageTitle))))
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
                                Text(browserController.needsHumanTakeover ? "立即接管" : (browserController.isHumanControlling ? "继续操作" : "实时查看 / 接管"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(isTakeoverActive ? DS.Color.statusWarning : DS.Color.accent)
                            }
                            .padding(.horizontal, DS.Space.md)
                            .padding(.vertical, DS.Space.xs)
                            .background(isTakeoverActive ? DS.Color.statusWarning.opacity(0.14) : DS.Color.accentSoft.opacity(0.55))
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.98))
                    }
                    if topPill == .outline { conversationReadingPill(proxy: proxy) }
                    if topPill == .locating { conversationStepNavigator(proxy: proxy, timeline: timeline) }
                    conversationScrollRegion(proxy: proxy, timeline: timeline)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            VStack(spacing: 0) {
                                conversationFooterNotices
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
                                    onOpenFullSheet: {
                                        pendingQuestionFocusID = nil
                                        activeSheet = .pendingDecision
                                    },
                                    inFlightIDs: host.inFlightRequestIDs,
                                    isCancelling: host.isSessionStreaming(activeSessionId) && host.liveStream(for: activeSessionId).phase == .cancelling,
                                    approvalErrorIDs: host.approvalReceiptErrors,
                                    questionErrorIDs: host.questionReceiptErrors,
                                    onOpenQuestion: { id in
                                        pendingQuestionFocusID = id
                                        activeSheet = .pendingDecision
                                    }
                                )
                                .background {
                                    GeometryReader { geo in
                                        Color.clear.preference(key: ChatApprovalDockHeightPreferenceKey.self, value: geo.size.height)
                                    }
                                }
                                .onPreferenceChange(ChatApprovalDockHeightPreferenceKey.self) { h in
                                    let effective = (sessionApprovals.isEmpty && sessionQuestions.isEmpty) ? 0 : h
                                    if abs(measuredApprovalDockHeight - effective) > 1 { measuredApprovalDockHeight = effective }
                                }
                                .frame(maxWidth: horizontalSize == .regular ? DS.Space.maxReadingWidth : .infinity)
                                if sessionApprovals.isEmpty && sessionQuestions.isEmpty {
                                    chatFlowStatus {
                                        if let suggestion = suggestedToolActivity {
                                            toolchainHint(suggestion)
                                        } else if !isLocked, !composerFocused, topPill != .locating,
                                           let owner = timeline.replyChrome.latestUserID,
                                           !timeline.navigation.records.isEmpty,
                                           (host.isSessionStreaming(activeSessionId) || selectedTimelineStepID?.hasPrefix("tool-") == true
                                               || (!host.isSessionStreaming(activeSessionId)
                                                   && timeline.navigation.needsReviewCount > 0)),
                                           hiddenToolNavigation != activeSessionId + ":" + owner {
                                            toolRecordNavigator(owner: owner, timeline: timeline, proxy: proxy)
                                        }
                                    }
                                }
                                composerBar(
                                    jumpTitle: jumpTitle,
                                    onJumpToLatest: jumpTitle == nil ? nil : { returnToLatest(using: proxy) }
                                )
                                .background {
                                    GeometryReader { geo in
                                        Color.clear.preference(key: ChatComposerHeightPreferenceKey.self, value: geo.size.height)
                                    }
                                }
                                .onPreferenceChange(ChatComposerHeightPreferenceKey.self) { h in
                                    if abs(measuredComposerHeight - h) > 1 { measuredComposerHeight = h }
                                }
                                .frame(maxWidth: horizontalSize == .regular ? DS.Space.maxReadingWidth : .infinity)
                            }
                            .background(Color.clear)
                        }
                }
                .background(ChatSurface.canvas)

                // The optional telemetry peek is independent of the reading controls.
                VStack(spacing: DS.Space.xs) {
                    if topPill == .telemetry {
                        let stream = host.liveStream(for: activeSessionId)
                        Button {
                            withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) { showsLiveTelemetry = false }
                        } label: {
                            HStack(spacing: DS.Space.xs) {
                                StreamPhaseIndicatorDot(streamMetrics: stream.liveMetrics)
                                LiveChatMetricsRow(stream: stream)
                            }
                            .padding(.horizontal, DS.Space.s12)
                            .padding(.vertical, DS.Space.xs)
                            .frame(minHeight: DS.Space.minTap)
                            .dsLiquidGlass(in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("双击关闭实时统计")
                        .padding(.horizontal, DS.Space.s12)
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
                            availableHeight: max(88, scrollViewportHeight * 0.5),
                            selectedCategory: $spotlightCategory,
                            permissionMode: liveBot.permissionMode,
                            permissionModeLabel: liveBot.permissionModeLabel,
                            planEnabled: isPlanMode,
                            toolCount: timeline.sessionActivities.count,
                            stepCount: timeline.steps.count,
                            recentWorkspaceFiles: recentWorkspaceFilePaths,
                            attachedWorkspacePaths: Set(attachedFiles.map(\.relativePath)),
                            quickSkills: quickPaletteSkills,
                            quickModels: quickPaletteModels,
                            activeModelName: selectedModel,
                            recentActions: quickPaletteRecentActions,
                            onQuickSelectPermission: { mode in
                                host.setPermissionMode(sessionId: activeSessionId, mode: mode)
                                if ChatSessionMenu.spotlightQueryToken(input) != nil { input = "" }
                            },
                            onQuickAttachFile: { relPath in
                                if ChatSessionMenu.spotlightQueryToken(input) != nil { input = "" }
                                let url = host.workspaceFileURL(relativePath: relPath)
                                if let resolved = host.resolveWorkspaceDocumentURL(from: url) {
                                    guard !attachedFiles.contains(where: { $0.relativePath == resolved.relativePath }) else {
                                        return
                                    }
                                    attachedFiles.append(resolved)
                                    actionStatus = "已附加：files/\(resolved.relativePath)"
                                    DSHaptics.notify(.success)
                                } else {
                                    dispatchSessionAction(.attachFile)
                                }
                            },
                            onQuickSelectSkill: { skill in
                                let clipped = String(skill.body.prefix(2_500))
                                input = "[使用用户 Skill：\(skill.name)]\n\(clipped)\n\n请基于以上 Skill 规范帮我："
                                actionStatus = "已载入技能：\(skill.name)"
                                composerFocused = true
                            },
                            onQuickSelectModel: { option in
                                let targetSession = activeSessionId
                                let generation = composerGeneration
                                if ChatSessionMenu.spotlightQueryToken(input) != nil { input = "" }
                                Task {
                                    let ok = await host.bindSessionModel(
                                        sessionId: targetSession,
                                        providerId: option.providerId,
                                        model: option.model,
                                        models: option.models
                                    )
                                    guard ok, activeSessionId == targetSession, composerGeneration == generation, !isLocked else { return }
                                    selectedModel = option.model
                                    actionStatus = "已切换模型为 \(option.model)"
                                }
                            },
                            onExpandFullSheet: {
                                input = ""
                                composerFocused = false
                                commandSearch = ""
                                activeSheet = .commands
                            }
                        )
                        .onAppear {
                            refreshRecentWorkspaceFiles()
                            refreshQuickPaletteData()
                        }
                        .frame(maxWidth: horizontalSize == .regular ? DS.Space.maxReadingWidth : .infinity)
                        .padding(.bottom, max(54, measuredComposerHeight + (hasPendingBottomDock ? measuredApprovalDockHeight : 0) + 6))
                    }
                    .transition(reduceScrollMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceScrollMotion ? nil : DS.Motion.dock, value: ChatSessionMenu.spotlightQueryToken(input) != nil && composerFocused)
            .sheet(isPresented: $showsTrajectory) {
                if !isLocked && !isPrivateSnapshotShielded {
                    trajectorySheet(using: proxy)
                }
            }
        }
    }

    private func toolRecordNavigator(owner: String,
                                     timeline: ChatTranscriptProjection.Snapshot, proxy: ScrollViewProxy) -> some View {
        let session = activeSessionId
        let selected = followsLiveOutput ? nil : selectedTimelineStepID
        let navigation = timeline.navigation
        let records = navigation.records
        let index = selected.flatMap { navigation.positions[$0] } ?? (records.count - 1)
        let item = records[index]
        let nextFailure = navigation.nextFailure[index]
        let blocked = navigation.blocked.contains(index)
        let prefix = blocked ? "未执行 · " : (item.phase == "failed" ? "失败 · " : item.phase == "unknown" ? "未确认 · " : "")
        let title = prefix + ToolIntentPresenter.present(item).title
        return ChatTimelineNavigator(
            position: index + 1, count: records.count,
            title: title,
            onStep: { ordinal in
                guard session == activeSessionId, !isLocked, records.indices.contains(ordinal - 1) else { return }
                let target = records[ordinal - 1]
                let part = "tool-" + target.id
                if let step = timeline.steps.first(where: { $0.toolID == target.id }) {
                    selectedTimelineStepID = part
                    locateTimelineRow(step.targetID, partID: part, using: proxy)
                } else if timeline.liveActivities.contains(where: { $0.id == target.id }) {
                    selectedTimelineStepID = part
                    locateTimelineRow("stream-\(session)-\(target.turnId)", partID: part, using: proxy)
                } else {
                    activeSheet = .history(.tool(target))
                }
            },
            onOpenTrajectory: { trajectoryShowsTools = true; showsTrajectory = true },
            onDismiss: { hiddenToolNavigation = session + ":" + owner; selectedTimelineStepID = nil },
            isToolRecord: true,
            recordState: blocked ? .cancelled : ChatToolExecutionState(phase: item.phase),
            nextFailure: nextFailure.map { $0 + 1 }
        )
        .frame(maxWidth: horizontalSize == .regular ? DS.Space.maxReadingWidth : .infinity)
        .padding(.horizontal, DS.Space.s12)
    }

    @ViewBuilder
    private func conversationStepNavigator(proxy: ScrollViewProxy, timeline: ChatTranscriptProjection.Snapshot) -> some View {
        if let step = timeline.steps.first(where: { $0.id == selectedTimelineStepID }) {
            let tool = step.toolID.flatMap { id in timeline.sessionActivities.first { $0.id == id } }
            ChatTimelineNavigator(
                position: step.number,
                count: timeline.steps.count,
                title: tool.map { ToolIntentPresenter.present($0).title } ?? "本轮步骤",
                onStep: { ordinal in
                    guard timeline.steps.indices.contains(ordinal - 1) else { return }
                    let target = timeline.steps[ordinal - 1]
                    selectedTimelineStepID = target.id
                    locateTimelineRow(target.targetID, partID: target.id, using: proxy)
                },
                onOpenTrajectory: { showsTrajectory = true },
                onDismiss: {
                    isLocatingStep = false
                    selectedTimelineStepID = nil
                }
            )
            .frame(maxWidth: horizontalSize == .regular ? DS.Space.maxReadingWidth : .infinity)
            .padding(.horizontal, DS.Space.s12)
            .padding(.vertical, DS.Space.xs)
        }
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
                if horizontalSize == .regular && geometry.size.width >= 900 && showsInspector
                    && (!showsTopicSidebar || geometry.size.width >= 1180) && !dynamicType.isAccessibilitySize {
                    Divider()
                    ChatInspectorSidebarView(
                        host: host,
                        activeSessionId: activeSessionId,
                        timeline: timeline,
                        inspectorTab: $inspectorTab,
                        onClose: { showsInspector = false },
                        onLocateEntry: { entry in
                            selectedTimelineStepID = entry.id
                            isLocatingStep = timeline.steps.contains { $0.id == entry.id }
                            locateTimelineRow(entry.targetID, partID: entry.partID, using: proxy)
                        },
                        statisticsContent: { sessionStatisticsView }
                    )
                }
            }
            .onAppear { conversationWidth = geometry.size.width }
            .onChange(of: geometry.size.width) { width in
                if conversationWidth != width { conversationWidth = width }
                if width < 1180 && showsTopicSidebar && showsInspector { showsInspector = false }
            }
        }
    }

    private func trajectorySheet(using proxy: ScrollViewProxy) -> some View {
        let session = activeSessionId
        let timeline = currentTimelineSnapshot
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
                    isLocatingStep = timeline.steps.contains { $0.id == entry.id }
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
                    guard let row = timeline.rows.first(where: { row in
                        switch row {
                        case .tool(let item):
                            return item.id == activity.id
                        case .toolBurst(let items):
                            return items.contains(where: { $0.id == activity.id })
                        case .worklog(let group):
                            return group.activities.contains(where: { $0.id == activity.id })
                        default:
                            return false
                        }
                    }) else {
                        if let liveActivity = timeline.liveActivities.first(where: { $0.id == activity.id }),
                           host.isSessionStreaming(session),
                           host.liveStream(for: session).turnId == liveActivity.turnId {
                            selectedTimelineStepID = "tool-\(liveActivity.id)"
                            showsTrajectory = false
                            isLocatingStep = false
                            locateTimelineRow("stream-\(session)-\(liveActivity.turnId)",
                                              partID: selectedTimelineStepID, using: proxy)
                            return
                        }
                        actionStatus = "该工具尚未进入当前时间线，稍后可重新定位。"
                        showsTrajectory = false
                        return
                    }
                    selectedTimelineStepID = "tool-\(activity.id)"
                    showsTrajectory = false
                    isLocatingStep = timeline.toolStepNumbers[activity.id] != nil
                    locateTimelineRow(row.id, partID: "tool-\(activity.id)", using: proxy)
                }
            )
            }
            if let continuation {
                Button {
                    guard activeSessionId == session, !isLocked, host.retryRequests[session] == nil else { return }
                    DSHaptics.impact(.soft)
                    showsTrajectory = false
                    if host.interruptedTask(for: session) != nil { continueInterruptedTask(session) }
                    else { fillContinuationPrompt(after: continuation) }
                } label: {
                    Label(host.interruptedTask(for: session) == nil ? "原执行已结束 · 填入续写提示" : "继续任务", systemImage: "play.circle")
                        .dsFont(.captionSemibold)
                        .foregroundStyle(DS.Color.accent)
                        .padding(.horizontal, DS.Space.md)
                        .frame(minHeight: DS.Space.minTap)
                        .background(DS.Color.surfaceElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                        .dsElevation(.card)
                }
                .buttonStyle(DSPressableButtonStyle())
                .padding(.bottom, DS.Space.xs)
            }
        }
        .background(DS.Color.canvas)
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
            LazyVStack(alignment: .leading, spacing: CGFloat(typography.processCardSpacing)) {
                Color.clear.frame(height: 1).id("chat_top")
                conversationHeaderSection(proxy: proxy)
                conversationTranscriptSection(proxy: proxy, timeline: timeline)
                Color.clear.frame(height: 1).id("chat_bottom")
                    .background {
                        GeometryReader { tail in
                            let distance = tail.frame(in: .named("chat-reader-\(targetId)")).maxY - scrollViewportHeight
                            Color.clear.preference(key: ChatBottomDistance.self,
                                                   value: distance.isFinite ? distance : nil)
                        }
                    }
            }
            .padding(.horizontal, DS.Space.s12)
            .padding(.vertical, DS.Space.xxs)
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
        .environment(\.pauseChatFollow, {
            guard activeSessionId == targetId else { return }
            pauseChatFollow()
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
                    .onAppear {
                        updateChatViewport(viewport.size, bottomInset: viewport.safeAreaInsets.bottom, session: targetId)
                    }
                    .onChange(of: viewport.size) { size in
                        guard activeSessionId == targetId else { return }
                        updateChatViewport(size, bottomInset: viewport.safeAreaInsets.bottom, session: targetId)
                        if followsLiveOutput { requestTailScroll(using: proxy) }
                    }
                    .onChange(of: viewport.safeAreaInsets.bottom) { bottomInset in
                        guard activeSessionId == targetId else { return }
                        updateChatViewport(viewport.size, bottomInset: bottomInset, session: targetId)
                        if followsLiveOutput { requestTailScroll(using: proxy) }
                    }
            }
        }
        .environment(\.chatParagraphReader, ChatParagraphReader(
            target: targetId, viewportHeight: scrollViewportHeight,
            enabled: !followsLiveOutput && !liveBot.isPrivate
        ))
        .onPreferenceChange(ChatBottomDistance.self) { value in
            guard activeSessionId == targetId else { return }
            // Task #4: Quantize bottomDistance updates so 60-120fps scrolling does not re-evaluate
            // ChatView.body on every sub-pixel frame; always update immediately across the 36pt threshold.
            switch (bottomDistance, value) {
            case (nil, nil):
                return
            case (let old?, let next?):
                let crossedPinned = (old <= 4) != (next <= 4)
                let crossedAway = (old < 40) != (next < 40) || (old > 100) != (next > 100)
                if !crossedPinned && !crossedAway { return }
                bottomDistance = next
                if next > 100 && scrollPosition.isUserInteracting && followsLiveOutput { pauseChatFollow() }
            default:
                bottomDistance = value
            }
            // A delta can arrive while geometry still describes the previous pinned frame.
            if followsLiveOutput, let value, value > 4, !scrollPosition.isUserInteracting {
                requestTailScroll(using: proxy, streaming: true)
            }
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
            if visibleReaderMessageID != candidate.id {
                visibleReaderMessageID = candidate.id
                ChatPublicReadingPositions.shared.remember(candidate.id, for: targetId, top: candidate.top)
            }
        }
        .initialChatAnchor(
            searching: pendingSearchMessageID != nil
                || (!liveBot.isPrivate && ChatPublicReadingPositions.shared.anchor(for: targetId) != nil),
            followingLive: followsLiveOutput && !isLocked
        )
        .scrollDismissesKeyboard(.interactively)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    if followsLiveOutput && value.translation.height > 12 &&
                        value.translation.height > abs(value.translation.width) { pauseChatFollow() }
                }
                .onEnded { value in
                    // Re-engage only from a user scroll toward the bottom, not
                    // from an arriving tool result or a growing live paragraph.
                    guard value.translation.height < -12,
                          abs(value.translation.height) > abs(value.translation.width) else { return }
                    let session = targetId
                    pendingFollowResume?.cancel()
                    pendingFollowResume = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 210_000_000)
                        // Fast flings often reach the bottom well after the gesture ends.
                        for _ in 0..<24 {
                            guard !Task.isCancelled, activeSessionId == session else { return }
                            if !scrollPosition.isUserInteracting { break }
                            try? await Task.sleep(nanoseconds: 80_000_000)
                        }
                        guard !Task.isCancelled, activeSessionId == session, !isLocked,
                              !showsTrajectory, !scrollPosition.isUserInteracting,
                              !restoringReaderPosition, let distance = bottomDistance, distance < 40 else { return }
                        followsLiveOutput = true
                        newProgressWhileReading = false
                        requestTailScroll(using: proxy, streaming: true)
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
            dismissedCancelledBannerSession = nil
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
            scrollPosition.onUserScrollUp = {
                guard activeSessionId == targetId else { return }
                pendingFollowResume?.cancel()
                pendingFollowResume = nil
                pendingTailScroll?.cancel()
                pendingTailScroll = nil
                if followsLiveOutput { followsLiveOutput = false }
            }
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
        .onChange(of: timeline.maxActivitySequence) { _ in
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
        .onChange(of: composerFocused) { focused in
            guard focused, activeSessionId == targetId, followsLiveOutput,
                  pendingSearchMessageID == nil, pendingReaderMessageID == nil else { return }
            Task { @MainActor in
                for delayNs in [UInt64(150_000_000), UInt64(140_000_000)] {
                    try? await Task.sleep(nanoseconds: delayNs)
                    guard !Task.isCancelled, composerFocused, activeSessionId == targetId, followsLiveOutput else { return }
                    var transaction = Transaction()
                    transaction.animation = nil
                    withTransaction(transaction) {
                        proxy.scrollTo("chat_bottom", anchor: .bottom)
                    }
                }
            }
        }
        .onChange(of: measuredApprovalDockHeight) { height in
            guard (height > 0 || host.isSessionStreaming(targetId)),
                  activeSessionId == targetId, followsLiveOutput, !isLocked,
                  pendingSearchMessageID == nil, pendingReaderMessageID == nil else { return }
            requestTailScroll(using: proxy)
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
    private func conversationHeaderSection(proxy: ScrollViewProxy) -> some View {
        if bot.isPrivate {
            DSBannerCard(
                icon: "lock.shield.fill",
                tint: DS.Color.statusWarning,
                message: "私密会话保存在本机并受 Web API / 导出全链路隔离。发送消息后，当前上下文会发给设置中选定的模型服务。"
            )
        }

        if host.loadingHistoryIDs.contains(activeSessionId) {
            if sessionMessages.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    HStack(spacing: DS.Space.xs) {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(DS.Color.inkSecondary)
                        Text("正在读取持久记录…")
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                            .fill(DS.Color.hairline)
                            .frame(maxWidth: 220, minHeight: 10, maxHeight: 10)
                        RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                            .fill(DS.Color.hairline)
                            .frame(maxWidth: .infinity, minHeight: 10, maxHeight: 10)
                        RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                            .fill(DS.Color.hairline)
                            .frame(maxWidth: 160, minHeight: 10, maxHeight: 10)
                    }
                    .accessibilityHidden(true)
                }
                .padding(DS.Space.md)
                .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                )
                .padding(.vertical, DS.Space.xs)
                .transition(.opacity)
            } else if loadingOlderHistory {
                HStack {
                    Spacer()
                    HStack(spacing: DS.Space.xs) {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(DS.Color.inkSecondary)
                        Text("正在加载更早记录…")
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                    }
                    .padding(.horizontal, DS.Space.sm)
                    .padding(.vertical, DS.Space.xs)
                    .background(DS.Color.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                    Spacer()
                }
                .padding(.vertical, DS.Space.xs)
                .transition(.opacity)
            }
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
                    DSHaptics.impact(.soft)
                    Task { await loadHistory(older: true, using: proxy) }
                } label: {
                    Label("加载更早记录", systemImage: "clock.arrow.circlepath")
                        .dsFont(.captionSemibold)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .padding(.horizontal, DS.Space.sm)
                        .frame(minHeight: 34)
                        .background(DS.Color.surfaceElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                        .dsElevation(.card)
                }
                .buttonStyle(DSPressableButtonStyle())
                .frame(minHeight: DS.Space.minTap)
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
        let locateToolParent: (String) -> Void = { parentID in
            guard activeSessionId == ownerSession, !isLocked,
                  let entry = ChatProcessEntry.entries(in: timeline).first(where: { $0.id == "tool-" + parentID }) else { return }
            ChatPresentationState.shared.setExpanded(true, session: ownerSession, item: parentID, notify: true)
            locateTimelineRow(entry.targetID, partID: entry.partID, using: proxy)
        }
        let toolReceipts = timeline.toolReceiptsByUserMessage
        let firstRowID = timeline.rows.first?.id
        ForEach(timeline.rows) { row in
            if let dayLabel = timeline.dayDividerLabelsByRowID[row.id] {
                HStack(spacing: DS.Space.xs) {
                    Rectangle().fill(DS.Color.hairline).frame(height: DS.Border.hairline)
                    Text(dayLabel)
                        .dsFont(.microBadge)
                        .foregroundStyle(DS.Color.inkTertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(DS.Color.surface.opacity(0.7), in: Capsule())
                        .fixedSize()
                    Rectangle().fill(DS.Color.hairline).frame(height: DS.Border.hairline)
                }
                .padding(.vertical, DS.Space.xs)
                .accessibilityLabel("日期分组：\(dayLabel)")
            }
            switch row {
            case .message(let msg):
                messageRow(msg, stepNumbers: timeline.stepNumbers,
                           showsIdentity: timeline.replyChrome.headerIDs.contains(msg.id)
                               && timeline.replyChrome.headerOwner[msg.id].flatMap { toolReceipts[$0]?.first } == nil,
                           showsReplyActions: timeline.replyChrome.footerIDs.contains(msg.id)
                               && !(host.isSessionStreaming(activeSessionId)
                                    && timeline.replyChrome.latestAssistantIDs.contains(msg.id)))
                    .padding(.top, (msg.role == "user" && row.id != firstRowID && timeline.dayDividerLabelsByRowID[row.id] == nil) ? 10 : 0)
                    .background {
                        if msg.role != "assistant" || msg.content.isEmpty {
                            readerGeometry(id: msg.id)
                        }
                    }
                    .id(msg.id)
                if msg.role == "user", let receipts = toolReceipts[msg.id], !receipts.isEmpty {
                    let worklogCoversTurn = !host.isSessionStreaming(ownerSession)
                        && ChatTranscriptProjection.singleWorklogCoversTurn(userMessageID: msg.id, receipts: receipts, in: timeline.rows)
                    ChatAssistantIdentity(name: liveBot.name, timestamp: receipts.first?.startedAt ?? receipts.first?.timestamp)
                    ChatTurnToolSummary(receipts: receipts, isStreaming: host.isSessionStreaming(ownerSession), supersededByWorklog: worklogCoversTurn) { activity in
                        guard activeSessionId == ownerSession, !isLocked else { return }
                        if let target = timeline.rows.first(where: { row in
                            switch row {
                            case .tool(let item): return item.id == activity.id
                            case .toolBurst(let items): return items.contains { $0.id == activity.id }
                            case .worklog(let group): return group.activities.contains { $0.id == activity.id }
                            default: return false
                            }
                        }) {
                            selectedTimelineStepID = "tool-\(activity.id)"
                            isLocatingStep = timeline.toolStepNumbers[activity.id] != nil
                            locateTimelineRow(target.id, partID: selectedTimelineStepID, using: proxy)
                        } else if let liveActivity = timeline.liveActivities.first(where: { $0.id == activity.id }) {
                            selectedTimelineStepID = "tool-\(liveActivity.id)"
                            isLocatingStep = false
                            locateTimelineRow(
                                "stream-\(ownerSession)-\(liveActivity.turnId)",
                                partID: selectedTimelineStepID,
                                using: proxy
                            )
                        } else {
                            activeSheet = .history(.tool(activity))
                        }
                    }
                }

            case .tool(let activity):
                ChatTimelineRail(number: timeline.stepNumbers[row.id]) {
                    if timeline.toolStepNumbers[activity.id] != nil {
                        ChatTimelineProcessTool(
                            activity: activity,
                            approval: timeline.approvalSummariesByToolID[activity.id],
                            sessionID: ownerSession,
                            isCurrentTurn: true,
                            autoExpandFailure: !host.isSessionStreaming(ownerSession) && timeline.steps.last?.toolID == activity.id,
                            onOpen: {
                                guard activeSessionId == ownerSession, activity.sessionId == ownerSession, !isLocked else { return }
                                activeSheet = .history(.tool(activity))
                            },
                            onOpenFile: timelineToolFileAction(for: activity)
                        )
                        .equatable()
                    } else {
                        ChatTimelineCompactTool(
                            activity: activity,
                            approval: timeline.approvalSummariesByToolID[activity.id],
                            onOpen: {
                                guard activeSessionId == ownerSession, activity.sessionId == ownerSession, !isLocked else { return }
                                activeSheet = .history(.tool(activity))
                            },
                            onOpenFile: timelineToolFileAction(for: activity)
                        )
                        .equatable()
                    }
                }
                .background { readerGeometry(id: row.id) }
                .id(row.id)
            case .toolBurst(let burst):
                let focusedTool = selectedTimelineStepID.flatMap { id in
                    burst.contains { "tool-\($0.id)" == id } ? id : nil
                }
                DSHToolBurstCard(
                    activities: burst,
                    approvalSummaries: timeline.approvalSummariesByToolID,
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
                    },
                    focusedToolRowID: focusedTool,
                    toolFocusRequest: focusedTool == nil ? nil : toolFocusRequest
                )
                .equatable()
                .id(row.id)
            case .worklog(let group):
                let focusedTool = selectedTimelineStepID.flatMap { id in
                    group.activities.contains { "tool-\($0.id)" == id } ? id : nil
                }
                ChatProcessWorklogCard(
                    group: group,
                    sessionID: ownerSession,
                    approvalSummaries: timeline.approvalSummariesByToolID,
                    focusedToolRowID: focusedTool,
                    toolFocusRequest: focusedTool == nil ? nil : toolFocusRequest,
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
                    },
                    onOpenThinking: { snapshot in
                        presentChatText(.thinking, text: snapshot.content, isComplete: snapshot.isComplete,
                                        sessionID: ownerSession, generation: composerGeneration)
                    }
                )
                .background { readerGeometry(id: row.id) }
                .id(row.id)
            case .approval(let audit):
                DSHApprovalAuditCard(audit: audit).id(audit.id)
            }
        }
        .environment(\.toolParentLocator, locateToolParent)

        if host.isSessionStreaming(activeSessionId) {
            let live = host.liveStream(for: activeSessionId)
            let quoteComposerGeneration = composerGeneration
            StreamingTurnRow(
                botName: liveBot.name,
                liveStream: live,
                activeTurnActivities: timeline.liveActivities,
                focusedToolRowID: selectedTimelineStepID,
                toolFocusRequest: timeline.liveActivities.contains(where: { "tool-\($0.id)" == selectedTimelineStepID }) ? toolFocusRequest : nil,
                showsBotIdentity: !timeline.replyChrome.latestTurnHasAssistant
                    && timeline.replyChrome.latestUserID.flatMap { toolReceipts[$0]?.first } == nil,
                hasRunningTurnToolInTimeline: live.turnId.map { timeline.runningTurnIDs.contains($0) } ?? false,
                awaitingRetry: host.retryRequests[activeSessionId] != nil,
                foldProcessDuringStreaming: host.foldStreamingProcessSteps,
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
                },
                onSelectToSteer: { snippet in
                    guard activeSessionId == ownerSession,
                          composerGeneration == quoteComposerGeneration,
                          !isLocked else { return }
                    let clean = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    let quoteLine = "> \(clean)\n"
                    input = input.isEmpty ? quoteLine : input + "\n\n" + quoteLine
                    composerFocused = true
                },
                onSelectGeneratedText: { snapshot in
                    presentChatText(.generatedText, text: snapshot, sessionID: ownerSession,
                                    generation: quoteComposerGeneration)
                },
                onOpenThinking: { snapshot in
                    presentChatText(.thinking, text: snapshot.content, isComplete: snapshot.isComplete,
                                    sessionID: ownerSession, generation: quoteComposerGeneration)
                }
            ) {
                guard activeSessionId == ownerSession else { return }
                scrollToBottomIfFollowing(proxy: proxy)
            }
            .equatable()
            .id("stream-\(ownerSession)-\(live.turnId ?? "active")")
            .environment(\.toolParentLocator, locateToolParent)
        }
    }

    private func timelineToolFileAction(for activity: DSHToolActivity) -> (() -> Void)? {
        guard !liveBot.isPrivate, activity.phase == "completed",
              ["read", "workspace_read", "write", "workspace_write", "edit", "workspace_edit", "apply_patch", "patch"].contains(activity.toolName),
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
        let focusedQuestion = questions.first { $0.id == pendingQuestionFocusID }
        let visibleApproval = focusedQuestion == nil ? approvals.first : nil
        let visibleQuestion = focusedQuestion ?? (visibleApproval == nil ? questions.first : nil)
        let remaining = approvals.count + questions.count
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let approval = visibleApproval {
                        if host.approvalReceiptErrors.contains(approval.id) {
                            Text("未收到审批回执，可重新提交本次决定。")
                                .font(.footnote)
                                .foregroundStyle(DS.Color.statusWarning)
                        }
                        approvalCard(approval).id(approval.id)
                    } else if let request = visibleQuestion {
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
                        VStack(spacing: DS.Space.sm) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(DS.Color.statusSuccess)
                                .frame(width: 48, height: 48)
                                .background(DS.Color.statusSuccess.opacity(0.12), in: Circle())
                            Text("本话题没有待处理请求")
                                .dsFont(.navTitle)
                                .foregroundStyle(DS.Color.inkPrimary)
                            Text("新的工具审批或提问请求会实时出现在输入框上方。")
                                .dsFont(.captionRegular)
                                .foregroundStyle(DS.Color.inkSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DS.Space.xl)
                        .padding(.horizontal, DS.Space.md)
                        .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                        )
                        .dsElevation(.card)
                    }
                }
                .padding(DS.Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(DS.Color.canvas)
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

    private var suggestedToolActivity: DSHToolActivity? {
        if !isLocked, !liveBot.isPrivate, !liveBot.isGroup, !host.isSessionStreaming(activeSessionId),
           let activity = host.dshToolActivities.last(where: { $0.sessionId == activeSessionId }),
           dismissedToolHint != activity.id, !EnvironmentTool.suggested(activity).isEmpty,
           !host.messages(for: activeSessionId).contains(where: { $0.role == "user" && $0.timestamp > activity.timestamp }) { return activity }
        return nil
    }

    private func toolchainHint(_ activity: DSHToolActivity) -> some View {
        HStack {
            Button { activeSheet = .toolchain } label: {
                Label("缺少工具 · 查看推荐方案", systemImage: "wrench.and.screwdriver")
            }
            Spacer()
            Button { dismissedToolHint = activity.id } label: { Image(systemName: "xmark") }
                .accessibilityLabel("忽略本次推荐")
        }.font(.footnote).padding(.horizontal).frame(minHeight: 44)
    }

    @ViewBuilder
    private func chatFlowStatus<Fallback: View>(@ViewBuilder fallback: () -> Fallback) -> some View {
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
            let retryReason = host.retryErrorReasons[sessionId]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let retryPrompt: String = submitting ? "正在确认文字重试…"
                : feedback == .unconfirmed ? "文字重试回执未到，可核对同一步"
                : "请求中断 · 文字重试不调用工具"
            flowStatusRow(
                retryPrompt,
                icon: "arrow.clockwise", tint: DS.Color.statusWarning,
                detail: retryReason,
                title: submitting ? nil : "文字重试",
                action: { Task { await host.retryModelStep(sessionId: sessionId, requestId: requestId) } }
            )
        } else if running {
            fallback()
        } else if feedback == .expired || host.runtimeInterruptedSessions.contains(sessionId)
                    || host.streamErrorsBySession[sessionId] != nil {
            let previous = host.interruptedRecoveryMessage(for: sessionId) ?? sessionMessages.last
            let streamErr = host.streamErrorsBySession[sessionId]?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let task = host.interruptedTask(for: sessionId) {
                let resumePolicy = liveBot.permissionMode == "autoReview"
                    ? "继续时将自动放行常规操作，并核对历史回执防重放。"
                    : "继续时将核对历史工具回执，敏感操作需审批。"
                let detail = [streamErr, "原任务：" + String(task.goal.prefix(500)), resumePolicy]
                    .compactMap { $0 }.joined(separator: "\n")
                let navigation = currentTimelineSnapshot.navigation
                let records = navigation.records
                let pending = navigation.needsReviewCount
                let summary = records.isEmpty ? "已保留进度" : "\(records.count) 步" + (pending > 0 ? " · \(pending) 项待核验" : "")
                flowStatusRow(task.cause.rawValue + " · " + summary, icon: "exclamationmark.triangle",
                              tint: DS.Color.statusWarning, detail: detail,
                              title: submittingSessionIDs.contains(sessionId) ? nil : "继续任务",
                              action: { continueInterruptedTask(sessionId) })
                    .contextMenu {
                        Button("查看进度") { dispatchSessionAction(.trace) }
                        if let previous {
                            Button("填入续写提示") { fillContinuationPrompt(after: previous) }
                                .disabled(!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
            } else {
                let explanation = feedback == .expired ? "原步骤已失效，请核对后续写"
                    : streamErr == nil ? "本轮未完成，请核对历史" : "本轮异常 · " + TaskInterruption.classify(streamErr, status: nil).rawValue
                flowStatusRow(explanation, icon: "exclamationmark.triangle", tint: DS.Color.statusWarning,
                              detail: streamErr, title: previous == nil ? nil : "填入续写提示",
                              action: { fillContinuationPrompt(after: previous) })
            }
        } else if host.deferredChatHistoryRepair[sessionId] != nil {
            flowStatusRow("部分会话历史待补读", icon: "arrow.clockwise", tint: DS.Color.statusWarning,
                          title: "补读历史", action: { host.retryChatHistoryRepair(sessionId) })
        } else if host.lastCancelledSessionId == sessionId && dismissedCancelledBannerSession != sessionId {
            compactFlowStatusChip("已停止生成", icon: "stop.circle", tint: DS.Color.inkTertiary) {
                withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                    dismissedCancelledBannerSession = sessionId
                }
            }
            .task(id: host.lastCancelledSessionId) {
                guard host.lastCancelledSessionId == sessionId else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, host.lastCancelledSessionId == sessionId else { return }
                withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                    dismissedCancelledBannerSession = sessionId
                }
            }
        } else {
            fallback()
        }
    }

    private func continueInterruptedTask(_ session: String) {
        guard session == activeSessionId, !isLocked, !host.isSessionStreaming(session),
              let task = host.interruptedTask(for: session), submittingSessionIDs.insert(session).inserted else { return }
        let generation = composerGeneration
        let model = selectedModel
        Task { @MainActor in
            defer { submittingSessionIDs.remove(session) }
            guard activeSessionId == session, composerGeneration == generation, !isLocked,
                  host.interruptedTask(for: session)?.latestID == task.latestID else { return }
            followsLiveOutput = true
            let sent = await host.sendMessage(sessionId: session, text: "继续任务", model: model)
            if !sent && activeSessionId == session && composerGeneration == generation {
                actionStatus = host.streamErrorsBySession[session] ?? "暂时无法恢复，请等待运行环境就绪。"
            }
        }
    }

    private func flowStatusRow(_ text: String, icon: String, tint: Color,
                               detail: String? = nil, title: String? = nil,
                               action: (() -> Void)? = nil) -> some View {
        ChatFlowStatusCard(text: text, icon: icon, tint: tint, detail: detail,
                           actionTitle: title, onAction: action)
            .id(activeSessionId)
    }

    private func compactFlowStatusChip(_ text: String, icon: String, tint: Color, onDismiss: (() -> Void)? = nil) -> some View {
        HStack {
            HStack(spacing: DS.Space.xxs) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(text)
                    .dsFont(.microBadge)
                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(DS.Color.inkTertiary)
                            .padding(.leading, 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭提示")
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, DS.Space.sm)
            .padding(.vertical, 4)
            .background(tint.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.18), lineWidth: DS.Border.hairline))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, 3)
        .transition(.opacity)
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
        let activeStreamErr = host.streamErrorsBySession[activeSessionId]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let duplicatesFlowError = !activeStreamErr.isEmpty && actionStatus == "未提交：\(activeStreamErr)"
        if !actionStatus.isEmpty && !duplicatesFlowError {
            HStack(spacing: 6) {
                Text(actionStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Button {
                    DSHaptics.impact(.soft)
                    withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                        actionStatus = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(DS.Color.inkTertiary)
                }
                .buttonStyle(DSPressableButtonStyle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(DS.Color.surface.opacity(0.9))
            .clipShape(Capsule())
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .task(id: actionStatus) {
                let current = actionStatus
                let isTransient = current.hasPrefix("已")
                    && !current.contains("失败")
                    && !current.contains("错误")
                    && !current.contains("异常")
                guard isTransient else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, actionStatus == current else { return }
                withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                    actionStatus = ""
                }
            }
        }
    }

    @ViewBuilder
    private var starterPrompts: [(icon: String, tint: Color, text: String)] {
        if bot.isGroup {
            return [
                ("target", DS.Color.accent, "先对齐本次群目标并拆解阶段"),
                ("checklist", DS.Color.statusSuccess, "查看当前群待办清单"),
                ("person.2.wave.2", DS.Color.statusThinking, "@Architect 帮我审查最新架构"),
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
                ("chart.xyaxis.line", DS.Color.statusRunning, "用 Python 进行蒙特卡洛模拟并输出统计摘要"),
                ("tablecells", DS.Color.accent, "分析工作区文件并用 Python 处理数据"),
            ]
        } else if liveBot.agentPreset == "cordis" {
            return [
                ("wrench.and.screwdriver", DS.Color.statusThinking, "检查当前 DSH 运行时已注册的工具与 Cordis 服务"),
                ("doc.badge.gearshape", DS.Color.accent, "帮我在工作区编写一个示例 SKILL.md 并校验格式"),
            ]
        } else if liveBot.agentPreset == "redteam" {
            return [
                ("shield.lefthalf.filled", DS.Color.statusDanger, "查看当前授权红队演练台的资产与阶段进度"),
                ("list.bullet.clipboard", DS.Color.statusWarning, "汇总当前演练发现并生成待复核清单"),
            ]
        }
        return [
            ("chart.bar.doc.horizontal", DS.Color.statusThinking, "用 Python 分析数据并整理统计结果"),
            ("terminal", DS.Color.statusRunning, "用 Python 或 Alpine 终端检查工作区 files/ 文件"),
            ("sparkles", DS.Color.accent, "帮我拟一份清晰的行动计划与时间表"),
        ]
    }

    private var welcomePermissionStyle: (icon: String, tint: Color) {
        switch liveBot.permissionMode {
        case "autoReview", "auto_review", "bypass", "bypassPermissions", "dontAsk":
            return ("bolt.shield.fill", DS.Color.statusWarning)
        case "readOnly", "plan":
            return ("lock.shield.fill", DS.Color.inkSecondary)
        default:
            return ("checkmark.shield", DS.Color.accent)
        }
    }

    private var emptyWelcomeView: some View {
        let perm = welcomePermissionStyle
        let shortModel = selectedModel.split(separator: "/").last.map(String.init) ?? selectedModel
        return VStack(spacing: DS.Space.s12) {
            ZStack {
                Circle()
                    .fill(DS.Style.botAvatarColor(liveBot).opacity(0.12))
                    .frame(width: 68, height: 68)
                    .overlay(Circle().strokeBorder(DS.Style.botAvatarColor(liveBot).opacity(0.22), lineWidth: DS.Border.hairline))
                DSBotAvatar(
                    initials: liveBot.name,
                    color: DS.Style.botAvatarColor(liveBot),
                    isPrivate: liveBot.isPrivate,
                    size: 52
                )
                .dsElevation(.card)
            }

            VStack(spacing: 3) {
                Text(liveBot.name)
                    .font(typography.headingFont(level: 1))
                    .foregroundStyle(DS.Color.inkPrimary)
                Text(liveBot.roleLabel)
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkSecondary)
            }

            HStack(spacing: 6) {
                DSPresetBadge(presetId: liveBot.agentPreset, label: host.agentPresetName(liveBot.agentPreset))
                Button {
                    DSHaptics.impact(.soft)
                    activeSheet = .modelPicker
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "cpu")
                            .font(.system(size: 10, weight: .semibold))
                        Text(shortModel)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(DS.Color.inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(DS.Color.surface.opacity(0.8), in: Capsule())
                    .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换模型，当前 \(shortModel)")

                Button {
                    DSHaptics.impact(.soft)
                    activeSheet = .sessionConfig
                } label: {
                    DSStatusBadge(liveBot.permissionModeLabel, color: perm.tint, icon: perm.icon)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("权限模式：\(liveBot.permissionModeLabel)")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("快速开始")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.inkTertiary)
                    .padding(.horizontal, DS.Space.s4)

                ForEach(starterPrompts, id: \.text) { item in
                    Button {
                        guard input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        input = item.text
                        composerFocused = true
                        DSHaptics.impact(.light)
                    } label: {
                        HStack(spacing: DS.Space.s12) {
                            Image(systemName: item.icon)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(item.tint)
                                .frame(width: 26, height: 26)
                                .background(item.tint.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                            Text(item.text)
                                .font(typography.chatBodyFont)
                                .foregroundStyle(DS.Color.inkPrimary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: DS.Space.s4)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(DS.Color.inkTertiary)
                        }
                        .padding(.horizontal, DS.Space.s12)
                        .padding(.vertical, 9)
                        .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                        )
                        .dsElevation(.card)
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.98))
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private func messageRow(_ msg: ChatMessageItem, stepNumbers: [String: Int],
                            showsIdentity: Bool, showsReplyActions: Bool) -> some View {
        let isUser = msg.role == "user"
        let readerSession = activeSessionId
        let readerGeneration = composerGeneration
        let reasoningOnlyTail = !isUser
            && msg.id == sessionMessages.last?.id
            && !host.isSessionStreaming(activeSessionId)
            && msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !msg.reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let recovery = ChatMessageRecoveryPresentation(
            isAssistant: !isUser,
            isTail: msg.id == sessionMessages.last?.id,
            isStreaming: host.isSessionStreaming(activeSessionId),
            incomplete: msg.incomplete == true,
            reasoningOnly: reasoningOnlyTail,
            retried: msg.retried == true,
            recoveryInDock: host.retryRequests[activeSessionId] != nil
                || host.retryFeedbackBySession[activeSessionId] == .expired
                || host.runtimeInterruptedSessions.contains(activeSessionId)
                || host.streamErrorsBySession[activeSessionId] != nil
        )
        VStack(alignment: isUser && host.useBubbleLayout ? .trailing : .leading, spacing: DS.Space.xxs) {
            if !isUser && showsIdentity {
                ChatAssistantIdentity(name: liveBot.name, timestamp: msg.timestamp)
            }

            if !msg.reasoning.isEmpty && msg.assistantSlices() == nil {
                ChatTimelineRail(number: stepNumbers[msg.id + ":thinking"]) {
                    ChatThinkingDisclosure(content: msg.reasoning, presentationID: msg.id + ":thinking",
                                           isCurrentTurn: stepNumbers[msg.id + ":thinking"] != nil,
                                           contentCharacterCount: msg.fullReasoningCount,
                                           isHistoryExcerpt: msg.fullReasoningCount != nil,
                                           onOpenHistory: { activeSheet = .history(.message(msg)) },
                                           onOpenReader: { snapshot in
                        presentChatText(.thinking, text: snapshot.content, isComplete: snapshot.isComplete,
                                        sessionID: readerSession, generation: readerGeneration)
                    })
                }.background { readerGeometry(id: msg.id + ":thinking") }
                 .id(msg.id + ":thinking")
            }

            if isUser || !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || msg.assistantSlices() != nil {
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
                                let sessionId = activeSessionId
                                let generation = composerGeneration
                                let botId = liveBot.id
                                Task {
                                    do {
                                        guard activeSessionId == sessionId, composerGeneration == generation,
                                              !isLocked, !liveBot.isPrivate else { return }
                                        guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
                                        _ = try await rpc.request("memory.add", params: [
                                            "botId": botId, "title": String(msg.content.prefix(24)),
                                            "content": msg.content, "layer": "pinned"
                                        ])
                                        guard activeSessionId == sessionId, composerGeneration == generation,
                                              !isLocked, !liveBot.isPrivate else { return }
                                        actionStatus = "已存入常驻记忆。"
                                    } catch {
                                        guard activeSessionId == sessionId, composerGeneration == generation,
                                              !isLocked, !liveBot.isPrivate else { return }
                                        actionStatus = error.localizedDescription
                                    }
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
                .padding(.vertical, isUser ? (host.useBubbleLayout ? 8 : 2) : 0)
                .background(
                    host.useBubbleLayout && isUser ? ChatSurface.bubble : Color.clear
                )
                .clipShape(RoundedRectangle(cornerRadius: host.useBubbleLayout && isUser ? DS.Radius.lg : 0, style: .continuous))
                .overlay {
                    if host.useBubbleLayout && isUser {
                        RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                            .strokeBorder(DS.Color.accent.opacity(0.20), lineWidth: 0.7)
                    }
                }
                .frame(
                    maxWidth: (host.useBubbleLayout && isUser && !dynamicType.isAccessibilitySize)
                        ? max(240, min(520, (conversationWidth > 0 ? conversationWidth : 390) * 0.84))
                        : nil,
                    alignment: isUser && host.useBubbleLayout ? .trailing : .leading
                )
            }

            if msg.historyPreview == true && (msg.contentTruncated != false || msg.reasoning.isEmpty || isUser) {
                let reasoningOnlyPreview = msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !msg.reasoning.isEmpty
                Button {
                    activeSheet = .history(.message(msg))
                } label: {
                    Label(reasoningOnlyPreview ? "查看完整思考" : "查看完整消息",
                          systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(reasoningOnlyPreview ? DS.Color.inkSecondary : DS.Color.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(DS.Color.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                }
                .buttonStyle(.plain)
            }

            if recovery.showsIncomplete {
                HStack(spacing: DS.Space.s8) {
                    DSStatusBadge(
                        reasoningOnlyTail
                            ? "思考结束 · 未生成答复"
                            : "回复未完成",
                        color: DS.Color.statusWarning,
                        icon: "exclamationmark.circle"
                    )
                    if recovery.offersContinuation {
                        Button {
                            DSHaptics.impact(.soft)
                            fillContinuationPrompt(after: msg)
                        } label: {
                            Label(reasoningOnlyTail ? "精简续写" : "继续回复", systemImage: "text.append")
                                .dsFont(.captionSemibold)
                                .frame(minHeight: DS.Space.minTap)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            if recovery.showsRetryReceipt {
                Label("已进行文字重试", systemImage: "arrow.clockwise")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkTertiary)
                    .padding(.vertical, DS.Space.xs)
            }
            if !isUser && !liveBot.isPrivate && msg.content.contains("files/") {
                MessageWorkspaceFileCards(text: msg.content, workspace: host.workspace)
            }
            if isUser {
                UserMessageFooterBar(
                    text: msg.content,
                    timestamp: msg.timestamp,
                    canRewrite: !host.isSessionStreaming(activeSessionId)
                        && msg.sequence != nil
                        && msg.historyPreview != true
                        && !menuContext.hasDraft,
                    onRewrite: { requestHistoryChange(.editMessage(msg.id)) }
                )
            } else if showsReplyActions {
                MessageFooterActionBar(
                    text: msg.content,
                    timestamp: msg.timestamp,
                    canRegenerate: !host.isSessionStreaming(activeSessionId) && msg.id == sessionMessages.last?.id
                        && msg.incomplete != true && msg.sequence != nil,
                    onRegenerate: { requestHistoryChange(.regenerate) },
                    onSelectCopy: {
                        selectableCopyMessage = msg
                    },
                    onSaveMemory: host.smartActionCardsEnabled && !liveBot.isPrivate && msg.historyPreview != true
                        ? { saveAssistantSummaryToMemory(msg.content) } : nil,
                    onSaveFile: host.smartActionCardsEnabled && !liveBot.isPrivate && msg.historyPreview != true
                        ? { saveAssistantContentToWorkspace(msg.content) } : nil,
                    turnTelemetry: msg.id == sessionMessages.last?.id ? host.telemetryBySession[activeSessionId] : nil,
                    onOpenTelemetry: { activeSheet = .statistics }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser && host.useBubbleLayout ? .trailing : .leading)
        .padding(.horizontal, isUser ? 8 : 0)
        .padding(.vertical, 2)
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
        let readerSession = activeSessionId
        let readerGeneration = composerGeneration
        if !isUser, let slices = message.assistantSlices() {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(slices) { part in
                    if part.kind == .thinking {
                        ChatTimelineRail(number: stepNumbers[part.id]) {
                            ChatThinkingDisclosure(content: part.value, presentationID: part.id,
                                                   isCurrentTurn: stepNumbers[part.id] != nil,
                                                   contentCharacterCount: part.value == message.reasoning ? message.fullReasoningCount : nil,
                                                   isHistoryExcerpt: message.fullReasoningCount != nil,
                                                   onOpenHistory: { activeSheet = .history(.message(message)) },
                                                   onOpenReader: { snapshot in
                                presentChatText(.thinking, text: snapshot.content, isComplete: snapshot.isComplete,
                                                sessionID: readerSession, generation: readerGeneration)
                            })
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
        } else if isUser {
            // The timeline rail deliberately fills the reading width. User
            // bubbles should instead follow their content, including “继续”.
            DSMarkdownText(message.content).equatable()
        } else {
            ChatTimelineRail(number: stepNumbers[message.id]) {
                DSMarkdownText(DSChatControlText.assistantDisplay(message.content),
                               headingMessageID: message.id)
                    .equatable()
            }
        }
    }

    private func saveAssistantSummaryToMemory(_ content: String) {
        guard !isLocked, !liveBot.isPrivate else { return }
        let sessionId = activeSessionId
        let generation = composerGeneration
        let botId = liveBot.id
        Task {
            do {
                guard activeSessionId == sessionId, composerGeneration == generation,
                      !isLocked, !liveBot.isPrivate else { return }
                guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
                let summary = String(content.prefix(600))
                let title = "对话要点 · \(Date().formatted(date: .abbreviated, time: .shortened))"
                _ = try await rpc.request("memory.add", params: [
                    "botId": botId,
                    "title": title,
                    "content": summary,
                    "layer": "delta"
                ])
                guard activeSessionId == sessionId, composerGeneration == generation,
                      !isLocked, !liveBot.isPrivate else { return }
                actionStatus = "已存入 Bot 记忆"
                DSHaptics.notify(.success)
            } catch {
                guard activeSessionId == sessionId, composerGeneration == generation,
                      !isLocked, !liveBot.isPrivate else { return }
                actionStatus = error.localizedDescription
            }
        }
    }

    private func saveAssistantContentToWorkspace(_ content: String) {
        guard !isLocked, !liveBot.isPrivate else { return }
        let dir = host.workspace.appendingPathComponent("files", isDirectory: true)
        let fileName = "snippet-\(UUID().uuidString).md"
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let target = dir.appendingPathComponent(fileName, isDirectory: false)
            try content.write(to: target, atomically: true, encoding: .utf8)
            actionStatus = "已保存到工作区：files/\(fileName)"
            DSHaptics.notify(.success)
        } catch {
            actionStatus = "保存到工作区失败：\(error.localizedDescription)"
            DSHaptics.notify(.error)
        }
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
                if let metrics = host.telemetryBySession[activeSessionId],
                   let input = metrics.latestRequestInputTokens {
                    Section("最近一次模型请求") {
                        LabeledContent("上下文输入", value: "\(input) tokens")
                        if let limit = metrics.latestContextLimit, let ratio = metrics.contextFraction {
                            LabeledContent("上下文容量", value: "\(limit) · 已用 \(ratio.formatted(.percent.precision(.fractionLength(0))))")
                            if ratio >= 0.9 {
                                Button("压缩上下文") { activeSheet = nil; dispatchSessionAction(.compact) }
                                    .disabled(host.isSessionStreaming(activeSessionId) || sessionMessages.isEmpty)
                            }
                        }
                        if let model = metrics.latestRequestModel { LabeledContent("请求模型", value: model) }
                        Text("这是服务商回执中的最近一次输入量。模型未提供上下文上限时，不估算占用百分比。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("话题累计用量") {
                    if let metrics = host.telemetryBySession[activeSessionId], metrics.totalTokens > 0 {
                        LabeledContent("未缓存输入", value: "\(metrics.uncachedInputTokens) tokens")
                        LabeledContent("缓存读取", value: "\(metrics.cacheReadTokens) tokens")
                        if metrics.cacheReadTokens > 0 || metrics.inputTokens > 0 {
                            LabeledContent("缓存命中", value: "\(metrics.cacheHitPercent)%")
                        }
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
                Section {
                    Button("压缩当前话题") {
                        activeSheet = nil
                        dispatchSessionAction(.compact)
                    }
                    .disabled(ChatSessionMenu.entry(.compact, in: menuContext)?.enabled != true)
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
}
