import Combine
import Foundation
import UniformTypeIdentifiers
#if canImport(PDFKit)
import PDFKit
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UIKit)
import UIKit
#endif

@MainActor
public final class LocalAgentHost: ObservableObject {
    public static let shared = LocalAgentHost()

    private static let defaultBots: [BotProfile] = [
        BotProfile(id: "main", name: "Chief", roleLabel: "Main Bot · 团队总管", model: ModelProvider.thinkingModel, isMain: true, section: "核心团队"),
        BotProfile(id: "coder", name: "Architect", roleLabel: "架构与代码审查", model: ModelProvider.thinkingModel, section: "核心团队"),
        BotProfile(id: "team_group", name: "核心研发群", roleLabel: "群聊 · 目标与待办", model: ModelProvider.defaultModel, isGroup: true, section: "协作群聊"),
        BotProfile(id: "private_vault", name: "私密助理", roleLabel: "私密会话 · 设备解锁", model: ModelProvider.defaultModel, isPrivate: true, section: "私密空间")
    ]

    @Published public private(set) var runtimeGeneration = UUID()
    @Published public private(set) var state: LocalAgentState = .idle
    @Published public private(set) var runtimeRecovering = false
    @Published public private(set) var runtimeInterruptedSessions: Set<String> = []
    private var taskCheckpoints: [String: TaskCheckpoint] = [:]

    func interruptedTask(for session: String) -> TaskCheckpoint? {
        guard runtimeInterruptedSessions.contains(session) else { return nil }
        if let task = taskCheckpoints[session], task.anchored { return task }
        // Legacy draft or a crash before the client received chat.userCommitted.
        guard let last = messagesBySession[session]?.last(where: { $0.role == "user" }),
              let sequence = last.sequence, !last.id.isEmpty else { return nil }
        if let pending = taskCheckpoints[session] {
            guard !pending.goal.isEmpty, last.content.hasPrefix(pending.goal) else { return nil }
        } else {
            guard let preview = recoveryPreviews[session], let turn = preview.checkpointTurn,
                  last.checkpointTurn == turn else { return nil }
        }
        return TaskCheckpoint(goal: String(last.content.prefix(4096)), sequence: sequence, messageID: last.id,
                              latestID: last.id, cause: taskCheckpoints[session]?.cause ?? .restart)
    }

    private var recoveryPreviews: [String: ChatMessageItem] = [:]
    private var recoveryFiles: [String: Set<URL>] = [:]
    public var canSendChat: Bool { state == .ready && !runtimeRecovering }
    @Published public private(set) var workspaceError: String?
    @Published public private(set) var models: [String] = []
    @Published public var webSearchEnabled = UserDefaults.standard.bool(forKey: "dsbot.webSearchEnabled") {
        didSet { UserDefaults.standard.set(webSearchEnabled, forKey: "dsbot.webSearchEnabled") }
    }
    @Published public var subagentEnabled = UserDefaults.standard.bool(forKey: "dsbot.subagentEnabled") {
        didSet { UserDefaults.standard.set(subagentEnabled, forKey: "dsbot.subagentEnabled") }
    }
    @Published public var customTools = AppSettings.bool(.customTools, default: true) {
        didSet { UserDefaults.standard.set(customTools, forKey: "dsbot.customTools") }
    }
    @Published public var autoReviewEnabled = UserDefaults.standard.bool(forKey: "dsbot.exp.autoReviewEnabled") {
        didSet { UserDefaults.standard.set(autoReviewEnabled, forKey: "dsbot.exp.autoReviewEnabled") }
    }
    @Published public var sessionDiagnosticsEnabled = UserDefaults.standard.bool(forKey: "dsbot.exp.sessionDiagnosticsEnabled") {
        didSet { UserDefaults.standard.set(sessionDiagnosticsEnabled, forKey: "dsbot.exp.sessionDiagnosticsEnabled") }
    }
    @Published public var collapseThinkingByDefault = UserDefaults.standard.bool(forKey: "dsbot.exp.collapseThinkingByDefault") {
        didSet { UserDefaults.standard.set(collapseThinkingByDefault, forKey: "dsbot.exp.collapseThinkingByDefault") }
    }
    @Published public var foldStreamingProcessSteps = UserDefaults.standard.bool(forKey: "dsbot.exp.foldStreamingProcessSteps") {
        didSet { UserDefaults.standard.set(foldStreamingProcessSteps, forKey: "dsbot.exp.foldStreamingProcessSteps") }
    }
    @Published public var redteamModeEnabled = UserDefaults.standard.bool(forKey: "dsbot.redteamModeEnabled") {
        didSet { UserDefaults.standard.set(redteamModeEnabled, forKey: "dsbot.redteamModeEnabled") }
    }
    @Published public var redteamWebReadEnabled = UserDefaults.standard.bool(forKey: "dsbot.redteamWebReadEnabled") {
        didSet { UserDefaults.standard.set(redteamWebReadEnabled, forKey: "dsbot.redteamWebReadEnabled") }
    }
    @Published public var redteamWebWriteEnabled = UserDefaults.standard.bool(forKey: "dsbot.redteamWebWriteEnabled") {
        didSet { UserDefaults.standard.set(redteamWebWriteEnabled, forKey: "dsbot.redteamWebWriteEnabled") }
    }
    @Published public var redteamWebSensitiveEnabled = UserDefaults.standard.bool(forKey: "dsbot.redteamWebSensitiveEnabled") {
        didSet { UserDefaults.standard.set(redteamWebSensitiveEnabled, forKey: "dsbot.redteamWebSensitiveEnabled") }
    }
    @Published public var smartActionCardsEnabled: Bool = {
        UserDefaults.standard.object(forKey: "dsbot.exp.smartActionCardsEnabled") as? Bool ?? true
    }() {
        didSet { UserDefaults.standard.set(smartActionCardsEnabled, forKey: "dsbot.exp.smartActionCardsEnabled") }
    }
    @Published public var subagentMaxDepth: Int = {
        UserDefaults.standard.object(forKey: "dsbot.cfg.subagentMaxDepth") as? Int ?? 2
    }() {
        didSet { UserDefaults.standard.set(subagentMaxDepth, forKey: "dsbot.cfg.subagentMaxDepth") }
    }
    @Published public var subagentMaxActive: Int = {
        UserDefaults.standard.object(forKey: "dsbot.cfg.subagentMaxActive") as? Int ?? 3
    }() {
        didSet { UserDefaults.standard.set(subagentMaxActive, forKey: "dsbot.cfg.subagentMaxActive") }
    }
    @Published public var subagentModelSelection = UserDefaults.standard.bool(forKey: "dsbot.cfg.subagentModelSelection") {
        didSet { UserDefaults.standard.set(subagentModelSelection, forKey: "dsbot.cfg.subagentModelSelection") }
    }
    @Published public var webSearchCount: Int = {
        UserDefaults.standard.object(forKey: "dsbot.cfg.webSearchCount") as? Int ?? 5
    }() {
        didSet { UserDefaults.standard.set(webSearchCount, forKey: "dsbot.cfg.webSearchCount") }
    }
    @Published public var webSearchSendOriginalQuestion = UserDefaults.standard.bool(forKey: "dsbot.cfg.webSearchSendOriginalQuestion") {
        didSet { UserDefaults.standard.set(webSearchSendOriginalQuestion, forKey: "dsbot.cfg.webSearchSendOriginalQuestion") }
    }
    private var effectiveWebSearchSendOriginalQuestion = false
    @Published public private(set) var redteamStatus = RedteamPluginStatus()
    @Published public private(set) var autoReviewLog: [String] = []

    public let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    public let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    @Published public var bots: [BotProfile] = []
    /// F2: In-memory per-session queued submissions (private sessions never written to disk).
    @Published public var queuedSubmissionsBySession: [String: [QueueRow]] = [:]
    @Published private var queueDispatch = QueueDispatchLedger()
    private var deferredQueueAdvances: [String: UUID] = [:]
    @Published private var unconfirmedQueuedSubmissionIDs: Set<String> = []
    @Published public private(set) var messagesBySession: [String: [ChatMessageItem]] = [:]
    @Published public private(set) var webStandaloneSessions: [WebSessionSummary] = []
    @Published private var persistedSessionIDs: Set<String> = []
    @Published private var historyCursors: [String: Int] = [:]
    private var persistedSessionActivityByID: [String: Date] = [:]
    private var persistedSessionPreviewByID: [String: String] = [:]
    private var refreshingSessionSummaries = false
    private var loadedHistoryIDs: Set<String> = []
    @Published public private(set) var loadingHistoryIDs: Set<String> = []
    private var historyLoads: [String: Task<Void, Error>] = [:]
    private var historyEpochs: [String: UUID] = [:]
    private var chatRepairTasks: [String: Task<Void, Never>] = [:]
    private var chatRepairTokens: [String: UUID] = [:]
    private var pendingChatRepairRanges: [String: Range<Int>] = [:]
    @Published private(set) var deferredChatHistoryRepair: [String: Range<Int>] = [:]
    private var legacyMessagesBySession: [String: [ChatMessageItem]] = [:]
    @Published public private(set) var streamingSessionId: String?
    @Published public private(set) var activeStreamingSessionIds: [String] = []
    @Published private(set) var chronologicalStreamingSessions: Set<String> = []
    @Published public var visibleChatSessionId: String?
    public let liveStream = StreamingTurnState()
    public var streamingReasoning: String { liveStream.reasoning }
    public var streamingContent: String { liveStream.content }
    @Published public private(set) var isStreaming: Bool = false
    @Published public private(set) var streamFirstTokenMs: Int?
    @Published public private(set) var retryRequests: [String: String] = [:]
    @Published public private(set) var retryErrorReasons: [String: String] = [:]
    @Published public private(set) var unconfirmedSubmissionSessions: Set<String> = []
    @Published public private(set) var submittingRetryIDs: Set<String> = []
    @Published public private(set) var approvalReceiptErrors: Set<String> = []
    @Published private(set) var questionReceiptErrors: Set<String> = []
    enum StepRetryFeedback: Equatable { case accepted, expired, unconfirmed }
    @Published private(set) var retryFeedbackBySession: [String: StepRetryFeedback] = [:]
    @Published private(set) var streamErrorsBySession: [String: String] = [:]

    private func setStreamError(_ message: String?, for sessionId: String) {
        streamErrorsBySession[sessionId] = message
    }
    @Published public private(set) var lastCancelledSessionId: String?
    @Published public private(set) var pendingApprovals: [PendingApproval] = []
    @Published public private(set) var pendingDSHQuestions: [PendingDSHQuestion] = []
    @Published public private(set) var dshToolActivities: [DSHToolActivity] = []

    @MainActor
    private final class ActiveTurnContext {
        let sessionId: String
        let turnId: String
        let effectiveApiBaseURL: String
        let streamState: StreamingTurnState
        var pendingReasoningBuffer = ""
        var pendingContentBuffer = ""
        var flushScheduled = false
        var streamFlushEpoch: UInt64 = 0
        var startedAt = Date()
        var firstStreamTokenAt: Date?
        var firstVisibleTextUptime: TimeInterval?
        var lastStreamFlushUptime: TimeInterval = -.infinity
        var lastStreamRateSampleUptime: TimeInterval = -.infinity
        var streamRateWindowSamples: [(uptime: TimeInterval, bytes: Int)] = []
        var lastStreamDeltaUptime: TimeInterval?
        var activeGenerationDuration: TimeInterval = 0
        var lastActivityAt = Date()
        var firstTokenMs: Int?
        var lastDraftSavedUptime: TimeInterval = -.infinity
        var lastDraftSavedByteCount: Int = 0
        var requestedModel: String?
        var routedModel: String?
        var taskCheckpoint: TaskCheckpoint?
        var restoringTask = false
        var checkpointTurn: Int?
        var pendingTitle: (botID: String, threadID: String, text: String, revision: UUID?)?
        var dispatchStarted = false
        var interruptionRequested = false
        var sentCancellation = false
        var latestPresentationSequence = -1
        var promotionCappedAfterSequence: Int? = nil
        var wire = ChatStreamLedger()
        var durability = ChatDurabilityCursor()
        var recoveryContent = ChatRecoveryTail(capacity: 128 * 1024)
        var recoveryReasoning = ChatRecoveryTail(capacity: 64 * 1024)
        var committedContentBytes = 0
        var committedReasoningBytes = 0
        var steeringRequestInFlight = false
        var unconfirmedSteerIDs: [String: String] = [:]
        var stallWatchdogTask: Task<Void, Never>?
        var groupLeaseWatchdogTask: Task<Void, Never>?

        init(sessionId: String, turnId: String, effectiveApiBaseURL: String, steerNote: String?) {
            self.sessionId = sessionId
            self.turnId = turnId
            self.effectiveApiBaseURL = effectiveApiBaseURL
            self.streamState = StreamingTurnState()
            self.streamState.begin(sessionId: sessionId, turnId: turnId, steerNote: steerNote)
        }
    }

    private static let maxConcurrentNativeTurns = 2
    private var activeTurnsBySession: [String: ActiveTurnContext] = [:]
    private var backgroundGraceTask: Task<Void, Never>?
    private var runtimeSuspended = false

    public func isSessionStreaming(_ sessionId: String) -> Bool {
        activeTurnsBySession[sessionId] != nil
    }

    public func promotionCappedAfterSequence(for sessionId: String) -> Int? {
        activeTurnsBySession[sessionId]?.promotionCappedAfterSequence
    }

    public func isBotStreaming(_ botId: String) -> Bool {
        activeTurnsBySession.keys.contains { resolveAddress($0)?.botID == botId }
    }

    func turnModel(for sessionId: String) -> (requested: String?, routed: String?) {
        let turn = activeTurnsBySession[sessionId]
        return (turn?.requestedModel, turn?.routedModel)
    }

    public func liveStream(for sessionId: String) -> StreamingTurnState {
        activeTurnsBySession[sessionId]?.streamState ?? liveStream
    }

    private func syncActiveStreamMirrors() {
        let ordered = activeTurnsBySession.values
            .sorted { $0.startedAt < $1.startedAt }
            .map(\.sessionId)
        activeStreamingSessionIds = ordered
        isStreaming = !ordered.isEmpty
        if let visible = visibleChatSessionId, let ctx = activeTurnsBySession[visible] {
            streamingSessionId = ctx.sessionId
            activeTurnId = ctx.turnId
        } else if let firstId = ordered.first, let ctx = activeTurnsBySession[firstId] {
            streamingSessionId = ctx.sessionId
            activeTurnId = ctx.turnId
        } else {
            streamingSessionId = nil
            activeTurnId = nil
        }
    }
    @Published public private(set) var dshApprovalAudits: [DSHApprovalAudit] = []
    @Published public private(set) var telemetryBySession: [String: SessionLiveTelemetry] = [:]
    @Published public var unifiedNavigationV2: Bool = AppSettings.bool(.unifiedNavigationV2, default: true) {
        didSet { AppSettings.set(unifiedNavigationV2, for: .unifiedNavigationV2) }
    }
    @Published public private(set) var inFlightRequestIDs: Set<String> = []
    private var resolvedRequestIDs: Set<String> = []

    /// Resolves and validates a session address against known bots (P0-01).
    /// Returns nil for malformed IDs or unknown botIDs so writes never fall back to main.
    public func resolveAddress(_ rawSessionId: String) -> SessionAddress? {
        SessionAddress.resolve(rawSessionId, knownBotIDs: Set(bots.map(\.id)))
    }

    public func bot(for address: SessionAddress) -> BotProfile? {
        bots.first(where: { $0.id == address.botID })
    }

    /// Unified pending-action projection shared by Inbox, Chat cards, and status banners (P0-03).
    public var unifiedPendingInbox: [PendingInboxItem] {
        var items: [PendingInboxItem] = []
        for approval in pendingApprovals {
            guard let addr = resolveAddress(approval.sessionId) else { continue }
            items.append(PendingInboxItem(
                id: approval.id,
                kind: .approval,
                address: addr,
                title: "等待审批 · \(approval.tool)",
                detail: approval.summary,
                toolName: approval.tool
            ))
        }
        for question in pendingDSHQuestions {
            guard let addr = resolveAddress(question.sessionId) else { continue }
            items.append(PendingInboxItem(
                id: question.id,
                kind: .question,
                address: addr,
                title: "\(question.questions.count) 项提问",
                detail: question.questions.first?.question ?? "智能体正在等待你的补充确认",
                toolName: nil
            ))
        }
        return items
    }
    @Published public private(set) var dshAgentPresets: [DSHAgentPresetOption] = [
        DSHAgentPresetOption(id: "standard", name: "标准模式", description: "DSH 标准编码工具集。", broken: nil),
        DSHAgentPresetOption(id: "cordis", name: "创造模式", description: "面向 DSH / Cordis 扩展的工具集。", broken: nil),
        DSHAgentPresetOption(id: "ptc-python", name: "PTC 开发模式", description: "使用本机 Python/NumPy 编排 DSH 工具。", broken: nil),
        DSHAgentPresetOption(id: "minimal", name: "轻量模式", description: "只读文件与轻量对话。", broken: nil),
    ]
    @Published public private(set) var defaultAgentPreset = "standard"
    @Published public private(set) var pluginSources: [DSHPluginSource] = []
    @Published public private(set) var pluginCatalog: [DSHPluginCatalogItem] = []
    @Published public private(set) var installedPlugins: [DSHInstalledPlugin] = []
    @Published public private(set) var builtinPlugins: [DSHBuiltinPluginItem] = []
    @Published public private(set) var thirdPartyPluginTools: [RuntimePluginTool] = []
    @Published public private(set) var pluginSourceName: String?
    @Published public private(set) var pluginStatus: String?
    @Published public private(set) var pluginInstallStage: String = ""
    @Published public private(set) var startupWaitingPlugins: [String] = []
    public struct ProvisionerPackage: Identifiable, Equatable, Sendable {
        public let name: String
        public let version: String
        public let description: String
        public let category: String
        public let riskTier: String
        public let estimatedDiskMB: Double
        public let installable: Bool
        public let sha256Pinned: Bool
        public let signerPinned: Bool
        public var id: String { name }
    }

    public struct ProvisionerReadiness: Equatable, Sendable {
        public let ready: Bool
        public let apkCatalogLoaded: Bool
        public let installEnabled: Bool
        public let pluginManagerReady: Bool
        public let packageCount: Int
        public let reason: String?
        public let alpineRelease: String?
        public let architecture: String?
        public let packages: [ProvisionerPackage]
        public let sessionId: String?
        public let provisionedPackageNames: Set<String>
    }

    public struct PendingProvisionApproval: Identifiable, Equatable, Sendable {
        public let id: String
        public let sessionId: String
        public let name: String
        public let version: String
        public let riskTier: String
        public let summary: String
        public let digest: String?
        public let signer: String?
    }

    @Published public private(set) var isLoadingPlugins = false
    @Published public private(set) var pluginCatalogTotal = 0
    @Published public private(set) var provisionerReadiness: ProvisionerReadiness?
    @Published public private(set) var pendingProvisionApproval: PendingProvisionApproval?
    private var provisionApprovalContinuations: [String: CheckedContinuation<Bool, Never>] = [:]
    public lazy var apkOverlayManager: ApkOverlayManager = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return ApkOverlayManager(appSupportURL: base)
    }()
    public lazy var offlinePackStore: OfflinePackStore = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return OfflinePackStore(appSupportURL: base)
    }()

    public func recommendedCapabilities(
        prompt: String,
        sessionMode: String = "standard",
        workspaceExtensions: [String] = []
    ) -> [CapabilityRecommendationChip] {
        let installed = Set(installedPlugins.map(\.name))
        return CapabilityRecommender.recommendTopThree(
            prompt: prompt,
            sessionMode: sessionMode,
            workspaceFileExtensions: workspaceExtensions,
            installedToolNames: installed
        )
    }

    public func searchSessionTools(sessionId: String, query: String) async -> [String] {
        guard let rpcChannel = channel else { return [] }
        guard let res = try? await rpcChannel.request(
            "session.tools.search",
            params: ["sessionId": sessionId, "query": query],
            timeoutSeconds: 8
        ) else { return [] }
        var names: [String] = []
        if let refs = res["toolReferences"] as? [[String: Any]] {
            names.append(contentsOf: refs.compactMap { $0["tool_name"] as? String })
        }
        if let recs = res["intentRecommendations"] as? [[String: Any]] {
            names.append(contentsOf: recs.compactMap { $0["name"] as? String })
        }
        return Array(NSOrderedSet(array: names)) as? [String] ?? names
    }

    public func refreshProvisionerReadiness(sessionId: String? = nil) async {
        guard state == .ready, let rpcChannel = channel else {
            provisionerReadiness = ProvisionerReadiness(
                ready: false,
                apkCatalogLoaded: false,
                installEnabled: false,
                pluginManagerReady: false,
                packageCount: 0,
                reason: "引擎尚未就绪",
                alpineRelease: nil,
                architecture: nil,
                packages: [],
                sessionId: sessionId,
                provisionedPackageNames: []
            )
            return
        }
        do {
            let target = sessionId ?? "main"
            let res = try await rpcChannel.request(
                "session.tools.provisionStatus",
                params: ["sessionId": target],
                timeoutSeconds: 8
            )
            let packages = (res["packages"] as? [[String: Any]] ?? []).compactMap { row -> ProvisionerPackage? in
                guard let name = row["name"] as? String, !name.isEmpty else { return nil }
                return ProvisionerPackage(
                    name: name,
                    version: row["version"] as? String ?? "",
                    description: row["description"] as? String ?? "",
                    category: row["category"] as? String ?? "",
                    riskTier: row["riskTier"] as? String ?? "L2",
                    estimatedDiskMB: row["estimatedDiskMB"] as? Double
                        ?? (row["estimatedDiskMB"] as? Int).map { Double($0) } ?? 0,
                    installable: row["installable"] as? Bool ?? false,
                    sha256Pinned: row["sha256Pinned"] as? Bool ?? false,
                    signerPinned: row["signerPinned"] as? Bool ?? false
                )
            }
            let provisioned = (res["provisionedPackages"] as? [[String: Any]] ?? [])
                .compactMap { $0["name"] as? String }
            provisionerReadiness = ProvisionerReadiness(
                ready: res["ready"] as? Bool ?? false,
                apkCatalogLoaded: res["apkCatalogLoaded"] as? Bool ?? false,
                installEnabled: res["installEnabled"] as? Bool ?? false,
                pluginManagerReady: res["pluginManagerReady"] as? Bool ?? false,
                packageCount: res["packageCount"] as? Int ?? 0,
                reason: res["reason"] as? String,
                alpineRelease: res["alpineRelease"] as? String,
                architecture: res["architecture"] as? String,
                packages: packages,
                sessionId: res["sessionId"] as? String,
                provisionedPackageNames: Set(provisioned)
            )
        } catch {
            provisionerReadiness = ProvisionerReadiness(
                ready: false,
                apkCatalogLoaded: false,
                installEnabled: false,
                pluginManagerReady: false,
                packageCount: 0,
                reason: "无法读取运行时 APK 目录状态",
                alpineRelease: nil,
                architecture: nil,
                packages: [],
                sessionId: sessionId ?? "main",
                provisionedPackageNames: []
            )
        }
    }

    public func resolveProvisionApproval(id: String, approved: Bool) {
        if pendingProvisionApproval?.id == id {
            pendingProvisionApproval = nil
        }
        if let continuation = provisionApprovalContinuations.removeValue(forKey: id) {
            continuation.resume(returning: approved)
        }
    }

    public func provisionSessionTool(sessionId: String, name: String) async -> String {
        await provisionSessionToolReceipt(sessionId: sessionId, name: name).message
    }

    public struct SessionToolOperationReceipt: Equatable, Sendable {
        public let succeeded: Bool
        public let message: String
    }

    public func provisionSessionToolReceipt(sessionId: String, name: String) async -> SessionToolOperationReceipt {
        guard let rpcChannel = channel else { return .init(succeeded: false, message: "运行时尚未就绪") }
        do {
            let res = try await rpcChannel.request(
                "session.tools.provision",
                params: ["sessionId": sessionId, "name": name],
                timeoutSeconds: 90
            )
            guard res["sessionId"] as? String == sessionId,
                  res["name"] as? String == name else {
                return .init(succeeded: false, message: "装配回执与当前话题或包名不匹配")
            }
            let status = res["status"] as? String ?? "unknown"
            if status == "mounted" {
                return .init(succeeded: true, message: "已为当前话题准备 \(name)")
            }
            if status == "denied" {
                return .init(succeeded: false, message: "已取消：用户拒绝了高风险 L2 装配审批（\(name)）")
            }
            return .init(succeeded: false, message: res["reason"] as? String ?? "装配未完成：\(status)")
        } catch {
            return .init(succeeded: false, message: formatProvisionError(error, name: name))
        }
    }

    private func formatProvisionError(_ error: Error, name: String) -> String {
        let raw = error.localizedDescription
        let cleaned = raw.replacingOccurrences(of: #"^IPC error \(-?\d+\):\s*"#, with: "", options: .regularExpression)
        let lower = cleaned.lowercased()
        if lower.contains("plugin manager unavailable") {
            return "挂载失败：插件管理器未挂载，无法为 \(name) 执行插件安装。"
        }
        if lower.contains("v4 services are not wired") {
            return "挂载失败：v4 装配服务尚未就绪，请等待引擎完成启动。"
        }
        if lower.contains("apk catalog") || lower.contains("installenabled") {
            return "挂载失败：Alpine APK 目录未加载或已禁用安装。"
        }
        if lower.contains("digestmismatch") || lower.contains("sha-256") {
            return "挂载失败：\(name) 的 APK SHA-256 校验未通过，已拦截装载。"
        }
        if lower.contains("request timeout") || lower.contains("timed out") {
            return "挂载失败：安装超时（网络较慢或安装时间过长），请重试。"
        }
        if lower.contains("user denied") {
            return "已取消：用户拒绝了高风险 L2 装配审批（\(name)）。"
        }
        return "挂载失败：\(cleaned)"
    }

    public func distillSkills() async throws -> (candidates: [DistilledSkillCandidate], skipped: Int) {
        guard let rpcChannel = channel else { throw IPCFrameError.channelClosed }
        let res = try await rpcChannel.request("session.skills.distill", params: [:], timeoutSeconds: 60)
        guard let rows = res["skills"] as? [[String: Any]] else { throw IPCFrameError.invalidJSON }
        let candidates = rows.compactMap { row -> DistilledSkillCandidate? in
            guard let id = row["skillId"] as? String,
                  let signature = row["signature"] as? String,
                  let occurrences = row["occurrences"] as? Int,
                  let sessions = row["sourceSessionCount"] as? Int else { return nil }
            return DistilledSkillCandidate(id: id, signature: signature, occurrences: occurrences, sourceSessionCount: sessions)
        }
        return (candidates, res["skipped"] as? Int ?? 0)
    }

    public func saveDistilledSkill(_ candidate: DistilledSkillCandidate) async throws -> String {
        guard let rpcChannel = channel else { throw IPCFrameError.channelClosed }
        let res = try await rpcChannel.request("session.skills.save", params: ["skillId": candidate.id], timeoutSeconds: 60)
        guard res["saved"] as? Bool == true, let path = res["path"] as? String else {
            throw IPCFrameError.invalidJSON
        }
        return path
    }

    /// Shared loopback Web/Plugin authentication session owned by `LocalAgentHost`.
    /// Consolidates `DSHWebUIView`, `DSBotTeamStore`, `ImageGenStore`, and `AgentBrowserController`
    /// onto one coalesced session broker, handles early-boot `A:0` (`webserver/entry-url` listener
    /// attachment timing) with bounded retries, and never caches `nil`-cookie or HTTP 401 failures.
    public struct LoopbackWebSession: Sendable {
        public let port: Int
        public let origin: URL
        public let entryURL: URL
        public let cookies: [HTTPCookie]
        public let cookieHeader: String?
        public let authenticated: Bool
        public let exchangeStatusCode: Int
        public let runtimeGeneration: UUID
        public let authReason: String
    }

    @Published public private(set) var lastLoopbackExchangeStatus: Int = 0
    private var cachedLoopbackSession: LoopbackWebSession?
    private var inFlightLoopbackSessionTask: Task<LoopbackWebSession, Error>?
    private var inFlightLoopbackSessionID: UUID?

    public func invalidateLoopbackWebSession() {
        cachedLoopbackSession = nil
        inFlightLoopbackSessionTask?.cancel()
        inFlightLoopbackSessionTask = nil
        inFlightLoopbackSessionID = nil
    }

    public static func normalizedLoopbackCookies(_ cookies: [HTTPCookie]) -> [HTTPCookie] {
        cookies.compactMap { cookie in
            var props = cookie.properties ?? [:]
            props[.domain] = "127.0.0.1"
            props[.path] = "/"
            props.removeValue(forKey: .secure)
            props.removeValue(forKey: .port)
            return HTTPCookie(properties: props) ?? cookie
        }
    }

    private static func performLoopbackTokenExchange(from authURL: URL, cleanBaseURL: URL) async -> (url: URL, cookies: [HTTPCookie], statusCode: Int) {
        final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
            func urlSession(
                _ session: URLSession,
                task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse,
                newRequest request: URLRequest,
                completionHandler: @escaping (URLRequest?) -> Void
            ) {
                completionHandler(nil)
            }
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 8
        let delegate = NoRedirectDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            var req = URLRequest(url: authURL)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            let (_, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return (cleanBaseURL, [], 0)
            }
            guard (200...399).contains(http.statusCode) else {
                return (cleanBaseURL, [], http.statusCode)
            }
            var stringHeaders: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String {
                    stringHeaders[ks] = vs
                }
            }
            let rawCookies = HTTPCookie.cookies(withResponseHeaderFields: stringHeaders, for: cleanBaseURL)
            let cookies = normalizedLoopbackCookies(rawCookies)
            return (cleanBaseURL, cookies, http.statusCode)
        } catch {
            let rawCode = (error as? URLError)?.errorCode ?? (error as NSError).code
            return (cleanBaseURL, [], rawCode < 0 ? rawCode : -1)
        }
    }

    /// Resolves and caches a single loopback Web/Plugin session cookie per `runtimeGeneration`.
    /// Concurrent callers coalesce onto one in-flight exchange, waiting briefly if early-boot `web.ui.info`
    /// reports `authenticated == false` (`A:0`) before the auth-token listener attaches.
    public func resolveLoopbackWebSession(forceRefresh: Bool = false) async throws -> LoopbackWebSession {
        let gen = runtimeGeneration
        if !forceRefresh,
           let cached = cachedLoopbackSession,
           cached.runtimeGeneration == gen,
           !cached.cookies.isEmpty {
            return cached
        }
        if forceRefresh {
            cachedLoopbackSession = nil
            inFlightLoopbackSessionTask?.cancel()
            inFlightLoopbackSessionTask = nil
            inFlightLoopbackSessionID = nil
        }
        if let existing = inFlightLoopbackSessionTask {
            return try await existing.value
        }

        let taskID = UUID()
        inFlightLoopbackSessionID = taskID
        let task = Task<LoopbackWebSession, Error> { @MainActor [weak self] in
            guard let self else { throw IPCFrameError.channelClosed }
            defer {
                if self.inFlightLoopbackSessionID == taskID {
                    self.inFlightLoopbackSessionTask = nil
                    self.inFlightLoopbackSessionID = nil
                }
            }
            guard self.rpc() != nil else {
                throw IPCFrameError.remoteError(code: -32000, message: "DSH 运行时尚未就绪，请稍候重试。")
            }

            var resolvedInfo: [String: Any] = [:]
            var parsedEntryURL: URL?
            var resolvedPort = 0
            var isAuthenticated = false
            var loopbackAlive = true
            var didAutoRestartDeadWebPort = false

            while true {
                guard let activeRPC = self.rpc() else {
                    throw IPCFrameError.remoteError(code: -32000, message: "DSH 运行时尚未就绪，请稍候重试。")
                }
                resolvedInfo = [:]
                parsedEntryURL = nil
                resolvedPort = 0
                isAuthenticated = false
                loopbackAlive = true

                // Retry briefly if `web.ui.info` reports A:0 during early boot before `dsh-host-authentication-token`
                // attaches its `webserver/entry-url` Cordis listener (up to 5 attempts x 300ms = 1.5s).
                for attempt in 0..<5 {
                    let info = try await activeRPC.request("web.ui.info", timeoutSeconds: 15)
                    resolvedInfo = info
                    if info["listening"] as? Bool == false {
                        loopbackAlive = false
                        break
                    }
                    if info["loopbackConnectOk"] as? Bool == false {
                        loopbackAlive = false
                        break
                    }
                    if info["ready"] as? Bool == true,
                       let raw = info["url"] as? String,
                       let parsed = URL(string: raw),
                       let port = info["port"] as? Int, port > 0,
                       parsed.scheme == "http", parsed.port == port,
                       parsed.host == "127.0.0.1" {
                        parsedEntryURL = parsed
                        resolvedPort = port
                        isAuthenticated = (info["authenticated"] as? Bool) ?? (parsed.query?.contains("token=") == true)
                        if isAuthenticated { break }
                    }
                    if attempt < 4 {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                    }
                }

                if !loopbackAlive && !didAutoRestartDeadWebPort && !self.isStreaming {
                    didAutoRestartDeadWebPort = true
                    self.cachedLoopbackSession = nil
                    _ = await self.restartRuntime()
                    if self.runtimeReady {
                        continue
                    }
                }

                if resolvedInfo["listening"] as? Bool == false {
                    let closedPort = resolvedInfo["port"] as? Int ?? 0
                    throw IPCFrameError.remoteError(code: -32000, message: "本机 Web 服务监听已关闭（端口 \(closedPort)），请在设置页重启 DSH 引擎。")
                }

                guard let entryURL = parsedEntryURL, resolvedPort > 0 else {
                    throw IPCFrameError.remoteError(code: -32000, message: "DSH Web 工作台未启动（当前可能处于恢复模式）。")
                }

                let cleanBaseURL = (resolvedInfo["baseUrl"] as? String).flatMap(URL.init(string:))
                    ?? URL(string: "http://127.0.0.1:\(resolvedPort)/")
                    ?? entryURL

                if !isAuthenticated {
                    let reason = (resolvedInfo["reason"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "token-not-issued"
                    var probeStatus = 0
                    if resolvedInfo["listening"] as? Bool == true {
                        let directProbe = await Self.performLoopbackTokenExchange(from: cleanBaseURL, cleanBaseURL: cleanBaseURL)
                        probeStatus = directProbe.statusCode
                    }
                    self.lastLoopbackExchangeStatus = probeStatus
                    return LoopbackWebSession(
                        port: resolvedPort,
                        origin: cleanBaseURL,
                        entryURL: entryURL,
                        cookies: [],
                        cookieHeader: nil,
                        authenticated: false,
                        exchangeStatusCode: probeStatus,
                        runtimeGeneration: self.runtimeGeneration,
                        authReason: reason
                    )
                }

                let exchanged = await Self.performLoopbackTokenExchange(from: entryURL, cleanBaseURL: cleanBaseURL)
                if exchanged.statusCode == NSURLErrorCannotConnectToHost && !didAutoRestartDeadWebPort && !self.isStreaming {
                    didAutoRestartDeadWebPort = true
                    self.cachedLoopbackSession = nil
                    _ = await self.restartRuntime()
                    if self.runtimeReady {
                        continue
                    }
                }
                self.lastLoopbackExchangeStatus = exchanged.statusCode
                let cookieHeader: String? = exchanged.cookies.isEmpty
                    ? nil
                    : exchanged.cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")

                let activeGen = self.runtimeGeneration
                let result = LoopbackWebSession(
                    port: resolvedPort,
                    origin: cleanBaseURL,
                    entryURL: entryURL,
                    cookies: exchanged.cookies,
                    cookieHeader: cookieHeader,
                    authenticated: isAuthenticated,
                    exchangeStatusCode: exchanged.statusCode,
                    runtimeGeneration: activeGen,
                    authReason: ""
                )
                // Cache ONLY verified sessions (never cache 401 or empty-cookie failures).
                if (!result.cookies.isEmpty || result.exchangeStatusCode == 200), self.runtimeGeneration == activeGen {
                    self.cachedLoopbackSession = result
                }
                return result
            }
        }
        inFlightLoopbackSessionTask = task
        return try await task.value
    }

    public struct ManualMemoryEvictResult: Sendable, Equatable {
        public let rpcSucceeded: Bool
        public let hibernatedSessions: Int
        public let evictedCapabilities: Int
        public let beforeMB: Double
        public let afterMB: Double
        public let summaryText: String
    }

    @discardableResult
    public func triggerManualMemoryEvict() async -> ManualMemoryEvictResult {
        let beforeSnap = MemoryGovernor.shared.refreshSnapshot()
        _ = apkOverlayManager.evictZeroRefOverlays()
        trimMemoryCachesForPressure(tier: beforeSnap.tier)

        var rpcSucceeded = false
        var hibernatedCount = 0
        var evictedCapsCount = 0

        if let rpcChannel = channel {
            if let resp = try? await rpcChannel.request(
                "runtime.memory.evict",
                params: [
                    "tier": "urgent",
                    "preserveSessionIds": Array(activeTurnsBySession.keys)
                ],
                timeoutSeconds: 5
            ) {
                rpcSucceeded = (resp["ok"] as? Bool) ?? true
                if let list = resp["hibernatedSessions"] as? [Any] {
                    hibernatedCount = list.count
                } else if let n = resp["hibernatedSessions"] as? Int {
                    hibernatedCount = n
                }
                if let list = resp["evictedCapabilities"] as? [Any] {
                    evictedCapsCount = list.count
                } else if let n = resp["evictedCapabilities"] as? Int {
                    evictedCapsCount = n
                }
            }
        }

        let afterSnap = MemoryGovernor.shared.refreshSnapshot()
        let summary: String
        if rpcSucceeded {
            summary = String(
                format: "已休眠 %d 个后台 Fiber · 回收 %d 项空闲能力 · 内存 %.0f → %.0f MB",
                hibernatedCount,
                evictedCapsCount,
                beforeSnap.physFootprintMB,
                afterSnap.physFootprintMB
            )
        } else {
            summary = String(
                format: "已清理本地渲染缓存（DSH 引擎未就绪，未执行 Fiber 休眠）· 内存 %.0f → %.0f MB",
                beforeSnap.physFootprintMB,
                afterSnap.physFootprintMB
            )
        }

        return ManualMemoryEvictResult(
            rpcSucceeded: rpcSucceeded,
            hibernatedSessions: hibernatedCount,
            evictedCapabilities: evictedCapsCount,
            beforeMB: beforeSnap.physFootprintMB,
            afterMB: afterSnap.physFootprintMB,
            summaryText: summary
        )
    }

    public func unmountSessionTool(sessionId: String, name: String) async -> String {
        await unmountSessionToolReceipt(sessionId: sessionId, name: name).message
    }

    public func unmountSessionToolReceipt(sessionId: String, name: String, kind: String? = nil) async -> SessionToolOperationReceipt {
        guard let rpcChannel = channel else { return .init(succeeded: false, message: "运行时尚未就绪") }
        do {
            var params: [String: Any] = ["sessionId": sessionId, "toolId": name]
            if let kind { params["kind"] = kind }
            let res = try await rpcChannel.request(
                "session.tools.unmount",
                params: params,
                timeoutSeconds: 8
            )
            guard res["ok"] as? Bool == true,
                  res["sessionId"] as? String == sessionId,
                  res["toolId"] as? String == name else {
                return .init(succeeded: false, message: "卸载未收到当前话题的有效回执")
            }
            guard res["removed"] as? Bool == true else {
                return .init(succeeded: false, message: "当前话题没有装配 \(name)")
            }
            if let kind, res["kind"] as? String != kind {
                return .init(succeeded: false, message: "卸载回执类型与请求不匹配")
            }
            return .init(succeeded: true, message: "已从当前话题解除 \(name)")
        } catch {
            return .init(succeeded: false, message: "卸载失败：\(error.localizedDescription)")
        }
    }

    public func respondToApprovalWithLease(id: String) async {
        await respondToApproval(id: id, approved: true, sessionLease: true)
    }

    // MARK: - Batch 1 Feature Bridges (Organizer / Branch / CostTracker / ProviderRouter)

    public func listOrganizerFolders() async throws -> [SessionFolderRecord] {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request("organizer.folders.list", params: [:], timeoutSeconds: 8)
        guard let rows = res["folders"] as? [[String: Any]] else { throw IPCFrameError.invalidJSON }
        return rows.compactMap { r in
            guard let id = r["id"] as? String, let name = r["name"] as? String else { return nil }
            return SessionFolderRecord(
                id: id,
                name: name,
                icon: r["icon"] as? String ?? "folder.fill",
                color: r["color"] as? String ?? "#2563EB"
            )
        }
    }

    public func createOrganizerFolder(name: String) async throws {
        guard let channel else { throw IPCFrameError.channelClosed }
        _ = try await channel.request("organizer.folders.create", params: ["name": name], timeoutSeconds: 8)
    }

    public func deleteOrganizerFolder(id: String) async throws {
        guard let channel else { throw IPCFrameError.channelClosed }
        _ = try await channel.request("organizer.folders.delete", params: ["folderId": id], timeoutSeconds: 8)
    }

    public func assignSession(_ sessionId: String, toFolder folderId: String?) async throws {
        guard let channel else { throw IPCFrameError.channelClosed }
        var params: [String: Any] = ["sessionId": sessionId]
        if let folderId { params["folderId"] = folderId }
        _ = try await channel.request("organizer.session.assignFolder", params: params, timeoutSeconds: 8)
    }

    public func listOrganizedSessions() async throws -> [OrganizedSessionRecord] {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request("organizer.sessions.list", params: [:], timeoutSeconds: 8)
        guard let rows = res["sessions"] as? [[String: Any]] else { throw IPCFrameError.invalidJSON }
        return rows.compactMap { r in
            guard let sid = r["sessionId"] as? String else { return nil }
            return OrganizedSessionRecord(
                sessionId: sid,
                title: r["title"] as? String ?? sid,
                folderId: r["folderId"] as? String,
                tags: r["tags"] as? [String] ?? []
            )
        }
    }

    public func exportOrganizedSession(sessionId: String, format: String) async -> (filename: String, content: String)? {
        guard let res = try? await channel?.request(
            "organizer.export",
            params: ["sessionId": sessionId, "format": format, "includeToolCalls": true],
            timeoutSeconds: 15
        ),
        let filename = res["filename"] as? String,
        let content = res["content"] as? String else { return nil }
        return (filename, content)
    }

    public func forkOrganizedSession(sourceSessionId: String, fromMessageId: String, title: String) async -> String? {
        guard let res = try? await channel?.request(
            "organizer.session.fork",
            params: ["sourceSessionId": sourceSessionId, "fromMessageId": fromMessageId, "title": title],
            timeoutSeconds: 10
        ) else { return nil }
        return res["newSessionId"] as? String
    }

    public func fetchBranchTree(sessionId: String) async -> SessionBranchNode? {
        guard let res = try? await channel?.request("organizer.session.branchTree", params: ["sessionId": sessionId], timeoutSeconds: 8),
              let tree = res["tree"] as? [String: Any] else { return nil }
        func decode(_ obj: [String: Any]) -> SessionBranchNode {
            let sid = obj["sessionId"] as? String ?? sessionId
            let title = obj["title"] as? String ?? sid
            let forkId = obj["forkMessageId"] as? String
            let rawChildren = obj["children"] as? [[String: Any]] ?? []
            return SessionBranchNode(sessionId: sid, title: title, forkMessageId: forkId, children: rawChildren.map(decode))
        }
        return decode(tree)
    }

    public func editMessageAndCreateVersion(sessionId: String, messageId: String, newContent: String) async {
        _ = try? await channel?.request(
            "organizer.message.editVersion",
            params: ["sessionId": sessionId, "messageId": messageId, "newContent": newContent],
            timeoutSeconds: 8
        )
    }

    public func switchMessageVersion(sessionId: String, versionGroupId: String, versionIndex: Int) async {
        _ = try? await channel?.request(
            "organizer.message.switchVersion",
            params: ["sessionId": sessionId, "versionGroupId": versionGroupId, "versionIndex": versionIndex],
            timeoutSeconds: 8
        )
    }

    public func listMessageVersions(sessionId: String, versionGroupId: String) async -> [MessageVersionRecord] {
        guard let res = try? await channel?.request(
            "organizer.message.versions",
            params: ["sessionId": sessionId, "versionGroupId": versionGroupId],
            timeoutSeconds: 8
        ),
        let rows = res["versions"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            return MessageVersionRecord(
                id: id,
                versionIndex: r["versionIndex"] as? Int ?? 0,
                content: r["content"] as? String ?? "",
                isActive: r["isActive"] as? Bool ?? false
            )
        }
    }

    public func fetchUsageLedgerSummary(dimension: String) async -> (buckets: [LedgerUsageBucket], totalTokens: Int, totalCostUsd: Double, budget: LedgerBudgetSnapshot?, available: Bool) {
        let generation = runtimeGeneration
        guard let channel, let res = try? await channel.request("usage.ledger.summary", params: ["dimension": dimension], timeoutSeconds: 10),
              generation == runtimeGeneration, let rawRows = res["rows"] as? [[String: Any]],
              let totals = res["totals"] as? [String: Any], let totalTokens = totals["totalTokens"] as? Int,
              let totalCostUsd = totals["costUsd"] as? Double, totalTokens >= 0, totalCostUsd.isFinite, totalCostUsd >= 0 else {
            return ([], 0, 0, nil, false)
        }
        let rows = rawRows.compactMap { r -> LedgerUsageBucket? in
            guard let bucket = r["bucket"] as? String,
                  let calls = Self.nonnegativeUsageCount(r["calls"]),
                  let inputTokens = Self.nonnegativeUsageCount(r["inputTokens"]),
                  let cacheReadTokens = Self.nonnegativeUsageCount(r["cacheReadTokens"]),
                  let outputTokens = Self.nonnegativeUsageCount(r["outputTokens"]),
                  let tokens = Self.nonnegativeUsageCount(r["totalTokens"]),
                  let costUsd = Self.nonnegativeUsageAmount(r["costUsd"]) else { return nil }
            return LedgerUsageBucket(bucket: bucket, calls: calls, inputTokens: inputTokens,
                                     cacheReadTokens: cacheReadTokens, outputTokens: outputTokens,
                                     totalTokens: tokens, costUsd: costUsd)
        }
        guard rows.count == rawRows.count else { return ([], 0, 0, nil, false) }
        let budgetRes = try? await channel.request("usage.budget.get", params: [:], timeoutSeconds: 8)
        let budget = budgetRes.flatMap(Self.decodeUsageBudget)
        guard generation == runtimeGeneration else { return ([], 0, 0, nil, false) }
        return (rows, totalTokens, totalCostUsd, budget, true)
    }

    public func saveUsageBudget(dailyUsd: Double, monthlyUsd: Double, blockOnExceed: Bool) async -> LedgerBudgetSnapshot? {
        let generation = runtimeGeneration
        guard dailyUsd.isFinite, monthlyUsd.isFinite, dailyUsd >= 0, monthlyUsd >= 0 else { return nil }
        guard let res = try? await channel?.request(
            "usage.budget.set",
            params: ["dailyBudgetUsd": dailyUsd, "monthlyBudgetUsd": monthlyUsd, "blockOnExceed": blockOnExceed],
            timeoutSeconds: 8
        ),
        generation == runtimeGeneration, let b = res["status"] as? [String: Any] else { return nil }
        return Self.decodeUsageBudget(b)
    }

    func recordRequestUsageMetrics(_ params: [String: Any]) {
        guard let raw = params["sessionId"] as? String,
              let address = resolveAddress(raw),
              let input = Self.nonnegativeUsageCount(params["inputTokens"]) else { return }
        let id = address.canonicalSessionId
        var metrics = telemetryBySession[id] ?? SessionLiveTelemetry()
        metrics.latestRequestInputTokens = input
        metrics.latestContextLimit = Self.nonnegativeUsageCount(params["contextWindow"])
        metrics.latestRequestModel = params["model"] as? String
        if metrics != telemetryBySession[id] { telemetryBySession[id] = metrics }
    }

    private static func nonnegativeUsageCount(_ value: Any?) -> Int? {
        guard let count = value as? Int, count >= 0 else { return nil }
        return count
    }

    private static func nonnegativeUsageAmount(_ value: Any?) -> Double? {
        guard let amount = value as? Double, amount.isFinite, amount >= 0 else { return nil }
        return amount
    }

    private static func decodeUsageBudget(_ fields: [String: Any]) -> LedgerBudgetSnapshot? {
        guard let status = fields["status"] as? String, ["ok", "warn", "block"].contains(status),
              let dailySpend = nonnegativeUsageAmount(fields["dailySpendUsd"]),
              let monthlySpend = nonnegativeUsageAmount(fields["monthlySpendUsd"]),
              let dailyBudget = nonnegativeUsageAmount(fields["dailyBudgetUsd"]),
              let monthlyBudget = nonnegativeUsageAmount(fields["monthlyBudgetUsd"]),
              let blockOnExceed = fields["blockOnExceed"] as? Bool else { return nil }
        return LedgerBudgetSnapshot(status: status, dailySpendUsd: dailySpend, monthlySpendUsd: monthlySpend,
                                    dailyBudgetUsd: dailyBudget, monthlyBudgetUsd: monthlyBudget,
                                    blockOnExceed: blockOnExceed, message: fields["message"] as? String)
    }

    public func listLLMProviders() async -> [LLMProviderRecord] {
        var result: [LLMProviderRecord] = []
        if let res = try? await channel?.request("providers.list", params: [:], timeoutSeconds: 8),
           let rows = res["providers"] as? [[String: Any]] {
            result = rows.compactMap { r in
                guard let id = r["id"] as? String, let name = r["name"] as? String else { return nil }
                return LLMProviderRecord(
                    id: id,
                    name: name,
                    protocolKind: r["protocol"] as? String ?? "openai",
                    baseUrl: r["baseUrl"] as? String ?? "",
                    keychainAccount: r["keychainAccount"] as? String ?? "provider.api_key.\(id)",
                    models: r["models"] as? [String] ?? [],
                    isDefault: r["isDefault"] as? Bool ?? false
                )
            }
        }

        // Auto-reconcile any endpoint previously saved via legacy ModelServiceSettingsView / ProviderProfileStore
        // or the active host.apiBaseURL so users NEVER have to configure two separate menus.
        func normalizedBase(_ raw: String) -> String {
            raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .lowercased()
        }
        var knownBases = Set(result.map { normalizedBase($0.baseUrl) })

        let legacyProfiles = ProviderProfileStore.shared.profiles
        for profile in legacyProfiles {
            let trimmedBase = profile.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let norm = normalizedBase(trimmedBase)
            guard !norm.isEmpty, !knownBases.contains(norm) else { continue }
            let isOfficial = norm.contains("deepseek.com")
            if isOfficial && result.contains(where: { $0.id == "deepseek" }) {
                continue
            }
            var cached = Self.loadCachedModels(for: trimmedBase)
            if !profile.defaultModel.isEmpty && !cached.contains(profile.defaultModel) {
                cached.insert(profile.defaultModel, at: 0)
            }
            if cached.isEmpty {
                cached = isOfficial ? [ModelProvider.defaultModel, ModelProvider.thinkingModel] : [ModelProvider.defaultModel]
            }
            let pid = profile.id.isEmpty ? "legacy-\(abs(norm.hashValue))" : profile.id
            let proto = isOfficial ? "deepseek" : (norm.contains("anthropic") ? "anthropic" : "openai")
            let isDef = normalizedBase(apiBaseURL) == norm
            let rec = LLMProviderRecord(
                id: pid,
                name: profile.name.isEmpty ? (URL(string: trimmedBase)?.host ?? "自定义厂商") : profile.name,
                protocolKind: proto,
                baseUrl: trimmedBase,
                keychainAccount: "provider.api_key.\(pid)",
                models: cached,
                isDefault: isDef && !result.contains(where: \.isDefault)
            )
            result.append(rec)
            knownBases.insert(norm)
            _ = try? await channel?.request(
                "providers.upsert",
                params: [
                    "id": rec.id,
                    "name": rec.name,
                    "protocol": rec.protocolKind,
                    "baseUrl": rec.baseUrl,
                    "models": rec.models,
                    "isDefault": rec.isDefault
                ],
                timeoutSeconds: 6
            )
        }

        // Also reconcile active host.apiBaseURL if it isn't in the list yet.
        let activeBase = apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeNorm = normalizedBase(activeBase)
        if !activeNorm.isEmpty, !knownBases.contains(activeNorm),
           !(activeNorm.contains("deepseek.com") && result.contains(where: { $0.id == "deepseek" })) {
            let hostName = URL(string: activeBase)?.host ?? "当前自定义服务"
            let pid = "custom-\(hostName.replacingOccurrences(of: ".", with: "-"))"
            let activeModels = models.isEmpty ? [bots.first(where: \.isMain)?.model ?? ModelProvider.defaultModel] : models
            let rec = LLMProviderRecord(
                id: pid,
                name: hostName,
                protocolKind: activeNorm.contains("anthropic") ? "anthropic" : "openai",
                baseUrl: activeBase,
                keychainAccount: "provider.api_key.\(pid)",
                models: activeModels,
                isDefault: true
            )
            result.append(rec)
            _ = try? await channel?.request(
                "providers.upsert",
                params: [
                    "id": rec.id,
                    "name": rec.name,
                    "protocol": rec.protocolKind,
                    "baseUrl": rec.baseUrl,
                    "models": rec.models,
                    "isDefault": true
                ],
                timeoutSeconds: 6
            )
        }

        return result
    }

    public struct SessionBoundModelRoute: Sendable, Equatable, Codable {
        public let providerId: String
        public let model: String
        public let baseUrl: String
        public let models: [String]
    }

    private static let persistedSessionRoutesKey = "dsbot.sessionBoundRoutes.v1"

    private static func loadPersistedSessionBoundRoutes() -> [String: SessionBoundModelRoute] {
        guard let data = UserDefaults.standard.data(forKey: persistedSessionRoutesKey),
              let decoded = try? JSONDecoder().decode([String: SessionBoundModelRoute].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func savePersistedSessionBoundRoutes(_ routes: [String: SessionBoundModelRoute]) {
        if let data = try? JSONEncoder().encode(routes) {
            UserDefaults.standard.set(data, forKey: persistedSessionRoutesKey)
        }
    }

    @Published public var sessionBoundRoutes: [String: SessionBoundModelRoute] = LocalAgentHost.loadPersistedSessionBoundRoutes() {
        didSet {
            if oldValue != sessionBoundRoutes {
                Self.savePersistedSessionBoundRoutes(sessionBoundRoutes)
            }
        }
    }

    public func upsertLLMProvider(
        id: String,
        name: String,
        protocolKind: String,
        baseUrl: String,
        models: [String],
        isDefault: Bool = false
    ) async throws {
        guard state == .ready, let channel else { throw IPCFrameError.channelClosed }
        let generation = runtimeGeneration
        let trimmedBase = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModels = models.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        _ = try await channel.request(
            "providers.upsert",
            params: [
                "id": id,
                "name": name,
                "protocol": protocolKind,
                "baseUrl": trimmedBase,
                "models": cleanModels,
                "isDefault": isDefault
            ],
            timeoutSeconds: 8
        )
        guard generation == runtimeGeneration, self.channel === channel else { throw IPCFrameError.channelClosed }
        // Single Source of Truth: keep endpoint cache, ProviderProfileStore, active apiBaseURL,
        // and DSH model catalog in lockstep so configuring once works everywhere immediately.
        if !trimmedBase.isEmpty && !cleanModels.isEmpty {
            Self.saveCachedModels(cleanModels, for: trimmedBase)
        }
        if !trimmedBase.isEmpty {
            let existingProfile = ProviderProfileStore.shared.profiles.first {
                $0.id == id || $0.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmedBase.lowercased()
            }
            let profile = ProviderProfile(
                id: existingProfile?.id ?? id,
                name: name,
                apiBaseURL: trimmedBase,
                defaultModel: cleanModels.first ?? existingProfile?.defaultModel ?? "",
                protocolKind: protocolKind == "anthropic" ? "anthropic" : "openai-compat",
                supportsTools: true
            )
            ProviderProfileStore.shared.upsert(profile)
        }
        if isDefault && !trimmedBase.isEmpty {
            if apiBaseURL != trimmedBase {
                apiBaseURL = trimmedBase
            }
            if !cleanModels.isEmpty {
                self.models = cleanModels
                let mainModel = bots.first(where: \.isMain)?.model ?? ""
                if mainModel.isEmpty || !cleanModels.contains(mainModel) {
                    applyModelToAllBots(cleanModels[0])
                }
            }
            await syncProviderModelCatalogToDSH()
        } else if !trimmedBase.isEmpty && apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmedBase.lowercased() {
            if !cleanModels.isEmpty {
                self.models = cleanModels
            }
            await syncProviderModelCatalogToDSH()
        }
    }

    public func deleteLLMProvider(id: String) async throws {
        guard id != "deepseek" else {
            throw IPCFrameError.remoteError(code: -32000, message: "不能删除内置 DeepSeek 厂商。")
        }
        guard state == .ready, let channel else { throw IPCFrameError.channelClosed }
        let generation = runtimeGeneration
        // Read the authoritative catalog without legacy auto-reconciliation. If
        // the deleted endpoint remains active, listLLMProviders would import it
        // back as a custom provider on the very next refresh.
        let catalog = try await channel.request("providers.list", params: [:], timeoutSeconds: 8)
        guard generation == runtimeGeneration, self.channel === channel,
              let providers = catalog["providers"] as? [[String: Any]] else { throw IPCFrameError.channelClosed }
        let target = providers.first { $0["id"] as? String == id }
        func normalized(_ raw: String) -> String {
            (try? ModelProvider(raw).baseURL.absoluteString) ?? raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let deletedBase = target?["baseUrl"] as? String ?? ""
        let remaining = providers.filter { $0["id"] as? String != id }
        if target?["isDefault"] as? Bool == true || (!deletedBase.isEmpty && normalized(apiBaseURL) == normalized(deletedBase)) {
            guard let fallback = remaining.first(where: { $0["isDefault"] as? Bool == true })
                    ?? remaining.first(where: { $0["id"] as? String == "deepseek" }) ?? remaining.first,
                  let fallbackID = fallback["id"] as? String,
                  let fallbackBase = fallback["baseUrl"] as? String,
                  let fallbackModels = fallback["models"] as? [String], !fallbackModels.isEmpty else {
                throw IPCFrameError.remoteError(code: -32000, message: "请先配置另一个可用的默认厂商。")
            }
            // Select a valid fallback before removing the active route. If the
            // request fails, preserve the original provider and its credentials.
            try await upsertLLMProvider(id: fallbackID, name: fallback["name"] as? String ?? fallbackID,
                protocolKind: fallback["protocol"] as? String ?? "openai", baseUrl: fallbackBase,
                models: fallbackModels, isDefault: true)
        }
        guard generation == runtimeGeneration, self.channel === channel else { throw IPCFrameError.channelClosed }
        _ = try await channel.request("providers.delete", params: ["id": id], timeoutSeconds: 8)
        guard generation == runtimeGeneration, self.channel === channel else { throw IPCFrameError.channelClosed }
        let endpointStillUsed = remaining.contains { normalized($0["baseUrl"] as? String ?? "") == normalized(deletedBase) }
        for profile in ProviderProfileStore.shared.profiles where profile.id == id ||
            (!deletedBase.isEmpty && !endpointStillUsed && normalized(profile.apiBaseURL) == normalized(deletedBase)) {
            ProviderProfileStore.shared.delete(id: profile.id)
        }
        for (sid, route) in sessionBoundRoutes where route.providerId == id {
            sessionBoundRoutes.removeValue(forKey: sid)
        }
    }

    /// Saves a provider API key to BOTH its `provider.api_key.<id>` Keychain account AND the
    /// endpoint-scoped `ModelProvider(baseUrl)` account read by DSH `credential.resolve`.
    public func saveProviderAPIKey(provider: LLMProviderRecord, apiKey: String) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = try keychain.setSecret(account: provider.keychainAccount, value: trimmed)
        if let mp = try? ModelProvider(provider.baseUrl) {
            try keychain.saveModelKey(trimmed, provider: mp)
        }
        Task { @MainActor [weak self] in
            await self?.syncProviderModelCatalogToDSH()
        }
    }

    /// Checks whether an API key is configured in either `provider.keychainAccount` or the
    /// endpoint-scoped `ModelProvider(baseUrl)` Keychain entry.
    public func hasProviderAPIKey(_ provider: LLMProviderRecord) async -> Bool {
        if let res = try? await keychain.getSecret(account: provider.keychainAccount, requireBiometrics: false),
           let val = res["value"] as? String,
           !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        if let mp = try? ModelProvider(provider.baseUrl),
           let val = try? await keychain.modelKey(provider: mp, migrateOfficialKey: migrateOfficialKey),
           !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    /// Resolves a provider's saved API key (without biometric prompt) for `/models` discovery & probe.
    public func resolveProviderAPIKey(baseUrl: String, keychainAccount: String?) async -> String? {
        if let acct = keychainAccount, !acct.isEmpty,
           let res = try? await keychain.getSecret(account: acct, requireBiometrics: false),
           let val = res["value"] as? String,
           !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return val.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let mp = try? ModelProvider(baseUrl),
           let val = try? await keychain.modelKey(provider: mp, migrateOfficialKey: migrateOfficialKey),
           !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return val.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// Probes a provider endpoint and fetches its available models list (`/models` or `/v1/models`).
    public func fetchRemoteProviderModels(
        baseUrl: String,
        apiKey: String? = nil,
        keychainAccount: String? = nil,
        protocolKind: String = "openai"
    ) async -> (models: [String], latencyMs: Int, statusCode: Int, error: String?) {
        let trimmedBase = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedBase.isEmpty else {
            return ([], 0, 0, "Base URL 不能为空")
        }
        let resolvedKey: String? = {
            if let k = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty { return k }
            return nil
        }()
        let finalKey: String?
        if let resolvedKey {
            finalKey = resolvedKey
        } else {
            finalKey = await resolveProviderAPIKey(baseUrl: trimmedBase, keychainAccount: keychainAccount)
        }

        let candidatePaths: [String] = trimmedBase.lowercased().hasSuffix("/v1")
            ? ["\(trimmedBase)/models"]
            : ["\(trimmedBase)/v1/models", "\(trimmedBase)/models"]

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 12
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        var lastCode = 0
        var lastErr: String?
        let start = Date()
        for urlStr in candidatePaths {
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let key = finalKey, !key.isEmpty {
                if protocolKind.lowercased() == "anthropic" {
                    req.setValue(key, forHTTPHeaderField: "x-api-key")
                    req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                } else {
                    req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                }
            }
            do {
                let (data, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                lastCode = code
                if code == 200 {
                    var parsed: [String] = []
                    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        if let arr = obj["data"] as? [[String: Any]] {
                            parsed = arr.compactMap { $0["id"] as? String }
                        } else if let arr = obj["models"] as? [[String: Any]] {
                            parsed = arr.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }
                        }
                    }
                    let unique = Array(Set(parsed.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
                    return (unique, ms, code, nil)
                } else if code == 401 || code == 403 {
                    return ([], ms, code, "鉴权失败（HTTP \(code)），请检查 API Key")
                } else {
                    lastErr = "HTTP \(code)"
                }
            } catch {
                lastErr = error.localizedDescription
            }
        }
        let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
        return ([], ms, lastCode, lastErr ?? "无法连接端点")
    }

    @discardableResult
    public func bindSessionModel(
        sessionId: String,
        providerId: String,
        model: String,
        models: [String]? = nil
    ) async -> Bool {
        guard let address = resolveAddress(sessionId), let channel else { return false }
        let id = address.canonicalSessionId
        let generation = runtimeGeneration
        guard let response = try? await channel.request(
            "providers.session.bindModel",
            params: ["sessionId": id, "providerId": providerId, "model": model],
            timeoutSeconds: 8
        ), generation == runtimeGeneration,
           let route = response["route"] as? [String: Any],
           route["isBound"] as? Bool == true,
           route["providerId"] as? String == providerId, route["model"] as? String == model,
           let url = route["providerBaseURL"] as? String, !url.isEmpty else { return false }
        sessionBoundRoutes[id] = SessionBoundModelRoute(
            providerId: providerId, model: model, baseUrl: url, models: models ?? [model]
        )
        return true
    }

    public func resolveSessionModelRoute(sessionId: String, requireExplicit: Bool = false) async -> (providerId: String, model: String, baseURL: String)? {
        let canonicalId = resolveAddress(sessionId)?.canonicalSessionId ?? sessionId
        let generation = runtimeGeneration
        guard let res = try? await channel?.request("providers.session.resolveRoute", params: ["sessionId": canonicalId], timeoutSeconds: 8),
              generation == runtimeGeneration,
              let route = res["route"] as? [String: Any],
              !requireExplicit || route["isBound"] as? Bool == true,
              let pid = route["providerId"] as? String,
              let model = route["model"] as? String,
              let url = route["providerBaseURL"] as? String else { return nil }
        if requireExplicit {
            let existing = sessionBoundRoutes[canonicalId]
            let models = existing?.providerId == pid && existing?.models.contains(model) == true
                ? (existing?.models ?? [model])
                : [model]
            let updated = SessionBoundModelRoute(providerId: pid, model: model, baseUrl: url, models: models)
            if existing != updated {
                sessionBoundRoutes[canonicalId] = updated
            }
        }
        return (pid, model, url)
    }

    // MARK: - Batch 2 Feature Bridges (Terminal / Knowledge RAG / Automation)

    public func createTerminalTab(id: String, title: String, cwd: String) async {
        _ = try? await channel?.request("terminal.tabs.create", params: ["id": id, "title": title, "cwd": cwd], timeoutSeconds: 8)
    }

    public func updateTerminalTabCwd(tabId: String, cwd: String) async {
        _ = try? await channel?.request("terminal.tabs.updateCwd", params: ["tabId": tabId, "cwd": cwd], timeoutSeconds: 8)
    }

    public func closeTerminalTab(id: String) async {
        _ = try? await channel?.request("terminal.tabs.close", params: ["tabId": id], timeoutSeconds: 8)
    }

    public func recordTerminalCommand(tabId: String, command: String, cwd: String) async {
        _ = try? await channel?.request("terminal.history.record", params: ["tabId": tabId, "command": command, "cwd": cwd], timeoutSeconds: 8)
    }

    public func searchTerminalHistory(query: String) async -> [TerminalHistoryItem] {
        guard let res = try? await channel?.request("terminal.history.search", params: ["query": query], timeoutSeconds: 8),
              let rows = res["items"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String, let cmd = r["command"] as? String else { return nil }
            return TerminalHistoryItem(id: id, command: cmd, cwd: r["cwd"] as? String ?? "/workspace", isFavorite: r["isFavorite"] as? Bool ?? false)
        }
    }

    public func toggleTerminalFavorite(id: String, isFavorite: Bool) async {
        _ = try? await channel?.request("terminal.history.toggleFavorite", params: ["id": id, "isFavorite": isFavorite], timeoutSeconds: 8)
    }

    public func extractTerminalFileRefs(outputText: String) async -> [String] {
        guard let res = try? await channel?.request("terminal.output.extractFiles", params: ["outputText": outputText], timeoutSeconds: 8),
              let rows = res["files"] as? [[String: Any]] else { return [] }
        return rows.compactMap { $0["relativePath"] as? String }
    }

    public func listLongTermMemories(botId: String) async -> [LongTermMemoryEntry] {
        guard let res = try? await channel?.request("knowledge.memory.list", params: ["botId": botId], timeoutSeconds: 8),
              let rows = res["memories"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            return LongTermMemoryEntry(
                id: id,
                title: r["title"] as? String ?? "未命名记忆",
                content: r["content"] as? String ?? "",
                sourceLabel: r["sourceLabel"] as? String ?? "对话沉淀",
                sessionId: r["sessionId"] as? String
            )
        }
    }

    public func updateLongTermMemory(id: String, content: String) async throws {
        guard let channel else { throw IPCFrameError.channelClosed }
        _ = try await channel.request("knowledge.memory.update", params: ["id": id, "content": content], timeoutSeconds: 8)
    }

    public func forgetLongTermMemory(id: String) async throws {
        guard let channel else { throw IPCFrameError.channelClosed }
        _ = try await channel.request("knowledge.memory.forget", params: ["id": id], timeoutSeconds: 8)
    }

    public func fetchMemoryTimeline(botId: String) async -> [MemoryTimelineEvent] {
        guard let res = try? await channel?.request("knowledge.memory.timeline", params: ["botId": botId], timeoutSeconds: 8),
              let rows = res["events"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            return MemoryTimelineEvent(
                id: id,
                eventType: r["eventType"] as? String ?? "created",
                summary: r["summary"] as? String ?? "",
                sessionId: r["sessionId"] as? String,
                createdAt: Int64(r["createdAt"] as? Int ?? 0)
            )
        }
    }

    public func listKnowledgeDocs() async -> [KnowledgeDocRecord] {
        guard let res = try? await channel?.request("knowledge.docs.list", params: [:], timeoutSeconds: 8),
              let rows = res["documents"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String, let title = r["title"] as? String else { return nil }
            return KnowledgeDocRecord(
                id: id,
                title: title,
                kind: r["kind"] as? String ?? "text",
                chunkCount: r["chunkCount"] as? Int ?? 0,
                byteCount: r["byteCount"] as? Int ?? 0
            )
        }
    }

    public func ingestKnowledgeDoc(title: String, kind: String, content: String) async throws {
        guard let channel else { throw IPCFrameError.channelClosed }
        _ = try await channel.request("knowledge.docs.ingest", params: ["title": title, "kind": kind, "content": content], timeoutSeconds: 15)
    }

    public func deleteKnowledgeDoc(docId: String) async throws {
        guard let channel else { throw IPCFrameError.channelClosed }
        _ = try await channel.request("knowledge.docs.delete", params: ["docId": docId], timeoutSeconds: 8)
    }

    public func queryKnowledgeRAG(query: String) async -> [KnowledgeCitationHit] {
        guard let res = try? await channel?.request("knowledge.rag.query", params: ["query": query, "topK": 5], timeoutSeconds: 8),
              let rows = res["citations"] as? [[String: Any]] else { return [] }
        return rows.enumerated().compactMap { idx, r in
            guard let title = r["title"] as? String, let excerpt = r["excerpt"] as? String else { return nil }
            return KnowledgeCitationHit(
                id: "\(r["docId"] as? String ?? "doc")-\(idx)",
                title: title,
                chunkIndex: r["chunkIndex"] as? Int ?? 0,
                score: r["score"] as? Int ?? 1,
                excerpt: excerpt
            )
        }
    }

    public func fetchAutomationAgenda(scope: String, botId: String) async -> [AutomationTaskRecord] {
        guard let res = try? await channel?.request("automation.agenda", params: ["scope": scope, "botId": botId], timeoutSeconds: 8),
              let rows = res["tasks"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String, let title = r["title"] as? String else { return nil }
            return AutomationTaskRecord(
                id: id,
                title: title,
                prompt: r["prompt"] as? String ?? "",
                repeatRule: r["repeatRule"] as? String ?? "daily",
                nextRunAt: Int64(r["nextRunAt"] as? Int ?? 0),
                enabled: r["enabled"] as? Bool ?? true
            )
        }
    }

    @discardableResult
    public func createAutomationTask(botId: String, title: String, prompt: String, repeatRule: String, nextRunAtMs: Int64) async -> Bool {
        guard let result = try? await channel?.request(
            "automation.tasks.create",
            params: ["botId": botId, "title": title, "prompt": prompt, "repeatRule": repeatRule, "nextRunAt": Int(nextRunAtMs)],
            timeoutSeconds: 8
        ), let task = result["task"] as? [String: Any],
           let id = task["id"] as? String, !id.isEmpty else { return false }
        return true
    }

    public func toggleAutomationTask(taskId: String, enabled: Bool) async {
        _ = try? await channel?.request("automation.tasks.toggle", params: ["taskId": taskId, "enabled": enabled], timeoutSeconds: 8)
    }

    public func deleteAutomationTask(taskId: String) async {
        _ = try? await channel?.request("automation.tasks.delete", params: ["taskId": taskId], timeoutSeconds: 8)
    }

    public func listAutomationExecutions() async -> [AutomationExecutionRecord] {
        guard let res = try? await channel?.request("automation.executions.list", params: [:], timeoutSeconds: 8),
              let rows = res["executions"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            return AutomationExecutionRecord(
                id: id,
                taskId: r["taskId"] as? String ?? "",
                status: r["status"] as? String ?? "unconfirmed",
                outputSummary: r["outputSummary"] as? String ?? "",
                errorMessage: r["errorMessage"] as? String,
                executedAt: Int64(r["executedAt"] as? Int ?? 0)
            )
        }
    }

    public func recordAutomationExecution(taskId: String, status: String, outputSummary: String, errorMessage: String?) async {
        var params: [String: Any] = ["taskId": taskId, "status": status, "outputSummary": outputSummary]
        if let errorMessage { params["errorMessage"] = errorMessage }
        _ = try? await channel?.request("automation.executions.record", params: params, timeoutSeconds: 8)
    }

    public func listUnreadAutomationFailures() async -> [AutomationExecutionRecord] {
        guard let res = try? await channel?.request("automation.failures.unread", params: [:], timeoutSeconds: 8),
              let rows = res["failures"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            return AutomationExecutionRecord(
                id: id,
                taskId: r["taskId"] as? String ?? "",
                status: r["status"] as? String ?? "unconfirmed",
                outputSummary: r["outputSummary"] as? String ?? "",
                errorMessage: r["errorMessage"] as? String,
                executedAt: Int64(r["executedAt"] as? Int ?? 0)
            )
        }
    }

    public func acknowledgeAutomationFailure(execId: String) async {
        _ = try? await channel?.request("automation.failures.ack", params: ["execId": execId], timeoutSeconds: 8)
    }

    // MARK: - Batch 3 Feature Bridges (Privacy / Diagnostics / PluginDev / BackupRestore)

    public func fetchPrivacyDashboard() async throws -> (inventory: [PrivacyInventoryItem], permissions: [String: Bool], previews: [PrivacyOutboundPreview], audits: [PrivacyAuditItem]) {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request("privacy.dashboard", params: [:], timeoutSeconds: 8)
        guard let permissions = res["permissions"] as? [String: Bool],
              ["toolsEnabled", "workspaceFileWrite", "networkOutbound", "icloudBackupSync"]
                .allSatisfy({ permissions[$0] != nil }) else { throw IPCFrameError.invalidJSON }
        let inv = (res["inventory"] as? [[String: Any]] ?? []).compactMap { r -> PrivacyInventoryItem? in
            guard let loc = r["location"] as? String else { return nil }
            return PrivacyInventoryItem(location: loc, contents: r["contents"] as? String ?? "", encryptedAtRest: r["encryptedAtRest"] as? String ?? "")
        }
        let prevs = (res["outboundPreviews"] as? [[String: Any]] ?? []).compactMap { r -> PrivacyOutboundPreview? in
            guard let id = r["id"] as? String else { return nil }
            return PrivacyOutboundPreview(
                id: id,
                sessionId: r["sessionId"] as? String ?? "main",
                providerId: r["providerId"] as? String ?? "deepseek",
                model: r["model"] as? String ?? "",
                redactedSummary: r["redactedSummary"] as? String ?? "",
                tokenEstimate: r["tokenEstimate"] as? Int ?? 0
            )
        }
        let auds = (res["audits"] as? [[String: Any]] ?? []).compactMap { r -> PrivacyAuditItem? in
            guard let id = r["id"] as? String else { return nil }
            return PrivacyAuditItem(id: id, category: r["category"] as? String ?? "", action: r["action"] as? String ?? "", detail: r["detail"] as? String ?? "")
        }
        return (inv, permissions, prevs, auds)
    }

    public func setPrivacyPermission(key: String, enabled: Bool) async throws -> [String: Bool] {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request("privacy.permission.set", params: ["key": key, "enabled": enabled], timeoutSeconds: 8)
        guard let permissions = res["permissions"] as? [String: Bool], permissions[key] == enabled else {
            throw IPCFrameError.invalidJSON
        }
        return permissions
    }

    public func exportAllPersonalDataJSON() async throws -> String {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request("privacy.exportAll", params: [:], timeoutSeconds: 15)
        guard let json = res["json"] as? String,
              let data = json.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
            throw IPCFrameError.invalidJSON
        }
        return json
    }

    public func clearPrivacyData(scope: String, confirmPhrase: String) async throws {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request("privacy.clear", params: ["scope": scope, "confirmPhrase": confirmPhrase], timeoutSeconds: 10)
        guard res["cleared"] as? Bool == true, res["scope"] as? String == scope else {
            throw IPCFrameError.invalidJSON
        }
    }

    public func fetchDiagnosticsSnapshot() async -> (engines: [EngineHealthRecord], memorySeries: [MemorySamplePoint], toolRanking: [ToolLatencyStat], errors: [DiagnosticErrorItem], toolIntent: ToolIntentDiagnosticSummary?) {
        guard let res = try? await channel?.request("diagnostics.snapshot", params: [:], timeoutSeconds: 8) else {
            return ([], [], [], [], nil)
        }
        let engs = (res["engines"] as? [[String: Any]] ?? []).compactMap { r -> EngineHealthRecord? in
            guard let name = r["engine"] as? String else { return nil }
            return EngineHealthRecord(engine: name, status: r["status"] as? String ?? "standby", uptimeSeconds: r["uptimeSeconds"] as? Int ?? 0, restartCount: r["restartCount"] as? Int ?? 0)
        }
        let mems = (res["memorySeries"] as? [[String: Any]] ?? []).enumerated().map { idx, r in
            MemorySamplePoint(id: idx, footprintMB: r["footprintMB"] as? Double ?? 0, availableMB: r["availableMB"] as? Double ?? 0, tier: r["tier"] as? String ?? "normal")
        }
        let tools = (res["toolRanking"] as? [[String: Any]] ?? []).compactMap { r -> ToolLatencyStat? in
            guard let name = r["toolName"] as? String else { return nil }
            return ToolLatencyStat(toolName: name, calls: r["calls"] as? Int ?? 0, avgDurationMs: r["avgDurationMs"] as? Int ?? 0, maxDurationMs: r["maxDurationMs"] as? Int ?? 0, failureRate: r["failureRate"] as? Double ?? 0)
        }
        let errs = (res["errors"] as? [[String: Any]] ?? []).compactMap { r -> DiagnosticErrorItem? in
            guard let id = r["id"] as? String else { return nil }
            return DiagnosticErrorItem(id: id, source: r["source"] as? String ?? "kernel", message: r["message"] as? String ?? "", detail: r["detail"] as? String ?? "")
        }
        return (engs, mems, tools, errs, ToolIntentDiagnosticSummary.decode(res["toolIntent"]))
    }

    public func recordDiagnosticsMemorySample(footprintMB: Double, availableMB: Double, tier: String) async {
        _ = try? await channel?.request("diagnostics.memory.sample", params: ["footprintMB": footprintMB, "availableMB": availableMB, "tier": tier], timeoutSeconds: 5)
    }

    private enum RuntimeEvidenceKind: String {
        case workerExit = "worker_exit", workerError = "worker_error"
        case workerOutOfMemory = "worker_out_of_memory", startupTimeout = "startup_timeout"
        case channelClosed = "channel_closed", backgroundSuspend = "background_suspend"
        case foregroundResume = "foreground_resume", runtimeFailed = "runtime_failed"
    }
    private static let runtimeEvidenceKey = "dsbot.diagnostics.runtimeEvidence.v1"

    private func recordRuntimeEvidence(_ kind: RuntimeEvidenceKind, exitCode: Int? = nil) {
        let memory = MemoryGovernor.shared.snapshot
        var evidence = UserDefaults.standard.array(forKey: Self.runtimeEvidenceKey) as? [[String: Any]] ?? []
        var entry: [String: Any] = [
            "timestamp": Date().timeIntervalSince1970, "kind": kind.rawValue,
            "generation": runtimeGeneration.uuidString, "activeTurns": activeTurnsBySession.count,
            "memoryTier": memory.tier.rawValue,
            "footprintMB": memory.physFootprintMB, "availableMB": memory.availableMB,
        ]
        if let exitCode { entry["exitCode"] = exitCode }
        evidence.append(entry)
        UserDefaults.standard.set(Array(evidence.suffix(16)), forKey: Self.runtimeEvidenceKey)
    }

    public func exportDiagnosticsSupportBundle() async -> (filename: String, content: String)? {
        let build = Bundle.main.infoDictionary ?? [:]
        let memory = MemoryGovernor.shared.snapshot
        let now = Date()
        // Explicit field list: never export prompts, raw error text, tool payloads,
        // session IDs, endpoints or credentials. This works without a live worker.
        let payload: [String: Any] = [
            "generatedAt": ISO8601DateFormatter().string(from: now),
            "appVersion": build["CFBundleShortVersionString"] as? String ?? "unknown",
            "appBuild": build["CFBundleVersion"] as? String ?? "unknown",
            "osVersion": ProcessInfo.processInfo.operatingSystemVersionString,
            "runtimeEvents": UserDefaults.standard.array(forKey: Self.runtimeEvidenceKey) ?? [],
            "memory": ["tier": memory.tier.rawValue, "footprintMB": memory.physFootprintMB,
                       "availableMB": memory.availableMB, "metricKit": memory.lastMetricSummary] as [String: Any],
        ]
        guard let bytes = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let content = String(data: bytes, encoding: .utf8) else { return nil }
        return ("dsbot-support-\(Int(now.timeIntervalSince1970)).json", content)
    }

    public func scaffoldLocalPlugin(name: String, description: String, version: String, tools: [String], outputDir: String) async throws -> String {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request(
            "plugindev.scaffold",
            params: ["name": name, "description": description, "version": version, "tools": tools, "outputDir": outputDir],
            timeoutSeconds: 10
        )
        try Task.checkCancellation()
        guard res["name"] as? String != nil, res["outputDir"] as? String == outputDir else { throw IPCFrameError.invalidJSON }
        return "已生成 \(res["name"] as? String ?? name)@\(res["version"] as? String ?? version) -> \(outputDir)"
    }

    public func smokeTestLocalPlugin(pluginDir: String) async throws -> String {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request("plugindev.smoketest", params: ["pluginDir": pluginDir], timeoutSeconds: 15)
        try Task.checkCancellation()
        guard res["passed"] as? Bool == true else {
            let failures = (res["checks"] as? [[String: Any]] ?? []).filter { $0["ok"] as? Bool != true }
                .compactMap { $0["message"] as? String }.joined(separator: "; ")
            throw IPCFrameError.remoteError(code: -32000, message: failures.isEmpty ? "冒烟测试未通过" : failures)
        }
        let tools = (res["registeredTools"] as? [String] ?? []).joined(separator: ", ")
        return "PASS · 已注册工具：\(tools)"
    }

    public func packageLocalPluginRelease(pluginDir: String) async throws -> String {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request("plugindev.package", params: ["pluginDir": pluginDir], timeoutSeconds: 15)
        try Task.checkCancellation()
        guard let integrity = res["integrity"] as? String else { throw IPCFrameError.invalidJSON }
        return "打包通过 · \(res["byteCount"] as? Int ?? 0) B · \(integrity.prefix(28))…"
    }

    private static func backupFailure(_ result: [String: Any]?) -> NSError {
        let detail: String
        switch result?["reason"] as? String {
        case "passphraseRequired": detail = "加密需要非空口令，未生成文件。"
        case "unsupportedSelection": detail = "此备份仅支持非私密的 App 内会话，最多 100 个会话。"
        case "busy", "changed": detail = "会话仍在生成或更新，请结束后再备份。"
        case "noText": detail = "没有找到可备份的会话正文。"
        case "tooLarge": detail = "备份超过 4 MB 或会话数量上限；未生成不完整的文件。"
        case "legacyIndexOnly": detail = "这个旧备份只有索引或设置，没有可恢复的聊天正文；未改动本机数据。"
        case "invalidOrPassphrase": detail = "备份格式、完整性检查或口令验证未通过。"
        case "pendingLimit": detail = "已有备份正在等待确认，请先取消一个预览。"
        case "previewExpired": detail = "预览已过期或运行时已重启，请重新选择并校验文件。"
        case "restoreFailed": detail = "无法写入恢复档案，未覆盖原会话。请检查设备存储。"
        default: detail = "未收到有效的备份操作回执，请稍后重试。"
        }
        return NSError(domain: "DSBotBackup", code: 1, userInfo: [NSLocalizedDescriptionKey: detail])
    }

    public func createDataBackup(destination: String, encrypted: Bool, passphrase: String?) async throws -> BackupPreparedFile {
        if encrypted {
            guard let passphrase, !passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  passphrase.utf8.count <= 1024 else {
                throw Self.backupFailure(["reason": "passphraseRequired"])
            }
        }
        guard let channel, await syncPrivateSessionAccess(on: channel), self.channel === channel else {
            throw Self.backupFailure(nil)
        }
        let selected = Set(bots.filter { !$0.isPrivate }.flatMap { bot in
            [bot.id] + BotThreadStore.shared.threads(for: bot.id, includeArchived: true).map(\.sessionId)
        }).sorted()
        guard !selected.isEmpty, selected.count <= 100 else {
            throw Self.backupFailure(["reason": "unsupportedSelection"])
        }
        var params: [String: Any] = ["destination": destination, "encrypted": encrypted, "sessionIds": selected]
        if encrypted, let passphrase { params["passphrase"] = passphrase }
        let result = try? await channel.request("backup.create", params: params, timeoutSeconds: 45)
        guard result?["ok"] as? Bool == true, let record = result?["record"] as? [String: Any],
              let id = record["id"] as? String, let filename = record["filename"] as? String,
              let actualEncryption = record["encrypted"] as? Bool, actualEncryption == encrypted,
              let json = result?["bundleJSON"] as? String, json.utf8.count <= 4 * 1024 * 1024
        else { throw Self.backupFailure(result) }
        return BackupPreparedFile(id: id, filename: filename, encrypted: encrypted, bundleJSON: json)
    }

    public func confirmBackupExport(id: String) async -> Bool {
        let result = try? await channel?.request("backup.export.confirm", params: ["id": id], timeoutSeconds: 8)
        return result?["ok"] as? Bool == true
    }

    public func discardBackupExport(id: String) async {
        _ = try? await channel?.request("backup.export.discard", params: ["id": id], timeoutSeconds: 4)
    }

    public func inspectBackupBundle(bundleJSON: String, passphrase: String?) async throws -> BackupRestorePreview {
        guard bundleJSON.utf8.count <= 4 * 1024 * 1024, (passphrase?.utf8.count ?? 0) <= 1024 else {
            throw Self.backupFailure(["reason": "tooLarge"])
        }
        var params: [String: Any] = ["bundleJSON": bundleJSON]
        if let passphrase, !passphrase.isEmpty { params["passphrase"] = passphrase }
        let result = try? await channel?.request("backup.inspect", params: params, timeoutSeconds: 20)
        guard result?["ok"] as? Bool == true, let token = result?["token"] as? String,
              let encrypted = result?["encrypted"] as? Bool,
              let sessions = result?["sessionCount"] as? Int, let messages = result?["messageCount"] as? Int
        else { throw Self.backupFailure(result) }
        return BackupRestorePreview(token: token,
            summary: "将还原 \(sessions) 个只读会话档案、共 \(messages) 条正文。不会覆盖会话，也不会导入附件、模型配置、记忆、知识库或权限。",
            encrypted: encrypted)
    }

    public func applyBackupRestore(token: String) async throws -> String {
        let result = try? await channel?.request("backup.restore", params: ["token": token], timeoutSeconds: 20)
        guard result?["ok"] as? Bool == true, let count = result?["sessionCount"] as? Int else {
            throw Self.backupFailure(result)
        }
        if result?["duplicate"] as? Bool == true { return "这份备份已还原，没有创建重复档案。" }
        return "已还原 \(count) 个只读会话档案；原会话未改动。"
    }

    public func discardBackupRestore(token: String) async {
        _ = try? await channel?.request("backup.restore.discard", params: ["token": token], timeoutSeconds: 4)
    }

    public func listRecoveredBackupArchives() async throws -> [BackupRecoveredArchive] {
        guard let result = try? await channel?.request("backup.recovered.list", timeoutSeconds: 10),
              let rows = result["archives"] as? [[String: Any]] else { throw Self.backupFailure(nil) }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let title = row["title"] as? String,
                  let messageCount = row["messageCount"] as? Int else { return nil }
            return BackupRecoveredArchive(id: id, title: title, messageCount: messageCount,
                                          importedAt: (row["importedAt"] as? NSNumber)?.int64Value)
        }
    }

    public func readRecoveredBackupArchive(id: String) async throws -> [BackupRecoveredMessage] {
        guard let result = try? await channel?.request("backup.recovered.read", params: ["id": id], timeoutSeconds: 10),
              let rows = result["messages"] as? [[String: Any]] else { throw Self.backupFailure(nil) }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let role = row["role"] as? String,
                  let text = row["text"] as? String else { return nil }
            return BackupRecoveredMessage(id: id, role: role, text: text,
                                          timestamp: (row["timestamp"] as? NSNumber)?.int64Value)
        }
    }

    public func listBackupHistory() async -> [BackupHistoryRecord] {
        guard let res = try? await channel?.request("backup.history", params: [:], timeoutSeconds: 8),
              let rows = res["history"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String, let fname = r["filename"] as? String else { return nil }
            return BackupHistoryRecord(
                id: id,
                filename: fname,
                destination: r["destination"] as? String ?? "local",
                encrypted: r["encrypted"] as? Bool ?? false,
                byteCount: r["byteCount"] as? Int ?? 0,
                sha256: r["sha256"] as? String ?? "",
                createdAt: Int64(r["createdAt"] as? Int ?? 0),
                saved: r["verifiedSaved"] as? Bool ?? false
            )
        }
    }
    @Published public private(set) var embeddedRuntimeLabel: String?
    @Published public private(set) var isDSHRecoveryMode = false
    private var pluginCatalogRequest = UUID()
    private var pluginCatalogQuery = ""
    @Published public private(set) var activeTurnId: String?
    @Published public var useBubbleLayout: Bool = (UserDefaults.standard.object(forKey: "dsbot.useBubbleLayout") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(useBubbleLayout, forKey: "dsbot.useBubbleLayout") }
    }
    private static let cachedModelsKey = "dsbot.cachedModelsByEndpoint"
    private static let favoriteModelsKey = "dsbot.favoriteModels"

    private static func loadCachedModels(for endpoint: String) -> [String] {
        let map = UserDefaults.standard.dictionary(forKey: cachedModelsKey) as? [String: [String]] ?? [:]
        return map[endpoint] ?? []
    }

    private static func saveCachedModels(_ ids: [String], for endpoint: String) {
        var map = UserDefaults.standard.dictionary(forKey: cachedModelsKey) as? [String: [String]] ?? [:]
        map[endpoint] = ids
        UserDefaults.standard.set(map, forKey: cachedModelsKey)
    }

    @Published public var favoriteModels: [String] = UserDefaults.standard.stringArray(forKey: "dsbot.favoriteModels") ?? [] {
        didSet { UserDefaults.standard.set(favoriteModels, forKey: Self.favoriteModelsKey) }
    }

    public func isFavoriteModel(_ modelId: String) -> Bool {
        favoriteModels.contains(modelId)
    }

    public func toggleFavoriteModel(_ modelId: String) {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = favoriteModels.firstIndex(of: trimmed) {
            favoriteModels.remove(at: idx)
        } else {
            favoriteModels.insert(trimmed, at: 0)
        }
    }

    @Published public private(set) var modelsCatalogRevision = UUID()

    public func isOfficialEndpoint(_ endpointURL: String?) -> Bool {
        let target = (endpointURL ?? apiBaseURL).trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = target.isEmpty ? apiBaseURL : target
        return (try? ModelProvider(effective).isDeepSeek) == true
    }

    public func orderedAvailableModels(for endpointURL: String? = nil) -> [String] {
        let target = (endpointURL ?? apiBaseURL).trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = target.isEmpty ? apiBaseURL : target
        let official = (try? ModelProvider(effective).isDeepSeek) == true
        let endpointModels: [String] = (effective == apiBaseURL)
            ? models
            : Self.loadCachedModels(for: effective)
        var base: [String] = []
        if official {
            base = [ModelProvider.defaultModel, ModelProvider.thinkingModel, "deepseek-v4-pro"]
            for id in endpointModels where !base.contains(id) {
                base.append(id)
            }
        } else {
            base = endpointModels
        }
        let favSet = Set(favoriteModels)
        let pinned = favoriteModels.filter { base.contains($0) }
        let rest = base.filter { !favSet.contains($0) }
        return pinned + rest
    }

    public var orderedAvailableModels: [String] {
        orderedAvailableModels(for: nil)
    }

    @Published public var apiBaseURL: String = UserDefaults.standard.string(forKey: "dsbot.apiBaseURL") ?? ModelProvider.defaultAddress {
        didSet {
            UserDefaults.standard.set(apiBaseURL, forKey: "dsbot.apiBaseURL")
            models = Self.loadCachedModels(for: apiBaseURL)
            Task { @MainActor [weak self] in
                await self?.syncProviderModelCatalogToDSH()
            }
        }
    }

    public func syncProviderModelCatalogToDSH(on rpc: IPCChannel? = nil) async {
        guard let target = rpc ?? channel else { return }
        let address = apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentModels = usesOfficialModels ? [] : models
        let activeDefaultModel = (bots.first(where: \.isMain)?.model ?? bots.first?.model ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try? await target.request(
            "models.catalog.sync",
            params: [
                "apiBaseURL": address,
                "models": currentModels,
                "defaultModel": activeDefaultModel
            ],
            timeoutSeconds: 15
        )
    }

    public func applyModelToAllBots(_ modelId: String) {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        for index in bots.indices {
            bots[index].model = trimmed
        }
        persistWorkspace()
        Task { @MainActor [weak self] in
            await self?.syncProviderModelCatalogToDSH()
        }
    }

    var usesOfficialModels: Bool { (try? ModelProvider(apiBaseURL).isDeepSeek) == true }

    func modelSelection(_ id: String) -> String { (try? ModelProvider(apiBaseURL).selection(id)) ?? id }

    func saveAPIKey(_ key: String) throws {
        try KeychainBridge().saveModelKey(key, provider: ModelProvider(apiBaseURL))
    }

    func hasSavedAPIKey() async -> Bool {
        guard let provider = try? ModelProvider(apiBaseURL) else { return false }
        return (try? await keychain.modelKey(provider: provider, migrateOfficialKey: migrateOfficialKey)) != nil
    }

    public func restartRuntime(safeMode: Bool = false) async -> String {
        guard let channel else {
            if safeMode { SafeModeBootGuard.shared.requestSafeModeOnNextBoot() }
            await boot()
            if case .failed(let message) = state { return "重启失败：\(message)" }
            guard state == .ready else { return "DSH 运行时正在启动，请稍候。" }
            return isDSHRecoveryMode ? "DSH 已进入恢复模式，第三方插件未加载。" : "DSH 引擎已重启就绪。"
        }
        runtimeRestartInProgress = true
        defer { runtimeRestartInProgress = false }
        effectiveWebSearchSendOriginalQuestion = false
        do {
            let result = try await channel.request("runtime.restart", params: [
                "safeMode": safeMode, "privateBotIds": currentPrivateSessionIDs()
            ], timeoutSeconds: 250)
            guard await syncPrivateSessionAccess(on: channel), self.channel === channel else {
                state = .failed("DSH 已恢复，但私密会话隔离未同步。请重新启动应用。")
                return "DSH 已恢复，但私密会话隔离未同步。请重新启动应用。"
            }
            runtimeRecovering = false
            state = .ready
            await refreshPluginState(on: channel)
            let bootErr = (result["bootError"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if result["safeMode"] as? Bool == true {
                return bootErr.isEmpty
                    ? "DSH 已进入恢复模式，第三方插件未加载。"
                    : "DSH 已进入恢复模式（\(bootErr)），第三方插件未加载。"
            }
            do {
                try await syncLiveRuntimeConfig(on: channel)
            } catch {
                workspaceError = "DSH 已重启，但运行时设置同步失败：\(error.localizedDescription)"
                return "DSH 已重启；运行时设置同步失败，请重新保存设置。"
            }
            if result["rolledBack"] as? Bool == true {
                return bootErr.isEmpty
                    ? "DSH 已重启，但回滚了异常插件变更。"
                    : "插件启动失败已自动回滚：\(bootErr)"
            }
            return "DSH 引擎已重启就绪。"
        } catch {
            return "重启失败：\(error.localizedDescription)"
        }
    }

    public func sqliteDatabaseSizeBytes() -> Int64 {
        let fm = FileManager.default
        let names = ["dsh-sessions.sqlite", "dsh-sessions.sqlite-wal", "dsh-storage.sqlite", "dsh-storage.sqlite-wal"]
        return names.reduce(Int64(0)) { total, name in
            let path = workspace.appendingPathComponent(name).path
            let size = (try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
            return total + size
        }
    }

    public func exportWorkspaceBackupJSON() -> String {
        struct BackupPayload: Encodable {
            let exportedAt: String
            let appVersion: String
            let apiBaseURL: String
            let bots: [BotProfile]
        }
        let payload = BackupPayload(
            exportedAt: ISO8601DateFormatter().string(from: Date()),
            appVersion: appVersion,
            apiBaseURL: apiBaseURL,
            bots: bots
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload) else { return "{}" }
        return SecretRedactor.redactCommonTokens(String(decoding: data, as: UTF8.self))
    }

    public func refreshSessionPersona(botId: String) async -> Bool {
        guard let channel else { return false }
        let prompt = bots.first(where: { $0.id == botId })?.systemPrompt ?? ""
        let res = try? await channel.request(
            "session.refreshPersona",
            params: ["sessionId": botId, "systemPrompt": prompt],
            timeoutSeconds: 10
        )
        return res?["refreshed"] as? Bool == true
    }

    func refreshModels(for endpointURL: String? = nil) async throws -> (latency: Int, count: Int) {
        guard channel != nil else { throw IPCFrameError.channelClosed }
        let requested = (endpointURL ?? apiBaseURL).trimmingCharacters(in: .whitespacesAndNewlines)
        let address = requested.isEmpty ? apiBaseURL : requested
        let result = try await workspaceCapabilities.nativeWorkspaceRequest(method: "models.test", params: ["apiBaseURL": address])
        let ids = result["models"] as? [String] ?? []
        if !ids.isEmpty {
            Self.saveCachedModels(ids, for: address)
            modelsCatalogRevision = UUID()
        }
        if apiBaseURL == address {
            models = ids
            if !usesOfficialModels, let firstCustom = ids.first {
                let officialIds: Set<String> = [
                    ModelProvider.defaultModel,
                    ModelProvider.thinkingModel,
                    "deepseek-v4-pro",
                    "deepseek-chat",
                    "deepseek-reasoner"
                ]
                var migrated = false
                for idx in bots.indices where (bots[idx].providerProfileId ?? "").isEmpty {
                    let cur = bots[idx].model.trimmingCharacters(in: .whitespacesAndNewlines)
                    if (cur.isEmpty || officialIds.contains(cur)) && !ids.contains(cur) {
                        bots[idx].model = firstCustom
                        migrated = true
                    }
                }
                if migrated { persistWorkspace() }
            }
            await syncProviderModelCatalogToDSH()
        }
        return (result["latencyMs"] as? Int ?? 0, ids.count)
    }

    private var channel: IPCChannel?
    private var runtimeReady = false
    private var runtimeStartupError: IPCFrameError?
    private var runtimeReadyContinuation: CheckedContinuation<Void, Error>?
    private var runtimeReadyTimeoutTask: Task<Void, Never>?
    private var runtimeRestartInProgress = false
    private let migrateOfficialKey: Bool
    private let keychain: KeychainBridge
    private let workspaceCapabilities: LocalAgentTransport
    public let workspace: URL
    private let persistQueue = DispatchQueue(label: "io.github.dsbot.workspace.persist", qos: .utility)
    private var persistDebounceWorkItem: DispatchWorkItem?
    private var workspaceReadable = true
    private var uiNotifContinuation: AsyncStream<(String, [String: Any])>.Continuation?

    public init() {
        let workspaceURL = LocalAgentTransport.defaultWorkspace
        workspace = workspaceURL
        let defaults = UserDefaults.standard
        let migrationKey = "dsbot.canMigrateOfficialKey"
        let migrationAllowed: Bool
        if let eligible = defaults.object(forKey: migrationKey) as? Bool {
            migrationAllowed = eligible
        } else {
            let old = defaults.string(forKey: "dsbot.apiBaseURL") ?? ""
            let eligible = (try? ModelProvider(old).isDeepSeek) == true
            defaults.set(eligible, forKey: migrationKey)
            migrationAllowed = eligible
        }
        migrateOfficialKey = migrationAllowed
        let keychainBridge = KeychainBridge()
        keychain = keychainBridge
        workspaceCapabilities = LocalAgentTransport(
            root: workspaceURL,
            keychain: keychainBridge,
            migrateOfficialKey: migrationAllowed
        )
        models = Self.loadCachedModels(for: apiBaseURL)
        workspaceCapabilities.setNativeNotificationHandler { [weak self] method, params in
            Task { @MainActor [weak self] in
                self?.handleNativeApprovalNotification(method: method, params: params)
            }
        }
        NotificationCenter.default.addObserver(
            forName: Notification.Name("dsbot.providerProfileDeleted"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let deletedID = notification.object as? String else { return }
            Task { @MainActor [weak self] in
                self?.clearDanglingProviderProfile(deletedID)
            }
        }
    }

    private func clearDanglingProviderProfile(_ deletedID: String) {
        var changed = false
        for idx in bots.indices where bots[idx].providerProfileId == deletedID {
            bots[idx].providerProfileId = nil
            changed = true
        }
        if changed { persistWorkspace() }
    }

    public func messages(for sessionId: String) -> [ChatMessageItem] {
        let loaded = messagesBySession[sessionId] ?? []
        guard let preview = recoveryPreviews[sessionId],
              !loaded.contains(where: { row in
                  row.id == preview.id || (row.role == "assistant" &&
                      abs(row.timestamp.timeIntervalSince(preview.timestamp)) <= 15 &&
                      row.content == preview.content && row.reasoning == preview.reasoning)
              }) else { return loaded }
        return loaded + [preview]
    }

    public func interruptedRecoveryMessage(for sessionId: String) -> ChatMessageItem? {
        recoveryPreviews[sessionId] ?? (messagesBySession[sessionId] ?? []).last
    }

    public func sessionActivityDate(for sessionId: String) -> Date? {
        let stored = persistedSessionActivityByID[sessionId]
        let loaded = messagesBySession[sessionId]?.last?.timestamp
        switch (stored, loaded) {
        case let (stored?, loaded?): return max(stored, loaded)
        case let (stored?, nil): return stored
        case let (nil, loaded?): return loaded
        case (nil, nil): return nil
        }
    }

    public func botMaxActivityDate(for botId: String) -> Date? {
        let threadIds = BotThreadStore.shared.threads(for: botId, includeArchived: true).map(\.sessionId)
        var latest = sessionActivityDate(for: botId)
        for sid in threadIds {
            if let date = sessionActivityDate(for: sid) {
                latest = max(latest ?? date, date)
            }
        }
        return latest
    }

    public func sessionPreview(for sessionId: String) -> String? {
        let rootBotId = resolveAddress(sessionId)?.botID ?? sessionId
        guard bots.first(where: { $0.id == rootBotId })?.isPrivate != true else { return nil }
        let message = messagesBySession[sessionId]?.last
        if let message,
           let activity = persistedSessionActivityByID[sessionId], activity > message.timestamp,
           let preview = persistedSessionPreviewByID[sessionId] {
            return preview
        }
        if let message, !message.content.isEmpty {
            return message.content
        }
        return persistedSessionPreviewByID[sessionId]
    }

    public func sortBySessionActivity(_ candidates: [BotProfile]) -> [BotProfile] {
        let originalOrder = Dictionary(
            candidates.enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        return candidates.sorted { left, right in
            let leftDate = botMaxActivityDate(for: left.id) ?? .distantPast
            let rightDate = botMaxActivityDate(for: right.id) ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            return originalOrder[left.id, default: 0] < originalOrder[right.id, default: 0]
        }
    }

    public var recentlyActiveBots: [BotProfile] {
        sortBySessionActivity(bots)
    }

    func matchingImportedMessage(botId: String, query: String) -> ChatMessageItem? {
        guard bots.contains(where: { $0.id == botId && !$0.isPrivate }) else { return nil }
        return legacyMessagesBySession[botId]?.last { $0.content.localizedCaseInsensitiveContains(query) }
    }

    public func setAgentPreset(sessionId: String, presetId: String) {
        let rootId = resolveAddress(sessionId)?.botID ?? sessionId
        let presetAllowed = dshAgentPresets.contains(where: { $0.id == presetId && $0.isAvailable })
            || (presetId == "redteam" && redteamStatus.installed)
        guard !isBotStreaming(rootId),
              presetAllowed,
              let index = bots.firstIndex(where: { $0.id == rootId }) else { return }
        guard !(bots[index].isPrivate && presetId == "redteam") else { return }
        let changed = bots[index].agentPreset != presetId
        bots[index].agentPreset = presetId
        if presetId == "redteam" {
            bots[index].redteamToolsEnabled = true
            if bots[index].permissionMode == "readOnly" {
                bots[index].permissionMode = "ask"
            }
            if !redteamModeEnabled || !redteamStatus.redteamModeActive {
                Task { [weak self] in
                    await self?.setRedteamMode(true)
                }
            }
        }
        if changed || presetId == "redteam" {
            persistWorkspace()
            DSHaptics.impact(.light)
        }
    }

    public func setBotRedteamPermissions(
        sessionId: String,
        enabled: Bool,
        writeEnabled: Bool,
        sensitiveEnabled: Bool
    ) {
        let rootId = resolveAddress(sessionId)?.botID ?? sessionId
        guard !isBotStreaming(rootId),
              let index = bots.firstIndex(where: { $0.id == rootId }),
              !bots[index].isPrivate else { return }
        bots[index].redteamToolsEnabled = enabled
        bots[index].redteamWriteEnabled = enabled ? writeEnabled : false
        bots[index].redteamSensitiveDataEnabled = enabled ? sensitiveEnabled : false
        if enabled {
            bots[index].agentPreset = "redteam"
            if bots[index].permissionMode == "readOnly" {
                bots[index].permissionMode = "ask"
            }
            if !redteamModeEnabled || !redteamStatus.redteamModeActive {
                Task { [weak self] in
                    await self?.setRedteamMode(true)
                }
            }
        } else if bots[index].agentPreset == "redteam" {
            bots[index].agentPreset = "standard"
        }
        persistWorkspace()
        DSHaptics.impact(.light)
    }

    public func setPermissionMode(sessionId: String, mode: String) {
        let rootId = resolveAddress(sessionId)?.botID ?? sessionId
        guard ["ask", "autoReview", "readOnly"].contains(mode),
              let index = bots.firstIndex(where: { $0.id == rootId }) else { return }
        // Switching to readOnly still requires an idle bot; ask <-> autoReview can toggle live mid-turn.
        if mode == "readOnly" && isBotStreaming(rootId) { return }
        guard bots[index].permissionMode != mode else { return }
        bots[index].permissionMode = mode
        if mode == "readOnly", bots[index].agentPreset == "redteam" {
            bots[index].agentPreset = "standard"
        }
        persistWorkspace()
        DSHaptics.impact(.light)
        let targetSessionId = sessionId
        Task { [weak self] in
            guard let self else { return }
            _ = try? await self.channel?.request(
                "session.permissionMode.set",
                params: ["sessionId": targetSessionId, "permissionMode": mode],
                timeoutSeconds: 5
            )
            if mode == "autoReview" {
                await self.autoSettlePendingApprovalsForAutoReview(sessionId: targetSessionId)
            }
        }
    }

    public func setReasoningEffort(sessionId: String, effort: String) {
        let rootId = resolveAddress(sessionId)?.botID ?? sessionId
        guard ["low", "medium", "high"].contains(effort),
              let index = bots.firstIndex(where: { $0.id == rootId }) else { return }
        guard bots[index].reasoningEffort != effort else { return }
        bots[index].reasoningEffort = effort
        persistWorkspace()
        DSHaptics.impact(.light)
    }

    /// Rolls back the trailing assistant reply (if any) and the last user message in local session state + SQLite,
    /// returning the user's original prompt so it can be edited and resent cleanly (`rewind`).
    @discardableResult
    public func rewindLastTurn(sessionId: String) async -> String? {
        guard let address = resolveAddress(sessionId) else {
            workspaceError = "无效的会话地址，已拒绝撤回操作。"
            return nil
        }
        let targetId = address.canonicalSessionId
        guard !isSessionStreaming(targetId), var list = messagesBySession[targetId], !list.isEmpty else { return nil }
        guard let lastUserIdx = list.lastIndex(where: { $0.role == "user" }) else { return nil }
        let userText = list[lastUserIdx].content
        if let requested = list[lastUserIdx].sequence {
            guard let cutoff = await truncateConfirmedHistory(sessionId: targetId, requestedSequence: requested),
                  cutoff <= requested else { return nil }
        } else {
            list.removeSubrange(lastUserIdx..<list.count)
            messagesBySession[targetId] = list
        }
        await refreshSessionSummaries()
        return userText
    }

    /// Removes a message, returning success only after authoritative history reconciliation.
    @discardableResult
    public func deleteMessage(sessionId: String, messageId: String) async -> Bool {
        guard let address = resolveAddress(sessionId) else {
            workspaceError = "无效的会话地址，已拒绝删除消息。"
            return false
        }
        let targetId = address.canonicalSessionId
        guard !isSessionStreaming(targetId), var list = messagesBySession[targetId],
              let item = list.first(where: { $0.id == messageId }) else { return false }
        if let removedSeq = item.sequence {
            guard let cutoff = await truncateConfirmedHistory(sessionId: targetId, requestedSequence: removedSeq),
                  cutoff <= removedSeq else { return false }
        } else {
            list.removeAll { $0.id == messageId }
            messagesBySession[targetId] = list
        }
        await refreshSessionSummaries()
        DSHaptics.impact(.light)
        return true
    }

    private func truncateConfirmedHistory(sessionId: String, requestedSequence: Int) async -> Int? {
        guard let channel else { return nil }
        let generation = runtimeGeneration
        do {
            let response = try await channel.request("session.truncateFromSeq", params: [
                "sessionId": sessionId, "sequence": requestedSequence
            ], timeoutSeconds: 15)
            guard generation == runtimeGeneration, response["truncated"] as? Bool == true,
                  let cutoff = response["effectiveFromSeq"] as? Int, cutoff >= 0 else {
                throw IPCFrameError.invalidJSON
            }
            invalidateChatRepair(sessionId)
            historyLoads.removeValue(forKey: sessionId)?.cancel()
            historyEpochs[sessionId] = UUID()
            loadedHistoryIDs.remove(sessionId)
            loadingHistoryIDs.remove(sessionId)
            historyCursors.removeValue(forKey: sessionId)
            if let rows = messagesBySession[sessionId],
               let firstRemoved = rows.firstIndex(where: { $0.sequence.map { $0 >= cutoff } == true }) {
                messagesBySession[sessionId] = Array(rows.prefix(firstRemoved))
            }
            dshToolActivities.removeAll {
                $0.sessionId == sessionId && (($0.callSequence ?? Int.max) >= cutoff || ($0.sequence ?? Int.max) >= cutoff)
            }
            dshApprovalAudits.removeAll { $0.sessionId == sessionId && ($0.sequence ?? Int.max) >= cutoff }
            retireInterruptedRecovery(for: sessionId)
            if cutoff > requestedSequence { workspaceError = "分支继承的会话内容无法删除。" }
            try? await loadSessionHistory(sessionId)
            return cutoff
        } catch {
            workspaceError = "未确认会话日志截断，未移除本地记录：\(error.localizedDescription)"
            return nil
        }
    }

    /// Updates per-Bot disabled tool names (P1-17).
    public func setDisabledTools(botId: String, disabledTools: [String]) {
        guard let index = bots.firstIndex(where: { $0.id == botId }) else { return }
        bots[index].disabledTools = Array(Set(disabledTools)).sorted()
        persistWorkspace()
        schedulePrivateSessionAccessSync()
    }

    public func setBotModel(sessionId: String, model: String) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = bots.firstIndex(where: { $0.id == sessionId }) else { return }
        guard bots[index].model != trimmed else { return }
        bots[index].model = trimmed
        persistWorkspace()
    }

    public func addBot(name: String, roleLabel: String, model: String, systemPrompt: String = "", isPrivate: Bool, isGroup: Bool, permissionMode: String = "ask", agentPreset: String = "standard", redteamToolsEnabled: Bool = false, redteamWriteEnabled: Bool = false, redteamSensitiveDataEnabled: Bool = false) {
        let id = (isGroup ? "grp_" : "bot_") + String(UUID().uuidString.prefix(6)).lowercased()
        let effectiveGroup = isPrivate ? false : isGroup
        let section = isPrivate ? "私密空间" : (effectiveGroup ? "协作群聊" : "核心团队")
        bots.append(BotProfile(id: id, name: name, roleLabel: roleLabel, model: model, systemPrompt: systemPrompt, isPrivate: isPrivate, isGroup: effectiveGroup, section: section, permissionMode: permissionMode, agentPreset: agentPreset, redteamToolsEnabled: redteamToolsEnabled, redteamWriteEnabled: redteamWriteEnabled, redteamSensitiveDataEnabled: redteamSensitiveDataEnabled))
        persistWorkspace()
        schedulePrivateSessionAccessSync()
    }

    /// F2: Returns queued submissions waiting for the next turn in this session.
    public func queuedSubmissions(for sessionId: String) -> [QueueRow] {
        let key = resolveAddress(sessionId)?.canonicalSessionId ?? sessionId
        return queuedSubmissionsBySession[key] ?? []
    }

    /// F2: Appends a message to the session's next-turn queue (strictly in-memory; private sessions never persisted).
    @discardableResult
    public func enqueueMessage(
        sessionId: String,
        text: String,
        rawInputText: String,
        model: String,
        imagePaths: [String] = [],
        attachmentPaths: [String] = [],
        attachments: [String] = []
    ) -> QueueRow? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let address = resolveAddress(sessionId)
        let key = address?.canonicalSessionId ?? sessionId
        let isPrivate = address.flatMap { bot(for: $0)?.isPrivate } ?? false
        let row = QueueRow(
            text: trimmed,
            rawInputText: rawInputText,
            model: model,
            imagePaths: imagePaths,
            attachmentPaths: attachmentPaths,
            attachments: attachments,
            isPrivate: isPrivate
        )
        queuedSubmissionsBySession[key, default: []].append(row)
        DSHaptics.impact(.light)
        return row
    }

    func moveQueuedSubmission(sessionId: String, id: String, direction: Int) {
        guard let key = resolveAddress(sessionId)?.canonicalSessionId, !queueDispatch.isBusy(session: key),
              direction == 1 || direction == -1, var rows = queuedSubmissionsBySession[key],
              let index = rows.firstIndex(where: { $0.id == id }),
              rows.indices.contains(index + direction),
              !isQueueSubmissionUnconfirmed(id),
              !isQueueSubmissionUnconfirmed(rows[index + direction].id) else { return }
        rows.swapAt(index, index + direction)
        queuedSubmissionsBySession[key] = rows
    }

    /// F2: Cancels a queued submission and returns it so the composer can restore its text.
    @discardableResult
    public func cancelQueuedSubmission(sessionId: String, id: String) -> QueueRow? {
        let key = resolveAddress(sessionId)?.canonicalSessionId ?? sessionId
        guard var list = queuedSubmissionsBySession[key],
              let idx = list.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = list.remove(at: idx)
        unconfirmedQueuedSubmissionIDs.remove(removed.id)
        if list.isEmpty {
            queuedSubmissionsBySession.removeValue(forKey: key)
        } else {
            queuedSubmissionsBySession[key] = list
        }
        return removed
    }

    public func isQueueDispatchInFlight(_ sessionId: String) -> Bool {
        let key = resolveAddress(sessionId)?.canonicalSessionId ?? sessionId
        return queueDispatch.isBusy(session: key)
    }

    public func isQueueSubmissionUnconfirmed(_ id: String) -> Bool {
        unconfirmedQueuedSubmissionIDs.contains(id)
    }

    /// Only a definite rejection goes back into the automatic FIFO.
    public func sendNextQueuedSubmission(sessionId: String) async {
        guard let key = resolveAddress(sessionId)?.canonicalSessionId,
              !isSessionStreaming(key), canSendChat,
              let first = queuedSubmissionsBySession[key]?.first,
              !isQueueSubmissionUnconfirmed(first.id),
              queueDispatch.begin(session: key) else { return }
        guard let row = cancelQueuedSubmission(sessionId: key, id: first.id) else {
            _ = queueDispatch.finish(session: key)
            return
        }
        let consumed = await sendMessage(sessionId: key, text: row.text, model: row.model, imagePaths: row.imagePaths,
                                         titleText: row.rawInputText)
        let mayRestore = queueDispatch.finish(session: key)
        if !consumed && mayRestore { queuedSubmissionsBySession[key, default: []].insert(row, at: 0) }
        resumeDeferredQueueAdvance(session: key, allow: consumed && mayRestore)
    }

    /// A text-only queued insertion without a receipt must not replay as a new turn.
    public func steerQueuedSubmission(sessionId: String, id: String) async {
        guard let key = resolveAddress(sessionId)?.canonicalSessionId,
              let index = queuedSubmissionsBySession[key]?.firstIndex(where: { $0.id == id }),
              let candidate = queuedSubmissionsBySession[key]?[index],
              candidate.canSteer, !isQueueSubmissionUnconfirmed(id),
              queueDispatch.begin(session: key) else { return }
        guard let row = cancelQueuedSubmission(sessionId: key, id: id) else {
            _ = queueDispatch.finish(session: key)
            return
        }
        let outcome = await submitSteer(sessionId: key, text: row.text)
        let mayRestore = queueDispatch.finish(session: key)
        if mayRestore && outcome != .accepted {
            if outcome == .uncertain { unconfirmedQueuedSubmissionIDs.insert(row.id) }
            let count = queuedSubmissionsBySession[key]?.count ?? 0
            queuedSubmissionsBySession[key, default: []].insert(row, at: min(index, count))
        }
        resumeDeferredQueueAdvance(session: key, allow: mayRestore && outcome != .uncertain)
    }

    private func advanceQueueAfterCompletion(session: String, generation: UUID) async {
        guard runtimeGeneration == generation, lastCancelledSessionId != session,
              !isSessionStreaming(session), canSendChat,
              queuedSubmissionsBySession[session]?.isEmpty == false else { return }
        if queueDispatch.isBusy(session: session) {
            deferredQueueAdvances[session] = generation
            return
        }
        await sendNextQueuedSubmission(sessionId: session)
    }

    private func resumeDeferredQueueAdvance(session: String, allow: Bool) {
        guard let generation = deferredQueueAdvances.removeValue(forKey: session), allow else { return }
        Task { @MainActor [weak self] in
            await self?.advanceQueueAfterCompletion(session: session, generation: generation)
        }
    }

    /// F2: Clears pending rows and prevents an in-flight failure from restoring them.
    public func clearQueue(for sessionId: String) {
        let key = resolveAddress(sessionId)?.canonicalSessionId ?? sessionId
        queueDispatch.clear(session: key)
        deferredQueueAdvances.removeValue(forKey: key)
        if let rows = queuedSubmissionsBySession.removeValue(forKey: key) {
            unconfirmedQueuedSubmissionIDs.subtract(rows.map(\.id))
        }
    }

    /// F1/F4: Resolves an attached workspace file's local URL under `workspace/files/`.
    public func workspaceFileURL(relativePath: String) -> URL {
        let normalized = relativePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^\./"#, with: "", options: .regularExpression)
        let stripped = normalized.hasPrefix("files/") ? String(normalized.dropFirst("files/".count)) : normalized
        return workspace.appendingPathComponent("files", isDirectory: true)
            .appendingPathComponent(stripped, isDirectory: false)
    }

    /// Resolves any chat Markdown link (`files/...`, `/workspace/...`, `file://...`, `sandbox:/...`, or bare filename)
    /// into an `AttachedWorkspaceFile` inside `workspace/files/` so tapping document links in chat opens `CodeEditorPreviewSheet`.
    public func resolveWorkspaceDocumentURL(from url: URL) -> AttachedWorkspaceFile? {
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "tel" {
            return nil
        }

        let filesRoot = workspace.appendingPathComponent("files", isDirectory: true).standardizedFileURL
        var raw = scheme == "file" ? url.path : url.absoluteString
        raw = raw.removingPercentEncoding ?? raw
        for prefix in ["sandbox://", "sandbox:", "file://"] {
            if raw.lowercased().hasPrefix(prefix) {
                raw = String(raw.dropFirst(prefix.count))
            }
        }
        if let qIdx = raw.firstIndex(of: "?") { raw = String(raw[..<qIdx]) }
        if let hIdx = raw.firstIndex(of: "#") { raw = String(raw[..<hIdx]) }
        raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        var candidateRel: String?
        if let r = raw.range(of: "/Documents/dsh-home/files/") {
            candidateRel = String(raw[r.upperBound...])
        } else if raw.hasPrefix("/workspace/") {
            candidateRel = String(raw.dropFirst("/workspace/".count))
        } else if raw.hasPrefix("workspace/") {
            candidateRel = String(raw.dropFirst("workspace/".count))
        } else if raw.hasPrefix("/files/") {
            candidateRel = String(raw.dropFirst("/files/".count))
        } else if raw.hasPrefix("files/") {
            candidateRel = String(raw.dropFirst("files/".count))
        } else if raw.hasPrefix("./files/") {
            candidateRel = String(raw.dropFirst("./files/".count))
        } else if raw.hasPrefix("./") {
            candidateRel = String(raw.dropFirst(2))
        } else if !raw.hasPrefix("/") {
            candidateRel = raw
        } else if raw.hasPrefix(filesRoot.path + "/") {
            candidateRel = String(raw.dropFirst((filesRoot.path + "/").count))
        }

        guard let rel = candidateRel?.trimmingCharacters(in: CharacterSet(charactersIn: "/")), !rel.isEmpty else {
            return nil
        }

        let candidateURL = filesRoot.appendingPathComponent(rel, isDirectory: false).standardizedFileURL
        guard candidateURL.path.hasPrefix(filesRoot.path + "/") else { return nil }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidateURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return nil
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: candidateURL.path)[.size] as? Int) ?? 0
        return AttachedWorkspaceFile(
            relativePath: rel,
            fileName: candidateURL.lastPathComponent,
            byteCount: size,
            inlineText: nil
        )
    }

    #if canImport(UIKit)
    /// F4: Saves a PencilKit-annotated `UIImage` as PNG into `workspace/files/` and returns an attachment handle.
    public func importMarkedImage(_ image: UIImage, preferredStem: String = "marked") throws -> AttachedWorkspaceFile {
        guard let pngData = image.pngData() else {
            throw NSError(domain: "DSBotMarkup", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法编码标注后的 PNG 图片"])
        }
        let filesDir = workspace.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)
        let preferredName = "\(preferredStem)_markup.png"
        let (targetName, dest) = Self.uniqueDestination(in: filesDir, preferredName: preferredName)
        try pngData.write(to: dest, options: .atomic)
        return AttachedWorkspaceFile(
            relativePath: targetName,
            fileName: targetName,
            byteCount: pngData.count,
            inlineText: nil
        )
    }
    #endif

    @discardableResult
    public func steerActiveTurn(sessionId: String, text: String) async -> Bool {
        await submitSteer(sessionId: sessionId, text: text) == .accepted
    }

    private enum SteerReceipt: Equatable { case accepted, refused, uncertain }

    private func submitSteer(sessionId: String, text: String) async -> SteerReceipt {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let targetId = resolveAddress(sessionId)?.canonicalSessionId,
              let ctx = activeTurnsBySession[targetId], !ctx.sentCancellation,
              !ctx.steeringRequestInFlight, let channel else { return .refused }
        guard ctx.unconfirmedSteerIDs.count < 32 || ctx.unconfirmedSteerIDs[trimmed] != nil else { return .refused }
        let requestId = ctx.unconfirmedSteerIDs[trimmed] ?? UUID().uuidString
        ctx.unconfirmedSteerIDs[trimmed] = requestId
        ctx.steeringRequestInFlight = true
        defer { ctx.steeringRequestInFlight = false }
        do {
            let response = try await channel.request("chat.steer", params: [
                "sessionId": targetId, "turnId": ctx.turnId, "requestId": requestId, "text": trimmed
            ], timeoutSeconds: 10)
            guard let accepted = response["steered"] as? Bool else { return .uncertain }
            ctx.unconfirmedSteerIDs.removeValue(forKey: trimmed)
            guard accepted else { return .refused }
            ctx.streamState.recentSteerNote = trimmed
            DSHaptics.impact(.light)
            return .accepted
        } catch {
            // Never abort a turn or replay a possibly delivered steering request.
            return .uncertain
        }
    }

    /// Refreshes session summaries and cleanly reloads non-private histories modified by Web Workbench or background tasks.
    public func syncFromWebWorkbench() async {
        guard state == .ready else { return }
        await refreshSessionSummaries()
        await refreshPluginState()
        // Mark cached non-private non-streaming sessions stale so returning reloads fresh SQLite truth without blanking the screen.
        let cachedIds = Array(loadedHistoryIDs)
        for cachedId in cachedIds {
            guard !isSessionStreaming(cachedId) else { continue }
            if let address = resolveAddress(cachedId), bot(for: address)?.isPrivate == true { continue }
            loadedHistoryIDs.remove(cachedId)
        }
        if let visibleId = visibleChatSessionId,
           let address = resolveAddress(visibleId),
           !isSessionStreaming(address.canonicalSessionId),
           bot(for: address)?.isPrivate != true {
            try? await loadSessionHistory(address.canonicalSessionId)
        }
    }

    public func importConversation(from url: URL) throws -> BotProfile {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard data.count <= 4 * 1024 * 1024 else {
            throw NSError(domain: "DSBotImport", code: 1, userInfo: [NSLocalizedDescriptionKey: "导入文件超过 4 MB 限制。"])
        }
        let baseName = url.deletingPathExtension().lastPathComponent
        var title = baseName.isEmpty ? "导入会话" : baseName
        var parsed: [(role: String, content: String)] = []

        // Support BotExportPayload config template import directly
        if let exported = try? JSONDecoder().decode(BotExportPayload.self, from: data) {
            let id = "imp_" + String(UUID().uuidString.prefix(6)).lowercased()
            let bot = BotProfile(
                id: id,
                name: String(exported.name.prefix(24)),
                roleLabel: exported.roleLabel,
                model: exported.model,
                systemPrompt: exported.systemPrompt,
                section: "核心团队",
                permissionMode: exported.permissionMode,
                agentPreset: exported.agentPreset,
                reasoningEffort: exported.reasoningEffort,
                disabledTools: exported.disabledTools
            )
            bots.append(bot)
            persistWorkspace()
            return bot
        }

        if let json = try? JSONSerialization.jsonObject(with: data) {
            if let dict = json as? [String: Any] {
                if let t = dict["title"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    title = t
                }
                if let mappingDict = dict["mapping"] as? [String: [String: Any]] {
                    var orderedNodes: [(createTime: Double, role: String, content: String)] = []
                    // Prefer walking parent chain from current_node if available
                    if let currentId = dict["current_node"] as? String, !currentId.isEmpty {
                        var cursor: String? = currentId
                        var chain: [[String: Any]] = []
                        var visited = Set<String>()
                        while let nodeId = cursor, visited.insert(nodeId).inserted, let node = mappingDict[nodeId] {
                            chain.append(node)
                            cursor = node["parent"] as? String
                        }
                        for node in chain.reversed() {
                            if let msg = node["message"] as? [String: Any],
                               let author = msg["author"] as? [String: Any],
                               let role = (author["role"] as? String)?.lowercased(),
                               role == "user" || role == "assistant",
                               let contentObj = msg["content"] as? [String: Any] {
                                let parts = (contentObj["parts"] as? [Any] ?? []).compactMap { $0 as? String }
                                let body = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                                if !body.isEmpty {
                                    parsed.append((role, body))
                                }
                            }
                        }
                    }
                    if parsed.isEmpty {
                        for node in mappingDict.values {
                            if let msg = node["message"] as? [String: Any],
                               let author = msg["author"] as? [String: Any],
                               let role = (author["role"] as? String)?.lowercased(),
                               role == "user" || role == "assistant",
                               let contentObj = msg["content"] as? [String: Any] {
                                let parts = (contentObj["parts"] as? [Any] ?? []).compactMap { $0 as? String }
                                let body = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                                if !body.isEmpty {
                                    let ct = msg["create_time"] as? Double ?? 0
                                    orderedNodes.append((ct, role, body))
                                }
                            }
                        }
                        orderedNodes.sort { $0.createTime < $1.createTime }
                        parsed = orderedNodes.map { ($0.role, $0.content) }
                    }
                }
                if parsed.isEmpty {
                    let rawMsgs = (dict["messages"] as? [[String: Any]]) ?? (dict["mapping"] as? [[String: Any]]) ?? []
                    for m in rawMsgs {
                        let role = ((m["role"] as? String) ?? (m["author"] as? String) ?? "user").lowercased()
                        let content = (m["content"] as? String) ?? (m["text"] as? String) ?? ""
                        if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            parsed.append((role.contains("assistant") || role.contains("bot") ? "assistant" : "user", content))
                        }
                    }
                }
            } else if let arr = json as? [[String: Any]] {
                for m in arr {
                    let role = ((m["role"] as? String) ?? "user").lowercased()
                    let content = (m["content"] as? String) ?? (m["text"] as? String) ?? ""
                    if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        parsed.append((role.contains("assistant") || role.contains("bot") ? "assistant" : "user", content))
                    }
                }
            }
        }

        if parsed.isEmpty, let text = String(data: data, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parsed.append(("user", "以下为导入的外部对话记录（\(title)）：\n\n" + String(text.prefix(40_000))))
        }
        guard !parsed.isEmpty else {
            throw NSError(domain: "DSBotImport", code: 2, userInfo: [NSLocalizedDescriptionKey: "未能在文件中识别到有效对话内容。"])
        }

        let id = "imp_" + String(UUID().uuidString.prefix(6)).lowercased()
        let bot = BotProfile(id: id, name: String(title.prefix(24)), roleLabel: "导入会话 · \(parsed.count) 条消息", model: ModelProvider.defaultModel, section: "核心团队")
        bots.append(bot)
        let items = parsed.prefix(200).map { ChatMessageItem(sessionId: id, role: $0.role, content: $0.content) }
        messagesBySession[id] = items
        legacyMessagesBySession[id] = items
        persistWorkspace()
        return bot
    }

    public func effectiveApiBaseURL(for bot: BotProfile?) -> String {
        if let profileId = bot?.providerProfileId,
           !profileId.isEmpty,
           let profile = ProviderProfileStore.shared.profiles.first(where: { $0.id == profileId }),
           !profile.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return profile.apiBaseURL
        }
        return apiBaseURL
    }

    public func setBotProviderProfile(sessionId: String, profileId: String?) {
        let rootId = resolveAddress(sessionId)?.botID ?? sessionId
        guard let idx = bots.firstIndex(where: { $0.id == rootId }) else { return }
        let normalized = profileId?.trimmingCharacters(in: .whitespacesAndNewlines)
        bots[idx].providerProfileId = (normalized?.isEmpty == true) ? nil : normalized
        if let profileId = bots[idx].providerProfileId,
           let profile = ProviderProfileStore.shared.profiles.first(where: { $0.id == profileId }),
           !profile.defaultModel.isEmpty {
            bots[idx].model = profile.defaultModel
        }
        persistWorkspace()
    }

    /// True means submitted or delivery is uncertain. Only a definitive rejection is safe to retry.
    @discardableResult
    public func sendMessage(sessionId: String, text: String, model: String, imagePaths: [String] = [],
                            titleText: String? = nil) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, canSendChat, let channel else { return false }
        guard trimmed.utf8.count <= 262_144 else {
            setStreamError("消息超过 256 KB。", for: resolveAddress(sessionId)?.canonicalSessionId ?? sessionId)
            return false
        }
        switch CostBudgetGovernor.shared.evaluateCurrentDailySpend() {
        case .block(let reason):
            setStreamError(reason, for: resolveAddress(sessionId)?.canonicalSessionId ?? sessionId)
            DSHaptics.notify(.warning)
            return false
        case .warn(let reason):
            CostBudgetGovernor.shared.activeBudgetWarning = reason
        case .allow:
            CostBudgetGovernor.shared.activeBudgetWarning = nil
        }
        guard let address = resolveAddress(sessionId) else {
            setStreamError("无效的会话地址（\(sessionId)），已拒绝写入。", for: resolveAddress(sessionId)?.canonicalSessionId ?? sessionId)
            DSHaptics.notify(.error)
            return false
        }
        let targetSessionId = address.canonicalSessionId
        guard activeTurnsBySession[targetSessionId] == nil else { return false }
        guard activeTurnsBySession.count < Self.maxConcurrentNativeTurns else {
            setStreamError("当前已有 \(Self.maxConcurrentNativeTurns) 个会话正在并发生成，请等待其中一个完成或停止后再发。", for: targetSessionId)
            DSHaptics.notify(.warning)
            return false
        }
        let generation = runtimeGeneration
        let targetBot = bot(for: address)
        let targetProfile: ProviderProfile? = {
            guard let pid = targetBot?.providerProfileId, !pid.isEmpty else { return nil }
            return ProviderProfileStore.shared.profiles.first(where: { $0.id == pid })
        }()
        var boundRoute = sessionBoundRoutes[targetSessionId]
        if boundRoute == nil, let resolved = await resolveSessionModelRoute(sessionId: targetSessionId, requireExplicit: true),
           !resolved.baseURL.isEmpty {
            let entry = SessionBoundModelRoute(
                providerId: resolved.providerId,
                model: resolved.model,
                baseUrl: resolved.baseURL,
                models: [resolved.model]
            )
            sessionBoundRoutes[targetSessionId] = entry
            boundRoute = entry
        }
        let effectiveURL: String = {
            if let bound = boundRoute, !bound.baseUrl.isEmpty {
                return bound.baseUrl
            }
            return effectiveApiBaseURL(for: targetBot)
        }()
        if activeTurnsBySession.values.contains(where: { $0.effectiveApiBaseURL != effectiveURL }) {
            setStreamError("当前有其他模型服务商地址的会话正在生成，请等待其完成后再并发发送不同服务商的请求。", for: targetSessionId)
            DSHaptics.notify(.warning)
            return false
        }
        if let preset = targetBot?.agentPreset, (preset == "ptc-python" || preset == "cordis"),
           !MemoryGovernor.shared.canAdmitHeavyWork() {
            setStreamError("系统可用内存不足（< 180 MB），已拦截重型工具执行以避免闪退，请关闭其他应用后重试。", for: targetSessionId)
            DSHaptics.notify(.warning)
            return false
        }
        if targetBot?.isPrivate == true,
           !(await syncPrivateSessionAccess(on: channel)) {
            setStreamError("私密会话 Web API 隔离尚未同步；请稍后重试。", for: targetSessionId)
            return false
        }
        guard runtimeGeneration == generation, canSendChat, !Task.isCancelled,
              activeTurnsBySession[targetSessionId] == nil,
              activeTurnsBySession.count < Self.maxConcurrentNativeTurns,
              !activeTurnsBySession.values.contains(where: { $0.effectiveApiBaseURL != effectiveURL }) else { return false }
        if lastCancelledSessionId == targetSessionId { lastCancelledSessionId = nil }
        let turnId = UUID().uuidString
        let resume = (trimmed == "继续" || trimmed == "继续任务") && imagePaths.isEmpty
            ? interruptedTask(for: targetSessionId) : nil
        messagesBySession[targetSessionId, default: []].append(ChatMessageItem(id: turnId, sessionId: targetSessionId, role: "user", content: trimmed))
        persistWorkspace()
        let ctx = ActiveTurnContext(sessionId: targetSessionId, turnId: turnId, effectiveApiBaseURL: effectiveURL, steerNote: nil)
        ctx.restoringTask = resume != nil
        ctx.taskCheckpoint = resume ?? TaskCheckpoint(goal: String(trimmed.prefix(4096)))
        if targetBot?.isPrivate == false, let threadID = address.threadID {
            ctx.pendingTitle = (address.botID, threadID, titleText ?? trimmed,
                                BotThreadStore.shared.titleRevision(botId: address.botID, threadId: threadID))
        }
        ctx.requestedModel = boundRoute?.model ?? model
        activeTurnsBySession[targetSessionId] = ctx
        streamFirstTokenMs = nil
        setStreamError(nil, for: targetSessionId)
        retryFeedbackBySession.removeValue(forKey: targetSessionId)
        syncActiveStreamMirrors()
        DSHaptics.impact(.light)

        ctx.stallWatchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, let active = self.activeTurnsBySession[targetSessionId], active.turnId == turnId else { return }
                let hasPending = self.pendingApprovals.contains { $0.sessionId == targetSessionId }
                    || self.pendingDSHQuestions.contains { $0.sessionId == targetSessionId }
                if hasPending || self.retryRequests[targetSessionId] != nil {
                    active.lastActivityAt = Date()
                    continue
                }
                let hasRunningTool = self.dshToolActivities.contains {
                    $0.sessionId == targetSessionId && $0.turnId == turnId && $0.phase == "started"
                }
                let stallLimitSeconds: TimeInterval = hasRunningTool ? 330 : 90
                if Date().timeIntervalSince(active.lastActivityAt) >= stallLimitSeconds {
                    let message = hasRunningTool
                        ? "工具执行超过 5 分钟未返回结果，正在尝试安全停止，请核对后续写。"
                        : "流式响应超过 90 秒无新数据（网络可能已断开），正在尝试停止，请核对后续写。"
                    self.setStreamError(message, for: targetSessionId)
                    await self.abortActiveTurn(sessionId: targetSessionId)
                    return
                }
            }
        }

        let bot = targetBot
        let legacyHistory = (legacyMessagesBySession[targetSessionId] ?? []).suffix(12).map { message in
            ["role": message.role, "content": String(message.content.prefix(12_000))]
        }
        var pinnedMemoriesText = ""
        if bot?.isPrivate != true {
            let rootBotId = address.botID
            if let memRes = try? await channel.request("memory.journal", params: ["botId": rootBotId], timeoutSeconds: 5),
               let records = memRes["records"] as? [[String: Any]] {
                let pinned = records.filter { ($0["layer"] as? String) == "pinned" }.suffix(12)
                if !pinned.isEmpty {
                    pinnedMemoriesText = pinned.compactMap { row in
                        let title = row["title"] as? String ?? ""
                        let content = row["content"] as? String ?? ""
                        guard !content.isEmpty else { return nil }
                        return title.isEmpty ? "- \(String(content.prefix(400)))" : "- [\(title)] \(String(content.prefix(400)))"
                    }.joined(separator: "\n")
                }
            }
        }
        let effectiveCustomTools = (targetProfile?.supportsTools ?? true) && customTools
        let effectiveSupportsTools = targetProfile?.supportsTools ?? true
        var endpointModels = orderedAvailableModels(for: effectiveURL)
        if let bound = boundRoute {
            for m in bound.models where !endpointModels.contains(m) {
                endpointModels.append(m)
            }
        }
        if !model.isEmpty && !endpointModels.contains(model) {
            endpointModels.insert(model, at: 0)
        }
        var groupContextText = ""
        if bot?.isGroup == true {
            var parts: [String] = []
            let roster = bots.filter { !$0.isPrivate && !$0.isGroup }.prefix(12)
                .map { "- @\($0.name)（\($0.roleLabel)）" }.joined(separator: "\n")
            if !roster.isEmpty {
                parts.append("当前群聊协作团队成员名册：\n\(roster)")
            }
            if let gRes = try? await channel.request("group.state", params: ["groupId": address.botID], timeoutSeconds: 5) {
                if let goals = gRes["goals"] as? [[String: Any]], !goals.isEmpty {
                    let goalLines = goals.prefix(12).compactMap { g -> String? in
                        let title = g["title"] as? String ?? ""
                        let status = g["status"] as? String ?? "open"
                        guard !title.isEmpty else { return nil }
                        return "- [\(status)] \(title)"
                    }.joined(separator: "\n")
                    if !goalLines.isEmpty { parts.append("群目标：\n\(goalLines)") }
                }
                if let todos = gRes["todos"] as? [[String: Any]], !todos.isEmpty {
                    let todoLines = todos.prefix(20).compactMap { t -> String? in
                        let title = t["title"] as? String ?? ""
                        let done = t["done"] as? Bool == true
                        let assignee = t["assignee"] as? String ?? ""
                        guard !title.isEmpty else { return nil }
                        return "- [\(done ? "x" : " ")] \(title)\(assignee.isEmpty ? "" : " (@\(assignee))")"
                    }.joined(separator: "\n")
                    if !todoLines.isEmpty { parts.append("群待办：\n\(todoLines)") }
                }
            }
            groupContextText = parts.joined(separator: "\n\n")
            ctx.groupLeaseWatchdogTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    guard let self, let active = self.activeTurnsBySession[targetSessionId], active.turnId == turnId else { return }
                    let waitingUser = self.pendingApprovals.contains { $0.turnId == turnId }
                        || self.pendingDSHQuestions.contains { $0.turnId == turnId }
                    if waitingUser { continue }
                    let idleSeconds = Date().timeIntervalSince(active.lastActivityAt)
                    if idleSeconds >= 90 {
                        self.setStreamError("群聊编排连续 90 秒无输出（interrupted），已安全中止等待。", for: targetSessionId)
                        await self.abortActiveTurn(sessionId: targetSessionId)
                        return
                    }
                }
            }
        }
        guard activeTurnsBySession[targetSessionId] === ctx, !ctx.sentCancellation else {
            removeUnsubmittedMessage(sessionId: targetSessionId, turnId: turnId)
            return false
        }
        ctx.dispatchStarted = true
        checkpointStreamingDraftIfNeeded(for: ctx, force: true)
        let effectiveRedteam = (bot?.isPrivate != true)
            && ((bot?.redteamToolsEnabled == true) || (bot?.agentPreset == "redteam"))
        if effectiveRedteam && (!redteamModeEnabled || !redteamStatus.redteamModeActive) {
            await setRedteamMode(true)
        }
        do {
            var request: [String: Any] = [
                "sessionId": targetSessionId, "turnId": turnId, "model": boundRoute?.model ?? model, "apiBaseURL": effectiveURL,
                "endpointModels": endpointModels,
                "systemPrompt": bot?.systemPrompt ?? "",
                "pinnedMemories": pinnedMemoriesText,
                "isGroup": bot?.isGroup ?? false,
                "groupContext": groupContextText,
                "agentPreset": bot?.agentPreset ?? "standard", "permissionMode": bot?.permissionMode ?? "ask",
                "reasoningEffort": bot?.reasoningEffort ?? "medium",
                "disabledTools": bot?.disabledTools ?? [],
                "subagentEnabled": subagentEnabled, "webSearchEnabled": webSearchEnabled,
                "customTools": effectiveCustomTools,
                "supportsTools": effectiveSupportsTools,
                "redteamMode": effectiveRedteam,
                "redteamWriteEnabled": effectiveRedteam && (bot?.redteamWriteEnabled ?? false),
                "redteamSensitiveDataEnabled": effectiveRedteam && (bot?.redteamSensitiveDataEnabled ?? false),
                "imagePaths": imagePaths, "interactiveRetry": true,
                "text": trimmed, "legacyHistory": legacyHistory
            ]
            if let resume { request["recovery"] = resume.payload }
            let receipt = try await channel.request("chat.send", params: request,
                timeoutSeconds: resume?.cause == .context ? 75 : 15)
            if receipt["status"] as? String == "aborted" {
                removeUnsubmittedMessage(sessionId: targetSessionId, turnId: turnId)
                return false
            }
            if receipt["status"] as? String == "accepted", receipt["turnId"] as? String == turnId {
                commitPendingThreadTitle(for: ctx)
            }
            // A short turn can finish before the IPC acceptance arrives.
            if activeTurnsBySession[targetSessionId] === ctx, !ctx.interruptionRequested {
                retireInterruptedRecovery(for: targetSessionId)
            }
            return true
        } catch {
            if let frameError = error as? IPCFrameError,
               case .remoteError(let code, _) = frameError, code != -32070 {
                removeUnsubmittedMessage(sessionId: targetSessionId, turnId: turnId)
                if activeTurnsBySession[targetSessionId] === ctx {
                    setStreamError(error.localizedDescription, for: targetSessionId)
                    finishTurn(for: targetSessionId, params: ["status": "rejected"])
                }
                return false
            }
            // Transport loss does not tell us that the model did not receive the turn.
            // Keep observing the original turn; do not release the queue or replay it.
            if activeTurnsBySession[targetSessionId] === ctx, ctx.firstTokenMs == nil,
               retryRequests[targetSessionId] == nil {
                unconfirmedSubmissionSessions.insert(targetSessionId)
            }
            return true
        }
    }

    private func commitPendingThreadTitle(for ctx: ActiveTurnContext) {
        guard let pending = ctx.pendingTitle else { return }
        ctx.pendingTitle = nil
        guard bots.first(where: { $0.id == pending.botID })?.isPrivate == false else { return }
        BotThreadStore.shared.autoTitleThreadIfPlaceholder(
            botId: pending.botID, threadId: pending.threadID, firstUserText: pending.text,
            expectedRevision: pending.revision
        )
    }

    private func removeUnsubmittedMessage(sessionId: String, turnId: String) {
        guard messagesBySession[sessionId]?.contains(where: { $0.id == turnId && $0.sequence == nil }) == true else { return }
        messagesBySession[sessionId]?.removeAll { $0.id == turnId && $0.sequence == nil }
        persistWorkspace()
    }

    /// Executes a real DSH slash command (`/compact`, `/plan`, etc.) via `ctx.commands.execute`
    /// instead of sending the slash text as a normal chat prompt.
    @discardableResult
    public func executeSlashCommand(sessionId: String, commandLine: String) async throws -> String {
        guard state == .ready, let channel else { throw IPCFrameError.channelClosed }
        guard let address = resolveAddress(sessionId) else {
            throw NSError(domain: "DSBotCommand", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效的会话地址"])
        }
        let targetId = address.canonicalSessionId
        let response = try await channel.request("command.execute", params: [
            "sessionId": targetId,
            "commandLine": commandLine,
        ], timeoutSeconds: 65)
        loadedHistoryIDs.remove(targetId)
        messagesBySession[targetId] = nil
        try? await loadSessionHistory(targetId)
        await refreshSessionSummaries()
        return response["result"] as? String ?? ""
    }

    /// Ensures an `ios:<sessionId>` header exists in SQLite, is attached to the default workspace,
    /// and carries a readable title before deep-linking into the Web Workbench.
    public func ensureSessionWebReady(sessionId: String, title: String) async {
        guard state == .ready, let channel else { return }
        guard let address = resolveAddress(sessionId), bot(for: address)?.isPrivate != true else { return }
        _ = try? await channel.request("session.ensureWebReady", params: [
            "sessionId": address.canonicalSessionId,
            "title": title,
        ], timeoutSeconds: 15)
    }

    public func refreshRedteamStatus() async {
        guard let rpc = rpc() else { return }
        if let res = try? await rpc.request("redteam.status", timeoutSeconds: 15) {
            redteamStatus = RedteamPluginStatus(res)
            if let synced = try? await rpc.request("redteam.setWebPermissions", params: [
                "read": redteamWebReadEnabled,
                "write": redteamWebWriteEnabled,
                "sensitive": redteamWebSensitiveEnabled
            ], timeoutSeconds: 15) {
                redteamStatus = RedteamPluginStatus(synced)
            }
            if redteamModeEnabled && redteamStatus.installed && !redteamStatus.redteamModeActive {
                if let mounted = try? await rpc.request("redteam.setMode", params: ["enabled": true], timeoutSeconds: 30) {
                    redteamStatus = RedteamPluginStatus(mounted)
                    if let channel { await loadDSHAgentPresets(on: channel) }
                }
            }
        }
    }

    private func synchronizeRedteamHost(on rpc: IPCChannel) async {
        do {
            let permissions = try await rpc.request("redteam.setWebPermissions", params: [
                "read": redteamWebReadEnabled,
                "write": redteamWebWriteEnabled,
                "sensitive": redteamWebSensitiveEnabled
            ], timeoutSeconds: 15)
            redteamStatus = RedteamPluginStatus(permissions)
            if redteamModeEnabled {
                let backoffNs: [UInt64] = [0, 400_000_000, 1_000_000_000]
                var lastMountError: Error?
                for (attempt, delay) in backoffNs.enumerated() {
                    if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
                    do {
                        let mounted = try await rpc.request("redteam.setMode", params: ["enabled": true], timeoutSeconds: 30)
                        redteamStatus = RedteamPluginStatus(mounted)
                        lastMountError = nil
                        if redteamStatus.toolCount > 0 || !redteamStatus.installed { break }
                    } catch {
                        lastMountError = error
                        if attempt == backoffNs.count - 1 {
                            throw error
                        }
                    }
                }
                if let lastMountError {
                    throw lastMountError
                }
                // F7: 挂载“成功”但注册为 0 项不是成功——Swift 开关会以为红队已开，
                // 内核却没挂上，静默分叉。显式抛错，让调用方看到。
                if redteamStatus.toolCount == 0 && redteamStatus.installed {
                    throw IPCFrameError.remoteError(code: -32000, message: "红队工具挂载后注册为 0 项")
                }
                await loadDSHAgentPresets(on: rpc)
            }
        } catch {
            pluginStatus = "同步 dsh-purge-safe iOS 权限失败：\(error.localizedDescription)"
        }
    }

    public func setRedteamMode(_ enabled: Bool) async {
        let previous = redteamModeEnabled
        redteamModeEnabled = enabled
        guard let rpc = rpc() else { return }
        do {
            let res = try await rpc.request("redteam.setMode", params: ["enabled": enabled], timeoutSeconds: 30)
            redteamStatus = RedteamPluginStatus(res)
            if let synced = try? await rpc.request("redteam.setWebPermissions", params: [
                "read": redteamWebReadEnabled,
                "write": redteamWebWriteEnabled,
                "sensitive": redteamWebSensitiveEnabled
            ], timeoutSeconds: 15) {
                redteamStatus = RedteamPluginStatus(synced)
            }
            if let channel { await loadDSHAgentPresets(on: channel) }
            pluginStatus = enabled
                ? (redteamStatus.toolCount > 0 ? "红队演练模式已开启（已挂载 \(redteamStatus.toolCount) 个工具）" : "红队演练模式已开启")
                : "红队演练模式已关闭"
        } catch {
            redteamModeEnabled = previous
            pluginStatus = "切换红队模式失败：\(error.localizedDescription)"
        }
    }

    public func setRedteamWebPermissions(readEnabled: Bool? = nil, writeEnabled: Bool? = nil, sensitiveEnabled: Bool? = nil) async {
        let previous = (redteamWebReadEnabled, redteamWebWriteEnabled, redteamWebSensitiveEnabled)
        if let readEnabled { redteamWebReadEnabled = readEnabled }
        if let writeEnabled { redteamWebWriteEnabled = writeEnabled }
        if let sensitiveEnabled { redteamWebSensitiveEnabled = sensitiveEnabled }
        if !redteamWebReadEnabled {
            redteamWebWriteEnabled = false
            redteamWebSensitiveEnabled = false
        }
        guard let rpc = rpc() else { return }
        do {
            let result = try await rpc.request("redteam.setWebPermissions", params: [
                "read": redteamWebReadEnabled,
                "write": redteamWebWriteEnabled,
                "sensitive": redteamWebSensitiveEnabled
            ], timeoutSeconds: 15)
            redteamStatus = RedteamPluginStatus(result)
        } catch {
            redteamWebReadEnabled = previous.0
            redteamWebWriteEnabled = previous.1
            redteamWebSensitiveEnabled = previous.2
            pluginStatus = "更新 Web 演练台权限失败：\(error.localizedDescription)"
        }
    }

    public func applyLiveRuntimeConfig() async -> String {
        guard let channel else { return "已保存到本地，等待 DSH 运行时就绪后生效。" }
        guard !isStreaming else { return "当前会话仍在运行，结束后再保存运行时设置。" }
        effectiveWebSearchSendOriginalQuestion = false
        do {
            try await syncLiveRuntimeConfig(on: channel)
            return "已通过 Cordis 热更新生效（无需重启）。"
        } catch {
            effectiveWebSearchSendOriginalQuestion = false
            return "已保存到本地，热更新失败：\(error.localizedDescription)"
        }
    }

    private func syncLiveRuntimeConfig(on rpc: IPCChannel) async throws {
        effectiveWebSearchSendOriginalQuestion = false
        subagentMaxDepth = min(3, max(0, subagentMaxDepth))
        subagentMaxActive = min(8, max(1, subagentMaxActive))
        webSearchCount = min(20, max(1, webSearchCount))
        let result = try await rpc.request("runtime.config.update", params: [
            "subagentMaxDepth": subagentMaxDepth,
            "subagentMaxActive": subagentMaxActive,
            "subagentModelSelection": subagentModelSelection,
            "webSearchCount": webSearchCount,
            "webSearchSendOriginalQuestion": webSearchSendOriginalQuestion
        ], timeoutSeconds: 30)
        guard result["ok"] as? Bool == true,
              let applied = result["config"] as? [String: Any] else {
            throw IPCFrameError.remoteError(code: -32000, message: "DSH 未确认应用运行时设置。")
        }
        effectiveWebSearchSendOriginalQuestion = applied["webSearchSendOriginalQuestion"] as? Bool ?? false
        guard
              applied["subagentMaxDepth"] as? Int == subagentMaxDepth,
              applied["subagentMaxActive"] as? Int == subagentMaxActive,
              applied["subagentModelSelection"] as? Bool == subagentModelSelection,
              applied["webSearchCount"] as? Int == webSearchCount,
              applied["webSearchSendOriginalQuestion"] as? Bool == webSearchSendOriginalQuestion else {
            throw IPCFrameError.remoteError(code: -32000, message: "DSH 未确认应用全部运行时设置。")
        }
        workspaceError = nil
        await syncProviderModelCatalogToDSH(on: rpc)
    }

    public func updateBot(id: String, name: String, roleLabel: String, model: String, systemPrompt: String = "", permissionMode: String? = nil, agentPreset: String? = nil, reasoningEffort: String? = nil, redteamToolsEnabled: Bool? = nil, redteamWriteEnabled: Bool? = nil, redteamSensitiveDataEnabled: Bool? = nil) {
        guard let idx = bots.firstIndex(where: { $0.id == id }) else { return }
        bots[idx].name = name
        bots[idx].roleLabel = roleLabel
        bots[idx].model = model
        bots[idx].systemPrompt = systemPrompt
        if let permissionMode { bots[idx].permissionMode = permissionMode }
        if let reasoningEffort, ["low", "medium", "high"].contains(reasoningEffort) {
            bots[idx].reasoningEffort = reasoningEffort
        }
        let botIsStreaming = isBotStreaming(id)
        if botIsStreaming,
           (redteamToolsEnabled != nil || redteamWriteEnabled != nil || redteamSensitiveDataEnabled != nil) {
            pluginStatus = "当前 Bot 正在执行；红队权限会在本轮完成后修改。"
        } else {
            if let redteamToolsEnabled {
                bots[idx].redteamToolsEnabled = !bots[idx].isPrivate && redteamToolsEnabled
                if !bots[idx].redteamToolsEnabled {
                    bots[idx].redteamWriteEnabled = false
                    bots[idx].redteamSensitiveDataEnabled = false
                }
            }
            if let redteamWriteEnabled {
                bots[idx].redteamWriteEnabled = !bots[idx].isPrivate && bots[idx].redteamToolsEnabled && redteamWriteEnabled
            }
            if let redteamSensitiveDataEnabled {
                bots[idx].redteamSensitiveDataEnabled = !bots[idx].isPrivate && bots[idx].redteamToolsEnabled && redteamSensitiveDataEnabled
            }
        }
        if let agentPreset, agentPreset != bots[idx].agentPreset {
            if !dshAgentPresets.contains(where: { $0.id == agentPreset && $0.isAvailable }) {
                pluginStatus = "所选 DSH 模式不可用；请刷新运行时模式列表后重试。"
            } else if bots[idx].isPrivate && agentPreset == "redteam" {
                pluginStatus = "私密会话禁止使用红队模式。"
            } else if botIsStreaming {
                pluginStatus = "当前 Bot 正在生成；请等待本轮完成后再切换模式。"
            } else {
                bots[idx].agentPreset = agentPreset
            }
        }
        persistWorkspace()
        DSHaptics.notify(.success)
    }

    public func setRedteamPermissions(sessionId: String, toolsEnabled: Bool? = nil, writeEnabled: Bool? = nil, sensitiveDataEnabled: Bool? = nil) {
        let rootId = resolveAddress(sessionId)?.botID ?? sessionId
        guard let index = bots.firstIndex(where: { $0.id == rootId }) else { return }
        guard !isBotStreaming(rootId) else {
            pluginStatus = "当前 Bot 正在执行；红队权限会在本轮完成后修改。"
            return
        }
        guard !bots[index].isPrivate else {
            bots[index].redteamToolsEnabled = false
            bots[index].redteamWriteEnabled = false
            bots[index].redteamSensitiveDataEnabled = false
            persistWorkspace()
            pluginStatus = "私密会话禁止使用 dsh-purge-safe 红队工具。"
            return
        }
        if let toolsEnabled {
            bots[index].redteamToolsEnabled = toolsEnabled
            if !toolsEnabled {
                bots[index].redteamWriteEnabled = false
                bots[index].redteamSensitiveDataEnabled = false
            }
        }
        if let writeEnabled {
            bots[index].redteamWriteEnabled = bots[index].redteamToolsEnabled && writeEnabled
        }
        if let sensitiveDataEnabled {
            bots[index].redteamSensitiveDataEnabled = bots[index].redteamToolsEnabled && sensitiveDataEnabled
        }
        if bots[index].agentPreset == "redteam", !bots[index].redteamToolsEnabled {
            bots[index].agentPreset = "standard"
        }
        persistWorkspace()
    }

    public func retryModelStep(sessionId: String, requestId: String) async {
        guard retryRequests[sessionId] == requestId,
              let ctx = activeTurnsBySession[sessionId], !ctx.sentCancellation,
              submittingRetryIDs.insert(requestId).inserted else { return }
        defer { submittingRetryIDs.remove(requestId) }
        retryFeedbackBySession.removeValue(forKey: sessionId)
        do {
            guard let channel else { throw IPCFrameError.channelClosed }
            let receipt = try await channel.request("chat.retry", params: [
                "sessionId": sessionId, "turnId": ctx.turnId, "requestId": requestId
            ], timeoutSeconds: 10)
            guard let accepted = receipt["accepted"] as? Bool else { throw IPCFrameError.invalidJSON }
            guard activeTurnsBySession[sessionId] === ctx, !ctx.sentCancellation,
                  retryRequests[sessionId] == requestId else { return }
            retryRequests.removeValue(forKey: sessionId)
            retryErrorReasons.removeValue(forKey: sessionId)
            retryFeedbackBySession[sessionId] = accepted ? .accepted : .expired
            ctx.lastActivityAt = Date()
            if accepted {
                ctx.streamState.resetStepClock()
            }
        } catch {
            if activeTurnsBySession[sessionId] === ctx, !ctx.sentCancellation,
               retryRequests[sessionId] == requestId {
                retryFeedbackBySession[sessionId] = .unconfirmed
            }
        }
    }

    public func regenerateLastReply(sessionId: String, model: String) async {
        guard state == .ready else { return }
        guard let address = resolveAddress(sessionId) else {
            workspaceError = "无效的会话地址，已拒绝重新生成。"
            return
        }
        let targetId = address.canonicalSessionId
        guard !isSessionStreaming(targetId) else { return }
        guard let prompt = await rewindLastTurn(sessionId: targetId) else { return }
        await sendMessage(sessionId: targetId, text: prompt, model: model)
    }

    public func exportSessionMarkdown(sessionId: String, botName: String) async throws -> String {
        guard let address = resolveAddress(sessionId) else {
            throw NSError(domain: "DSBotSession", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效的会话地址，已拒绝导出。"])
        }
        let targetId = address.canonicalSessionId
        guard let rpc = rpc() else { throw IPCFrameError.channelClosed }
        let payload = try await rpc.request("session.history.markdown", params: ["sessionId": targetId], timeoutSeconds: 30)
        guard let markdown = payload["markdown"] as? String else { throw IPCFrameError.invalidJSON }
        let formatter = ISO8601DateFormatter()
        let legacy = (legacyMessagesBySession[targetId] ?? []).map { message in
            let speaker = message.role == "user" ? "用户" : "助手"
            return "## \(speaker) · \(formatter.string(from: message.timestamp))\n\n\(message.content)\n\n"
        }.joined()
        return "# DS Bot 会话导出：\(botName)\n\n" + legacy + markdown
    }

    func loadFullHistoryMessage(_ preview: ChatMessageItem) async throws -> (content: String, reasoning: String) {
        guard let sequence = preview.sequence, let rpc = rpc() else { throw IPCFrameError.channelClosed }
        let response = try await rpc.request("session.history.message", params: [
            "sessionId": preview.sessionId, "sequence": sequence
        ])
        guard response["id"] as? String == preview.id, let content = response["content"] as? String else {
            throw IPCFrameError.invalidJSON
        }
        return (content, response["reasoning"] as? String ?? "")
    }

    public struct AttachedWorkspaceFile: Identifiable, Equatable, Sendable {
        public var id: String { relativePath }
        public let relativePath: String
        public let fileName: String
        public let byteCount: Int
        public let inlineText: String?

        public func promptPrefix() -> String {
            if let inlineText, !inlineText.isEmpty {
                return "[附件文件：files/\(relativePath)（\(byteCount) 字节）]\n```\n\(inlineText)\n```\n\n"
            }
            return "[附件文件：files/\(relativePath)（\(byteCount) 字节，已存入工作区，可使用 read 或 python_exec 查看）]\n\n"
        }
    }

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "bmp", "tif", "tiff", "gif"
    ]

    private static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "json", "jsonl", "yaml", "yml", "xml", "csv", "tsv", "log",
        "swift", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "html", "htm", "css", "scss",
        "sql", "sh", "bash", "zsh", "toml", "ini", "cfg", "conf", "env", "c", "h", "cpp", "hpp",
        "m", "mm", "go", "rs", "java", "kt", "rb", "php", "pl", "r", "lua", "dart", "vue", "svelte",
        "dockerfile", "makefile", "gitignore", "properties", "gradle", "plist", "svg", "tex"
    ]

    private static func sanitizeAttachmentFilename(_ rawName: String, fallbackExt: String = "bin") -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmed.unicodeScalars.map { scalar -> Character in
            if scalar == "/" || scalar == "\\" || scalar == "\0" || scalar.value < 0x20 || scalar.value == 0x7F {
                return "_"
            }
            if scalar == ":" || scalar == "*" || scalar == "?" || scalar == "\"" || scalar == "<" || scalar == ">" || scalar == "|" {
                return "_"
            }
            return Character(scalar)
        }
        var cleaned = String(filtered).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: ".")
        }
        if cleaned.count > 120 {
            let ext = (cleaned as NSString).pathExtension
            let stem = (cleaned as NSString).deletingPathExtension
            let maxStem = max(16, 115 - ext.count)
            cleaned = ext.isEmpty ? String(stem.prefix(120)) : "\(String(stem.prefix(maxStem))).\(ext)"
        }
        if cleaned.isEmpty {
            return "attachment_\(UUID().uuidString.prefix(6)).\(fallbackExt)"
        }
        return cleaned
    }

    private static func uniqueDestination(in filesDir: URL, preferredName: String) -> (name: String, url: URL) {
        var targetName = preferredName
        var dest = filesDir.appendingPathComponent(targetName, isDirectory: false)
        if FileManager.default.fileExists(atPath: dest.path) {
            let stem = (preferredName as NSString).deletingPathExtension
            let ext = (preferredName as NSString).pathExtension
            let suffix = String(UUID().uuidString.prefix(6)).lowercased()
            targetName = ext.isEmpty ? "\(stem)_\(suffix)" : "\(stem)_\(suffix).\(ext)"
            dest = filesDir.appendingPathComponent(targetName, isDirectory: false)
        }
        return (targetName, dest)
    }

    private static func extractInlinePreview(at dest: URL, byteCount: Int) -> String? {
        let inlineLimit = 24_576
        let ext = dest.pathExtension.lowercased()
        if ext == "pdf" {
            return extractPDFText(at: dest, maxChars: inlineLimit)
        }
        if imageExtensions.contains(ext) {
            if let data = try? Data(contentsOf: dest, options: .mappedIfSafe) {
                return extractImageOCRText(from: data, maxChars: inlineLimit)
            }
            return nil
        }
        // Read up to inlineLimit bytes for text/code files (or small text files of any extension)
        if textExtensions.contains(ext) || byteCount <= inlineLimit {
            guard let handle = try? FileHandle(forReadingFrom: dest) else { return nil }
            defer { try? handle.close() }
            let slice = (try? handle.read(upToCount: inlineLimit)) ?? Data()
            guard !slice.isEmpty else { return nil }
            let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            let decoded: String? = {
                if !slice.contains(0), let utf8 = String(data: slice, encoding: .utf8) { return utf8 }
                if !slice.contains(0), let gb = String(data: slice, encoding: gb18030) { return gb }
                if let utf16 = String(data: slice, encoding: .utf16) { return utf16 }
                return nil
            }()
            if let decoded {
                if byteCount > slice.count {
                    return decoded + "\n...[已截断，完整内容请使用 read 或 python_exec 查看]"
                }
                return decoded
            }
        }
        return nil
    }

    public static let supportedImportContentTypes: [UTType] = [
        .item, .data, .content, .directory, .folder, .package,
        .plainText, .text, .utf8PlainText, .sourceCode, .pdf, .image, .audio, .movie, .archive
    ]

#if DSBOT_ISH_RUNTIME_ENABLED
    private static func validateImportContainsNoSymbolicLinks(at root: URL) throws {
        var pending = [root]
        while let url = pending.popLast() {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else {
                throw IPCFrameError.remoteError(
                    code: -32602,
                    message: "导入内容包含符号链接。iSH 项目目录暂不接受符号链接。"
                )
            }
            guard values.isDirectory == true else { continue }
            pending.append(contentsOf: try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            ))
        }
    }
#endif

    public func importFileToWorkspace(from sourceURL: URL) throws -> AttachedWorkspaceFile {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let maxInMemoryCopyBytes = 16 * 1024 * 1024
        let maxImageDirectBytes = 4 * 1024 * 1024
        let filesDir = workspace.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)

        func performImport(from readableURL: URL) throws -> AttachedWorkspaceFile {
            let values = try? readableURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
#if DSBOT_ISH_RUNTIME_ENABLED
            try Self.validateImportContainsNoSymbolicLinks(at: readableURL)
#endif
            let isDir = values?.isDirectory == true
            let rawSize = values?.fileSize ?? 0

            let sourceExt = readableURL.pathExtension.lowercased()
            let isImage = !isDir && Self.imageExtensions.contains(sourceExt)
            let modelVisionExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif"]
            let needsJPEGNormalization = isImage
                && (!modelVisionExtensions.contains(sourceExt) || rawSize > maxImageDirectBytes)
            var preferredName = Self.sanitizeAttachmentFilename(
                readableURL.lastPathComponent.isEmpty ? sourceURL.lastPathComponent : readableURL.lastPathComponent,
                fallbackExt: isDir ? "" : (sourceExt.isEmpty ? "txt" : sourceExt)
            )
            if isDir && preferredName.hasSuffix(".") {
                preferredName.removeLast()
            }

            if isDir {
                let (targetName, dest) = Self.uniqueDestination(in: filesDir, preferredName: preferredName)
                try FileManager.default.copyItem(at: readableURL, to: dest)
                let itemCount = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).count) ?? 0
                return AttachedWorkspaceFile(
                    relativePath: targetName,
                    fileName: targetName,
                    byteCount: rawSize,
                    inlineText: "[已导入目录：files/\(targetName)（共 \(itemCount) 项，可使用 glob / read 查看）]"
                )
            }

            if needsJPEGNormalization {
                guard let downsampled = MemoryGovernor.downsampleImage(
                    at: readableURL, maxPixelSize: 1568, compressionQuality: 0.82
                ), !downsampled.isEmpty else {
                    throw IPCFrameError.remoteError(code: -32603, message: "无法将所选图片转换为可识别的 JPEG 附件，请换一张图片后重试。")
                }
                let stem = (preferredName as NSString).deletingPathExtension
                preferredName = "\(stem).jpg"
                let (targetName, dest) = Self.uniqueDestination(in: filesDir, preferredName: preferredName)
                try downsampled.write(to: dest, options: .atomic)
                let inlineText = Self.extractInlinePreview(at: dest, byteCount: downsampled.count)
                return AttachedWorkspaceFile(relativePath: targetName, fileName: targetName, byteCount: downsampled.count, inlineText: inlineText)
            }

            let (targetName, dest) = Self.uniqueDestination(in: filesDir, preferredName: preferredName)
            // For files <= 16 MB, read & atomically write to avoid Cocoa error 257 on external FileProviders.
            // For larger files, copyItem streams on disk without spiking iOS Jetsam memory.
            if rawSize <= maxInMemoryCopyBytes, let data = try? Data(contentsOf: readableURL, options: .mappedIfSafe) {
                try data.write(to: dest, options: .atomic)
                let inlineText = Self.extractInlinePreview(at: dest, byteCount: data.count)
                return AttachedWorkspaceFile(relativePath: targetName, fileName: targetName, byteCount: data.count, inlineText: inlineText)
            }

            do {
                try FileManager.default.copyItem(at: readableURL, to: dest)
            } catch {
                // Chunked stream copy fallback for large files from restrictive FileProviders
                guard let input = InputStream(url: readableURL),
                      let output = OutputStream(url: dest, append: false) else {
                    throw error
                }
                input.open()
                output.open()
                defer {
                    input.close()
                    output.close()
                }
                var buffer = [UInt8](repeating: 0, count: 65_536)
                while input.hasBytesAvailable {
                    let readCount = input.read(&buffer, maxLength: buffer.count)
                    if readCount < 0 { throw input.streamError ?? error }
                    if readCount == 0 { break }
                    var written = 0
                    while written < readCount {
                        let w = buffer.withUnsafeBytes { ptr -> Int in
                            guard let base = ptr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return -1 }
                            return output.write(base.advanced(by: written), maxLength: readCount - written)
                        }
                        if w <= 0 { throw output.streamError ?? error }
                        written += w
                    }
                }
            }
            let copiedAttrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
            let finalSize = (copiedAttrs?[.size] as? Int) ?? rawSize
            let inlineText = Self.extractInlinePreview(at: dest, byteCount: finalSize)
            return AttachedWorkspaceFile(relativePath: targetName, fileName: targetName, byteCount: finalSize, inlineText: inlineText)
        }

        var coordinatorError: NSError?
        var importError: Error?
        var importedFile: AttachedWorkspaceFile?

        // Use default options ([]) so iOS materializes iCloud Drive / third-party FileProvider items before reading.
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: sourceURL, options: [], error: &coordinatorError) { coordinatedURL in
            do {
                importedFile = try performImport(from: coordinatedURL)
            } catch {
                importError = error
            }
        }

        if let importedFile { return importedFile }
        // Fallback: some transient Inbox / FileProvider URLs succeed on direct read even if coordination errored.
        if let direct = try? performImport(from: sourceURL) {
            return direct
        }
        if let importError { throw importError }
        if let coordinatorError { throw coordinatorError }
        throw IPCFrameError.remoteError(code: -32603, message: "无法读取所选文件，请重试。")
    }

    public func importRawDataToWorkspace(_ data: Data, suggestedName: String) throws -> AttachedWorkspaceFile {
        let filesDir = workspace.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)
        let ext = (suggestedName as NSString).pathExtension
        let preferredName = Self.sanitizeAttachmentFilename(suggestedName, fallbackExt: ext.isEmpty ? "txt" : ext)
        let (targetName, dest) = Self.uniqueDestination(in: filesDir, preferredName: preferredName)
        try data.write(to: dest, options: .atomic)
        let inlineText = Self.extractInlinePreview(at: dest, byteCount: data.count)
        return AttachedWorkspaceFile(relativePath: targetName, fileName: targetName, byteCount: data.count, inlineText: inlineText)
    }

    private static func extractPDFText(at url: URL, maxChars: Int) -> String? {
        #if canImport(PDFKit)
        guard let doc = PDFDocument(url: url) else { return nil }
        var buffer = ""
        let pageCap = min(doc.pageCount, 30)
        for index in 0..<pageCap {
            if let pageText = doc.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !pageText.isEmpty {
                if !buffer.isEmpty { buffer += "\n\n" }
                buffer += pageText
                if buffer.count >= maxChars { break }
            }
        }
        guard !buffer.isEmpty else { return nil }
        return String(buffer.prefix(maxChars))
        #else
        return nil
        #endif
    }

    private static func extractImageOCRText(from data: Data, maxChars: Int) -> String? {
        #if canImport(Vision) && canImport(UIKit)
        return autoreleasepool {
            let cgImage: CGImage? = {
                #if canImport(ImageIO)
                let createOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                if let source = CGImageSourceCreateWithData(data as CFData, createOpts as CFDictionary) {
                    let thumbOpts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceThumbnailMaxPixelSize: 2048,
                    ]
                    if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
                        return thumb
                    }
                }
                #endif
                return UIImage(data: data)?.cgImage
            }()
            guard let cgImage else { return nil }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return joined.isEmpty ? nil : String(joined.prefix(maxChars))
            } catch {
                return nil
            }
        }
        #else
        return nil
        #endif
    }

    public func deleteBot(id: String) {
        guard let target = bots.first(where: { $0.id == id }), !target.isMain else { return }
        var deletedSessionIds = BotThreadStore.shared.threads(for: id, includeArchived: true).map(\.sessionId)
        if !deletedSessionIds.contains(id) { deletedSessionIds.append(id) }
        if target.isPrivate {
            var privateTombstones = Set(UserDefaults.standard.stringArray(forKey: "dsbot.privateSessionTombstones") ?? [])
            privateTombstones.insert(id)
            for sid in deletedSessionIds { privateTombstones.insert(sid) }
            UserDefaults.standard.set(privateTombstones.sorted(), forKey: "dsbot.privateSessionTombstones")
        }
        bots.removeAll { $0.id == id }
        BotThreadStore.shared.removeAllThreads(for: id)
        for sid in deletedSessionIds {
            if isSessionStreaming(sid) {
                Task { [weak self] in await self?.abortActiveTurn(sessionId: sid) }
            }
            discardSessionHistoryCache(sid)
            retireInterruptedRecovery(for: sid)
            persistedSessionIDs.remove(sid)
            persistedSessionActivityByID.removeValue(forKey: sid)
            persistedSessionPreviewByID.removeValue(forKey: sid)
            legacyMessagesBySession.removeValue(forKey: sid)
        }
        Task { [weak self] in
            await self?.syncPrivateSessionAccess()
            for sid in deletedSessionIds {
                await self?.deleteDSHSession(sid)
            }
        }
        persistWorkspace()
        DSHaptics.impact(.medium)
    }

    public func boot() async {
        guard state != .starting, state != .ready else { return }
        state = .starting
        runtimeReady = false
        runtimeStartupError = nil
        runtimeReadyContinuation = nil
        runtimeReadyTimeoutTask?.cancel()
        runtimeReadyTimeoutTask = nil
        workspaceError = nil
        do {
            try loadPersistedWorkspace()
            let privateIds = Self.privateSessionIDs(
                bots: bots,
                tombstones: UserDefaults.standard.stringArray(forKey: "dsbot.privateSessionTombstones") ?? []
            )
            // Sync POSIX/ICU TZ before starting in-process NodeMobile so Node's
            // Intl/session header matches iOS TimeZone.current instead of ICU's
            // compile-time America/Chicago fallback.
            setenv("TZ", TimeZone.current.identifier, 1)
            tzset()
            let safeModeBoot = SafeModeBootGuard.shared.beginBootAttempt()
            let transport = try NodeRuntimeTransport.prepare(
                apiBaseURL: apiBaseURL,
                privateSessionIDs: privateIds,
                safeMode: safeModeBoot
            )
            let rpc = IPCChannel(transport: transport)
            channel = rpc
            await rpc.onClose { [weak self, weak rpc] in
                Task { @MainActor [weak self, weak rpc] in
                    guard let self, let rpc, self.channel === rpc else { return }
                    await ARM64GuestPTYWebTerminal.shared.closeAll()
                    await EmbeddedPythonRunner.shared.cancelPackageUpdates()
                    await LinuxPTYRuntimeRegistry.shared.stop()
                    guard self.channel === rpc else { return }
                    self.effectiveWebSearchSendOriginalQuestion = false
                    self.runtimeRecovering = false
                    self.resolveRuntimeReadiness(.channelClosed)
                    guard self.state == .ready else { return }
                    self.recordRuntimeEvidence(.channelClosed)
                    for ctx in self.activeTurnsBySession.values {
                        let sId = ctx.sessionId
                        let tId = ctx.turnId
                        Task {
                            await self.workspaceCapabilities.cancelNativeTool(
                                botId: sId,
                                turnId: tId,
                                pythonCanceller: { botId, turnId in
                                    await EmbeddedPythonRunner.shared.cancel(sessionID: botId, turnID: turnId)
                                },
                                terminalCanceller: { botId, turnId in
                                    await ARM64GuestPTYCommandRunner.shared.cancel(sessionID: botId, turnID: turnId)
                                    await ARM64GuestPTYAgentSessions.shared.cancel(sessionID: botId, turnID: turnId)
                                }
                            )
                        }
                    }
                    self.approvalReceiptErrors.removeAll()
                    self.pendingApprovals.removeAll()
                    self.questionReceiptErrors.removeAll()
                    self.pendingDSHQuestions.removeAll()
                    let message = "内嵌 DSH 运行时已退出，请重新启动应用。"
                    if !self.activeTurnsBySession.isEmpty {
                        for sId in Array(self.activeTurnsBySession.keys) {
                            self.setStreamError(message, for: sId)
                            self.runtimeInterruptedSessions.insert(sId)
                            self.finishTurn(for: sId, params: ["status": "error", "interruptedByRuntime": true])
                        }
                    }
                    self.state = .failed(message)
                }
            }
            await registerUINotifications(on: rpc)
            await registerRuntimeBridge(on: rpc)
            transport.launch()
            try await waitForRuntimeReady(timeoutSeconds: 120)
            await syncPrivateSessionAccess(on: rpc)
            let readiness = try await rpc.request("agent.info", timeoutSeconds: 10)
            guard try EmbeddedRuntimeManifest.load().matches(readiness) else { throw IPCFrameError.invalidJSON }
            if let dsh = readiness["dshVersion"] as? String, let node = readiness["nodeVersion"] as? String {
                embeddedRuntimeLabel = "DSH \(dsh) · Node \(node)"
            }
            await loadDSHAgentPresets(on: rpc)
            await loadDSHSessions(on: rpc)
            if readiness["safeMode"] as? Bool == true {
                effectiveWebSearchSendOriginalQuestion = false
            } else {
                do {
                    try await syncLiveRuntimeConfig(on: rpc)
                    workspaceError = nil
                } catch {
                    effectiveWebSearchSendOriginalQuestion = false
                    workspaceError = "DSH 运行时设置同步失败：\(error.localizedDescription)"
                }
            }
            await refreshPluginState(on: rpc)
            await synchronizeRedteamHost(on: rpc)
            MemoryGovernor.shared.onPressureTrim = { [weak self] tier in
                Task { @MainActor in
                    self?.trimMemoryCachesForPressure(tier: tier)
                }
            }
            TriEngineMemoryArbiter.shared.onEvictionActions = { [weak self] actions in
                guard let self else { return }
                let tier = MemoryGovernor.shared.tier.rawValue
                if let rpcChannel = self.channel {
                    _ = try? await rpcChannel.request(
                        "runtime.memory.evict",
                        params: [
                            "tier": tier,
                            "preserveSessionIds": Array(self.activeTurnsBySession.keys),
                            "terminateJsSandboxWorkers": actions.contains(.terminateJsSandboxWorkers)
                        ],
                        timeoutSeconds: 3
                    )
                }
                if actions.contains(.gcNativePython(clearSessions: true)) {
                    await EmbeddedPythonRunner.shared.triggerMemoryRelief(clearSessions: true)
                } else if actions.contains(.gcNativePython(clearSessions: false)) {
                    await EmbeddedPythonRunner.shared.triggerMemoryRelief(clearSessions: false)
                }
                if actions.contains(.flushIshCaches) {
                    _ = self.apkOverlayManager.evictZeroRefOverlays()
                    await ARM64GuestPTYWebTerminal.shared.closeAll()
                    await ARM64GuestPTYAgentSessions.shared.pruneIdleSessions(forceAll: true)
                }
                if actions.contains(.abortNonPrimaryTurns) {
                    let primaryId = self.visibleChatSessionId
                    for sId in Array(self.activeTurnsBySession.keys) where sId != primaryId {
                        await self.abortActiveTurn(sessionId: sId)
                    }
                }
            }
            MemoryGovernor.shared.onCriticalPressure = { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    self.trimMemoryCachesForPressure()
                    await EmbeddedPythonRunner.shared.triggerMemoryRelief(clearSessions: true)
                    await ARM64GuestPTYWebTerminal.shared.closeAll()
                    await ARM64GuestPTYAgentSessions.shared.pruneIdleSessions(forceAll: true)
                    await LinuxPTYRuntimeRegistry.shared.stop()
                    if !self.activeTurnsBySession.isEmpty {
                        for sId in Array(self.activeTurnsBySession.keys) {
                            self.setStreamError("系统内存紧张，已安全暂停当前生成以保护进度。", for: sId)
                            await self.abortActiveTurn(sessionId: sId)
                        }
                    }
                }
            }
            SafeModeBootGuard.shared.markBootReady()
            startupWaitingPlugins = []
            state = .ready
        } catch {
            resolveRuntimeReadiness(.remoteError(code: -32000, message: error.localizedDescription))
            uiNotifContinuation?.finish()
            if let channel { await channel.close() }
            self.channel = nil
            state = .failed(error.localizedDescription)
        }
    }

    /// Reclaims SwiftUI render caches, inactive session transcripts, excess tool/audit records,
    /// and notifies the embedded NodeMobile/DSH runtime to checkpoint SQLite and shed idle caches.
    public func trimMemoryCachesForPressure(tier: MemoryPressureTier = .warning) {
        DSMarkdownText.clearRenderCache()
        if let rpcChannel = channel {
            let availableMB = MemoryGovernor.shared.snapshot.availableMB
            Task {
                _ = try? await rpcChannel.request(
                    "runtime.memory_pressure",
                    params: ["tier": tier.rawValue, "availableMB": availableMB],
                    timeoutSeconds: 3
                )
            }
        }
        var keepIds = Set(activeTurnsBySession.keys)
        if let visibleChatSessionId { keepIds.insert(visibleChatSessionId) }
        for sessionId in Array(messagesBySession.keys) where !keepIds.contains(sessionId) {
            messagesBySession.removeValue(forKey: sessionId)
            historyWindowCounts.removeValue(forKey: sessionId)
            loadedHistoryIDs.remove(sessionId)
            historyCursors.removeValue(forKey: sessionId)
        }
        for sessionId in keepIds { compactOldToolActivityPayloads(sessionId: sessionId, keepRecent: 12) }
        if dshToolActivities.count > 120 {
            let protected = dshToolActivities.filter { keepIds.contains($0.sessionId) }
            let hidden = dshToolActivities.filter { !keepIds.contains($0.sessionId) }
            let capacity = max(0, 120 - protected.count)
            let evictedSessions = Set(hidden.prefix(max(0, hidden.count - capacity)).map(\.sessionId))
            for sessionId in evictedSessions {
                historyLoads.removeValue(forKey: sessionId)?.cancel()
                historyEpochs[sessionId] = UUID()
                loadedHistoryIDs.remove(sessionId)
                loadingHistoryIDs.remove(sessionId)
                historyCursors.removeValue(forKey: sessionId)
            }
            dshToolActivities = Array(hidden.suffix(capacity)) + protected
        }
        if dshApprovalAudits.count > 100 {
            let protected = dshApprovalAudits.filter { keepIds.contains($0.sessionId) }
            let others = dshApprovalAudits.filter { !keepIds.contains($0.sessionId) }.suffix(max(0, 100 - protected.count))
            dshApprovalAudits = Array(others) + protected
        }
    }

    public func cancelBackgroundGraceSuspend() {
        backgroundGraceTask?.cancel()
        backgroundGraceTask = nil
    }

    public func enterBackgroundWithGrace(
        remainingTime: @escaping @MainActor () -> TimeInterval = { .infinity },
        onComplete: @escaping @MainActor () -> Void = {}
    ) {
        cancelBackgroundGraceSuspend()
        var privateSessionIDs: [String] = []
        for (sId, ctx) in activeTurnsBySession {
            let isPrivate = resolveAddress(sId).flatMap(bot(for:))?.isPrivate == true
            flushPendingStreamBuffers(for: sId)
            if isPrivate {
                ctx.interruptionRequested = true
                checkpointStreamingDraftIfNeeded(for: ctx, force: true, interrupted: true)
                privateSessionIDs.append(sId)
            } else {
                checkpointStreamingDraftIfNeeded(for: ctx, force: true)
            }
        }
        backgroundGraceTask = Task { @MainActor [weak self] in
            guard let self else {
                onComplete()
                return
            }
            defer { self.backgroundGraceTask = nil }
            for sId in privateSessionIDs {
                await self.abortActiveTurn(sessionId: sId)
                if self.activeTurnsBySession[sId] != nil {
                    self.lastCancelledSessionId = sId
                    self.finishTurn(for: sId, params: ["status": "aborted", "interruptedByRuntime": true])
                }
            }
            await self.flushWorkspacePersistence()
            guard !Task.isCancelled else {
                onComplete()
                return
            }
            if !self.activeTurnsBySession.isEmpty {
                for _ in 0..<18 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard !Task.isCancelled else {
                        onComplete()
                        return
                    }
                    if self.activeTurnsBySession.isEmpty || remainingTime() < 8.0 {
                        break
                    }
                }
            }
            guard !Task.isCancelled else {
                onComplete()
                return
            }
            await self.suspendForBackground()
            onComplete()
        }
    }

    public func suspendForBackground() async {
        cancelBackgroundGraceSuspend()
        runtimeSuspended = true
        recordRuntimeEvidence(.backgroundSuspend)
        await flushWorkspacePersistence()
        guard runtimeSuspended, let channel else { return }
        let suspendedSnapshots = activeTurnsBySession.map { ($0.key, $0.value.turnId) }
        if !suspendedSnapshots.isEmpty {
            for ctx in activeTurnsBySession.values {
                ctx.sentCancellation = true
                ctx.interruptionRequested = true
                flushPendingStreamBuffers(for: ctx.sessionId)
                checkpointStreamingDraftIfNeeded(for: ctx, force: true, interrupted: true)
            }
            approvalReceiptErrors.removeAll()
            pendingApprovals.removeAll()
            questionReceiptErrors.removeAll()
            pendingDSHQuestions.removeAll()
        }
        _ = try? await channel.request("agent.suspend", timeoutSeconds: 12)
        for (sId, tId) in suspendedSnapshots {
            if activeTurnsBySession[sId]?.turnId == tId {
                lastCancelledSessionId = sId
                finishTurn(for: sId, params: ["status": "aborted", "interruptedByRuntime": true])
            }
        }
        await drainCheckpointWrites()
    }

    private func drainCheckpointWrites() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            persistQueue.async { done.resume() }
        }
    }

    public func resumeFromBackground() async {
        let wasWaitingInGrace = (backgroundGraceTask != nil)
        cancelBackgroundGraceSuspend()
        MemoryGovernor.shared.refreshSnapshot()
        recordRuntimeEvidence(.foregroundResume)
        if !runtimeSuspended && wasWaitingInGrace && !activeTurnsBySession.isEmpty
            && !activeTurnsBySession.values.contains(where: \.sentCancellation) {
            return
        }
        runtimeSuspended = false
        guard let channel else { return }
        _ = try? await channel.request("agent.resume", timeoutSeconds: 5)
        do {
            let health = try await channel.request("runtime.health", timeoutSeconds: 4)
            let isHealthy = health["ok"] as? Bool == true
            let webPort = health["webPort"] as? Int ?? 0
            let webAlive = webPort == 0 || (health["webServerAlive"] as? Bool ?? true)
            let activeTurns = health["activeTurns"] as? Int ?? 0
            if !activeTurnsBySession.isEmpty && (activeTurns == 0 || activeTurnsBySession.values.allSatisfy(\.sentCancellation)) {
                let stuckIds = Array(activeTurnsBySession.keys)
                for sId in stuckIds {
                    finishTurn(for: sId, params: ["status": "aborted"])
                    loadedHistoryIDs.remove(sId)
                    try? await loadSessionHistory(sId)
                }
            }
            if (!isHealthy || !webAlive), state == .ready, !isStreaming {
                _ = await restartRuntime()
            }
        } catch {
            if !activeTurnsBySession.isEmpty {
                for sId in Array(activeTurnsBySession.keys) {
                    finishTurn(for: sId, params: ["status": "aborted"])
                }
            }
            if state == .ready, !isStreaming {
                _ = await restartRuntime()
            }
        }
    }

    public func abortActiveTurn(sessionId: String? = nil) async {
        let targetSessionId = sessionId ?? streamingSessionId
        guard let targetSessionId, let ctx = activeTurnsBySession[targetSessionId] else { return }
        let turnId = ctx.turnId
        if ctx.sentCancellation {
            // Second tap on Stop or already-cancelled turn: force-unblock UI and preserve partial text.
            lastCancelledSessionId = targetSessionId
            finishTurn(for: targetSessionId, params: ["status": "aborted"])
            return
        }
        ctx.sentCancellation = true
        ctx.pendingReasoningBuffer = ""
        ctx.pendingContentBuffer = ""
        ctx.flushScheduled = false
        ctx.streamFlushEpoch &+= 1
        ctx.streamState.sealLastSegmentIfNeeded()
        retryRequests.removeValue(forKey: targetSessionId)
        retryErrorReasons.removeValue(forKey: targetSessionId)
        retryFeedbackBySession.removeValue(forKey: targetSessionId)
        ctx.streamState.phase = .cancelling
        approvalReceiptErrors.subtract(pendingApprovals.lazy.filter { $0.turnId == turnId }.map(\.id))
        pendingApprovals.removeAll { $0.turnId == turnId }
        questionReceiptErrors.subtract(pendingDSHQuestions.lazy.filter { $0.turnId == turnId }.map(\.id))
        pendingDSHQuestions.removeAll { $0.turnId == turnId }
        do {
            let response = try await channel?.request("chat.abort", params: ["turnId": turnId], timeoutSeconds: 5)
            if response?["aborted"] as? Bool != true, activeTurnsBySession[targetSessionId]?.turnId == turnId {
                finishTurn(for: targetSessionId, params: ["status": "aborted"])
            }
        } catch {
            if activeTurnsBySession[targetSessionId]?.turnId == turnId {
                setStreamError(error.localizedDescription, for: targetSessionId)
                finishTurn(for: targetSessionId, params: ["status": "aborted"])
            }
        }
    }

    public func respondToApproval(id: String, approved: Bool, sessionLease: Bool = false) async {
        guard let approval = pendingApprovals.first(where: { $0.id == id }) else { return }
        await settleApproval(approval, approved: approved, sessionLease: sessionLease)
    }

    @discardableResult
    private func settleApproval(_ approval: PendingApproval, approved: Bool, sessionLease: Bool = false) async -> Bool {
        let id = approval.id
        guard !inFlightRequestIDs.contains(id), !resolvedRequestIDs.contains(id),
              let ctx = activeTurnsBySession[approval.sessionId],
              ctx.turnId == approval.turnId, !ctx.sentCancellation else { return false }
        inFlightRequestIDs.insert(id)
        defer { inFlightRequestIDs.remove(id) }
        approvalReceiptErrors.remove(id)
        var params: [String: Any] = [
            "approvalId": id, "turnId": approval.turnId, "sessionId": approval.sessionId, "approved": approved
        ]
        if sessionLease && !Self.requiresExplicitApproval(approval) { params["outcome"] = "allowed-session" }
        do {
            let receipt: [String: Any]
            if approval.isDSH {
                guard let channel else { throw IPCFrameError.channelClosed }
                receipt = try await channel.request("approval.respond", params: params, timeoutSeconds: 10)
            } else {
                receipt = try await workspaceCapabilities.nativeWorkspaceRequest(method: "approval.respond", params: params)
            }
            guard let found = receipt["found"] as? Bool else { throw IPCFrameError.invalidJSON }
            closeApproval(id)
            return found
        } catch {
            guard activeTurnsBySession[approval.sessionId] === ctx, !ctx.sentCancellation,
                  !resolvedRequestIDs.contains(id) else { return false }
            // A transport error must not turn a silently handled request into an approval card.
            if pendingApprovals.contains(where: { $0.id == id }) {
                approvalReceiptErrors.insert(id)
            }
            return false
        }
    }

    private func closeApproval(_ id: String) {
        approvalReceiptErrors.remove(id)
        if resolvedRequestIDs.count > 500 { resolvedRequestIDs.removeAll(keepingCapacity: true) }
        resolvedRequestIDs.insert(id)
        guard let closed = pendingApprovals.first(where: { $0.id == id }) else { return }
        pendingApprovals.removeAll { $0.id == id }
        if let state = activeTurnsBySession[closed.sessionId]?.streamState,
           case .awaitingApproval = state.phase {
            if let next = pendingApprovals.first(where: { $0.turnId == closed.turnId }) {
                state.phase = .awaitingApproval(next.tool)
            } else {
                state.phase = .connecting
                state.liveToolSummary = nil
            }
        }
    }

    public func respondToDSHQuestion(id: String, answers: [[String: Any]]) async {
        guard !inFlightRequestIDs.contains(id), !resolvedRequestIDs.contains(id) else { return }
        guard let question = pendingDSHQuestions.first(where: { $0.id == id }),
              let ctx = activeTurnsBySession[question.sessionId],
              question.turnId == ctx.turnId, !ctx.sentCancellation else {
            pendingDSHQuestions.removeAll { $0.id == id }
            return
        }
        inFlightRequestIDs.insert(id)
        defer { inFlightRequestIDs.remove(id) }
        questionReceiptErrors.remove(id)
        do {
            guard let channel else { throw IPCFrameError.channelClosed }
            let receipt = try await channel.request("user-question.respond", params: [
                "questionId": id, "turnId": question.turnId, "sessionId": question.sessionId, "answers": answers
            ], timeoutSeconds: 10)
            guard let found = receipt["found"] as? Bool else { throw IPCFrameError.invalidJSON }
            if !found { workspaceError = "该提问请求已失效或已被其他入口处理。" }
            if resolvedRequestIDs.count > 500 { resolvedRequestIDs.removeAll(keepingCapacity: true) }
            resolvedRequestIDs.insert(id)
            pendingDSHQuestions.removeAll { $0.id == id }
        } catch {
            if pendingDSHQuestions.contains(where: { $0.id == id }) { questionReceiptErrors.insert(id) }
        }
    }

    public func rpc() -> HostRPC? {
        guard state == .ready, let channel else { return nil }
        return HostRPC(channel: channel, workspace: workspaceCapabilities)
    }

    /// Only the Keychain key for the global endpoint or an explicitly saved ProviderProfile is released to Node.
    private func configuredCredentialProvider(_ params: [String: Any]) throws -> ModelProvider {
        let configured = try ModelProvider(apiBaseURL)
        if let requestedRaw = params["apiBaseURL"] as? String {
            let requested = try ModelProvider(requestedRaw)
            if requested.baseURL == configured.baseURL {
                return configured
            }
            let allowedProfileURLs = ProviderProfileStore.shared.profiles.compactMap {
                try? ModelProvider($0.apiBaseURL).baseURL
            }
            if allowedProfileURLs.contains(requested.baseURL) {
                return requested
            }
            throw IPCFrameError.remoteError(code: -32003, message: "凭据只提供给当前设置或已保存档案的服务地址。")
        }
        return configured
    }

    public func refreshPluginState() async {
        guard let channel else { return }
        await refreshPluginState(on: channel)
    }

    public func setPluginStatus(_ value: String) {
        pluginStatus = value
    }

    public func discoverPlugins(query: String = "", forceRefresh: Bool = false, nextPage: Bool = false) async {
        guard let channel else { return }
        if nextPage && (isLoadingPlugins || pluginCatalog.count >= pluginCatalogTotal || query != pluginCatalogQuery) { return }
        let request = UUID()
        pluginCatalogRequest = request
        pluginCatalogQuery = query
        if !nextPage {
            pluginCatalog = []
            pluginCatalogTotal = 0
        }
        isLoadingPlugins = true
        defer { if pluginCatalogRequest == request { isLoadingPlugins = false } }
        do {
            let result = try await channel.request("plugins.catalog.search", params: [
                "query": query, "offset": pluginCatalog.count, "limit": 80, "refresh": forceRefresh
            ], timeoutSeconds: 35)
            guard pluginCatalogRequest == request else { return }
            pluginCatalog += Self.decodeRows(result["plugins"], as: DSHPluginCatalogItem.self)
            pluginSourceName = result["source"] as? String
            pluginCatalogTotal = result["total"] as? Int ?? pluginCatalog.count
        } catch {
            if pluginCatalogRequest == request { pluginStatus = error.localizedDescription }
        }
    }

    private func invalidatePluginCatalog() {
        pluginCatalogRequest = UUID()
        isLoadingPlugins = false
        pluginCatalog = []
        pluginCatalogTotal = 0
        pluginSourceName = nil
    }

    public func setPluginSourceEnabled(id: String, enabled: Bool) async {
        guard let channel else { return }
        do {
            let result = try await channel.request("plugins.sources.enable", params: ["id": id, "enabled": enabled])
            pluginSources = Self.decodeRows(result["sources"], as: DSHPluginSource.self)
            invalidatePluginCatalog()
            if enabled {
                pluginStatus = "索引源已启用，正在读取插件目录…"
                await discoverPlugins(forceRefresh: true)
            } else {
                pluginStatus = "索引源已停用。"
            }
        } catch { pluginStatus = error.localizedDescription }
    }

    public func addPluginSource(url: String) async {
        guard let channel else { return }
        do {
            let result = try await channel.request("plugins.sources.add", params: ["url": url])
            pluginSources = Self.decodeRows(result["sources"], as: DSHPluginSource.self)
            pluginStatus = "已添加索引源；默认关闭，启用后才能浏览。"
        } catch { pluginStatus = error.localizedDescription }
    }

    public func removePluginSource(id: String) async {
        guard let channel else { return }
        do {
            let result = try await channel.request("plugins.sources.remove", params: ["id": id])
            pluginSources = Self.decodeRows(result["sources"], as: DSHPluginSource.self)
            pluginStatus = "已移除自定义索引源。"
        } catch { pluginStatus = error.localizedDescription }
    }

    public func installPlugin(_ item: DSHPluginCatalogItem) async {
        guard item.installable, let channel else { return }
        pluginInstallStage = "正在准备下载 \(item.name)@\(item.version)…"
        pluginStatus = "正在下载并检查 \(item.name)@\(item.version)…"
        defer { pluginInstallStage = "" }
        do {
            let outcome = try await channel.request("plugins.install.npm", params: [
                "name": item.name, "version": item.version, "sourceId": item.sourceId
            ], timeoutSeconds: 180)
            await refreshPluginState(on: channel)
            pluginStatus = try await pluginMutationStatus(outcome, on: channel, applied: "\(item.name) 已安装并启用。")
        } catch { pluginStatus = error.localizedDescription }
    }

    public func installGithubPlugin(url: String) async {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let channel else { return }
        pluginInstallStage = "正在连接 GitHub 获取 \(trimmed)…"
        pluginStatus = "正在从 GitHub 下载并检查 \(trimmed)…"
        defer { pluginInstallStage = "" }
        do {
            let outcome = try await channel.request("plugins.install.github", params: [
                "url": trimmed
            ], timeoutSeconds: 180)
            let name = outcome["name"] as? String ?? trimmed
            await refreshPluginState(on: channel)
            pluginStatus = try await pluginMutationStatus(outcome, on: channel, applied: "\(name) 已从 GitHub 安装并启用。")
        } catch { pluginStatus = error.localizedDescription }
    }

    public func setPluginEnabled(_ plugin: DSHInstalledPlugin, enabled: Bool) async {
        guard let channel else { return }
        do {
            let outcome = try await channel.request("plugins.enable", params: ["name": plugin.name, "enabled": enabled], timeoutSeconds: 60)
            await refreshPluginState(on: channel)
            let applied = enabled ? "\(plugin.name) 已启用。" : "\(plugin.name) 已停用。"
            pluginStatus = try await pluginMutationStatus(outcome, on: channel, applied: applied)
        } catch { pluginStatus = error.localizedDescription }
    }

    public func setBuiltinPluginEnabled(_ plugin: DSHBuiltinPluginItem, enabled: Bool) async {
        guard let channel else { return }
        do {
            let outcome = try await channel.request("plugins.builtin.setEnabled", params: ["name": plugin.name, "enabled": enabled], timeoutSeconds: 30)
            await refreshPluginState(on: channel)
            let applied = enabled ? "内置插件 \(plugin.name) 已启用。" : "内置插件 \(plugin.name) 已停用。"
            pluginStatus = try await pluginMutationStatus(outcome, on: channel, applied: applied)
        } catch {
            // m4: RPC 失败时先刷新回真实状态，开关才不会停在错的位置上。
            await refreshPluginState(on: channel)
            pluginStatus = error.localizedDescription
        }
    }

    public func removePlugin(_ plugin: DSHInstalledPlugin) async {
        guard let channel else { return }
        do {
            let outcome = try await channel.request("plugins.remove", params: ["name": plugin.name], timeoutSeconds: 60)
            await refreshPluginState(on: channel)
            pluginStatus = try await pluginMutationStatus(outcome, on: channel, applied: "\(plugin.name) 已卸载。")
        } catch { pluginStatus = error.localizedDescription }
    }

    public func disableAllThirdPartyPlugins() async {
        guard let channel else { return }
        do {
            let outcome = try await channel.request("plugins.disableAll", timeoutSeconds: 60)
            await refreshPluginState(on: channel)
            let count = outcome["disabledCount"] as? Int ?? 0
            pluginStatus = try await pluginMutationStatus(outcome, on: channel, applied: "已停用 \(count) 个第三方插件。")
        } catch {
            pluginStatus = "停用全部第三方插件失败：\(error.localizedDescription)"
        }
    }

    public func loadPluginConfig(name: String) async throws -> String {
        guard let channel else { throw IPCFrameError.channelClosed }
        let res = try await channel.request("plugins.config.get", params: ["name": name], timeoutSeconds: 15)
        let config = res["config"] as? [String: Any] ?? [:]
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    public func savePluginConfig(name: String, jsonText: String) async throws -> String {
        guard let channel else { throw IPCFrameError.channelClosed }
        let trimmed = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.isEmpty ? "{}" : trimmed
        guard let data = raw.data(using: .utf8),
              let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw IPCFrameError.remoteError(code: -32602, message: "配置必须是合法的 JSON 对象（例如 {}）。")
        }
        let outcome = try await channel.request("plugins.config.set", params: ["name": name, "config": parsed], timeoutSeconds: 15)
        let msg = outcome["restartRequired"] as? Bool == true
            ? "配置已保存，重启 DSH 引擎后生效。"
            : "配置已保存。"
        pluginStatus = msg
        return msg
    }

    public func installLocalPlugin(from url: URL) async {
        guard let channel else { return }
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        pluginInstallStage = "正在读取本地插件包…"
        defer { pluginInstallStage = "" }
        let importRoot = workspace.appendingPathComponent("plugin-imports", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: importRoot, withIntermediateDirectories: true)
            let lowerName = url.lastPathComponent.lowercased()
            let suffix: String
            if lowerName.hasSuffix(".tar.gz") { suffix = ".tar.gz" }
            else if lowerName.hasSuffix(".tgz") { suffix = ".tgz" }
            else { suffix = "" }
            let staged = importRoot.appendingPathComponent(UUID().uuidString + suffix, isDirectory: suffix.isEmpty)
            var coordError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { coordinatedURL in
                do {
                    try FileManager.default.copyItem(at: coordinatedURL, to: staged)
                } catch {
                    copyError = error
                }
            }
            if let coordError { throw coordError }
            if let copyError { throw copyError }
            defer { try? FileManager.default.removeItem(at: staged) }
            pluginStatus = "正在检查本地 DSH 插件…"
            let outcome = try await channel.request("plugins.install.local", params: ["path": staged.path], timeoutSeconds: 120)
            await refreshPluginState(on: channel)
            pluginStatus = try await pluginMutationStatus(outcome, on: channel, applied: "本地插件已安装并启用。")
        } catch { pluginStatus = error.localizedDescription }
    }

    private func pluginMutationStatus(_ outcome: [String: Any], on channel: IPCChannel, applied: String) async throws -> String {
        guard outcome["restartRequired"] as? Bool == true else { return applied }
        pluginStatus = "正在重启 DSH 引擎并检查插件。"
        runtimeRestartInProgress = true
        defer { runtimeRestartInProgress = false }
        effectiveWebSearchSendOriginalQuestion = false
        let result = try await channel.request("runtime.restart", params: [
            "privateBotIds": currentPrivateSessionIDs()
        ], timeoutSeconds: 250)
        guard await syncPrivateSessionAccess(on: channel), self.channel === channel else {
            let message = "DSH 已重启，但私密会话隔离未同步。"
            if self.channel === channel { state = .failed(message) }
            throw IPCFrameError.remoteError(code: -32000, message: message)
        }
        runtimeRecovering = false
        let bootErr = (result["bootError"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if result["safeMode"] as? Bool == true {
            await refreshPluginState(on: channel)
            return bootErr.isEmpty
                ? "DSH 已进入恢复模式，第三方插件未加载。"
                : "DSH 已进入恢复模式（\(bootErr)），第三方插件未加载。"
        }
        do {
            try await syncLiveRuntimeConfig(on: channel)
        } catch {
            await refreshPluginState(on: channel)
            return "插件已重启，但运行时设置同步失败：\(error.localizedDescription)"
        }
        await refreshPluginState(on: channel)
        if result["rolledBack"] as? Bool == true {
            return bootErr.isEmpty
                ? "插件未能启动，已恢复上次可用配置。"
                : "插件未能启动已自动回滚：\(bootErr)"
        }
        return applied
    }

    private func refreshPluginState(on rpc: IPCChannel) async {
        do {
            let sources = try await rpc.request("plugins.sources.list", timeoutSeconds: 15)
            let installed = try await rpc.request("plugins.installed.list", timeoutSeconds: 15)
            pluginSources = Self.decodeRows(sources["sources"], as: DSHPluginSource.self)
            installedPlugins = Self.decodeRows(installed["plugins"], as: DSHInstalledPlugin.self)
            if let caps = try? await rpc.request("plugins.runtime.capabilities", timeoutSeconds: 10) {
                thirdPartyPluginTools = Self.decodeRows(caps["thirdPartyTools"], as: RuntimePluginTool.self)
            }
            if let info = try? await rpc.request("agent.info", timeoutSeconds: 10),
               let rows = info["builtinPlugins"] as? [[String: Any]] {
                builtinPlugins = rows.compactMap(DSHBuiltinPluginItem.init)
            }
        } catch {
            pluginStatus = "读取插件 profile 失败：\(error.localizedDescription)"
        }
    }

    private static func decodeRows<T: Decodable>(_ value: Any?, as type: T.Type) -> [T] {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }

    @discardableResult
    public func clearSession(_ sessionId: String) async -> Bool {
        guard let channel else { return false }
        guard let address = resolveAddress(sessionId) else {
            workspaceError = "无效的会话地址（\(sessionId)），已拒绝清空。"
            return false
        }
        let target = address.canonicalSessionId
        guard !isSessionStreaming(target), !queueDispatch.isBusy(session: target) else { return false }
        let generation = runtimeGeneration
        do {
            let receipt = try await channel.request("session.clear", params: ["sessionId": target], timeoutSeconds: 60)
            guard generation == runtimeGeneration, receipt["cleared"] as? Bool == true else {
                throw IPCFrameError.invalidJSON
            }
            clearQueue(for: target)
            messagesBySession[target] = []
            legacyMessagesBySession[target] = []
            discardSessionHistoryCache(target)
            retireInterruptedRecovery(for: target)
            persistedSessionIDs.remove(target)
            persistedSessionActivityByID.removeValue(forKey: target)
            persistedSessionPreviewByID.removeValue(forKey: target)
            telemetryBySession.removeValue(forKey: target)
            setStreamError(nil, for: target)
            retryFeedbackBySession.removeValue(forKey: target)
            persistWorkspace()
            return true
        } catch {
            workspaceError = "未确认 DSH 已清空会话：\(error.localizedDescription)"
            return false
        }
    }

    private func deleteDSHSession(_ sessionId: String) async {
        guard let channel else { return }
        do {
            _ = try await channel.request("session.clear", params: ["sessionId": sessionId], timeoutSeconds: 60)
        } catch {
            workspaceError = "清理 DSH 会话失败（\(sessionId)）：\(error.localizedDescription)"
        }
    }

    public func deleteWebSession(_ sessionId: String) async {
        let trimmed = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let channel else { return }
        if isSessionStreaming(trimmed) {
            await abortActiveTurn(sessionId: trimmed)
        }
        do {
            _ = try await channel.request("session.clear", params: ["sessionId": trimmed], timeoutSeconds: 60)
            webStandaloneSessions.removeAll { $0.sessionId == trimmed }
            await refreshSessionSummaries()
        } catch {
            workspaceError = "删除 Web 会话失败（\(trimmed)）：\(error.localizedDescription)"
        }
    }

    private func schedulePrivateSessionAccessSync() {
        guard state == .ready, let rpc = channel else { return }
        Task { [weak self] in _ = await self?.syncPrivateSessionAccess(on: rpc) }
    }

    private func syncPrivateSessionAccess() async {
        guard let channel else { return }
        _ = await syncPrivateSessionAccess(on: channel)
    }

    @discardableResult
    private func syncPrivateSessionAccess(on rpc: IPCChannel) async -> Bool {
        let ids = currentPrivateSessionIDs()
        do {
            let reply = try await rpc.request("session.private.update", params: ["botIds": ids], timeoutSeconds: 15)
            guard reply["updated"] as? Int == ids.count else { throw IPCFrameError.invalidJSON }
            await syncBotPolicies(on: rpc)
            return true
        } catch {
            workspaceError = "私密会话 Web API 隔离同步失败：\(error.localizedDescription)"
            return false
        }
    }

    private func syncBotPolicies(on rpc: IPCChannel) async {
        let payload: [[String: Any]] = bots.map { bot in
            [
                "id": bot.id,
                "name": bot.isPrivate ? "" : bot.name,
                "systemPrompt": bot.isPrivate ? "" : bot.systemPrompt,
                "permissionMode": bot.permissionMode,
                "agentPreset": bot.agentPreset,
                "disabledTools": bot.disabledTools,
                "isGroup": bot.isGroup,
            ]
        }
        _ = try? await rpc.request("bots.policy.sync", params: ["bots": payload], timeoutSeconds: 15)
    }

    private func currentPrivateSessionIDs() -> [String] {
        let tombstones = UserDefaults.standard.stringArray(forKey: "dsbot.privateSessionTombstones") ?? []
        return Self.privateSessionIDs(bots: bots, tombstones: tombstones)
    }

    private static func privateSessionIDs(bots: [BotProfile], tombstones: [String]) -> [String] {
        Array(Set(bots.filter(\.isPrivate).map(\.id) + tombstones))
            .filter { $0.range(of: "^[A-Za-z0-9_-]{1,80}$", options: .regularExpression) != nil }
            .sorted()
    }

    private func loadDSHSessions(on rpc: IPCChannel) async {
        guard !refreshingSessionSummaries else { return }
        refreshingSessionSummaries = true
        defer { refreshingSessionSummaries = false }
        let generation = runtimeGeneration
        do {
            let listing = try await rpc.request("session.list", timeoutSeconds: 30)
            try Task.checkCancellation()
            guard generation == runtimeGeneration else { return }
            let sessions = listing["sessions"] as? [[String: Any]] ?? []
            persistedSessionIDs = Set(sessions.compactMap { record in
                guard (record["eventCount"] as? Int ?? 0) > 0 else { return nil }
                return record["sessionId"] as? String
            })
            var activityByID: [String: Date] = [:]
            var previewByID: [String: String] = [:]
            for record in sessions {
                guard let id = record["sessionId"] as? String else { continue }
                if let milliseconds = record["lastActivityAt"] as? NSNumber {
                    activityByID[id] = Date(timeIntervalSince1970: milliseconds.doubleValue / 1_000)
                }
                if let preview = record["lastMessagePreview"] as? String, !preview.isEmpty {
                    previewByID[id] = preview
                }
            }
            persistedSessionActivityByID = activityByID
            persistedSessionPreviewByID = previewByID
            let prefetchTargets = activityByID
                .sorted { $0.value > $1.value }
                .map(\.key)
                .filter { sid in
                    !loadedHistoryIDs.contains(sid)
                        && historyLoads[sid] == nil
                        && resolveAddress(sid).flatMap({ bot(for: $0)?.isPrivate }) != true
                }
                .prefix(4)
            if !prefetchTargets.isEmpty {
                let targets = Array(prefetchTargets)
                Task(priority: .utility) { @MainActor [weak self] in
                    for sid in targets {
                        guard let self, self.runtimeGeneration == generation else { break }
                        try? await self.loadSessionHistory(sid)
                    }
                }
            }
            if let webListing = try? await rpc.request("web.sessions.list", timeoutSeconds: 15),
               generation == runtimeGeneration {
                let rawWeb = webListing["sessions"] as? [[String: Any]] ?? []
                webStandaloneSessions = rawWeb.compactMap { record -> WebSessionSummary? in
                    guard let id = record["sessionId"] as? String, !id.isEmpty else { return nil }
                    let ts = Self.sessionDate(record["lastActivityAt"] ?? record["createdAt"])
                    let preview = (record["lastMessagePreview"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let count = record["eventCount"] as? Int ?? 0
                    return WebSessionSummary(
                        sessionId: id,
                        lastActivityAt: ts,
                        lastMessagePreview: preview,
                        eventCount: count
                    )
                }
            }
        } catch is CancellationError {
            return
        } catch {
            workspaceError = "读取 DSH 会话列表失败：\(error.localizedDescription)"
        }
    }

    public func refreshSessionSummaries() async {
        guard let rpc = rpc() else { return }
        await loadDSHSessions(on: rpc.channel)
    }

    public func hasSessionHistory(_ id: String) -> Bool {
        persistedSessionIDs.contains(id) || messagesBySession[id]?.isEmpty == false
    }

    public func hasOlderHistory(_ id: String) -> Bool { historyCursors[id] != nil }

    public func discardSessionHistoryCache(_ id: String) {
        invalidateChatRepair(id)
        historyLoads.removeValue(forKey: id)?.cancel()
        historyEpochs[id] = UUID()
        loadedHistoryIDs.remove(id)
        historyCursors[id] = nil
        loadingHistoryIDs.remove(id)
        messagesBySession[id] = nil
        dshToolActivities.removeAll { $0.sessionId == id }
        dshApprovalAudits.removeAll { $0.sessionId == id }
    }

    public func loadSessionHistory(_ rawId: String, older: Bool = false) async throws {
        guard let address = resolveAddress(rawId) else { return }
        let id = address.canonicalSessionId
        if let pending = historyLoads[id] {
            try await pending.value
            return
        }
        guard let rpc = rpc(),
              older ? historyCursors[id] != nil : !loadedHistoryIDs.contains(id) else { return }
        let epoch = UUID()
        let generation = runtimeGeneration
        historyEpochs[id] = epoch
        loadingHistoryIDs.insert(id)
        let cursor = older ? historyCursors[id] : nil
        let task = Task { @MainActor in
            // The cache owns this request. Leaving and reopening Chat can share its result.
            defer {
                if self.historyEpochs[id] == epoch {
                    self.historyLoads.removeValue(forKey: id)
                    self.loadingHistoryIDs.remove(id)
                }
            }
            var request: [String: Any] = ["sessionId": id]
            if let cursor { request["beforeSeq"] = cursor }
            let response = try await rpc.request("session.history.page", params: request, timeoutSeconds: 15)
            try Task.checkCancellation()
            guard self.historyEpochs[id] == epoch, self.runtimeGeneration == generation else { return }
            self.mergeHistoryPage(response, sessionId: id)
        }
        historyLoads[id] = task
        try await task.value
    }

    public func loadSessionHistory(around sequence: Int, sessionId rawId: String) async throws {
        guard sequence >= 0, let address = resolveAddress(rawId),
              bot(for: address)?.isPrivate == false else {
            throw IPCFrameError.channelClosed
        }
        let id = address.canonicalSessionId
        if let pending = historyLoads[id] { try await pending.value }
        guard let rpc = rpc() else { throw IPCFrameError.channelClosed }
        let epoch = UUID()
        let generation = runtimeGeneration
        historyEpochs[id] = epoch
        loadingHistoryIDs.insert(id)
        let task = Task { @MainActor in
            defer {
                if self.historyEpochs[id] == epoch {
                    self.historyLoads.removeValue(forKey: id)
                    self.loadingHistoryIDs.remove(id)
                }
            }
            let response = try await rpc.request(
                "session.history.page", params: ["sessionId": id, "aroundSeq": sequence], timeoutSeconds: 15
            )
            try Task.checkCancellation()
            guard self.historyEpochs[id] == epoch, self.runtimeGeneration == generation,
                  Self.decodeHistoryMessages(response, sessionId: id).contains(where: { $0.sequence == sequence }) else {
                throw IPCFrameError.invalidJSON
            }
            self.mergeHistoryPage(response, sessionId: id)
        }
        historyLoads[id] = task
        try await task.value
    }

    private func invalidateChatRepair(_ sessionId: String) {
        chatRepairTokens.removeValue(forKey: sessionId)
        pendingChatRepairRanges.removeValue(forKey: sessionId)
        deferredChatHistoryRepair.removeValue(forKey: sessionId)
        chatRepairTasks.removeValue(forKey: sessionId)?.cancel()
    }

    func retryChatHistoryRepair(_ sessionId: String) {
        guard let range = deferredChatHistoryRepair[sessionId], rpc() != nil else { return }
        deferredChatHistoryRepair[sessionId] = nil
        reconcileCompletedTurn(sessionId: sessionId, lower: range.lowerBound, upper: range.upperBound)
    }

    private func deferChatHistoryRepair(_ range: Range<Int>, for sessionId: String) {
        guard !range.isEmpty else { return }
        if let prev = deferredChatHistoryRepair[sessionId] {
            deferredChatHistoryRepair[sessionId] = min(prev.lowerBound, range.lowerBound)..<max(prev.upperBound, range.upperBound)
        } else {
            deferredChatHistoryRepair[sessionId] = range
        }
    }

    private func reconcileCompletedTurn(sessionId: String, lower: Int, upper: Int) {
        guard lower >= 0, upper > lower, let rpc = rpc() else { return }
        if let pending = pendingChatRepairRanges[sessionId] {
            pendingChatRepairRanges[sessionId] = min(lower, pending.lowerBound)..<max(upper, pending.upperBound)
        } else {
            pendingChatRepairRanges[sessionId] = lower..<upper
        }
        // Each session owns one reader and at most one coalesced queued range.
        guard chatRepairTasks[sessionId] == nil else { return }
        let token = UUID()
        let generation = runtimeGeneration
        chatRepairTokens[sessionId] = token
        chatRepairTasks[sessionId] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.chatRepairTokens[sessionId] == token {
                    self.chatRepairTokens[sessionId] = nil
                    self.chatRepairTasks[sessionId] = nil
                }
            }
            while !Task.isCancelled, generation == self.runtimeGeneration,
                  self.chatRepairTokens[sessionId] == token,
                  let range = self.pendingChatRepairRanges.removeValue(forKey: sessionId) {
                await self.repairCompletedRange(range, sessionId: sessionId, on: rpc,
                                                generation: generation, token: token)
            }
        }
    }

    private func repairCompletedRange(_ range: Range<Int>, sessionId: String, on rpc: HostRPC,
                                      generation: UUID, token: UUID) async {
        var cursor = range.lowerBound
        defer {
            // Leave a visible, explicit read-only recovery path if the range
            // could not be repaired within the page/time budget.
            if !Task.isCancelled, generation == runtimeGeneration, chatRepairTokens[sessionId] == token {
                deferChatHistoryRepair(cursor..<range.upperBound, for: sessionId)
            }
        }
        for _ in 0..<16 {
            guard !Task.isCancelled, cursor < range.upperBound, generation == runtimeGeneration,
                  chatRepairTokens[sessionId] == token else { return }
            do {
                let page = try await rpc.request("session.history.reconcile", params: [
                    "sessionId": sessionId, "startSeq": range.lowerBound, "endSeq": range.upperBound, "cursor": cursor,
                ], timeoutSeconds: 10)
                try Task.checkCancellation()
                guard generation == runtimeGeneration, chatRepairTokens[sessionId] == token,
                      page["sessionId"] as? String == sessionId, page["startSeq"] as? Int == range.lowerBound,
                      page["endSeq"] as? Int == range.upperBound, page["cursor"] as? Int == cursor,
                      let next = page["nextCursor"] as? Int, next > cursor, next <= range.upperBound,
                      let raw = page["messages"] as? [[String: Any]],
                      raw.allSatisfy({ record in
                          guard let seq = record["sequence"] as? Int, let id = record["id"] as? String else { return false }
                          return record["sessionId"] as? String == sessionId && !id.isEmpty && seq >= cursor && seq < next
                      }) else { return }
                mergeCommittedRows(Self.decodeHistoryMessages(page, sessionId: sessionId), for: sessionId)
                mergePersistedArtifacts(page, sessionId: sessionId)
                cursor = next
            } catch {
                // Never replay a model/tool to repair an unreadable presentation range.
                return
            }
        }
    }

    private func mergeCommittedRows(_ durable: [ChatMessageItem], for sessionId: String) {
        guard !durable.isEmpty else { return }
        var rows = messagesBySession[sessionId] ?? []
        var positions: [String: Int] = [:]
        for (index, row) in rows.enumerated() { positions[row.id] = index }
        var didChange = false
        for row in durable {
            if let index = positions[row.id] {
                var updated = row
                if row.historyPreview == true,
                   rows[index].historyPreview != true || rows[index].content.utf8.count + rows[index].reasoning.utf8.count
                       > row.content.utf8.count + row.reasoning.utf8.count {
                    updated = rows[index]
                }
                updated.checkpointTurn = row.checkpointTurn ?? rows[index].checkpointTurn
                if rows[index].retried == true { updated.retried = true }
                if updated != rows[index] { rows[index] = updated; didChange = true }
            } else {
                positions[row.id] = rows.count
                rows.append(row)
                didChange = true
            }
        }
        if didChange { messagesBySession[sessionId] = Self.sortSessionMessages(rows) }
    }

    // Keep stable row IDs and sequence links to the durable detail reader.
    private var historyWindowCounts: [String: Int] = [:]

    @discardableResult
    private func compactHistory(_ rows: inout [ChatMessageItem], session: String, appended: Bool = false) -> Bool {
        guard let address = resolveAddress(session), bot(for: address)?.isPrivate == false else { return false }
        let previous = historyWindowCounts[session] ?? 0
        historyWindowCounts[session] = rows.count
        let start = appended && previous <= rows.count ? max(0, previous - 100) : 0
        var changed = false
        var remaining = 4 * 1024 * 1024
        for i in (start..<rows.count).reversed() {
            let row = rows[i]
            guard row.role == "assistant", row.sequence != nil, row.incomplete != true,
                  row.transcript == nil else { continue }
            remaining -= row.content.utf8.count + row.reasoning.utf8.count
            guard i < rows.count - 12, remaining < 0 || i < rows.count - 100,
                  row.content.utf8.count + row.reasoning.utf8.count > 2048 else { continue }
            func preview(_ value: String) -> String {
                guard value.utf8.count > 960 else { return value }
                var end = value.utf8.index(value.utf8.startIndex, offsetBy: 960)
                while value.utf8[end] & 0xC0 == 0x80 { end = value.utf8.index(before: end) }
                return String(decoding: value.utf8[..<end], as: UTF8.self) + "…"
            }
            var item = ChatMessageItem(id: row.id, sessionId: session, role: row.role,
                content: preview(row.content), reasoning: preview(row.reasoning),
                timestamp: row.timestamp, sequence: row.sequence)
            item.historyPreview = true
            item.contentTruncated = row.contentTruncated == true || item.content != row.content
            item.fullReasoningCount = row.fullReasoningCount ?? row.reasoning.unicodeScalars.count
            item.retried = row.retried
            item.checkpointTurn = row.checkpointTurn
            item.providerProfile = row.providerProfile
            rows[i] = item
            changed = true
        }
        return changed
    }

    private func mergeHistoryPage(_ response: [String: Any], sessionId id: String) {
        let persisted = Self.decodeHistoryMessages(response, sessionId: id)
        let current = messagesBySession[id] ?? legacyMessagesBySession[id] ?? []
        var positions: [String: Int] = Dictionary(minimumCapacity: current.count)
        for (idx, msg) in current.enumerated() {
            positions[msg.id] = idx
        }
        var merged = current
        let hasOptimistic = current.contains { $0.sequence == nil }
        for message in persisted {
            if let existingIndex = positions[message.id] {
                if merged[existingIndex] != message {
                    merged[existingIndex] = message
                }
                continue
            }
            if hasOptimistic {
                let trimmedNew = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if let dupIndex = merged.firstIndex(where: { existing in
                    existing.sequence == nil
                        && existing.role == message.role
                        && existing.content.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedNew
                        && abs(existing.timestamp.timeIntervalSince(message.timestamp)) <= 45
                }) {
                    // Replace optimistic client-side placeholder with durable sequenced record
                    merged[dupIndex] = message
                    positions[message.id] = dupIndex
                    continue
                }
            }
            positions[message.id] = merged.count
            merged.append(message)
        }
        var sorted = Self.sortSessionMessages(merged)
        compactHistory(&sorted, session: id)
        if messagesBySession[id] != sorted {
            messagesBySession[id] = sorted
        }
        mergePersistedArtifacts(response, sessionId: id)
        compactOldToolActivityPayloads(sessionId: id)
        historyCursors[id] = response["hasMore"] as? Bool == true ? response["nextBeforeSeq"] as? Int : nil
        loadedHistoryIDs.insert(id)
    }

    private func mergePersistedArtifacts(_ response: [String: Any], sessionId id: String) {
        let activities = (response["toolActivities"] as? [[String: Any]] ?? []).compactMap { record -> DSHToolActivity? in
            guard let activityId = record["id"] as? String,
                  let callId = record["callId"] as? String,
                  let toolName = record["toolName"] as? String else { return nil }
            return DSHToolActivity(
                id: activityId,
                callId: callId,
                sessionId: id,
                turnId: record["turnId"] as? String ?? "history",
                toolName: toolName,
                phase: record["phase"] as? String ?? "unknown",
                arguments: record["arguments"] as? String ?? "",
                result: record["result"] as? String ?? "",
                errorKind: record["errorKind"] as? String,
                fileSummary: record["fileSummary"] as? String,
                timestamp: Self.sessionDate(record["timestamp"]),
                sequence: record["sequence"] as? Int,
                callSequence: record["callSequence"] as? Int,
                checkpointTurn: record["checkpointTurn"] as? Int,
                durationMs: record["durationMs"] as? Int,
                startedAt: Self.optionalToolEventDate(record["startedAt"]),
                finishedAt: Self.optionalToolEventDate(record["finishedAt"]),
                intent: DSHToolIntent.decode(record["intent"]),
                parentCallId: record["parentCallId"] as? String,
                parentTask: DSHToolParent.decode(record["parentTask"])
            )
        }
        let approvals = (response["approvals"] as? [[String: Any]] ?? []).compactMap { record -> DSHApprovalAudit? in
            guard let auditId = record["id"] as? String,
                  let toolName = record["toolName"] as? String,
                  let outcome = record["outcome"] as? String else { return nil }
            return DSHApprovalAudit(
                id: auditId,
                sessionId: id,
                toolName: toolName,
                outcome: outcome,
                timestamp: Self.sessionDate(record["timestamp"]),
                sequence: record["sequence"] as? Int,
                callId: record["callId"] as? String,
                toolActivityId: record["toolActivityId"] as? String,
                decisionSequence: record["decisionSequence"] as? Int,
                decidedAt: Self.optionalToolEventDate(record["decisionTimestamp"])
            )
        }
        if !activities.isEmpty {
            var mergedActivities = dshToolActivities
            var activitiesChanged = false
            var positions: [String: Int] = [:]
            for index in mergedActivities.indices where mergedActivities[index].sessionId == id {
                positions[mergedActivities[index].id] = index
            }
            for activity in activities {
                if let index = positions[activity.id] {
                    // A durable result can settle a live row marked as interrupted/unknown
                    // before the log loaded. Preserve already-confirmed live payloads.
                    let before = mergedActivities[index]
                    let receivedResult = mergedActivities[index].finishedAt == nil && activity.finishedAt != nil
                    if let checkpointTurn = activity.checkpointTurn { mergedActivities[index].checkpointTurn = checkpointTurn }
                    if let sequence = activity.callSequence { mergedActivities[index].callSequence = sequence }
                    if let startedAt = activity.startedAt {
                        mergedActivities[index].startedAt = startedAt
                        mergedActivities[index].timestamp = startedAt
                    }
                    if let finishedAt = activity.finishedAt { mergedActivities[index].finishedAt = finishedAt }
                    if let duration = activity.durationMs { mergedActivities[index].durationMs = duration }
                    if mergedActivities[index].sequence == nil {
                        mergedActivities[index].sequence = activity.sequence
                    }
                    if receivedResult || (mergedActivities[index].phase == "unknown" && activity.phase != "unknown") {
                        mergedActivities[index].phase = activity.phase
                        mergedActivities[index].errorKind = activity.errorKind ?? (activity.phase == "failed" ? before.errorKind : nil)
                        mergedActivities[index].result = activity.result
                        mergedActivities[index].sequence = activity.sequence
                    }
                    if mergedActivities[index] != before {
                        activitiesChanged = true
                    }
                } else {
                    positions[activity.id] = mergedActivities.count
                    mergedActivities.append(activity)
                    activitiesChanged = true
                }
            }
            if activitiesChanged {
                dshToolActivities = mergedActivities
            }
        }
        for audit in approvals {
            if let existingIndex = dshApprovalAudits.firstIndex(where: {
                $0.sessionId == id && $0.id == audit.id
            }) {
                let prior = dshApprovalAudits[existingIndex]
                var combined = audit
                combined.callId = audit.callId ?? prior.callId
                combined.toolActivityId = audit.toolActivityId ?? prior.toolActivityId
                if combined.decidedAt == nil, prior.decidedAt != nil {
                    combined.decidedAt = prior.decidedAt
                    combined.decisionSequence = prior.decisionSequence
                    combined.outcome = prior.outcome
                }
                if let oldSequence = prior.sequence,
                   combined.sequence.map({ oldSequence < $0 }) ?? true {
                    combined.sequence = oldSequence
                    combined.timestamp = prior.timestamp
                }
                dshApprovalAudits[existingIndex] = combined
            } else {
                dshApprovalAudits.append(audit)
            }
        }
    }

    func searchSessionContext(botId: String, sequence: Int) async throws -> [ChatMessageItem] {
        guard let address = resolveAddress(botId), self.bot(for: address)?.isPrivate == false,
              let rpc = rpc() else { throw IPCFrameError.channelClosed }
        let session = address.canonicalSessionId
        let generation = runtimeGeneration
        let response = try await rpc.request("session.search.context", params: ["sessionId": session, "sequence": sequence])
        try Task.checkCancellation()
        guard generation == runtimeGeneration, self.bot(for: address)?.isPrivate == false else {
            throw IPCFrameError.invalidJSON
        }
        return Self.decodeHistoryMessages(response, sessionId: session)
    }

    func loadHistoryToolActivityPage(_ activity: DSHToolActivity, argumentsFrom: Int = 0,
                                     resultFrom: Int = 0) async throws -> DSHToolActivityHistoryPage {
        guard let sequence = activity.callSequence, let rpc = rpc() else { throw IPCFrameError.channelClosed }
        let generation = runtimeGeneration
        let response = try await rpc.request("session.history.tool", params: [
            "sessionId": activity.sessionId, "sequence": sequence,
            "argumentsFrom": argumentsFrom, "resultFrom": resultFrom, "pageBytes": 64 * 1024,
        ], timeoutSeconds: 30)
        try Task.checkCancellation()
        guard generation == runtimeGeneration,
              response["id"] as? String == activity.id,
              response["callSequence"] as? Int == sequence,
              response["callId"] as? String == activity.callId,
              let arguments = response["arguments"] as? String,
              let argumentsNext = response["argumentsNext"] as? Int,
              let argumentsTotalBytes = response["argumentsTotalBytes"] as? Int,
              let result = response["result"] as? String,
              let resultNext = response["resultNext"] as? Int,
              let resultTotalBytes = response["resultTotalBytes"] as? Int,
              let phase = response["phase"] as? String else {
            throw IPCFrameError.invalidJSON
        }
        return DSHToolActivityHistoryPage(
            arguments: arguments, argumentsNext: argumentsNext, argumentsTotalBytes: argumentsTotalBytes,
            result: result, resultNext: resultNext, resultTotalBytes: resultTotalBytes, phase: phase
        )
    }

    private static func decodeHistoryMessages(_ response: [String: Any], sessionId id: String) -> [ChatMessageItem] {
        let records = response["messages"] as? [[String: Any]] ?? []
        return records.compactMap { record -> ChatMessageItem? in
            guard let role = record["role"] as? String,
                  let content = record["content"] as? String else { return nil }
            var message = ChatMessageItem(
                id: record["id"] as? String ?? UUID().uuidString,
                sessionId: id,
                role: role,
                content: content,
                reasoning: record["reasoning"] as? String ?? "",
                timestamp: Self.sessionDate(record["timestamp"]),
                sequence: record["sequence"] as? Int
            )
            message.checkpointTurn = record["checkpointTurn"] as? Int
            message.historyPreview = record["truncated"] as? Bool
            Self.applyAssistantPresentation(record, to: &message)
            message.incomplete = record["incomplete"] as? Bool ?? false
            return message
        }
    }

    private static func isChronologicallyOrdered(_ lhs: ChatMessageItem, _ rhs: ChatMessageItem) -> Bool {
        if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
        if let leftSequence = lhs.sequence, let rightSequence = rhs.sequence,
           leftSequence != rightSequence {
            return leftSequence < rightSequence
        }
        if lhs.sequence != nil && rhs.sequence == nil { return false }
        return true
    }

    private func upsertChronologicalMessage(_ message: ChatMessageItem) {
        var rows = messagesBySession[message.sessionId] ?? []
        if let index = rows.lastIndex(where: { $0.id == message.id }) {
            rows[index] = message
            let orderedWithPrev = index == 0 || Self.isChronologicallyOrdered(rows[index - 1], message)
            let orderedWithNext = index + 1 >= rows.count || Self.isChronologicallyOrdered(message, rows[index + 1])
            messagesBySession[message.sessionId] = (orderedWithPrev && orderedWithNext)
                ? rows
                : Self.sortSessionMessages(rows)
        } else {
            rows.append(message)
            if rows.count <= 1 || Self.isChronologicallyOrdered(rows[rows.count - 2], message) {
                messagesBySession[message.sessionId] = rows
            } else {
                messagesBySession[message.sessionId] = Self.sortSessionMessages(rows)
            }
        }
    }

    private static func applyAssistantPresentation(_ fields: [String: Any], to item: inout ChatMessageItem) {
        item.retried = fields["retried"] as? Bool
        item.fullReasoningCount = fields["fullReasoningCount"] as? Int
        item.contentTruncated = fields["contentTruncated"] as? Bool
        guard let raw = fields["presentationOrder"] as? [[String: Any]],
              raw.count <= 96 else { return }
        let parts = raw.compactMap { field -> ChatAssistantPart? in
            guard let name = field["kind"] as? String, let kind = ChatAssistantPart.Kind(rawValue: name),
                  let length = field["length"] as? Int, length > 0 else { return nil }
            return .init(kind: kind, length: length)
        }
        if parts.count == raw.count { item.presentationOrder = parts }
    }

    private static func sortSessionMessages(_ messages: [ChatMessageItem]) -> [ChatMessageItem] {
        messages.enumerated().sorted { left, right in
            if left.element.timestamp != right.element.timestamp {
                return left.element.timestamp < right.element.timestamp
            }
            if let leftSequence = left.element.sequence, let rightSequence = right.element.sequence,
               leftSequence != rightSequence {
                return leftSequence < rightSequence
            }
            if left.element.sequence != nil && right.element.sequence == nil { return false }
            if left.element.sequence == nil && right.element.sequence != nil { return true }
            return left.offset < right.offset
        }.map(\.element)
    }

    private func loadDSHAgentPresets(on rpc: IPCChannel) async {
        do {
            let response = try await rpc.request("agent.presets.list", timeoutSeconds: 15)
            let presets = (response["presets"] as? [[String: Any]] ?? []).compactMap { item -> DSHAgentPresetOption? in
                guard let id = item["id"] as? String, !id.isEmpty else { return nil }
                return DSHAgentPresetOption(
                    id: id,
                    name: item["name"] as? String ?? id,
                    description: item["description"] as? String ?? "",
                    broken: item["broken"] as? String
                )
            }
            guard !presets.isEmpty else { return }
            dshAgentPresets = presets
            let requestedDefault = response["defaultId"] as? String ?? "standard"
            defaultAgentPreset = presets.contains(where: { $0.id == requestedDefault && $0.isAvailable })
                ? requestedDefault
                : (presets.first(where: { $0.isAvailable })?.id ?? "standard")
        } catch {
            pluginStatus = "读取 DSH Agent 模式失败：\(error.localizedDescription)"
        }
    }

    public func agentPresetName(_ id: String) -> String {
        if let preset = dshAgentPresets.first(where: { $0.id == id }) { return preset.name }
        switch id {
        case "cordis": return "创造模式"
        case "ptc-python": return "PTC 开发模式"
        case "minimal": return "轻量模式"
        case "redteam": return "红队模式"
        default: return id == "standard" ? "标准模式" : id
        }
    }

    private static func sessionDate(_ value: Any?) -> Date {
        if let milliseconds = value as? NSNumber {
            return Date(timeIntervalSince1970: milliseconds.doubleValue / 1_000)
        }
        return Date()
    }

    private func waitForRuntimeReady(timeoutSeconds: UInt64) async throws {
        if runtimeReady { return }
        if let runtimeStartupError { throw runtimeStartupError }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if runtimeReady {
                continuation.resume()
                return
            }
            if let runtimeStartupError {
                continuation.resume(throwing: runtimeStartupError)
                return
            }
            runtimeReadyContinuation = continuation
            runtimeReadyTimeoutTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: min(timeoutSeconds, 300) * 1_000_000_000) }
                catch { return }
                self?.resolveRuntimeReadiness(.timeout(method: "runtime.ready"))
            }
        }
    }

    private func resolveRuntimeReadiness(_ error: IPCFrameError? = nil) {
        guard !runtimeReady else { return }
        if let error { runtimeStartupError = error }
        else { runtimeReady = true }
        runtimeReadyTimeoutTask?.cancel()
        runtimeReadyTimeoutTask = nil
        guard let continuation = runtimeReadyContinuation else { return }
        runtimeReadyContinuation = nil
        if let error { continuation.resume(throwing: error) }
        else { continuation.resume() }
    }

    private struct EmbeddedRuntimeManifest: Decodable {
        struct Node: Decodable { let version: String }
        struct Profile: Decodable { let name: String }
        let dshVersion: String
        let node: Node
        let iosProfile: Profile

        static func load() throws -> Self {
            guard let url = Bundle.main.url(forResource: "runtime-manifest", withExtension: "json", subdirectory: "DSHRuntime") else {
                throw IPCFrameError.invalidJSON
            }
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        }

        func matches(_ value: [String: Any]) -> Bool {
            value["engine"] as? String == "node+dsh"
                && value["dshVersion"] as? String == dshVersion
                && value["nodeVersion"] as? String == node.version
                && value["ipcProtocolVersion"] as? String == "1.0.0"
                && value["bootLifecycle"] as? String == "v4-two-stage"
                && (value["profile"] as? [String: Any])?["name"] as? String == iosProfile.name
        }
    }

    private func updatePluginRecovery(_ enabled: Bool, bootError: String = "") {
        isDSHRecoveryMode = enabled
        if enabled {
            let trimmed = bootError.trimmingCharacters(in: .whitespacesAndNewlines)
            pluginStatus = trimmed.isEmpty
                ? "DSH 已进入恢复模式。可在插件页停用或卸载问题插件。"
                : "DSH 已进入恢复模式（\(trimmed)）。可在插件页停用或卸载问题插件。"
        }
    }

    /// Build the ready callback outside the MainActor-isolated host method. The callback is
    /// invoked by IPCChannel's actor and must be able to acknowledge Node even while SwiftUI
    /// is doing expensive first-frame or split-view layout on the main thread.
    private nonisolated static func makeRuntimeReadyHandler(
        host: LocalAgentHost,
        rpc: IPCChannel
    ) -> @Sendable ([String: Any]) async throws -> [String: Any] {
        { params in
            let plugins = Set(params["plugins"] as? [String] ?? [])
            guard try EmbeddedRuntimeManifest.load().matches(params),
                  plugins.contains("dsh-agent"),
                  plugins.contains("dsh-agent-loop"),
                  plugins.contains("dsh-session"),
                  (plugins.contains("@dsbot/dsh-ios-host/session-persistence")
                   || plugins.contains("ios-session-persistence")
                   || plugins.contains("dsbot-ios-sqlite-session-persistence")) else { throw IPCFrameError.invalidJSON }
            let safeMode = params["safeMode"] as? Bool == true
            let bootError = params["bootError"] as? String ?? ""
            let webUIPort = (params["webUI"] as? [String: Any])?["port"] as? Int
            // Only host state updates hop to MainActor. The IPC response is returned first.
            Task { @MainActor [weak host] in
                guard let self = host else { return }
                let shouldResyncSettings = self.state == .ready && !self.runtimeRestartInProgress
                if safeMode || shouldResyncSettings {
                    self.effectiveWebSearchSendOriginalQuestion = false
                }
                if let webUIPort, webUIPort > 0 {
                    AgentBrowserController.shared.allowedSelfInspectionPort = webUIPort
                }
                self.updatePluginRecovery(safeMode, bootError: bootError)
                self.invalidateLoopbackWebSession()
                self.runtimeGeneration = UUID()
                self.startupWaitingPlugins = []
                self.resolveRuntimeReadiness()
                if shouldResyncSettings {
                    let generation = self.runtimeGeneration
                    let privateAccessSynced = await self.syncPrivateSessionAccess(on: rpc)
                    guard self.runtimeGeneration == generation else { return }
                    guard privateAccessSynced else {
                        self.runtimeRecovering = false
                        self.state = .failed("DSH 已恢复，但私密会话隔离未同步。请重新启动应用。")
                        return
                    }
                    if safeMode {
                        self.runtimeRecovering = false
                        return
                    }
                    do {
                        try await self.syncLiveRuntimeConfig(on: rpc)
                        if self.runtimeGeneration == generation { self.runtimeRecovering = false }
                    } catch {
                        guard self.runtimeGeneration == generation else { return }
                        self.effectiveWebSearchSendOriginalQuestion = false
                        self.runtimeRecovering = false
                        self.workspaceError = "DSH 运行时已恢复，但设置同步失败：\(error.localizedDescription)"
                    }
                }
            }
            return ["accepted": true]
        }
    }

    private func registerRuntimeBridge(on rpc: IPCChannel) async {
        await rpc.registerHandler(method: "native.image.process") { params in
            guard let b64 = params["base64"] as? String,
                  let inputData = Data(base64Encoded: b64),
                  !inputData.isEmpty else {
                throw IPCFrameError.invalidJSON
            }
            let maxWidth = (params["maxWidth"] as? NSNumber)?.intValue ?? 0
            let maxHeight = (params["maxHeight"] as? NSNumber)?.intValue ?? 0
            let maxBytes = (params["maxBytes"] as? NSNumber)?.intValue ?? 4 * 1024 * 1024
            let preserveAlpha = params["preserveAlpha"] as? Bool ?? false
            let probeOnly = params["probeOnly"] as? Bool ?? false
            return try await Task.detached(priority: .userInitiated) {
                #if canImport(ImageIO) && canImport(CoreGraphics)
                guard let source = CGImageSourceCreateWithData(inputData as CFData, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let rawW = props[kCGImagePropertyPixelWidth] as? Int,
                      let rawH = props[kCGImagePropertyPixelHeight] as? Int,
                      rawW > 0, rawH > 0 else {
                    throw NSError(domain: "DSBotImageIO", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid image data"])
                }
                let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
                let swapped = orientation >= 5 && orientation <= 8
                let effW = swapped ? rawH : rawW
                let effH = swapped ? rawW : rawH
                let hasAlpha = (props[kCGImagePropertyHasAlpha] as? Bool) ?? false
                let srcType = CGImageSourceGetType(source) as String? ?? ""
                let detectedMime: String = {
                    if srcType.contains("png") { return "image/png" }
                    if srcType.contains("jpeg") || srcType.contains("jpg") { return "image/jpeg" }
                    if srcType.contains("webp") { return "image/webp" }
                    if srcType.contains("gif") { return "image/gif" }
                    return hasAlpha ? "image/png" : "image/jpeg"
                }()
                if probeOnly {
                    return [
                        "width": effW,
                        "height": effH,
                        "mediaType": detectedMime,
                        "hasAlpha": hasAlpha,
                    ]
                }
                let targetMaxEdge: Int = {
                    let capW = maxWidth > 0 ? maxWidth : effW
                    let capH = maxHeight > 0 ? maxHeight : effH
                    return max(1, min(max(effW, effH), max(capW, capH)))
                }()
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: targetMaxEdge,
                ]
                guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    throw NSError(domain: "DSBotImageIO", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to decode image"])
                }
                let outW = cgImage.width
                let outH = cgImage.height
                let wantPNG = preserveAlpha && hasAlpha
                let qualities: [CGFloat] = [0.85, 0.72, 0.58, 0.44]
                var encodedData: Data?
                var outMime = wantPNG ? "image/png" : "image/jpeg"
                if wantPNG {
                    let mutable = NSMutableData()
                    if let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) {
                        CGImageDestinationAddImage(dest, cgImage, nil)
                        if CGImageDestinationFinalize(dest), mutable.length <= maxBytes {
                            encodedData = mutable as Data
                        }
                    }
                }
                if encodedData == nil {
                    outMime = "image/jpeg"
                    for q in qualities {
                        let mutable = NSMutableData()
                        if let dest = CGImageDestinationCreateWithData(mutable, UTType.jpeg.identifier as CFString, 1, nil) {
                            CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
                            if CGImageDestinationFinalize(dest) {
                                encodedData = mutable as Data
                                if mutable.length <= maxBytes { break }
                            }
                        }
                    }
                }
                guard let finalBytes = encodedData, !finalBytes.isEmpty else {
                    throw NSError(domain: "DSBotImageIO", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode image"])
                }
                return [
                    "base64": finalBytes.base64EncodedString(),
                    "width": outW,
                    "height": outH,
                    "mediaType": outMime,
                    "hasAlpha": outMime == "image/png" ? hasAlpha : false,
                ]
                #else
                throw NSError(domain: "DSBotImageIO", code: 4, userInfo: [NSLocalizedDescriptionKey: "ImageIO unavailable"])
                #endif
            }.value
        }

        await rpc.registerHandler(method: "runtime.ready", handler: Self.makeRuntimeReadyHandler(host: self, rpc: rpc))
        let imageGenCredentialRefs: Set<String> = [
            "GEMINI_API_KEY",
            "OPENAI_API_KEY",
            "OPENAI_COMPAT_API_KEY",
            "DSH_IMAGE_GEN_OPENAI_COMPAT_KEY",
            "ARK_API_KEY",
            "DASHSCOPE_API_KEY",
            "XAI_API_KEY",
            "ZHIPUAI_API_KEY",
        ]
        let isImageRef: @Sendable (String) -> Bool = { ref in
            imageGenCredentialRefs.contains(ref) ||
                ref.range(of: #"^DSH_IMAGE_GEN_OPENAI_COMPAT_KEY_[A-Z0-9_]{1,64}$"#, options: .regularExpression) != nil
        }
        await rpc.registerHandler(method: "credential.resolve") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let ref = params["ref"] as? String ?? ""
            if params["scope"] as? String == "imagegen" || isImageRef(ref) {
                guard isImageRef(ref) else { return ["value": ""] }
                let res = try await self.keychain.getSecret(account: "imagegen:\(ref)", requireBiometrics: false)
                let value = (res["value"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if value.isEmpty, ref == "DSH_IMAGE_GEN_OPENAI_COMPAT_KEY" {
                    let prior = try await self.keychain.getSecret(account: "imagegen:OPENAI_COMPAT_API_KEY", requireBiometrics: false)
                    return ["value": (prior["value"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""]
                }
                return ["value": value]
            }
            let (provider, migrate) = try await MainActor.run {
                (try self.configuredCredentialProvider(params), self.migrateOfficialKey)
            }
            let value = try await self.keychain.modelKey(provider: provider, migrateOfficialKey: migrate)
            return ["value": value]
        }
        await rpc.registerHandler(method: "credential.describe") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let ref = params["ref"] as? String ?? ""
            if params["scope"] as? String == "imagegen" || isImageRef(ref) {
                guard isImageRef(ref) else { return ["configured": false] }
                var accounts = ["imagegen:\(ref)"]
                if ref == "DSH_IMAGE_GEN_OPENAI_COMPAT_KEY" { accounts.append("imagegen:OPENAI_COMPAT_API_KEY") }
                for account in accounts {
                    if let res = try? await self.keychain.getSecret(account: account, requireBiometrics: false),
                       let value = res["value"] as? String,
                       !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return ["configured": true]
                    }
                }
                return ["configured": false]
            }
            do {
                let (provider, migrate) = try await MainActor.run {
                    (try self.configuredCredentialProvider(params), self.migrateOfficialKey)
                }
                _ = try await self.keychain.modelKey(provider: provider, migrateOfficialKey: migrate)
                return ["configured": true]
            } catch {
                return ["configured": false]
            }
        }
        await rpc.registerHandler(method: "device.status") { _ in
            await MainActor.run { DeviceCapabilitiesBridge().deviceStatus() }
        }
        await rpc.registerHandler(method: "workspace.request") { [weak self] params in
            guard let self, let method = params["method"] as? String else { throw IPCFrameError.invalidJSON }
            guard HostRPC.nodeOriginatedMethods.contains(method) else {
                throw IPCFrameError.remoteError(code: -32003, message: "DSH runtime cannot call UI workspace method \(method).")
            }
            return try await self.workspaceCapabilities.nativeWorkspaceRequest(
                method: method,
                params: params["params"] as? [String: Any] ?? [:]
            )
        }
        await rpc.registerHandler(method: "sandbox.js_eval") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let script = params["script"] as? String ?? ""
            let timeoutMs = Int32(params["timeoutMs"] as? Int ?? 2_000)
            return await self.workspaceCapabilities.evaluateQuickJSSandbox(script, timeoutMilliseconds: timeoutMs)
        }
        await rpc.registerHandler(method: "native.python.execute") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let admitted = await MainActor.run { MemoryGovernor.shared.canAdmitHeavyWork() }
            guard admitted else {
                throw IPCFrameError.remoteError(
                    code: -32000,
                    message: "当前设备可用内存偏低（MemoryGovernor 处于紧张/临界档位），已暂缓启动原生 Python 解释器以防闪退。"
                )
            }
            let code = params["code"] as? String ?? ""
            let botId = params["botId"] as? String ?? "main"
            let turnId = params["turnId"] as? String ?? UUID().uuidString
            let timeoutMs = params["timeoutMs"] as? Int ?? 45_000
            let stateful = params["stateful"] as? Bool ?? false
            let resetState = params["reset"] as? Bool ?? false
            let streamChunks = params["streamChunks"] as? Bool ?? false
            let ws = await MainActor.run { self.workspace }
            var chunkHandler: (@Sendable (String) -> Void)? = nil
            if streamChunks {
                chunkHandler = { chunk in
                    Task.detached(priority: .utility) {
                        let payload: [String: Any] = ["turnId": turnId, "chunk": chunk]
                        try? await rpc.notify("job.chunk", params: payload)
                    }
                }
            }
            let execution = try await EmbeddedPythonRunner.shared.executeDetailed(
                code: code,
                sessionID: botId,
                turnID: turnId,
                timeoutMilliseconds: timeoutMs,
                workspace: ws,
                stateful: stateful,
                resetState: resetState,
                onOutputChunk: chunkHandler
            )
            if execution.exitCode != 0 || execution.error?.isEmpty == false {
                let failure = EmbeddedPythonRunner.ScriptFailure(exitCode: execution.exitCode,
                    traceback: execution.error ?? "", output: execution.output)
                let diagnostic = failure.localizedDescription
                return ["output": diagnostic, "error": execution.error ?? diagnostic,
                        "exitCode": Int(execution.exitCode)]
            }
            let cleanOutput = execution.output.isEmpty ? "(无输出)" : execution.output
            return ["output": cleanOutput, "exitCode": Int(execution.exitCode)]
        }
        await rpc.registerHandler(method: "native.python.site_packages") { _ in
            let url = try await EmbeddedPythonRunner.shared.packageDirectory()
            return ["path": url.path, "available": EmbeddedPythonRunner.isAvailable]
        }
        await rpc.registerHandler(method: "native.python.package.begin") { params in
            guard let value = params["id"] as? String, let id = UUID(uuidString: value) else {
                throw IPCFrameError.invalidJSON
            }
            let workerID = (params["workerID"] as? String).flatMap { UUID(uuidString: $0) }
            try await EmbeddedPythonRunner.shared.beginPackageUpdate(id: id, workerID: workerID)
            return ["acquired": true]
        }
        await rpc.registerHandler(method: "native.python.package.end") { params in
            guard let value = params["id"] as? String, let id = UUID(uuidString: value) else {
                throw IPCFrameError.invalidJSON
            }
            await EmbeddedPythonRunner.shared.endPackageUpdate(id: id)
            return ["released": true]
        }
        await rpc.registerHandler(method: "native.python.cancel") { params in
            let botId = params["botId"] as? String ?? ""
            let turnId = params["turnId"] as? String ?? ""
            await EmbeddedPythonRunner.shared.cancel(sessionID: botId, turnID: turnId)
            return ["cancelled": true]
        }
        await rpc.registerHandler(method: "native.provision.approval") { [weak self] params in
            guard let self else { return ["approved": false] }
            let approvalId = UUID().uuidString
            let request = PendingProvisionApproval(
                id: approvalId,
                sessionId: params["sessionId"] as? String ?? "main",
                name: params["name"] as? String ?? "",
                version: params["version"] as? String ?? "",
                riskTier: params["riskTier"] as? String ?? "L2",
                summary: params["summary"] as? String ?? "高风险 L2 能力装配审批",
                digest: params["digest"] as? String,
                signer: params["signer"] as? String
            )
            let approved = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                Task { @MainActor [weak self] in
                    guard let self else {
                        continuation.resume(returning: false)
                        return
                    }
                    // Cancel any stale pending prompt fail-closed before showing the new one.
                    if let stale = self.pendingProvisionApproval {
                        self.resolveProvisionApproval(id: stale.id, approved: false)
                    }
                    self.provisionApprovalContinuations[approvalId] = continuation
                    self.pendingProvisionApproval = request
                }
            }
            return ["approved": approved]
        }
        await rpc.registerHandler(method: "native.apk.install") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let sessionId = (params["sessionId"] as? String ?? "main").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (params["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let version = (params["version"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let sha256 = (params["sha256"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let signer = (params["alpineRsaKeyId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let alpineRelease = (params["alpineRelease"] as? String ?? "3.23.8").trimmingCharacters(in: .whitespacesAndNewlines)
            let arch = (params["architecture"] as? String ?? "aarch64").trimmingCharacters(in: .whitespacesAndNewlines)
            let dependencies = params["dependencies"] as? [String] ?? []
            let riskTier = params["riskTier"] as? String ?? "L2"
            let estimatedDiskMB = (params["estimatedDiskMB"] as? NSNumber)?.doubleValue ?? 0.0

            let allowedName = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789._+-")
            let allowedVer = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._+-")
            guard !name.isEmpty,
                  name.unicodeScalars.allSatisfy({ allowedName.contains($0) }),
                  !version.isEmpty,
                  version.unicodeScalars.allSatisfy({ allowedVer.contains($0) }),
                  sha256.count == 64,
                  !signer.isEmpty else {
                throw IPCFrameError.remoteError(code: -32000, message: "APK 目录条目缺少合法名称、版本、SHA-256 或 RSA 签名键。")
            }

            let majorMinor = alpineRelease.split(separator: ".").prefix(2).joined(separator: ".")
            let branch = majorMinor.isEmpty ? "3.23" : majorMinor
            let candidateURLs = [
                "https://dl-cdn.alpinelinux.org/alpine/v\(branch)/main/\(arch)/\(name)-\(version).apk",
                "https://dl-cdn.alpinelinux.org/alpine/v\(branch)/community/\(arch)/\(name)-\(version).apk",
            ].compactMap(URL.init(string:))

            var downloadedData: Data?
            var lastDownloadError = "HTTP 404"
            for url in candidateURLs {
                do {
                    let (data, response) = try await URLSession.shared.data(from: url)
                    if let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty {
                        downloadedData = data
                        break
                    } else if let http = response as? HTTPURLResponse {
                        lastDownloadError = "HTTP \(http.statusCode)"
                    }
                } catch {
                    lastDownloadError = error.localizedDescription
                }
            }
            guard let payloadData = downloadedData else {
                throw IPCFrameError.remoteError(code: -32000, message: "APK 下载失败（\(name)@\(version)：\(lastDownloadError)）")
            }

            let descriptor = SignedApkOverlayDescriptor(
                name: name,
                version: version,
                sha256: sha256,
                alpineRsaKeyId: signer,
                dependencies: dependencies,
                riskTier: riskTier,
                estimatedDiskMB: estimatedDiskMB
            )
            let overlayURL: URL
            do {
                overlayURL = try await MainActor.run {
                    try self.apkOverlayManager.acquire(
                        descriptor: descriptor,
                        payloadData: payloadData,
                        forSession: sessionId
                    )
                }
            } catch {
                throw IPCFrameError.remoteError(code: -32000, message: error.localizedDescription)
            }

            // HostAlpineAPKInstaller stages downloads in a temporary workspace directory
            // and lets the guest verify package signatures during offline installation.
            let wsFiles = await MainActor.run {
                self.workspace.appendingPathComponent("files", isDirectory: true)
            }
            do {
                let installRes = try await HostAlpineAPKInstaller.install(
                    packages: [name],
                    workspaceFilesURL: wsFiles,
                    sessionID: sessionId
                )
                return [
                    "installed": true,
                    "overlayId": descriptor.id,
                    "overlayPath": overlayURL.path,
                    "sha256Verified": true,
                    "guestInstalled": true,
                    "cachedFiles": installRes.cachedFiles,
                    "output": installRes.output,
                ]
            } catch {
                await MainActor.run {
                    _ = self.apkOverlayManager.release(overlayId: descriptor.id, forSession: sessionId)
                }
                throw IPCFrameError.remoteError(code: -32000, message: "iSH 容器离线安装 \(name) 失败：\(error.localizedDescription)")
            }
        }
        await rpc.registerHandler(method: "browser.action") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let action = params["action"] as? String ?? ""
            let args = params["args"] as? [String: Any] ?? [:]
            let ws = await MainActor.run { self.workspace }
            return try await AgentBrowserController.shared.handleAction(action, args: args, workspace: ws)
        }
        await rpc.registerHandler(method: "native.web_terminal.open") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let rows = (params["rows"] as? NSNumber)?.intValue ?? 24
            let columns = (params["columns"] as? NSNumber)?.intValue ?? 80
            let requestedOwner = params["ownerSessionId"] as? String ?? "main"
            if requestedOwner.hasPrefix("session-") {
                let authorization = try await rpc.request(
                    "web_terminal.resolve_owner",
                    params: ["sessionId": requestedOwner],
                    timeoutSeconds: 10
                )
                guard authorization["ownerSessionId"] as? String == requestedOwner else {
                    throw IPCFrameError.remoteError(
                        code: -32000,
                        message: "Web PTY owner session could not be authenticated."
                    )
                }
            }
            let ownerSessionID = try await MainActor.run {
                try self.authorizedWebTerminalSessionID(requestedOwner)
            }
            guard (2...300).contains(rows), (2...500).contains(columns) else {
                throw ARM64GuestPTYProtocolError.invalidDimensions
            }
            try await MainActor.run { try self.requireTerminalMemoryAdmission() }
            try await LinuxPTYRuntimeRegistry.shared.validateBundledResources()
            let sessionID = try await ARM64GuestPTYWebTerminal.shared.open(
                ownerSessionID: ownerSessionID,
                requestID: params["requestId"] as? String,
                rows: UInt16(rows),
                columns: UInt16(columns)
            )
            return ["sessionId": sessionID, "pushOutput": true]
        }
        await rpc.registerHandler(method: "native.web_terminal.cancel_open") { params in
            guard let requestID = params["requestId"] as? String else { throw IPCFrameError.invalidJSON }
            await ARM64GuestPTYWebTerminal.shared.cancelOpen(requestID: requestID)
            return ["cancelled": true]
        }
        await rpc.registerHandler(method: "native.web_terminal.read") { params in
            guard let sessionID = params["sessionId"] as? String else { throw IPCFrameError.invalidJSON }
            return try await ARM64GuestPTYWebTerminal.shared.read(sessionID: sessionID)
        }
        await rpc.registerHandler(method: "native.web_terminal.write") { params in
            guard let sessionID = params["sessionId"] as? String,
                  let text = params["text"] as? String else { throw IPCFrameError.invalidJSON }
            try await ARM64GuestPTYWebTerminal.shared.write(text, sessionID: sessionID)
            return ["accepted": true]
        }
        await rpc.registerHandler(method: "native.web_terminal.resize") { params in
            guard let sessionID = params["sessionId"] as? String else { throw IPCFrameError.invalidJSON }
            let rows = (params["rows"] as? NSNumber)?.intValue ?? 0
            let columns = (params["columns"] as? NSNumber)?.intValue ?? 0
            guard (2...300).contains(rows), (2...500).contains(columns) else {
                throw ARM64GuestPTYProtocolError.invalidDimensions
            }
            try await ARM64GuestPTYWebTerminal.shared.resize(
                rows: UInt16(rows), columns: UInt16(columns), sessionID: sessionID
            )
            return ["resized": true]
        }
        await rpc.registerHandler(method: "native.web_terminal.ack") { params in
            guard let sessionID = params["sessionId"] as? String else { throw IPCFrameError.invalidJSON }
            let bytes = (params["bytes"] as? NSNumber)?.intValue ?? 0
            await ARM64GuestPTYWebTerminal.shared.acknowledge(sessionID: sessionID, bytes: bytes)
            return ["acked": true]
        }
        await ARM64GuestPTYWebTerminal.shared.setPushHandler { [weak rpc] method, params in
            guard let rpc else { return }
            try? await rpc.notify(method, params: params)
        }
        await rpc.registerHandler(method: "native.web_terminal.close") { params in
            guard let sessionID = params["sessionId"] as? String else { throw IPCFrameError.invalidJSON }
            await ARM64GuestPTYWebTerminal.shared.close(sessionID: sessionID)
            return ["closed": true]
        }
        await rpc.registerHandler(method: "native.guest_subprocess.spawn") { [weak self] params in
            guard let processId = params["processId"] as? String,
                  let argv = params["argv"] as? [String], !argv.isEmpty else {
                throw NSError(domain: "DSBotGuestSubprocess", code: -32602, userInfo: [NSLocalizedDescriptionKey: "Missing processId or argv"])
            }
            let cwd = params["cwd"] as? String ?? "/workspace"
            let streaming = params["streaming"] as? Bool ?? false
            let env = params["env"] as? [String: String] ?? [:]
            return try await withCheckedThrowingContinuation { continuation in
                var stdoutBuf = Data()
                var stderrBuf = Data()
                var resumed = false
                let lock = NSLock()
                let err = ISHKernelBridge.shared().spawnPipeProcess(
                    id: processId,
                    argv: argv,
                    cwd: cwd,
                    env: env,
                    stdoutHandler: { data in
                        if streaming, let rpcChannel = self?.channel {
                            Task {
                                try? await rpcChannel.notify("native.guest_subprocess.chunk", params: [
                                    "processId": processId,
                                    "stream": "stdout",
                                    "dataBase64": data.base64EncodedString()
                                ])
                            }
                        } else {
                            lock.lock(); stdoutBuf.append(data); lock.unlock()
                        }
                    },
                    stderrHandler: { data in
                        if streaming, let rpcChannel = self?.channel {
                            Task {
                                try? await rpcChannel.notify("native.guest_subprocess.chunk", params: [
                                    "processId": processId,
                                    "stream": "stderr",
                                    "dataBase64": data.base64EncodedString()
                                ])
                            }
                        } else {
                            lock.lock(); stderrBuf.append(data); lock.unlock()
                        }
                    },
                    exitHandler: { status in
                        lock.lock()
                        guard !resumed else { lock.unlock(); return }
                        resumed = true
                        let outB64 = streaming ? "" : stdoutBuf.base64EncodedString()
                        let errB64 = streaming ? "" : stderrBuf.base64EncodedString()
                        lock.unlock()
                        continuation.resume(returning: [
                            "exitCode": Int(status),
                            "stdout": outB64,
                            "stderr": errB64
                        ])
                    }
                )
                if let err {
                    lock.lock()
                    if !resumed {
                        resumed = true
                        lock.unlock()
                        continuation.resume(throwing: err)
                    } else {
                        lock.unlock()
                    }
                }
            }
        }
        await rpc.registerHandler(method: "native.guest_subprocess.kill") { params in
            guard let processId = params["processId"] as? String else {
                return ["ok": false]
            }
            let closed = ISHKernelBridge.shared().close(id: processId)
            return ["ok": closed]
        }
        await rpc.registerHandler(method: "native.guest_subprocess.window_update") { params in
            let delta = params["deltaBytes"] as? Int ?? 0
            return ["ok": delta >= 0, "acceptedDeltaBytes": delta]
        }
        await rpc.registerHandler(method: "native.terminal.execute_background") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let command = params["command"] as? String ?? ""
            let botId = params["botId"] as? String ?? "main"
            let webSessionId = params["webSessionId"] as? String
            let turnId = params["turnId"] as? String ?? "termjob_\(UUID().uuidString)"
            let rawTimeout = (params["timeoutSeconds"] as? NSNumber)?.uint64Value ?? 300
            let effectiveTimeout = min(max(10, rawTimeout), ARM64GuestPTYCommandRunner.maxBackgroundTimeoutSeconds)
            let cwd = params["cwd"] as? String
            let env = params["env"] as? [String: String]
            let sessionID = try await MainActor.run {
                try self.authorizedTerminalSessionID(botId: botId, turnId: turnId, webSessionId: webSessionId, allowBackground: true)
            }
            try await MainActor.run {
                try self.requireTerminalMemoryAdmission()
            }
            try await LinuxPTYRuntimeRegistry.shared.validateBundledResources()
            let result = try await ARM64GuestPTYCommandRunner.shared.execute(
                command: command,
                sessionID: sessionID,
                turnID: turnId,
                timeoutSeconds: effectiveTimeout,
                allowBackgroundTimeout: true,
                cwd: cwd,
                environment: env,
                maxOutputBytes: ARM64GuestPTYCommandRunner.backgroundOutputBytes,
                onOutputChunk: { chunk in
                    try? await rpc.notify("job.chunk", params: [
                        "turnId": turnId,
                        "channel": "stdout",
                        "chunk": chunk,
                    ])
                }
            )
            let truncation = result.truncated ? "\n[输出已截断，最多显示 128 KiB]" : ""
            return [
                "exitCode": result.exitCode,
                "output": "[exit \(result.exitCode)]\n\(result.output)\(truncation)",
                "truncated": result.truncated,
                "streamed": true,
            ]
        }
        await rpc.registerHandler(method: "native.terminal.cancel_background") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let botID = params["botId"] as? String ?? "main"
            let turnId = params["turnId"] as? String ?? ""
            guard turnId.hasPrefix("termjob_") else { return ["cancelled": false] }
            let sessionID: String
            if let webID = params["webSessionId"] as? String, !webID.isEmpty {
                sessionID = try await MainActor.run { try self.authorizedWebTerminalSessionID(webID) }
            } else {
                sessionID = botID
            }
            await ARM64GuestPTYCommandRunner.shared.cancel(sessionID: sessionID, turnID: turnId)
            return ["cancelled": true]
        }
        await rpc.registerHandler(method: "native.terminal.session") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let action = (params["action"] as? String ?? "").lowercased()
            let botId = params["botId"] as? String ?? "main"
            let webSessionId = params["webSessionId"] as? String
            let turnId = params["turnId"] as? String ?? "termsess_\(UUID().uuidString)"
            let sessionID = try await MainActor.run {
                try self.authorizedTerminalSessionID(botId: botId, turnId: turnId, webSessionId: webSessionId, allowBackground: true)
            }
            switch action {
            case "open":
                try await MainActor.run { try self.requireTerminalMemoryAdmission() }
                try await LinuxPTYRuntimeRegistry.shared.validateBundledResources()
                let cwd = params["cwd"] as? String
                let env = params["env"] as? [String: String]
                let tid = try await ARM64GuestPTYAgentSessions.shared.open(sessionID: sessionID, turnID: turnId, cwd: cwd, environment: env)
                return ["terminalId": tid, "status": "open"]
            case "exec":
                let tid = params["terminalId"] as? String ?? ""
                let command = params["command"] as? String ?? ""
                let timeout = (params["timeoutSeconds"] as? NSNumber)?.uint64Value ?? 60
                let res = try await ARM64GuestPTYAgentSessions.shared.exec(terminalID: tid, sessionID: sessionID, command: command, timeoutSeconds: timeout, turnID: turnId)
                return ["terminalId": tid, "output": res.output, "exitCode": res.exitCode, "timedOut": res.timedOut]
            case "send":
                let tid = params["terminalId"] as? String ?? ""
                let input = params["input"] as? String ?? ""
                let waitMs = (params["waitMs"] as? NSNumber)?.intValue ?? 500
                let out = try await ARM64GuestPTYAgentSessions.shared.send(terminalID: tid, sessionID: sessionID, input: input, waitMilliseconds: waitMs, turnID: turnId)
                return ["terminalId": tid, "output": out]
            case "read":
                let tid = params["terminalId"] as? String ?? ""
                let res = try await ARM64GuestPTYAgentSessions.shared.read(terminalID: tid, sessionID: sessionID)
                return ["terminalId": tid, "output": res.output, "alive": res.alive]
            case "close":
                let tid = params["terminalId"] as? String ?? ""
                let closed = await ARM64GuestPTYAgentSessions.shared.close(terminalID: tid, sessionID: sessionID)
                return ["terminalId": tid, "closed": closed]
            case "close_all":
                let closedCount = await ARM64GuestPTYAgentSessions.shared.closeAll(sessionID: sessionID)
                return ["closedCount": closedCount]
            case "status":
                #if DSBOT_ISH_RUNTIME_ENABLED
                let slots = await ISHLinuxPTYRuntime.shared.activeSessionTelemetry()
                let persistent = await ARM64GuestPTYAgentSessions.shared.list(sessionID: sessionID).count
                return ["activePTY": slots.active, "maxPTY": slots.max, "persistentSessions": persistent]
                #else
                throw NSError(domain: "DSBotTerminal", code: 501,
                    userInfo: [NSLocalizedDescriptionKey: "此构建未启用 iSH 运行时。"])
                #endif
            case "apk_install":
                let pkgs = (params["packages"] as? [String]) ?? HostAlpineAPKInstaller.defaultToolboxPackages
                let wsFiles = await MainActor.run {
                    self.workspace.appendingPathComponent("files", isDirectory: true)
                }
                let result = try await HostAlpineAPKInstaller.install(
                    packages: pkgs,
                    workspaceFilesURL: wsFiles,
                    sessionID: sessionID
                )
                return [
                    "installed": result.installed,
                    "cachedFiles": result.cachedFiles,
                    "output": result.output,
                ]
            case "list":
                let items = await ARM64GuestPTYAgentSessions.shared.list(sessionID: sessionID).map { info -> [String: Any] in
                    [
                        "terminalId": info.terminalID,
                        "sessionId": info.sessionID,
                        "alive": info.alive,
                        "createdAt": ISO8601DateFormatter().string(from: info.createdAt),
                        "lastUsedAt": ISO8601DateFormatter().string(from: info.lastUsedAt),
                    ]
                }
                return ["sessions": items]
            default:
                throw IPCFrameError.remoteError(code: -32602, message: "Unsupported terminal_session action '\(action)'.")
            }
        }
        await rpc.registerHandler(method: "native.terminal.session.cancel") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            let botId = params["botId"] as? String ?? "main"
            let webSessionId = params["webSessionId"] as? String
            let turnId = params["turnId"] as? String ?? ""
            let sessionID = try await MainActor.run {
                try self.authorizedTerminalSessionID(botId: botId, turnId: turnId, webSessionId: webSessionId, allowBackground: true)
            }
            await ARM64GuestPTYAgentSessions.shared.cancel(sessionID: sessionID, turnID: turnId)
            return ["cancelled": true]
        }
        await rpc.registerHandler(method: "native.tool.execute") { [weak self] params in
            guard let self, let name = params["name"] as? String else { throw IPCFrameError.invalidJSON }
            let botId = params["botId"] as? String ?? "main"
            let webSessionId = params["webSessionId"] as? String
            let turnId = params["turnId"] as? String ?? ""
            if name == "terminal_exec" {
                _ = try await MainActor.run {
                    try self.authorizedTerminalSessionID(botId: botId, turnId: turnId, webSessionId: webSessionId)
                }
                try await MainActor.run {
                    try self.requireTerminalMemoryAdmission()
                }
                try await LinuxPTYRuntimeRegistry.shared.validateBundledResources()
            }
            var arguments = params["args"] as? [String: Any] ?? [:]
            if name == "web_search" {
                let originalQuestion: String? = try await MainActor.run {
                    guard self.webSearchEnabled,
                          let ctx = self.activeTurnsBySession[botId],
                          ctx.turnId == turnId, !ctx.sentCancellation else {
                        throw IPCFrameError.remoteError(code: -32000, message: "当前会话不能发起网页搜索。")
                    }
                    if self.effectiveWebSearchSendOriginalQuestion {
                        guard let q = self.webSearchOriginalQuestionContext(sessionId: botId) else {
                            throw IPCFrameError.remoteError(code: -32000, message: "无法展示将发送的原始问题上下文，已阻止网页搜索。")
                        }
                        return q
                    }
                    return nil
                }
                arguments.removeValue(forKey: "originalQuestion")
                if let originalQuestion {
                    arguments["originalQuestion"] = originalQuestion
                }
            }
            let requestedTerminalTimeout = (arguments["timeoutSeconds"] as? NSNumber)?.uint64Value ?? 120
            let requestedTerminalCwd = arguments["cwd"] as? String
            let requestedTerminalEnv = arguments["env"] as? [String: String]
            let pythonSeconds = (arguments["timeoutSeconds"] as? NSNumber)?.doubleValue ?? 45
            let requestedPythonTimeoutMs = pythonSeconds.isFinite ? Int(max(5, min(90, pythonSeconds)) * 1000) : 45_000
            let requestedPythonStateful = (arguments["stateful"] as? Bool) ?? true
            let requestedPythonReset = (arguments["reset"] as? Bool) ?? false
            return try await self.workspaceCapabilities.executeNativeTool(
                name: name,
                arguments: arguments,
                botId: botId,
                turnId: turnId,
                isGroup: params["isGroup"] as? Bool ?? false,
                pythonRunner: { code, botId, turnId in
                    let admitted = await MainActor.run { MemoryGovernor.shared.canAdmitHeavyWork() }
                    guard admitted else {
                        throw IPCFrameError.remoteError(
                            code: -32000,
                            message: "当前设备可用内存偏低（MemoryGovernor 处于紧张/临界档位），已暂缓启动本机 Python 解释器以防闪退。请关闭后台重型应用后重试。"
                        )
                    }
                    if EmbeddedPythonRunner.isAvailable {
                        let ws = await MainActor.run { self.workspace }
                        return try await EmbeddedPythonRunner.shared.execute(
                            code: code,
                            sessionID: botId,
                            turnID: turnId,
                            timeoutMilliseconds: max(5_000, min(requestedPythonTimeoutMs, 90_000)),
                            workspace: ws,
                            stateful: requestedPythonStateful,
                            resetState: requestedPythonReset
                        )
                    }
                    let result = try await rpc.request("python.execute", params: [
                        "botId": botId, "turnId": turnId, "code": code,
                    ], timeoutSeconds: 60)
                    return result["output"] as? String ?? ""
                },
                terminalRunner: { command, botId, turnId in
                    let sessionID = try await MainActor.run {
                        try self.authorizedTerminalSessionID(botId: botId, turnId: turnId, webSessionId: webSessionId)
                    }
                    try await MainActor.run {
                        try self.requireTerminalMemoryAdmission()
                    }
                    let result = try await ARM64GuestPTYCommandRunner.shared.execute(
                        command: command,
                        sessionID: sessionID,
                        turnID: turnId,
                        timeoutSeconds: min(max(5, requestedTerminalTimeout), ARM64GuestPTYCommandRunner.maxAllowedTimeoutSeconds),
                        cwd: requestedTerminalCwd,
                        environment: requestedTerminalEnv
                    )
                    let truncation = result.truncated ? "\n[输出已截断，最多显示 64 KiB]" : ""
                    let receipt = "[exit \(result.exitCode)]\n\(result.output)\(truncation)"
                    if result.exitCode != 0 { throw LocalCommandFailure(exitCode: result.exitCode, receipt: receipt) }
                    return receipt
                }
            )
        }
        await rpc.registerHandler(method: "native.tool.cancel") { [weak self] params in
            guard let self else { throw IPCFrameError.channelClosed }
            await self.workspaceCapabilities.cancelNativeTool(
                botId: params["botId"] as? String ?? "main",
                turnId: params["turnId"] as? String ?? "",
                pythonCanceller: { botId, turnId in
                    if EmbeddedPythonRunner.isAvailable {
                        await EmbeddedPythonRunner.shared.cancel(sessionID: botId, turnID: turnId)
                    } else {
                        _ = try? await rpc.request("python.cancel", params: ["botId": botId, "turnId": turnId], timeoutSeconds: 5)
                    }
                },
                terminalCanceller: { botId, turnId in
                    await ARM64GuestPTYCommandRunner.shared.cancel(sessionID: botId, turnID: turnId)
                    await ARM64GuestPTYAgentSessions.shared.cancel(sessionID: botId, turnID: turnId)
                }
            )
            return ["cancelled": true]
        }
    }

    private func webSearchOriginalQuestionContext(sessionId: String) -> String? {
        guard let original = messagesBySession[sessionId]?.last(where: { $0.role == "user" })?.content else { return nil }
        let normalized = original
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let scalars = Array(normalized.unicodeScalars.prefix(128))
        let context = String(String.UnicodeScalarView(scalars))
        return context.isEmpty ? nil : context
    }

    private func authorizedTerminalSessionID(
        botId: String,
        turnId: String,
        webSessionId: String? = nil,
        allowBackground: Bool = false
    ) throws -> String {
        if let webSessionId, !webSessionId.isEmpty {
            let mainBot = resolveAddress("main").flatMap { bot(for: $0) }
            if mainBot?.permissionMode == "readOnly" {
                throw IPCFrameError.remoteError(
                    code: -32000,
                    message: "只读保护模式已禁止 Web 工作台会话启动 Linux PTY。"
                )
            }
            return try authorizedWebTerminalSessionID(webSessionId)
        }
        guard let address = resolveAddress(botId),
              address.canonicalSessionId == botId,
              let bot = bot(for: address),
              !bot.isPrivate,
              bot.permissionMode != "readOnly" else {
            throw IPCFrameError.remoteError(
                code: -32000,
                message: "当前 Bot 会话无权启动 Linux PTY（只读和私密会话不可用）。"
            )
        }
        if !allowBackground {
            guard let context = activeTurnsBySession[botId],
                  context.turnId == turnId,
                  !context.sentCancellation else {
                throw IPCFrameError.remoteError(
                    code: -32000,
                    message: "当前 Bot 会话无权启动 Linux PTY（必须属于当前活动回合）。"
                )
            }
        }
        return address.canonicalSessionId
    }

    private func authorizedWebTerminalSessionID(_ ownerSessionID: String) throws -> String {
        if ownerSessionID.range(of: #"^session-[A-Za-z0-9_-]{1,120}$"#, options: .regularExpression) != nil {
            return ownerSessionID
        }
        let botId = ownerSessionID.hasPrefix("ios:") ? String(ownerSessionID.dropFirst(4)) : ownerSessionID
        guard let address = resolveAddress(botId),
              address.canonicalSessionId == botId,
              let bot = bot(for: address),
              !bot.isPrivate else {
            throw IPCFrameError.remoteError(
                code: -32000,
                message: "此 Web 终端会话无权启动 ARM64 Linux PTY（私密或未知会话不可用）。"
            )
        }
        return address.canonicalSessionId
    }

    private func requireTerminalMemoryAdmission() throws {
        let memory = MemoryGovernor.shared.refreshSnapshot()
        guard memory.tier != .critical,
              memory.availableMB == 0 || memory.availableMB >= 512 else {
            throw IPCFrameError.remoteError(
                code: -32000,
                message: "当前可用内存不足以安全启动 ARM64 Linux guest（需要至少约 512 MiB 可用空间）；请关闭其他应用后重试。"
            )
        }
    }

    private func loadPersistedWorkspace() throws {
        do {
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
            func load<T: Decodable>(_ name: String, fallback: T) throws -> T {
                let file = workspace.appendingPathComponent(name)
                guard FileManager.default.fileExists(atPath: file.path) else { return fallback }
                return try JSONDecoder().decode(T.self, from: Data(contentsOf: file))
            }
            bots = try load("bots.json", fallback: Self.defaultBots)
            if bots.isEmpty { bots = Self.defaultBots }
            messagesBySession = try load("chats.json", fallback: [:])
            legacyMessagesBySession = messagesBySession
            workspaceReadable = true
            restoreInterruptedStreamingDraftIfNeeded()
        } catch {
            workspaceReadable = false
            throw IPCFrameError.remoteError(code: -32000, message: "无法读取本机工作区。原有文件已保留。")
        }
    }

    private func flushWorkspacePersistence() async {
        guard workspaceReadable else { return }
        persistDebounceWorkItem?.cancel()
        persistDebounceWorkItem = nil
        let botsSnapshot = bots
        let chatsSnapshot = legacyMessagesBySession
        let root = workspace
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            persistQueue.async { [weak self] in
                do {
                    try JSONEncoder().encode(botsSnapshot).write(
                        to: root.appendingPathComponent("bots.json"),
                        options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                    )
                    try JSONEncoder().encode(chatsSnapshot).write(
                        to: root.appendingPathComponent("chats.json"),
                        options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                    )
                    Task { @MainActor in self?.workspaceError = nil }
                } catch {
                    Task { @MainActor in self?.workspaceError = "保存本机工作区失败。请检查存储空间后重试。" }
                }
                continuation.resume()
            }
        }
    }

    private var lastPersistedLegacySignature: Int = -1

    private func persistWorkspace(immediate: Bool = false) {
        guard workspaceReadable else { return }
        persistDebounceWorkItem?.cancel()
        persistDebounceWorkItem = nil
        let botsSnapshot = bots
        var sig = legacyMessagesBySession.count
        for (k, msgs) in legacyMessagesBySession {
            sig = sig &* 31 &+ k.hashValue &+ msgs.count &+ (msgs.last?.id.hashValue ?? 0)
        }
        let shouldWriteLegacyChats = (sig != lastPersistedLegacySignature)
        let chatsSnapshot: [String: [ChatMessageItem]]? = shouldWriteLegacyChats ? legacyMessagesBySession : nil
        if shouldWriteLegacyChats {
            lastPersistedLegacySignature = sig
        }
        let root = workspace
        let writeBlock: @Sendable () -> Void = { [weak self] in
            do {
                try JSONEncoder().encode(botsSnapshot).write(
                    to: root.appendingPathComponent("bots.json"),
                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                )
                if let chatsSnapshot {
                    try JSONEncoder().encode(chatsSnapshot).write(
                        to: root.appendingPathComponent("chats.json"),
                        options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                    )
                }
                Task { @MainActor in self?.workspaceError = nil }
            } catch {
                Task { @MainActor in self?.workspaceError = "保存本机工作区失败。请检查存储空间后重试。" }
            }
        }
        if immediate {
            persistQueue.async(execute: writeBlock)
            return
        }
        let item = DispatchWorkItem(block: writeBlock)
        persistDebounceWorkItem = item
        persistQueue.asyncAfter(deadline: .now() + .milliseconds(250), execute: item)
    }

    private func streamingDraftURL(turnId: String? = nil) -> URL {
        if let turnId, !turnId.isEmpty {
            let safeId = turnId.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
            return workspace
                .appendingPathComponent("streaming-drafts", isDirectory: true)
                .appendingPathComponent("\(safeId).json")
        }
        return workspace.appendingPathComponent("streaming-draft.json")
    }

    private func restoreInterruptedStreamingDraftIfNeeded() {
        let legacyURL = streamingDraftURL()
        let draftsDir = workspace.appendingPathComponent("streaming-drafts", isDirectory: true)
        // Restarts can overlap a pending write on the same serial queue. Read after it.
        let drafts = persistQueue.sync {
            InterruptedTurnCheckpointStore.read(in: draftsDir, legacyURL: legacyURL)
        }
        // Files are retained until a later acknowledged completion or explicit session clear.
        // Reopening the app without taking action must not consume the checkpoint.
        for (url, record) in drafts {
            guard resolveAddress(record.sessionId) != nil else { continue }
            guard record.task != nil || !record.content.isEmpty || !record.reasoning.isEmpty else {
                persistQueue.async { try? FileManager.default.removeItem(at: url) }
                continue
            }
            rememberInterruptedRecovery(record, at: url)
        }
    }

    private func rememberInterruptedRecovery(_ record: StreamingDraftRecord, at url: URL) {
        guard let address = resolveAddress(record.sessionId) else { return }
        let sessionId = address.canonicalSessionId
        recoveryFiles[sessionId, default: []].insert(url)
        runtimeInterruptedSessions.insert(sessionId)
        taskCheckpoints[sessionId] = record.task
        if record.content.isEmpty && record.reasoning.isEmpty { recoveryPreviews.removeValue(forKey: sessionId) }
        guard !record.content.isEmpty || !record.reasoning.isEmpty,
              (recoveryPreviews[sessionId]?.timestamp ?? .distantPast) <= record.updatedAt else { return }
        var preview = ChatMessageItem(
            id: "recovery-" + url.deletingPathExtension().lastPathComponent,
            sessionId: sessionId, role: "assistant",
            content: record.content, reasoning: record.reasoning, timestamp: record.updatedAt
        )
        preview.incomplete = true
        preview.checkpointTurn = record.checkpointTurn
        recoveryPreviews[sessionId] = preview
    }

    private func uncommittedTail(_ value: String, after consumed: Int) -> String {
        guard consumed > 0 else { return value }
        return String(decoding: value.utf8.dropFirst(consumed), as: UTF8.self)
    }

    private func checkpointStreamingDraftIfNeeded(
        for ctx: ActiveTurnContext, force: Bool = false, interrupted: Bool = false
    ) {
        guard ctx.dispatchStarted, let address = resolveAddress(ctx.sessionId),
              let profile = bot(for: address) else { return }
        let totalBytes = ctx.streamState.contentByteCount + ctx.streamState.reasoningByteCount
        let uptime = ProcessInfo.processInfo.systemUptime
        let sinceWrite = uptime - ctx.lastDraftSavedUptime
        let deltaBytes = totalBytes - ctx.lastDraftSavedByteCount
        guard force || (totalBytes > 0 && ctx.lastDraftSavedByteCount == 0) ||
            (deltaBytes >= 1_536 && sinceWrite >= 1.0) ||
            (deltaBytes > 0 && sinceWrite >= 4.0) else { return }
        ctx.lastDraftSavedUptime = uptime
        ctx.lastDraftSavedByteCount = totalBytes
        let draft = StreamingDraftRecord(
            task: ctx.taskCheckpoint, sessionId: ctx.sessionId,
            content: ctx.recoveryContent.snapshot(maxBytes: ctx.streamState.contentByteCount - ctx.durability.content),
            reasoning: ctx.recoveryReasoning.snapshot(maxBytes: ctx.streamState.reasoningByteCount - ctx.durability.reasoning),
            updatedAt: Date(), checkpointTurn: ctx.checkpointTurn
        )
        let url = streamingDraftURL(turnId: ctx.turnId)
        guard draft.task != nil || !draft.content.isEmpty || !draft.reasoning.isEmpty else {
            clearStreamingDraft(turnId: ctx.turnId)
            return
        }
        if interrupted { rememberInterruptedRecovery(draft, at: url) }
        // Keep new private-session checkpoints in memory only.
        guard !profile.isPrivate else { return }
        persistQueue.async { [weak self] in
            do {
                try InterruptedTurnCheckpointStore.write(draft, to: url)
            } catch {
                Task { @MainActor [weak self] in
                    self?.workspaceError = "部分输出的恢复点未能写入，请检查设备存储。"
                }
            }
        }
    }

    private func retireInterruptedRecovery(for sessionId: String) {
        runtimeInterruptedSessions.remove(sessionId)
        taskCheckpoints.removeValue(forKey: sessionId)
        recoveryPreviews.removeValue(forKey: sessionId)
        guard let files = recoveryFiles.removeValue(forKey: sessionId) else { return }
        persistQueue.async {
            for url in files { try? FileManager.default.removeItem(at: url) }
        }
    }

    private func clearStreamingDraft(turnId: String) {
        let url = streamingDraftURL(turnId: turnId)
        persistQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func flushPendingStreamBuffers(for sessionId: String) {
        guard let ctx = activeTurnsBySession[sessionId] else { return }
        ctx.flushScheduled = false
        ctx.streamFlushEpoch &+= 1
        ctx.lastStreamFlushUptime = ProcessInfo.processInfo.systemUptime
        var grew = false
        var deltaBytes = 0
        ctx.streamState.performBatchUpdate {
            if !ctx.pendingReasoningBuffer.isEmpty {
                deltaBytes += ctx.pendingReasoningBuffer.utf8.count
                ctx.recoveryReasoning.append(ctx.pendingReasoningBuffer)
                ctx.streamState.appendReasoning(ctx.pendingReasoningBuffer)
                ctx.pendingReasoningBuffer = ""
                if !ctx.sentCancellation, ctx.streamState.phase != .thinking {
                    ctx.streamState.phase = .thinking
                }
                if ctx.streamState.liveToolSummary != nil {
                    ctx.streamState.liveToolSummary = nil
                }
                grew = true
            }
            if !ctx.pendingContentBuffer.isEmpty {
                deltaBytes += ctx.pendingContentBuffer.utf8.count
                if ctx.firstVisibleTextUptime == nil {
                    ctx.firstVisibleTextUptime = ProcessInfo.processInfo.systemUptime
                }
                ctx.recoveryContent.append(ctx.pendingContentBuffer)
                ctx.streamState.appendContent(ctx.pendingContentBuffer)
                ctx.pendingContentBuffer = ""
                if !ctx.sentCancellation, ctx.streamState.phase != .generating {
                    ctx.streamState.phase = .generating
                }
                if ctx.streamState.liveToolSummary != nil {
                    ctx.streamState.liveToolSummary = nil
                }
                grew = true
            }
            if grew {
                let now = Date()
                if ctx.firstStreamTokenAt == nil {
                    ctx.firstStreamTokenAt = now
                }
                let wallElapsed = max(0.25, now.timeIntervalSince(ctx.startedAt))
                let elapsedSeconds = Int(wallElapsed)
                if ctx.streamState.elapsedSeconds != elapsedSeconds {
                    ctx.streamState.elapsedSeconds = elapsedSeconds
                }
                let uptime = ProcessInfo.processInfo.systemUptime
                if deltaBytes > 0 {
                    if let prev = ctx.lastStreamDeltaUptime {
                        let gap = uptime - prev
                        ctx.activeGenerationDuration += (gap > 0 && gap <= 2.0) ? gap : 0.05
                    } else {
                        ctx.activeGenerationDuration += 0.05
                    }
                    ctx.lastStreamDeltaUptime = uptime
                    ctx.streamRateWindowSamples.append((uptime: uptime, bytes: deltaBytes))
                    let cutoff = uptime - 2.5
                    if let firstKeep = ctx.streamRateWindowSamples.firstIndex(where: { $0.uptime >= cutoff }) {
                        if firstKeep > 0 {
                            ctx.streamRateWindowSamples.removeFirst(firstKeep)
                        }
                    } else {
                        ctx.streamRateWindowSamples.removeAll(keepingCapacity: true)
                    }
                }
                if !ctx.streamRateWindowSamples.isEmpty,
                   uptime - ctx.lastStreamRateSampleUptime >= 1.0 {
                    let span = uptime - ctx.streamRateWindowSamples[0].uptime
                    if span >= 0.35 || ctx.streamRateWindowSamples.count >= 3 {
                        ctx.lastStreamRateSampleUptime = uptime
                        let windowBytes = ctx.streamRateWindowSamples.reduce(0) { $0 + $1.bytes }
                        let speed = Int(Double(windowBytes) / max(0.5, span))
                        if ctx.streamState.bytesPerSecond != speed { ctx.streamState.bytesPerSecond = speed }
                    }
                }
            }
        }
        if grew {
            checkpointStreamingDraftIfNeeded(for: ctx)
        }
    }

    private func scheduleStreamFlushIfNeeded(for sessionId: String) {
        guard let ctx = activeTurnsBySession[sessionId], !ctx.flushScheduled else { return }
        // Zero-delay flush for the very first reasoning token AND the very first visible text token
        let isFirstVisibleText = ctx.streamState.content.isEmpty && !ctx.pendingContentBuffer.isEmpty
        let isFirstReasoning = ctx.streamState.reasoning.isEmpty && !ctx.pendingReasoningBuffer.isEmpty
        if isFirstVisibleText || isFirstReasoning {
            flushPendingStreamBuffers(for: sessionId)
            return
        }
        let streamedBytes = ctx.streamState.contentByteCount + ctx.streamState.reasoningByteCount
        let flushInterval: UInt64 = ProcessInfo.processInfo.isLowPowerModeEnabled ? 100_000_000
            : (streamedBytes >= 262_144 || activeTurnsBySession.count > 1) ? 66_000_000
            : streamedBytes >= 65_536
            ? 50_000_000
            : (streamedBytes >= 16_384 ? 42_000_000 : 33_000_000)
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let elapsedNs: UInt64 = ctx.lastStreamFlushUptime.isFinite && nowUptime > ctx.lastStreamFlushUptime
            ? UInt64((nowUptime - ctx.lastStreamFlushUptime) * 1_000_000_000)
            : flushInterval
        if elapsedNs >= flushInterval {
            flushPendingStreamBuffers(for: sessionId)
            return
        }
        ctx.flushScheduled = true
        let epoch = ctx.streamFlushEpoch
        let remainingNs = flushInterval - elapsedNs
        Task { @MainActor [weak self, weak ctx] in
            // Leading-edge pacer: absorb only the remaining frame budget left by the Node relay.
            try? await Task.sleep(nanoseconds: remainingNs)
            guard !Task.isCancelled, let self, let ctx,
                  self.activeTurnsBySession[sessionId] === ctx,
                  ctx.streamFlushEpoch == epoch else { return }
            self.flushPendingStreamBuffers(for: sessionId)
        }
    }

    private func finishTurn(for sessionId: String? = nil, params: [String: Any] = [:]) {
        let targetSessionId = sessionId ?? streamingSessionId
        guard let targetSessionId, let ctx = activeTurnsBySession[targetSessionId] else {
            syncActiveStreamMirrors()
            return
        }
        if unconfirmedSubmissionSessions.contains(targetSessionId) {
            unconfirmedSubmissionSessions.remove(targetSessionId)
        }
        let pendingRetry = retryRequests[targetSessionId] != nil ? retryRequests.removeValue(forKey: targetSessionId) : nil
        if retryErrorReasons[targetSessionId] != nil {
            retryErrorReasons.removeValue(forKey: targetSessionId)
        }
        flushPendingStreamBuffers(for: targetSessionId)
        let terminalStatus = params["status"] as? String
        let runtimeInterrupted = ctx.interruptionRequested || params["interruptedByRuntime"] as? Bool == true
            || params["durabilityUnconfirmed"] as? Bool == true
        if !runtimeInterrupted, terminalStatus == "error", pendingRetry != nil || retryFeedbackBySession[targetSessionId] == .expired {
            retryFeedbackBySession[targetSessionId] = .expired
        } else if retryFeedbackBySession[targetSessionId] != nil {
            retryFeedbackBySession.removeValue(forKey: targetSessionId)
        }
        let resumable = ctx.dispatchStarted && params["submitted"] as? Bool != false
            && ["error", "aborted", "incomplete"].contains(terminalStatus ?? "")
        if runtimeInterrupted || resumable {
            if ctx.taskCheckpoint?.sequence == nil, let meta = params["userMessage"] as? [String: Any],
               let seq = meta["seq"] as? Int, let id = meta["id"] as? String {
                ctx.taskCheckpoint?.sequence = seq
                ctx.taskCheckpoint?.messageID = id
                ctx.taskCheckpoint?.latestID = id
            }
            let cause = TaskInterruption.classify(streamErrorsBySession[targetSessionId],
                                                   status: ctx.sentCancellation || !runtimeInterrupted ? terminalStatus : nil)
            ctx.taskCheckpoint?.cause = cause
            runtimeInterruptedSessions.insert(targetSessionId)
            checkpointStreamingDraftIfNeeded(for: ctx, force: true, interrupted: true)
        } else {
            clearStreamingDraft(turnId: ctx.turnId)
            if terminalStatus == "completed" { retireInterruptedRecovery(for: targetSessionId) }
        }
        let turnId = ctx.turnId
        for index in dshToolActivities.indices where dshToolActivities[index].sessionId == targetSessionId
            && dshToolActivities[index].turnId == turnId && dshToolActivities[index].phase == "started" {
            let wasAborted = params["status"] as? String == "aborted"
            dshToolActivities[index].phase = runtimeInterrupted || resumable ? "unknown" : (wasAborted ? "cancelled" : "failed")
            if dshToolActivities[index].result.isEmpty {
                dshToolActivities[index].result = "未收到工具结果，请先核对实际状态。"
            }
        }
        var telemetry = telemetryBySession[targetSessionId] ?? SessionLiveTelemetry()
        var turnOutputTokens = 0
        if let usage = params["usage"] as? [String: Any] {
            telemetry.inputTokens += usage["inputTokens"] as? Int ?? 0
            telemetry.cacheReadTokens += usage["cacheReadTokens"] as? Int ?? 0
            turnOutputTokens = usage["outputTokens"] as? Int ?? 0
            telemetry.outputTokens += turnOutputTokens
        }
        if turnOutputTokens > 0 {
            let activeGenMs = Int((ctx.activeGenerationDuration * 1_000).rounded())
            if activeGenMs >= 200 {
                telemetry.modelDurationMs += activeGenMs
            } else {
                let wallMs: Int
                if let dur = params["durationMs"] as? Int, dur > 0 {
                    wallMs = dur
                } else {
                    wallMs = max(1, Int(Date().timeIntervalSince(ctx.startedAt) * 1_000))
                }
                let ttftMs = ctx.firstTokenMs ?? 0
                telemetry.modelDurationMs += max(200, wallMs - min(ttftMs, max(0, wallMs - 200)))
            }
        }
        if let ttft = ctx.firstTokenMs, ttft > 0 {
            telemetry.ttftSumMs += ttft
            telemetry.ttftSamples += 1
        }
        telemetryBySession[targetSessionId] = telemetry

        // Stamp authoritative SQLite id & sequence onto the user message sent in this turn so rewind/delete always truncate SQLite.
        if let userMeta = params["userMessage"] as? [String: Any],
           let userSeq = userMeta["seq"] as? Int,
           var list = messagesBySession[targetSessionId],
           let lastUserIdx = list.firstIndex(where: { $0.id == turnId && $0.sequence == nil }) {
            if userSeq >= 0 { commitPendingThreadTitle(for: ctx) }
            let existing = list[lastUserIdx]
            let authId = (userMeta["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? existing.id
            let authTs: Date = {
                if let ms = userMeta["timestamp"] as? NSNumber { return Date(timeIntervalSince1970: ms.doubleValue / 1_000) }
                return existing.timestamp
            }()
            list[lastUserIdx] = ChatMessageItem(
                id: authId,
                sessionId: existing.sessionId,
                role: existing.role,
                content: existing.content,
                reasoning: existing.reasoning,
                timestamp: authTs,
                sequence: userSeq
            )
            list[lastUserIdx].checkpointTurn = userMeta["checkpointTurn"] as? Int
            messagesBySession[targetSessionId] = list
        }
        if let userRows = params["userMessages"] as? [[String: Any]], !userRows.isEmpty {
            mergeCommittedRows(Self.decodeHistoryMessages(["messages": userRows], sessionId: targetSessionId), for: targetSessionId)
        }

        let isIncomplete = params["status"] as? String != "completed"
        if let persistedRounds = params["assistantMessages"] as? [[String: Any]], !persistedRounds.isEmpty {
            var appendedAny = false
            for round in persistedRounds {
                let text = round["content"] as? String ?? ""
                let think = round["reasoning"] as? String ?? ""
                guard !text.isEmpty || !think.isEmpty || round["retried"] as? Bool == true else { continue }
                let msgId = (round["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
                let seq = round["seq"] as? Int
                let ts: Date = {
                    if let ms = round["timestamp"] as? NSNumber { return Date(timeIntervalSince1970: ms.doubleValue / 1_000) }
                    return Date()
                }()
                var item = ChatMessageItem(id: msgId, sessionId: targetSessionId, role: "assistant", content: text, reasoning: think, timestamp: ts, sequence: seq)
                item.checkpointTurn = round["checkpointTurn"] as? Int
                item.incomplete = (round["incomplete"] as? Bool) ?? isIncomplete
                item.historyPreview = round["truncated"] as? Bool
                Self.applyAssistantPresentation(round, to: &item)
                if let existingIdx = messagesBySession[targetSessionId]?.firstIndex(where: { $0.id == msgId }) {
                    // A bounded completion preview must not downgrade a full committed step.
                    if item.historyPreview == true, var existing = messagesBySession[targetSessionId]?[existingIdx],
                       existing.historyPreview != true {
                        existing.checkpointTurn = item.checkpointTurn ?? existing.checkpointTurn
                        if item.retried == true { existing.retried = true }
                        if item.incomplete == true { existing.incomplete = true }
                        messagesBySession[targetSessionId]?[existingIdx] = existing
                    } else {
                        messagesBySession[targetSessionId]?[existingIdx] = item
                    }
                } else {
                    messagesBySession[targetSessionId, default: []].append(item)
                }
                appendedAny = true
            }
            if appendedAny { persistWorkspace() }
        } else if !runtimeInterrupted || recoveryPreviews[targetSessionId] == nil {
            let provisionalText = uncommittedTail(ctx.streamState.content, after: ctx.committedContentBytes)
            let provisionalThinking = uncommittedTail(ctx.streamState.reasoning, after: ctx.committedReasoningBytes)
            let authoritativeContent = (params["finalContent"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let authoritativeReasoning = (params["finalReasoning"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let finalText: String
            if !authoritativeContent.isEmpty && (provisionalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || authoritativeContent.count > provisionalText.count) {
                finalText = authoritativeContent
            } else {
                finalText = provisionalText
            }
            let finalThink: String
            if !authoritativeReasoning.isEmpty && (provisionalThinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || authoritativeReasoning.count > provisionalThinking.count) {
                finalThink = authoritativeReasoning
            } else {
                finalThink = provisionalThinking
            }
            if !finalText.isEmpty || !finalThink.isEmpty {
                var item = ChatMessageItem(sessionId: targetSessionId, role: "assistant", content: finalText, reasoning: finalThink)
                item.incomplete = isIncomplete
                item.checkpointTurn = ctx.checkpointTurn
                if let transcript = params["transcript"],
                   let bytes = try? JSONSerialization.data(withJSONObject: transcript) {
                    item.transcript = try? JSONDecoder().decode([ProviderMessage].self, from: bytes)
                    item.providerProfile = params["profile"] as? String
                }
                messagesBySession[targetSessionId, default: []].append(item)
                persistWorkspace()
            }
        }
        if let usage = params["usage"] as? [String: Any] {
            let model = usage["model"] as? String ?? ModelProvider.defaultModel
            let inputTokens = usage["inputTokens"] as? Int ?? 0
            let cacheReadTokens = usage["cacheReadTokens"] as? Int ?? 0
            let outputTokens = usage["outputTokens"] as? Int ?? 0
            CostBudgetGovernor.shared.recordUsage(
                model: model,
                inputTokens: inputTokens,
                cacheReadTokens: cacheReadTokens,
                outputTokens: outputTokens
            )
        }
        ctx.groupLeaseWatchdogTask?.cancel()
        ctx.groupLeaseWatchdogTask = nil
        ctx.stallWatchdogTask?.cancel()
        ctx.stallWatchdogTask = nil
        ctx.streamState.reset()
        if var rows = messagesBySession[targetSessionId], rows.count > 12 {
            if compactHistory(&rows, session: targetSessionId, appended: true) { messagesBySession[targetSessionId] = rows }
        }
        compactOldToolActivityPayloads(sessionId: targetSessionId)
        activeTurnsBySession.removeValue(forKey: targetSessionId)
        chronologicalStreamingSessions.remove(targetSessionId)
        if pendingApprovals.contains(where: { $0.turnId == turnId }) {
            let matchingApprovalIDs = pendingApprovals.lazy.filter { $0.turnId == turnId }.map(\.id)
            if !approvalReceiptErrors.isEmpty {
                let remaining = approvalReceiptErrors.subtracting(matchingApprovalIDs)
                if remaining.count != approvalReceiptErrors.count { approvalReceiptErrors = remaining }
            }
            pendingApprovals.removeAll { $0.turnId == turnId }
        }
        if pendingDSHQuestions.contains(where: { $0.turnId == turnId }) {
            let matchingQuestionIDs = pendingDSHQuestions.lazy.filter { $0.turnId == turnId }.map(\.id)
            if !questionReceiptErrors.isEmpty {
                let remaining = questionReceiptErrors.subtracting(matchingQuestionIDs)
                if remaining.count != questionReceiptErrors.count { questionReceiptErrors = remaining }
            }
            pendingDSHQuestions.removeAll { $0.turnId == turnId }
        }
        syncActiveStreamMirrors()

        if !runtimeInterrupted,
           params["historyTrimmed"] as? Bool == true || ctx.wire.shouldReconcile(
              version: params["streamVersion"] as? Int, through: params["deltaThrough"] as? Int),
           let start = params["startSeq"] as? Int, let end = params["nextSeq"] as? Int {
            reconcileCompletedTurn(sessionId: targetSessionId, lower: start, upper: end)
        }

        if params["status"] as? String == "completed", lastCancelledSessionId != targetSessionId {
            let generation = runtimeGeneration
            Task { @MainActor [weak self] in
                await self?.advanceQueueAfterCompletion(session: targetSessionId, generation: generation)
            }
        }
    }

    private func registerUINotifications(on rpc: IPCChannel) async {
        uiNotifContinuation?.finish()
        let (stream, continuation) = AsyncStream<(String, [String: Any])>.makeStream()
        uiNotifContinuation = continuation
        _ = await rpc.onNotification { method, params in
            continuation.yield((method, params))
        }
        Task { @MainActor [weak self] in
            for await (method, params) in stream {
                guard let self, self.channel === rpc else { break }
                if method == "session.changed" {
                    if let changedId = params["sessionId"] as? String,
                       !changedId.isEmpty,
                       !self.isSessionStreaming(changedId) {
                        self.invalidateChatRepair(changedId)
                        self.historyEpochs[changedId] = UUID()
                        self.historyLoads.removeValue(forKey: changedId)?.cancel()
                        self.loadingHistoryIDs.remove(changedId)
                        self.loadedHistoryIDs.remove(changedId)
                        if self.visibleChatSessionId == changedId {
                            Task { @MainActor [weak self] in
                                try? await self?.loadSessionHistory(changedId)
                            }
                        }
                    }
                    continue
                }
                if method == "runtime.workerExited" {
                    if let value = params["workerID"] as? String, let workerID = UUID(uuidString: value) {
                        await EmbeddedPythonRunner.shared.retirePackageWorker(workerID)
                    }
                    continue
                }
                if method == "runtime.recovering" {
                    self.startupWaitingPlugins = []
                    self.runtimeRecovering = true
                    self.runtimeGeneration = UUID()
                    let kind = (params["kind"] as? String).flatMap(RuntimeEvidenceKind.init(rawValue:)) ?? .workerExit
                    self.recordRuntimeEvidence(kind, exitCode: params["exitCode"] as? Int)
                    self.effectiveWebSearchSendOriginalQuestion = false
                    self.approvalReceiptErrors.removeAll()
                    self.pendingApprovals.removeAll()
                    self.questionReceiptErrors.removeAll()
                    self.pendingDSHQuestions.removeAll()
                    for ctx in self.activeTurnsBySession.values {
                        let sessionId = ctx.sessionId
                        let turnId = ctx.turnId
                        Task {
                            await self.workspaceCapabilities.cancelNativeTool(
                                botId: sessionId, turnId: turnId,
                                pythonCanceller: { botId, turnId in
                                    await EmbeddedPythonRunner.shared.cancel(sessionID: botId, turnID: turnId)
                                },
                                terminalCanceller: { botId, turnId in
                                    await ARM64GuestPTYCommandRunner.shared.cancel(sessionID: botId, turnID: turnId)
                                    await ARM64GuestPTYAgentSessions.shared.cancel(sessionID: botId, turnID: turnId)
                                }
                            )
                        }
                    }
                    continue
                }
                if method == "runtime.failed" {
                    self.startupWaitingPlugins = []
                    self.recordRuntimeEvidence(.runtimeFailed)
                    self.runtimeRecovering = false
                    let message = params["message"] as? String ?? "内嵌 DSH 运行时启动失败。"
                    self.resolveRuntimeReadiness(.remoteError(code: -32000, message: message))
                    self.effectiveWebSearchSendOriginalQuestion = false
                    self.state = .failed(message)
                    continue
                }
                if method == "usage.request.metrics" {
                    self.recordRequestUsageMetrics(params)
                    continue
                }
                if method == "plugins.progress" {
                    if let detail = params["detail"] as? String, !detail.isEmpty {
                        self.pluginInstallStage = detail
                    }
                    continue
                }
                if method == "runtime.startup.pluginsWaiting" {
                    if let plugins = params["plugins"] as? [String], self.startupWaitingPlugins != plugins {
                        self.startupWaitingPlugins = plugins
                    }
                    continue
                }
                if method.hasPrefix("approval.") {
                    if let sId = params["sessionId"] as? String {
                        self.activeTurnsBySession[sId]?.lastActivityAt = Date()
                    }
                    self.handleNativeApprovalNotification(method: method, params: params)
                    continue
                }
                if method.hasPrefix("user-question.") {
                    if let sId = params["sessionId"] as? String {
                        self.activeTurnsBySession[sId]?.lastActivityAt = Date()
                    }
                    self.handleDSHQuestionNotification(method: method, params: params)
                    continue
                }
                if method == "dsh.tool.event" {
                    if let sId = params["sessionId"] as? String {
                        self.activeTurnsBySession[sId]?.lastActivityAt = Date()
                    }
                    self.handleDSHToolNotification(params)
                    continue
                }
                if method == "dsh.tool.output" {
                    self.handleDSHToolOutput(params)
                    continue
                }
                if method == "dsh.approval.event" {
                    if let sId = params["sessionId"] as? String {
                        self.activeTurnsBySession[sId]?.lastActivityAt = Date()
                    }
                    self.handleDSHApprovalAuditNotification(params)
                    continue
                }
                guard let sessionId = params["sessionId"] as? String,
                      let turnId = params["turnId"] as? String,
                      let ctx = self.activeTurnsBySession[sessionId],
                      ctx.turnId == turnId else { continue }
                switch method {
                case "chat.modelRouted":
                    guard let model = params["model"] as? String, !model.isEmpty,
                          ctx.routedModel != model else { continue }
                    self.objectWillChange.send()
                    ctx.routedModel = model
                case "chat.userCommitted":
                    guard let raw = params["message"] as? [String: Any],
                          raw["sessionId"] as? String == sessionId, raw["role"] as? String == "user",
                          let sequence = raw["sequence"] as? Int, sequence >= 0,
                          let message = Self.decodeHistoryMessages(["messages": [raw]], sessionId: sessionId).first
                    else { continue }
                    if params["steered"] as? Bool != true,
                       params["clientTurnId"] as? String == turnId {
                        self.commitPendingThreadTitle(for: ctx)
                    }
                    if let checkpointTurn = message.checkpointTurn { ctx.checkpointTurn = checkpointTurn }
                    if ctx.taskCheckpoint?.sequence == nil {
                        ctx.taskCheckpoint?.sequence = sequence
                        ctx.taskCheckpoint?.messageID = message.id
                    }
                    ctx.taskCheckpoint?.latestID = message.id
                    self.checkpointStreamingDraftIfNeeded(for: ctx, force: true)
                    if self.unconfirmedSubmissionSessions.contains(sessionId) {
                        self.unconfirmedSubmissionSessions.remove(sessionId)
                    }
                    if params["steered"] as? Bool != true,
                       let index = self.messagesBySession[sessionId]?.firstIndex(where: { $0.id == turnId && $0.sequence == nil }) {
                        if self.messagesBySession[sessionId]?.contains(where: { $0.id == message.id }) == true {
                            if message.id == turnId { self.messagesBySession[sessionId]?[index] = message }
                            else { self.messagesBySession[sessionId]?.remove(at: index) }
                        } else {
                            self.messagesBySession[sessionId]?[index] = message
                        }
                        if let current = self.messagesBySession[sessionId], current.count > 1 {
                            self.messagesBySession[sessionId] = Self.sortSessionMessages(current)
                        }
                    } else {
                        self.flushPendingStreamBuffers(for: sessionId)
                        self.upsertChronologicalMessage(message)
                        if ctx.streamState.recentSteerNote != nil {
                            ctx.streamState.recentSteerNote = nil
                        }
                    }
                case "chat.stepCommitted":
                    guard !ctx.sentCancellation, let sequence = params["sequence"] as? Int,
                          sequence > ctx.latestPresentationSequence else { continue }
                    let committedMessage: ChatMessageItem?
                    if let raw = params["message"] as? [String: Any] {
                        guard raw["sessionId"] as? String == sessionId, raw["role"] as? String == "assistant",
                              raw["sequence"] as? Int == sequence, let id = raw["id"] as? String, !id.isEmpty,
                              let message = Self.decodeHistoryMessages(["messages": [raw]], sessionId: sessionId).first
                        else { continue }
                        committedMessage = message
                        if let checkpointTurn = message.checkpointTurn { ctx.checkpointTurn = checkpointTurn }
                    } else {
                        guard params["message"] is NSNull else { continue }
                        committedMessage = nil
                    }
                    guard ctx.wire.canCommit(version: params["streamVersion"] as? Int,
                                             through: params["deltaThrough"] as? Int) else {
                        if ctx.promotionCappedAfterSequence == nil {
                            ctx.promotionCappedAfterSequence = ctx.latestPresentationSequence
                        }
                        continue
                    }
                    if self.unconfirmedSubmissionSessions.contains(sessionId) {
                        self.unconfirmedSubmissionSessions.remove(sessionId)
                    }
                    self.flushPendingStreamBuffers(for: sessionId)
                    ctx.latestPresentationSequence = sequence
                    ctx.committedContentBytes = ctx.streamState.contentByteCount
                    ctx.committedReasoningBytes = ctx.streamState.reasoningByteCount
                    ctx.durability.record(sequence: sequence, content: ctx.committedContentBytes,
                                          reasoning: ctx.committedReasoningBytes)
                    if let committedMessage {
                        ctx.streamState.sealLastSegmentIfNeeded()
                        ChatPresentationState.shared.adopt(stream: ctx.streamState, message: committedMessage)
                        self.upsertChronologicalMessage(committedMessage)
                    }
                    ctx.streamState.retireCommittedPresentation()
                    if !self.chronologicalStreamingSessions.contains(sessionId) {
                        self.chronologicalStreamingSessions.insert(sessionId)
                    }
                case "chat.durableThrough":
                    if let sequence = params["sequence"] as? Int, sequence >= 0,
                       ctx.durability.acknowledge(through: sequence) {
                        self.checkpointStreamingDraftIfNeeded(for: ctx, force: true)
                    }
                case "chat.stepRetried":
                    guard !ctx.sentCancellation, let sequence = params["sequence"] as? Int,
                          sequence <= ctx.latestPresentationSequence else { continue }
                    if let index = self.messagesBySession[sessionId]?.firstIndex(where: { $0.sequence == sequence && $0.role == "assistant" }) {
                        self.messagesBySession[sessionId]?[index].retried = true
                    } else {
                        var marker = ChatMessageItem(id: "assistant-\(sequence)", sessionId: sessionId,
                                                     role: "assistant", content: "", sequence: sequence)
                        marker.retried = true
                        marker.incomplete = true
                        self.upsertChronologicalMessage(marker)
                    }
                case "chat.stepPromotionCapped":
                    guard !ctx.sentCancellation else { continue }
                    if ctx.promotionCappedAfterSequence == nil {
                        ctx.promotionCappedAfterSequence = (params["afterSequence"] as? Int) ?? ctx.latestPresentationSequence
                    }
                case "chat.retryAvailable":
                    guard !ctx.sentCancellation, let requestId = params["requestId"] as? String else { continue }
                    if self.unconfirmedSubmissionSessions.contains(sessionId) {
                        self.unconfirmedSubmissionSessions.remove(sessionId)
                    }
                    ctx.lastActivityAt = Date()
                    if self.retryFeedbackBySession[sessionId] != nil {
                        self.retryFeedbackBySession.removeValue(forKey: sessionId)
                    }
                    self.flushPendingStreamBuffers(for: sessionId)
                    self.retryRequests[sessionId] = requestId
                    let reason = (params["reason"] as? String ?? params["errorMessage"] as? String ?? params["errorCode"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if let reason, !reason.isEmpty {
                        self.retryErrorReasons[sessionId] = reason
                    } else {
                        self.retryErrorReasons.removeValue(forKey: sessionId)
                    }
                    ctx.streamState.sealLastSegmentIfNeeded()
                case "chat.delta":
                    guard !ctx.sentCancellation else { continue }
                    let reasoningDelta = params["reasoning"] as? String ?? ""
                    let contentDelta = params["content"] as? String ?? ""
                    guard !reasoningDelta.isEmpty || !contentDelta.isEmpty else { continue }
                    let decision = ctx.wire.receive(version: params["streamVersion"] as? Int, index: params["deltaIndex"] as? Int)
                    guard decision != .duplicate else { continue }
                    ctx.lastActivityAt = Date()
                    if self.unconfirmedSubmissionSessions.contains(sessionId) {
                        self.unconfirmedSubmissionSessions.remove(sessionId)
                    }
                    guard decision == .apply else { continue }
                    if ctx.firstTokenMs == nil {
                        let ttft = max(1, Int(Date().timeIntervalSince(ctx.startedAt) * 1_000))
                        ctx.firstTokenMs = ttft
                        self.streamFirstTokenMs = ttft
                        ctx.streamState.firstTokenMs = ttft
                    }
                    if !reasoningDelta.isEmpty {
                        if !ctx.pendingContentBuffer.isEmpty { self.flushPendingStreamBuffers(for: sessionId) }
                        ctx.pendingReasoningBuffer += reasoningDelta
                    }
                    if !contentDelta.isEmpty {
                        if !ctx.pendingReasoningBuffer.isEmpty { self.flushPendingStreamBuffers(for: sessionId) }
                        ctx.pendingContentBuffer += contentDelta
                    }
                    self.scheduleStreamFlushIfNeeded(for: sessionId)
                case "chat.tool_draft":
                    guard !ctx.sentCancellation else { continue }
                    ctx.lastActivityAt = Date()
                    if !ctx.pendingReasoningBuffer.isEmpty || !ctx.pendingContentBuffer.isEmpty {
                        self.flushPendingStreamBuffers(for: sessionId)
                    }
                    // An argument preview is not an executed tool boundary.
                    let draftName = params["toolName"] as? String ?? "工具"
                    let argChars = params["argChars"] as? Int ?? 0
                    ctx.streamState.phase = .preparingTool(draftName, argChars)
                    let title = DSHToolIntent.decode(params["intent"])?.summary
                    if ctx.streamState.liveToolSummary != title { ctx.streamState.liveToolSummary = title }
                case "chat.done":
                    if let sequence = params["durableThrough"] as? Int, sequence >= 0 {
                        ctx.durability.acknowledge(through: sequence)
                    }
                    if params["interruptedByRuntime"] as? Bool == true {
                        self.runtimeInterruptedSessions.insert(sessionId)
                    }
                    if params["submitted"] as? Bool == false {
                        self.removeUnsubmittedMessage(sessionId: sessionId, turnId: turnId)
                    }
                    if let err = params["error"] as? String {
                        self.setStreamError(err, for: sessionId)
                    }
                    if params["status"] as? String == "aborted" { self.lastCancelledSessionId = sessionId }
                    self.finishTurn(for: sessionId, params: params)
                default: break
                }
            }
        }
    }

    private func handleNativeApprovalNotification(method: String, params: [String: Any]) {
        if method == "approval.closed" {
            if let id = params["approvalId"] as? String { closeApproval(id) }
            return
        }
        guard method == "approval.request",
              let sessionId = params["sessionId"] as? String,
              let turnId = params["turnId"] as? String,
              let ctx = activeTurnsBySession[sessionId],
              ctx.turnId == turnId, !ctx.sentCancellation,
              let id = params["approvalId"] as? String,
              let tool = params["tool"] as? String,
              let summary = params["summary"] as? String else { return }

        guard !resolvedRequestIDs.contains(id), !inFlightRequestIDs.contains(id),
              !pendingApprovals.contains(where: { $0.id == id }) else { return }
        let rootBotId = resolveAddress(sessionId)?.botID ?? sessionId
        let botMode = bots.first(where: { $0.id == rootBotId })?.permissionMode ?? "ask"
        let lowerTool = tool.lowercased()
        let isWriteOrMutate = lowerTool.contains("write") || lowerTool.contains("edit") || lowerTool.contains("patch")
            || lowerTool.contains("delete") || lowerTool.contains("memory") || lowerTool == "terminal_exec"
            || lowerTool == "python_exec" || lowerTool == "run_code" || lowerTool == "python_job_start"
            || lowerTool == "web_fetch" || lowerTool == "web_search" || lowerTool.hasPrefix("remote_mcp")
            || lowerTool.hasPrefix("redteam_") || lowerTool.hasPrefix("browser_")

        let approval = PendingApproval(id: id, sessionId: sessionId, turnId: turnId, tool: tool, summary: summary, isDSH: params["source"] as? String == "dsh", permissionMode: botMode,
                                       requiresExplicitApproval: params["requiresExplicitApproval"] as? Bool == true)

        // Evaluate automatic policies BEFORE mutating `pendingApprovals` or `streamState.phase`
        // so auto-approved / auto-blocked tool calls never flash an approval card on screen.
        if botMode == "readOnly" && isWriteOrMutate {
            autoReviewLog.insert("[\(Date().formatted(date: .omitted, time: .shortened))] 只读保护拦截：\(tool)", at: 0)
            if autoReviewLog.count > 40 { autoReviewLog = Array(autoReviewLog.prefix(40)) }
            Task { _ = await settleApproval(approval, approved: false) }
            return
        }

        let isHighRiskDestructive = Self.isHighRiskDestructiveApproval(tool: lowerTool, summary: summary)
        let localRead = !approval.isDSH && lowerTool == "device_status"
        // Task #3 (自动审查模式): when the user explicitly enables autoReview, bypass all
        // non-destructive approval prompts immediately without queuing a card, while preserving
        // catastrophic destructive guardrails (`isHighRiskDestructiveApproval`) and default `ask` mode.
        if botMode == "autoReview" && !isHighRiskDestructive
            && !Self.requiresExplicitApproval(approval) {
            autoReviewLog.insert("[\(Date().formatted(date: .omitted, time: .shortened))] 自动审查放行：\(tool)", at: 0)
            if autoReviewLog.count > 40 { autoReviewLog = Array(autoReviewLog.prefix(40)) }
            Task { _ = await settleApproval(approval, approved: true) }
            return
        }

        if autoReviewEnabled && localRead && botMode != "ask" {
            autoReviewLog.insert("[\(Date().formatted(date: .omitted, time: .shortened))] 只读自动审查放行：\(tool)", at: 0)
            if autoReviewLog.count > 40 { autoReviewLog = Array(autoReviewLog.prefix(40)) }
            Task { _ = await settleApproval(approval, approved: true) }
            return
        }

        pendingApprovals.append(approval)
        ctx.streamState.phase = .awaitingApproval(tool)
        var compactApproval = summary.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if compactApproval.hasPrefix("在隔离的") || compactApproval.hasPrefix("允许") || compactApproval.hasPrefix("Run ") {
            if let colonRange = compactApproval.range(of: ": ") ?? compactApproval.range(of: "：") {
                let tail = String(compactApproval[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !tail.isEmpty { compactApproval = tail }
            }
        }
        if !compactApproval.isEmpty {
            ctx.streamState.liveToolSummary = "\(tool): \(String(compactApproval.prefix(84)))"
        }
    }

    private static func isHighRiskDestructiveApproval(tool: String, summary: String) -> Bool {
        let lower = summary.lowercased()
        let destructiveNeedles = [
            "rm -rf /",
            "rm -fr /",
            "rm -rf /*",
            "rm -rf /workspace",
            "mkfs.",
            "dd if=",
            ":()|",
            "> /dev/sda",
            "chmod -r 777 /",
        ]
        if destructiveNeedles.contains(where: { lower.contains($0) }) {
            return true
        }
        return false
    }

    private static func requiresExplicitApproval(_ approval: PendingApproval) -> Bool {
        let tool = approval.tool.lowercased()
        return approval.requiresExplicitApproval || tool == "python_pkg"
    }

    public func approveAndSwitchToAutoReview(id: String) async {
        guard let approval = pendingApprovals.first(where: { $0.id == id }) else { return }
        guard !Self.requiresExplicitApproval(approval),
              await settleApproval(approval, approved: true) else { return }
        let rootBotId = resolveAddress(approval.sessionId)?.botID ?? approval.sessionId
        if let index = bots.firstIndex(where: { $0.id == rootBotId }) {
            bots[index].permissionMode = "autoReview"
            persistWorkspace()
        }
        _ = try? await channel?.request(
            "session.permissionMode.set",
            params: ["sessionId": approval.sessionId, "permissionMode": "autoReview"],
            timeoutSeconds: 5
        )
        await autoSettlePendingApprovalsForAutoReview(sessionId: approval.sessionId)
    }

    private func autoSettlePendingApprovalsForAutoReview(sessionId: String) async {
        let queued = pendingApprovals.filter { $0.sessionId == sessionId }
        for item in queued {
            let lower = item.tool.lowercased()
            guard !Self.isHighRiskDestructiveApproval(tool: lower, summary: item.summary),
                  !Self.requiresExplicitApproval(item) else { continue }
            _ = await settleApproval(item, approved: true)
        }
    }

    private func handleDSHQuestionNotification(method: String, params: [String: Any]) {
        if method == "user-question.closed" {
            guard let questionId = params["questionId"] as? String else { return }
            questionReceiptErrors.remove(questionId)
            pendingDSHQuestions.removeAll { $0.id == questionId }
            return
        }
        guard method == "user-question.request",
              let sessionId = params["sessionId"] as? String,
              let turnId = params["turnId"] as? String,
              let ctx = activeTurnsBySession[sessionId],
              ctx.turnId == turnId, !ctx.sentCancellation,
              let questionId = params["questionId"] as? String,
              let rawQuestions = params["questions"] as? [[String: Any]] else { return }
        let questions = rawQuestions.compactMap { raw -> DSHQuestionItem? in
            guard let id = raw["id"] as? String, let question = raw["question"] as? String else { return nil }
            let options = (raw["options"] as? [[String: Any]] ?? []).compactMap { item -> DSHQuestionOption? in
                guard let label = item["label"] as? String else { return nil }
                return DSHQuestionOption(label: label, description: item["description"] as? String ?? "")
            }
            return DSHQuestionItem(
                id: id,
                question: question,
                detail: raw["detail"] as? String ?? "",
                header: raw["header"] as? String ?? "",
                multiSelect: raw["multiSelect"] as? Bool ?? false,
                options: options
            )
        }
        guard !questions.isEmpty else { return }
        pendingDSHQuestions.removeAll { $0.id == questionId }
        pendingDSHQuestions.append(PendingDSHQuestion(id: questionId, sessionId: sessionId, turnId: turnId, questions: questions))
    }

    private func handleDSHToolNotification(_ params: [String: Any]) {
        guard let sessionId = params["sessionId"] as? String,
              let turnId = params["turnId"] as? String,
              let ctx = activeTurnsBySession[sessionId],
              ctx.turnId == turnId, !ctx.sentCancellation,
              let callId = params["callId"] as? String, !callId.isEmpty,
              let activityId = params["activityId"] as? String, !activityId.isEmpty else { return }
        let checkpointTurn = params["checkpointTurn"] as? Int
        if let checkpointTurn { ctx.checkpointTurn = max(ctx.checkpointTurn ?? checkpointTurn, checkpointTurn) }
        let existingIndex = dshToolActivities.lastIndex {
            $0.sessionId == sessionId && $0.id == activityId
        }
        let phase = params["phase"] as? String ?? "started"
        let toolName = params["toolName"] as? String ?? "DSH tool"
        let startedAt = Self.optionalToolEventDate(params["startedAt"])
        let finishedAt = Self.optionalToolEventDate(params["finishedAt"])
        let intent = DSHToolIntent.decode(params["intent"])
        let redactedArgs = (params["arguments"] as? String).map { SecretRedactor.redactCommonTokens($0) }
        let redactedResult = (params["result"] as? String).map { SecretRedactor.redactCommonTokens($0) }
        if phase == "started", let existingIndex, dshToolActivities[existingIndex].phase != "started" {
            return
        }
        if phase == "started" {
            // Flush any buffered speech/thinking first so it seals BEFORE this tool group in chronological order.
            if !ctx.pendingReasoningBuffer.isEmpty || !ctx.pendingContentBuffer.isEmpty {
                flushPendingStreamBuffers(for: sessionId)
            }
            if !chronologicalStreamingSessions.contains(sessionId) || ctx.promotionCappedAfterSequence != nil {
                ctx.streamState.recordToolCall(callId: activityId)
            }
            ctx.streamState.phase = .toolRunning(toolName)
            ctx.streamState.liveToolSummary = intent?.summary
        } else if existingIndex == nil {
            // A result without a corresponding start can still create its first card.
            // Drain earlier text before inserting it to preserve the timeline.
            if !ctx.pendingReasoningBuffer.isEmpty || !ctx.pendingContentBuffer.isEmpty {
                flushPendingStreamBuffers(for: sessionId)
            }
            if !chronologicalStreamingSessions.contains(sessionId) || ctx.promotionCappedAfterSequence != nil {
                ctx.streamState.recordToolCall(callId: activityId)
            }
        }
        if let index = existingIndex {
            if let parentTask = DSHToolParent.decode(params["parentTask"]) { dshToolActivities[index].parentTask = parentTask }
            if let intent { dshToolActivities[index].intent = intent }
            if let parentCallId = params["parentCallId"] as? String { dshToolActivities[index].parentCallId = parentCallId }
            dshToolActivities[index].phase = phase
            dshToolActivities[index].errorKind = params["errorKind"] as? String
            if let arguments = redactedArgs { dshToolActivities[index].arguments = arguments }
            if let result = redactedResult { dshToolActivities[index].result = result }
            if let fileSummary = params["fileSummary"] as? String { dshToolActivities[index].fileSummary = fileSummary }
            if let startedAt {
                dshToolActivities[index].startedAt = startedAt
                dshToolActivities[index].timestamp = startedAt
            }
            if let finishedAt { dshToolActivities[index].finishedAt = finishedAt }
            if let sequence = params["sequence"] as? Int { dshToolActivities[index].sequence = sequence }
            if let callSequence = params["callSequence"] as? Int { dshToolActivities[index].callSequence = callSequence }
            if let checkpointTurn { dshToolActivities[index].checkpointTurn = checkpointTurn }
            if let durationMs = params["durationMs"] as? Int { dshToolActivities[index].durationMs = durationMs }
            if phase == "started", let sequence = params["sequence"] as? Int {
                dshToolActivities[index].callSequence = sequence
            }
        } else {
            dshToolActivities.append(DSHToolActivity(
                id: activityId,
                callId: callId,
                sessionId: sessionId,
                turnId: turnId,
                toolName: toolName,
                phase: phase,
                arguments: redactedArgs ?? "",
                result: redactedResult ?? "",
                errorKind: params["errorKind"] as? String,
                fileSummary: params["fileSummary"] as? String,
                timestamp: Self.sessionDate(params["timestamp"]),
                sequence: params["sequence"] as? Int,
                callSequence: params["callSequence"] as? Int ?? (phase == "started" ? params["sequence"] as? Int : nil),
                checkpointTurn: checkpointTurn,
                durationMs: params["durationMs"] as? Int,
                startedAt: startedAt, finishedAt: finishedAt,
                intent: intent, parentCallId: params["parentCallId"] as? String,
                parentTask: DSHToolParent.decode(params["parentTask"])
            ))
        }
        if phase != "started", case .toolRunning = ctx.streamState.phase {
            if let running = dshToolActivities.last(where: { $0.sessionId == sessionId && $0.turnId == turnId && $0.phase == "started" }) {
                ctx.streamState.phase = .toolRunning(running.toolName)
                ctx.streamState.liveToolSummary = nil
            } else {
                ctx.streamState.phase = .connecting
                ctx.streamState.liveToolSummary = nil
            }
        }
    }

    private func handleDSHToolOutput(_ params: [String: Any]) {
        guard let sessionId = params["sessionId"] as? String,
              let turnId = params["turnId"] as? String,
              let context = activeTurnsBySession[sessionId],
              context.turnId == turnId, !context.sentCancellation,
              let callId = params["callId"] as? String, !callId.isEmpty,
              let output = params["output"] as? String else { return }
        let matches = dshToolActivities.indices.filter {
            let item = dshToolActivities[$0]
            return item.sessionId == sessionId && item.turnId == turnId && item.callId == callId
                && item.toolName == "node_exec" && item.phase == "started"
        }
        guard matches.count == 1, let index = matches.first else { return }
        let preview = SecretRedactor.redactCommonTokens(String(output.prefix(8_192)))
        if dshToolActivities[index].result != preview {
            dshToolActivities[index].result = preview
        }
        context.lastActivityAt = Date()
    }

    /// Keep timeline rows and their disk locators; only trim old, reloadable preview payloads.
    private func compactOldToolActivityPayloads(sessionId: String, keepRecent: Int = 40) {
        var recent = keepRecent
        var compacted: [DSHToolActivity]?
        for index in dshToolActivities.indices.reversed() where dshToolActivities[index].sessionId == sessionId {
            if recent > 0 { recent -= 1; continue }
            guard dshToolActivities[index].phase != "started", dshToolActivities[index].callSequence != nil else { continue }
            let arguments = dshToolActivities[index].arguments
            let result = dshToolActivities[index].result
            func preview(_ text: String) -> String {
                let utf8 = text.utf8
                guard utf8.count > 600 else { return text }
                var end = utf8.index(utf8.startIndex, offsetBy: 480)
                while utf8[end] & 0xC0 == 0x80 { end = utf8.index(before: end) }
                return String(decoding: utf8[..<end], as: UTF8.self) + "…"
            }
            guard arguments.utf8.count > 600 || result.utf8.count > 600 else { continue }
            if compacted == nil { compacted = dshToolActivities }
            compacted?[index].arguments = preview(arguments)
            compacted?[index].result = preview(result)
        }
        if let compacted { dshToolActivities = compacted }
    }

    private static func optionalToolEventDate(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber, number.doubleValue.isFinite else { return nil }
        return Date(timeIntervalSince1970: number.doubleValue / 1_000)
    }

    private func handleDSHApprovalAuditNotification(_ params: [String: Any]) {
        guard let sessionId = params["sessionId"] as? String,
              let turnId = params["turnId"] as? String,
              let ctx = activeTurnsBySession[sessionId],
              ctx.turnId == turnId,
              let auditId = params["id"] as? String, !auditId.isEmpty,
              let outcome = params["outcome"] as? String else { return }
        let toolName = params["toolName"] as? String ?? "DSH 工具"
        let timestamp = Self.sessionDate(params["timestamp"])
        let sequence = params["sequence"] as? Int
        let callId = params["callId"] as? String
        let toolActivityId = params["toolActivityId"] as? String
        let decisionSequence = params["decisionSequence"] as? Int
        let decidedAt = Self.optionalToolEventDate(params["decisionTimestamp"])
        if let index = dshApprovalAudits.firstIndex(where: { $0.sessionId == sessionId && $0.id == auditId }) {
            dshApprovalAudits[index].toolName = toolName
            dshApprovalAudits[index].outcome = outcome
            dshApprovalAudits[index].timestamp = timestamp
            dshApprovalAudits[index].sequence = sequence
            if let callId { dshApprovalAudits[index].callId = callId }
            if let toolActivityId { dshApprovalAudits[index].toolActivityId = toolActivityId }
            if let decisionSequence { dshApprovalAudits[index].decisionSequence = decisionSequence }
            if let decidedAt { dshApprovalAudits[index].decidedAt = decidedAt }
        } else {
            dshApprovalAudits.append(DSHApprovalAudit(
                id: auditId, sessionId: sessionId, toolName: toolName,
                outcome: outcome, timestamp: timestamp, sequence: sequence,
                callId: callId, toolActivityId: toolActivityId,
                decisionSequence: decisionSequence, decidedAt: decidedAt
            ))
        }
        let sessionAudits = dshApprovalAudits.filter { $0.sessionId == sessionId }
        if sessionAudits.count > 100 {
            let removals = Set(sessionAudits.prefix(sessionAudits.count - 100).map(\.id))
            dshApprovalAudits.removeAll { $0.sessionId == sessionId && removals.contains($0.id) }
        }
    }
}
