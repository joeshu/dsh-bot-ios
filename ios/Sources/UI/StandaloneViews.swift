import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

private enum AppTab: Hashable {
    case conversations
    case workbench
    case settings
}

private struct PulseOpenTarget: Identifiable {
    let bot: BotProfile
    let address: SessionAddress
    var id: String { address.canonicalSessionId }
}

/// One selection drives the global bar's title, status, open target and stop action.
/// Pending decisions take priority over unrelated background output.
struct GlobalPulseActivity: Equatable {
    enum Kind: Equatable { case approval, question, streaming }
    let sessionID: String
    let kind: Kind

    var requiresDecision: Bool { kind != .streaming }

    static func select(approvalSessionIDs: [String], questionSessionIDs: [String],
                       streamingSessionIDs: [String], visibleSessionID: String?) -> Self? {
        for (sessions, kind) in [(approvalSessionIDs, Kind.approval),
                                 (questionSessionIDs, Kind.question),
                                 (streamingSessionIDs, Kind.streaming)] {
            if let session = sessions.first(where: { $0 != visibleSessionID }) {
                return Self(sessionID: session, kind: kind)
            }
        }
        return nil
    }
}

/// Native 3-Tab Agent Navigation (对话 / 工作台 / 设置)
/// with iPadOS adaptive sidebar (iOS 18+) and iOS 26 Liquid Glass progressive enhancement.
public struct MainTabView: View {
    @ObservedObject var host: LocalAgentHost
    @State private var selectedTab: AppTab = .conversations
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dismissedPulseTurnId: String?
    @State private var pulseOpenTarget: PulseOpenTarget?

    public init(host: LocalAgentHost) {
        self.host = host
    }

    private var pendingInboxCount: Int {
        host.pendingApprovals.count + host.pendingDSHQuestions.count
    }

    private var pulseActivity: GlobalPulseActivity? {
        GlobalPulseActivity.select(
            approvalSessionIDs: host.pendingApprovals.map(\.sessionId),
            questionSessionIDs: host.pendingDSHQuestions.map(\.sessionId),
            streamingSessionIDs: host.activeStreamingSessionIds,
            visibleSessionID: host.visibleChatSessionId
        )
    }

    private var activePulseTarget: PulseOpenTarget? {
        guard let sid = pulseActivity?.sessionID,
              let address = host.resolveAddress(sid),
              let bot = host.bot(for: address) else { return nil }
        return PulseOpenTarget(bot: bot, address: address)
    }

    private var showPulseBar: Bool {
        guard let activity = pulseActivity else { return false }
        if activity.requiresDecision { return true }
        if let activeTurn = host.liveStream(for: activity.sessionID).turnId,
           dismissedPulseTurnId == activeTurn {
            return false
        }
        return true
    }

    @ViewBuilder
    private var rootTabView: some View {
        let base = TabView(selection: $selectedTab) {
            UnifiedConversationsTabView(host: host)
                .tabItem { Label("对话", systemImage: "bubble.left.and.bubble.right.fill") }
                .badge(pendingInboxCount > 0 ? pendingInboxCount : 0)
                .tag(AppTab.conversations)

            ToolsHubTabView(host: host)
                .tabItem { Label("工作台", systemImage: "square.grid.2x2.fill") }
                .tag(AppTab.workbench)

            SettingsAndExploreTabView(host: host)
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
        if #available(iOS 26.0, *) {
            base
                .tabViewStyle(.sidebarAdaptable)
                .tabBarMinimizeBehavior(.onScrollDown)
        } else if #available(iOS 18.0, *) {
            base.tabViewStyle(.sidebarAdaptable)
        } else {
            base
        }
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            rootTabView
                .safeAreaInset(edge: .top, spacing: 0) {
                    GlobalMemoryCrisisBanner(host: host)
                }

            if showPulseBar, let activity = pulseActivity {
                GlobalBotPulseBar(
                    host: host,
                    activity: activity,
                    onTapOpen: {
                        if let target = activePulseTarget {
                            pulseOpenTarget = target
                        }
                    },
                    onDismiss: {
                        dismissedPulseTurnId = host.liveStream(for: activity.sessionID).turnId
                    }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 58)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .tint(DS.Color.accent)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showPulseBar)
        .sheet(item: $pulseOpenTarget) { target in
            NavigationStack {
                ChatView(bot: target.bot, host: host, initialAddress: target.address)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("完成") { pulseOpenTarget = nil }
                        }
                    }
            }
        }
    }
}

private struct GlobalBotPulseBar: View {
    @ObservedObject var host: LocalAgentHost
    let activity: GlobalPulseActivity
    let onTapOpen: () -> Void
    let onDismiss: () -> Void

    private var primarySessionId: String { activity.sessionID }

    private var isPrivatePrimaryBot: Bool {
        guard let address = host.resolveAddress(primarySessionId),
              let bot = host.bot(for: address) else { return false }
        return bot.isPrivate
    }

    private var activeBotName: String {
        guard let address = host.resolveAddress(primarySessionId),
              let bot = host.bot(for: address) else { return "智能体" }
        let baseName = bot.isPrivate ? "私密会话" : bot.name
        let threadSuffix = (!bot.isPrivate ? BotThreadStore.shared.threadTitle(for: address).map { " · \($0)" } : nil) ?? ""
        let otherStreams = host.activeStreamingSessionIds.filter { $0 != primarySessionId }.count
        let extra = otherStreams > 0 ? " (+\(otherStreams))" : ""
        return baseName + threadSuffix + extra
    }

    private var statusSubtitle: String {
        if isPrivatePrimaryBot {
            return activity.requiresDecision ? "需解锁私密会话后查看并处理" : "正在执行后台任务…"
        }
        if let approval = host.pendingApprovals.first(where: { $0.sessionId == primarySessionId }) {
            return "待审批：\(approval.tool)"
        }
        if activity.kind == .question { return "智能体有问题等待你回答" }
        if let activeTool = host.dshToolActivities.last(where: { $0.sessionId == primarySessionId && $0.phase == "started" }) {
            return "正在执行：\(activeTool.toolName)"
        }
        return "正在生成回复…"
    }

    private var barContent: some View {
        HStack(spacing: 10) {
            Button(action: onTapOpen) {
                HStack(spacing: 10) {
                    Image(systemName: activity.requiresDecision ? "exclamationmark.shield.fill" : "waveform")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(activity.requiresDecision ? DS.Color.statusWarning : DS.Color.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(activeBotName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(statusSubtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 4)
            if activity.requiresDecision {
                Button("查看") {
                    DSHaptics.impact(.light)
                    onTapOpen()
                }
                .dsFont(.captionSemibold)
                .buttonStyle(.borderedProminent)
                .tint(DS.Color.statusWarning)
                .controlSize(.mini)
                .accessibilityLabel("打开原话题核对并处理待办")
            }
            if host.isSessionStreaming(primarySessionId) {
                Button("停止") {
                    Task { await host.abortActiveTurn(sessionId: primarySessionId) }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(DS.Color.statusDanger)
                .controlSize(.mini)
            }
            if !activity.requiresDecision {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("隐藏状态条")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    var body: some View {
        if #available(iOS 26.0, *) {
            barContent
                .glassEffect(.regular, in: Capsule())
                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        } else {
            barContent
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.secondary.opacity(0.22), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        }
    }
}

// MARK: - Tab 2: 工作台 (Workbench & Sandboxed Tools Hub)

public struct ToolsHubTabView: View {
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var recents = WorkbenchRecentDestinations.shared
    @ObservedObject private var memoryGovernor = MemoryGovernor.shared
    @ObservedObject private var budgetGovernor = CostBudgetGovernor.shared
    @State private var showAgentBrowser = false
    @State private var showWebWorkbench = false
    @State private var showMoreTools = false
    @State private var showModeGuide = false
    private enum WorkbenchCardRoute: Hashable {
        case diagnostics
        case usage
        case team
        case terminal
        case destination(WorkbenchDestination)

        var routeId: String {
            switch self {
            case .diagnostics: return "diagnostics"
            case .usage: return "usage"
            case .team: return "team"
            case .terminal: return "terminal"
            case .destination(let dest): return dest.rawValue
            }
        }
    }

    @State private var activeSplitSelection: String = "capabilities"
    @State private var activeCardRoute: WorkbenchCardRoute?
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(host: LocalAgentHost) {
        self.host = host
    }

    private var pendingCount: Int {
        host.pendingApprovals.count + host.pendingDSHQuestions.count
    }

    private var isSplitRegular: Bool {
        horizontalSize == .regular && !dynamicType.isAccessibilitySize
    }

    private func recordNavigation(_ routeId: String, haptic: DSHaptics.ImpactStyle) {
        DSHaptics.impact(haptic)
        guard activeSplitSelection != routeId else { return }
        withAnimation(reduceMotion ? nil : DS.Motion.micro) {
            activeSplitSelection = routeId
        }
    }

    private func openCardRoute(_ route: WorkbenchCardRoute, haptic: DSHaptics.ImpactStyle) {
        recordNavigation(route.routeId, haptic: haptic)
        activeCardRoute = route
    }

    @ViewBuilder
    private func workbenchCardDestination(_ route: WorkbenchCardRoute) -> some View {
        switch route {
        case .diagnostics:
            DiagnosticsDashboardView(host: host)
        case .usage:
            UsageDashboardView(host: host)
        case .team:
            DSBotTeamHubView()
        case .terminal:
            WorkbenchDestinationView(host: host, destination: .terminal)
        case .destination(let dest):
            WorkbenchDestinationView(host: host, destination: dest)
        }
    }

    public var body: some View {
        if isSplitRegular {
            NavigationSplitView {
                workbenchList
                    .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 360)
            } detail: {
                NavigationStack {
                    if let route = activeCardRoute {
                        workbenchCardDestination(route)
                            .id(route.routeId)
                            .transition(.opacity)
                    } else {
                        CapabilityCenterView(host: host)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : DS.Motion.micro, value: activeSplitSelection)
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack {
                workbenchList
                    .navigationDestination(
                        isPresented: Binding(
                            get: { activeCardRoute != nil },
                            set: { if !$0 { activeCardRoute = nil } }
                        )
                    ) {
                        if let route = activeCardRoute {
                            workbenchCardDestination(route)
                        }
                    }
            }
        }
    }

    private var workbenchList: some View {
        List {
            // Group 1: Signature Bento 2-Column Live Telemetry + Liquid Glass Status Strip
            Section {
                VStack(spacing: DS.Space.s8) {
                    HStack(spacing: DS.Space.sm) {
                        Button {
                            openCardRoute(.diagnostics, haptic: .light)
                        } label: {
                            VStack(alignment: .leading, spacing: DS.Space.s4) {
                                HStack(spacing: DS.Space.s4) {
                                    Image(systemName: "waveform.path.ecg")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(DS.Color.statusRunning)
                                    Text("三引擎内存")
                                        .dsFont(.navMeta)
                                        .foregroundStyle(DS.Color.inkSecondary)
                                }
                                let memMB = memoryGovernor.snapshot.physFootprintMB
                                Text(memMB > 0 ? String(format: "%.0f MB", memMB) : "— MB")
                                    .dsFont(.display)
                                    .monospacedDigit()
                                    .foregroundStyle(memMB > 0 ? DS.Color.inkPrimary : DS.Color.inkTertiary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Text(memMB > 0 ? memoryGovernor.snapshot.tier.displayName : "待采集")
                                    .dsFont(.microBadge)
                                    .foregroundStyle(
                                        memMB <= 0
                                            ? DS.Color.inkTertiary
                                            : (memoryGovernor.snapshot.tier == .normal ? DS.Color.statusSuccess : DS.Color.statusWarning)
                                    )
                            }
                            .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .leading)
                            .padding(DS.Space.sm)
                            .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                    .strokeBorder(
                                        isSplitRegular && activeSplitSelection == "diagnostics" ? DS.Color.accent.opacity(0.45) : DS.Color.hairline,
                                        lineWidth: isSplitRegular && activeSplitSelection == "diagnostics" ? 1.0 : DS.Border.hairline
                                    )
                            )
                            .dsElevation(.card)
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.98))

                        Button {
                            openCardRoute(.usage, haptic: .light)
                        } label: {
                            VStack(alignment: .leading, spacing: DS.Space.s4) {
                                HStack(spacing: DS.Space.s4) {
                                    Image(systemName: "chart.bar.xaxis")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(DS.Color.accent)
                                    Text("用量与预算")
                                        .dsFont(.navMeta)
                                        .foregroundStyle(DS.Color.inkSecondary)
                                }
                                Text(budgetGovernor.activeBudgetWarning != nil ? "接近上限" : "状态正常")
                                    .dsFont(.display)
                                    .foregroundStyle(budgetGovernor.activeBudgetWarning != nil ? DS.Color.statusWarning : DS.Color.inkPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Text(CostDisplayState.exact(budgetGovernor.todayEstimatedSpendUSD).formattedLabel)
                                    .dsFont(.captionRegular)
                                    .foregroundStyle(DS.Color.inkTertiary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .leading)
                            .padding(DS.Space.sm)
                            .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                    .strokeBorder(
                                        isSplitRegular && activeSplitSelection == "usage" ? DS.Color.accent.opacity(0.45) : DS.Color.hairline,
                                        lineWidth: isSplitRegular && activeSplitSelection == "usage" ? 1.0 : DS.Border.hairline
                                    )
                            )
                            .dsElevation(.card)
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.98))
                    }

                    // Compact live status strip using DS 4.0 Liquid Glass + floating depth
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        HStack(spacing: DS.Space.sm) {
                            Label(
                                host.bots.isEmpty ? "暂无智能体" : "智能体 \(host.bots.count)",
                                systemImage: "cpu"
                            )
                            .dsFont(.captionRegular)
                            .foregroundStyle(host.bots.isEmpty ? DS.Color.inkTertiary : DS.Color.inkSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            Spacer(minLength: DS.Space.s4)
                            Label(
                                pendingCount > 0 ? "待处理 \(pendingCount) 项" : "无待处理审批",
                                systemImage: pendingCount > 0 ? "exclamationmark.shield.fill" : "checkmark.shield"
                            )
                            .dsFont(.captionSemibold)
                            .foregroundStyle(pendingCount > 0 ? DS.Color.statusWarning : DS.Color.statusSuccess)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        }
                        runtimeStatusBanner
                    }
                    .padding(.horizontal, DS.Space.s12)
                    .padding(.vertical, DS.Space.xs)
                    .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous).strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                    .dsElevation(.floating)
                }
                .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                .listRowBackground(Color.clear)
            }

            // Group 2: Recents Rail with Liquid Glass Empty State
            Section {
                if recents.items.isEmpty {
                    HStack(spacing: DS.Space.sm) {
                        Image(systemName: "clock.arrow.circlepath")
                            .dsFont(.intentTitle)
                            .foregroundStyle(DS.Color.inkTertiary)
                            .frame(width: 30, height: 30)
                            .background(DS.Color.surface, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("暂无最近访问")
                                .dsFont(.captionSemibold)
                                .foregroundStyle(DS.Color.inkSecondary)
                            Text("打开下方工作区或工具后将自动记录，便于一键直达。")
                                .dsFont(.captionRegular)
                                .foregroundStyle(DS.Color.inkTertiary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(DS.Space.sm)
                    .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous).strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                    .dsElevation(.card)
                    .listRowInsets(EdgeInsets(top: DS.Space.s4, leading: DS.Space.md, bottom: DS.Space.s4, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                    .transition(.opacity)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.xs) {
                            ForEach(recents.items) { item in
                                let isSelected = isSplitRegular && activeSplitSelection == item.rawValue
                                Button {
                                    openCardRoute(.destination(item), haptic: .soft)
                                } label: {
                                    Text(item.title)
                                        .dsFont(.captionSemibold)
                                        .foregroundStyle(isSelected ? DS.Color.accent : DS.Color.inkPrimary)
                                        .padding(.horizontal, DS.Space.sm)
                                        .frame(minHeight: 32)
                                        .background(isSelected ? DS.Color.accentSoft : DS.Color.surfaceElevated, in: Capsule())
                                        .overlay(
                                            Capsule().strokeBorder(
                                                isSelected ? DS.Color.accent.opacity(0.45) : DS.Color.hairline,
                                                lineWidth: isSelected ? 1.0 : DS.Border.hairline
                                            )
                                        )
                                        .dsElevation(.card)
                                }
                                .buttonStyle(DSPressableButtonStyle())
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
                            }
                            Button {
                                DSHaptics.impact(.medium)
                                withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                                    recents.clear()
                                }
                            } label: {
                                Text("清除")
                                    .dsFont(.captionRegular)
                                    .foregroundStyle(DS.Color.inkTertiary)
                                    .padding(.horizontal, DS.Space.s8)
                                    .frame(minHeight: 32)
                            }
                            .buttonStyle(DSPressableButtonStyle())
                            .disabled(recents.items.isEmpty)
                        }
                        .padding(.horizontal, DS.Space.xxs)
                        .padding(.vertical, DS.Space.xxs)
                        .animation(reduceMotion ? nil : DS.Motion.micro, value: recents.items.map(\.id))
                    }
                    .listRowInsets(EdgeInsets(top: DS.Space.s4, leading: DS.Space.md, bottom: DS.Space.s4, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                }
            } header: {
                workbenchSectionHeader("最近使用")
            }

            // Group 3: High-Frequency Core Workspace (2x2 Bento Grid — Deduplicated Canonical Entries)
            Section {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: DS.Space.sm),
                        GridItem(.flexible(), spacing: DS.Space.sm)
                    ],
                    spacing: DS.Space.sm
                ) {
                    Button {
                        openCardRoute(.team, haptic: .light)
                    } label: {
                        bentoCoreTile(
                            icon: "person.3.sequence.fill",
                            tint: DS.Color.statusThinking,
                            title: "团队与审批",
                            subtitle: "群聊房间与三类审批",
                            badge: "0.3.8",
                            selected: isSplitRegular && activeSplitSelection == "team"
                        )
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.97))

                    Button {
                        DSHaptics.impact(.medium)
                        showWebWorkbench = true
                    } label: {
                        bentoCoreTile(
                            icon: "macwindow.on.rectangle",
                            tint: DS.Color.accent,
                            title: "Web 工作台",
                            subtitle: "官方 Web UI 与导出",
                            badge: "本机"
                        )
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.97))
                    .disabled(showWebWorkbench)

                    Button {
                        openCardRoute(.terminal, haptic: .light)
                    } label: {
                        bentoCoreTile(
                            icon: "terminal.fill",
                            tint: DS.Color.statusRunning,
                            title: "终端工作区",
                            subtitle: "多标签 Alpine PTY",
                            selected: isSplitRegular && activeSplitSelection == "terminal"
                        )
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.97))

                    Button {
                        DSHaptics.impact(.light)
                        showAgentBrowser = true
                    } label: {
                        bentoCoreTile(
                            icon: "safari.fill",
                            tint: DS.Color.accent,
                            title: "内置浏览器",
                            subtitle: "检索填表与人工接管",
                            badge: "可接管"
                        )
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.97))
                    .disabled(showAgentBrowser)
                }
                .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                .listRowBackground(Color.clear)
            } header: {
                workbenchSectionHeader("高频工作区", subtitle: "常用核心入口")
            }

            // Group 4: Knowledge, Files & Capabilities (Ordered by Daily Frequency)
            Section {
                NavigationLink {
                    WorkbenchDestinationView(host: host, destination: .files)
                        .onAppear { activeCardRoute = nil; recordNavigation("files", haptic: .soft) }
                } label: {
                    toolRow(
                        icon: "folder.fill",
                        color: DS.Color.statusWarning,
                        title: "沙盒工作区文件 (files/)",
                        subtitle: "管理智能体可安全读写的本地文档、代码片段与导入附件",
                        selected: isSplitRegular && activeSplitSelection == "files"
                    )
                }

                NavigationLink {
                    WorkbenchDestinationView(host: host, destination: .memory)
                        .onAppear { activeCardRoute = nil; recordNavigation("memory", haptic: .soft) }
                } label: {
                    toolRow(
                        icon: "brain.head.profile",
                        color: DS.Color.statusThinking,
                        title: "智能体记忆中心",
                        subtitle: "按 Bot 切换管理常驻/本机记忆、一键撤销及旧记忆认领",
                        selected: isSplitRegular && activeSplitSelection == "memory"
                    )
                }

                NavigationLink {
                    WorkbenchDestinationView(host: host, destination: .skills)
                        .onAppear { activeCardRoute = nil; recordNavigation("skills", haptic: .soft) }
                } label: {
                    toolRow(
                        icon: "wand.and.stars",
                        color: DS.Color.accent,
                        title: "Skill 技能管理 (SKILL.md)",
                        subtitle: "新建与编辑本机 DSH 技能，对话中自动发现并调用",
                        selected: isSplitRegular && activeSplitSelection == "skills"
                    )
                }

                NavigationLink {
                    WorkbenchDestinationView(host: host, destination: .capabilities)
                        .onAppear { activeCardRoute = nil; recordNavigation("capabilities", haptic: .soft) }
                } label: {
                    toolRow(
                        icon: "square.grid.2x2.fill",
                        color: DS.Color.statusThinking,
                        title: "能力中心",
                        subtitle: "集中查看已登记工具、沙盒能力与授权状态",
                        selected: isSplitRegular && activeSplitSelection == "capabilities"
                    )
                }

                NavigationLink {
                    WorkbenchDestinationView(host: host, destination: .connections)
                        .onAppear { activeCardRoute = nil; recordNavigation("connections", haptic: .soft) }
                } label: {
                    toolRow(
                        icon: "puzzlepiece.extension.fill",
                        color: DS.Color.statusRunning,
                        title: "Remote MCP 连接器市场",
                        subtitle: "38 个官方 MCP 目录（GitHub / Notion / Exa 等）与自定义接入",
                        selected: isSplitRegular && activeSplitSelection == "connections"
                    )
                }
            } header: {
                workbenchSectionHeader("知识与能力")
            }

            // Group 5: Automation & Development
            Section {
                NavigationLink {
                    WorkbenchDestinationView(host: host, destination: .jobs)
                        .onAppear { activeCardRoute = nil; recordNavigation("jobs", haptic: .soft) }
                } label: {
                    toolRow(
                        icon: "hourglass",
                        color: DS.Color.statusThinking,
                        title: "运行任务",
                        subtitle: "按 Bot 查看离线 Python/NumPy 计算任务、流式输出与取消控制",
                        selected: isSplitRegular && activeSplitSelection == "jobs"
                    )
                }

                NavigationLink {
                    WorkbenchDestinationView(host: host, destination: .schedules)
                        .onAppear { activeCardRoute = nil; recordNavigation("schedules", haptic: .soft) }
                } label: {
                    toolRow(
                        icon: "calendar.badge.clock",
                        color: DS.Color.statusWarning,
                        title: "定时任务",
                        subtitle: "按 Bot 查看、编辑 RRULE 规则、暂停恢复与投递回执",
                        selected: isSplitRegular && activeSplitSelection == "schedules"
                    )
                }

                NavigationLink {
                    WorkbenchDestinationView(host: host, destination: .git)
                        .onAppear { activeCardRoute = nil; recordNavigation("git", haptic: .soft) }
                } label: {
                    toolRow(
                        icon: "arrow.triangle.branch",
                        color: DS.Color.accent,
                        title: "Git 工作树与 PR 追踪",
                        subtitle: "查看本地变更 Diff、快照提交与 GitHub Pull Requests",
                        selected: isSplitRegular && activeSplitSelection == "git"
                    )
                }
            } header: {
                workbenchSectionHeader("自动化与开发")
            }

            // Group 6: Secondary / Low-Frequency Tools & Reference (Collapsed by Default)
            Section {
                DisclosureGroup(
                    isExpanded: Binding(
                        get: { showMoreTools },
                        set: { next in
                            DSHaptics.impact(.soft)
                            withAnimation(reduceMotion ? nil : DS.Motion.expand) {
                                showMoreTools = next
                            }
                        }
                    )
                ) {
                    NavigationLink {
                        VirtualTerminalFeatureView(host: host)
                            .onAppear { activeCardRoute = nil; recordNavigation("virtualTerminal", haptic: .soft) }
                    } label: {
                        toolRow(
                            icon: "terminal.fill",
                            color: DS.Color.statusRunning,
                            title: "终端说明与设置",
                            subtitle: "交互式 Alpine Linux 客体终端说明；每个终端隔离运行，退出后清理临时目录",
                            selected: isSplitRegular && activeSplitSelection == "virtualTerminal"
                        )
                    }

                    NavigationLink {
                        JSSandboxPlaygroundView(host: host)
                            .onAppear { activeCardRoute = nil; recordNavigation("quickjs", haptic: .soft) }
                    } label: {
                        toolRow(
                            icon: "chevron.left.forwardslash.chevron.right",
                            color: DS.Color.statusSuccess,
                            title: "端侧 QuickJS 沙盒与设备探针",
                            subtitle: "免 JIT 离线运行脚本，探测本机电量与温控状态",
                            selected: isSplitRegular && activeSplitSelection == "quickjs"
                        )
                    }

                    let memMB = memoryGovernor.snapshot.physFootprintMB
                    let memText = memMB > 0
                        ? String(format: "%.0f MB · %@", memMB, memoryGovernor.tier.displayName)
                        : host.appVersion
                    let spendText = CostDisplayState.exact(budgetGovernor.todayEstimatedSpendUSD).formattedLabel
                    WidgetBlueprintCardView(
                        title: "端侧运行态势（详细卡片）",
                        metrics: [
                            WidgetMetricItem(label: "端侧内存", value: memText),
                            WidgetMetricItem(label: "今日花费", value: spendText),
                            WidgetMetricItem(label: "智能体 / 群", value: "\(host.bots.count)"),
                            WidgetMetricItem(label: "待处理项", value: "\(pendingCount)")
                        ]
                    )
                    .padding(.vertical, DS.Space.s4)
                } label: {
                    Label("高级沙盒与详细态势（3 项）", systemImage: "wrench.and.screwdriver")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.inkPrimary)
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }

                DisclosureGroup(
                    isExpanded: Binding(
                        get: { showModeGuide },
                        set: { next in
                            DSHaptics.impact(.soft)
                            withAnimation(reduceMotion ? nil : DS.Motion.expand) {
                                showModeGuide = next
                            }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Label("运行模式与审批在 Bot 默认配置中管理；生成期间部分设置不可切换", systemImage: "slider.horizontal.3")
                            .dsFont(.captionSemibold)
                            .foregroundStyle(DS.Color.inkSecondary)
                        Text("• 标准模式：工作区读写/补丁/搜索、Skill、计划、提问、待办、Schedule 与 Jobs。\n• 创造模式：额外挂载只读 Cordis API 检查器，适合插件研发。\n• PTC 开发模式：在离线 Pyodide Worker 中运行经源码审批的 Python/NumPy 程序并编排受控工具。\n• 轻量模式：仅只读文件与轻量对话，节省上下文与开销。\n• 红队演练模式：已安装并授权 dsh-purge-safe 后按三档审批可控挂载。")
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkTertiary)
                    }
                    .padding(.vertical, DS.Space.s4)
                } label: {
                    Label("DSH Agent 模式与审批说明", systemImage: "info.circle")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.inkPrimary)
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
            } header: {
                workbenchSectionHeader("更多与诊断", subtitle: "按需展开")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DS.Color.surfaceGrouped)
        .navigationTitle("工作台")
        .sheet(isPresented: $showAgentBrowser) {
            AgentBrowserSheet(workspace: host.workspace)
        }
        .fullScreenCover(isPresented: $showWebWorkbench) {
            DSHWebUIView(host: host)
        }
    }

    @ViewBuilder
    private var runtimeStatusBanner: some View {
        if case .failed(let message) = host.state {
            HStack(alignment: .top, spacing: DS.Space.xs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.statusDanger)
                Text("运行异常：\(message)")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.statusDanger)
                    .lineLimit(2)
            }
            .padding(.top, DS.Space.xxs)
        } else if let wsError = host.workspaceError, !wsError.isEmpty {
            HStack(alignment: .top, spacing: DS.Space.xs) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.statusWarning)
                Text("工作区异常：\(wsError)")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.statusWarning)
                    .lineLimit(2)
            }
            .padding(.top, DS.Space.xxs)
        } else if host.runtimeRecovering || host.state == .starting {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.statusRunning)
                Text(host.runtimeRecovering ? "运行环境恢复中…" : "运行环境启动中…")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineLimit(1)
            }
            .padding(.top, DS.Space.xxs)
        }
    }

    private func workbenchSectionHeader(_ title: String, subtitle: String? = nil) -> some View {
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

    private func toolRow(
        icon: String,
        color: Color,
        title: String,
        subtitle: String,
        selected: Bool = false
    ) -> some View {
        HStack(spacing: DS.Space.s12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
                .background(color.opacity(selected ? 0.20 : 0.12), in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .dsFont(.intentTitle)
                    .foregroundStyle(selected ? DS.Color.accent : DS.Color.inkPrimary)
                Text(subtitle)
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: DS.Space.minTap)
        .padding(.vertical, DS.Space.s4)
        .contentShape(Rectangle())
    }

    private func bentoCoreTile(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        badge: String? = nil,
        selected: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(alignment: .top) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(DS.Color.onAccent)
                    .frame(width: 32, height: 32)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                Spacer(minLength: DS.Space.s4)
                if let badge {
                    Text(badge)
                        .dsFont(.microBadge)
                        .foregroundStyle(tint)
                        .padding(.horizontal, DS.Space.xs)
                        .padding(.vertical, 2)
                        .background(tint.opacity(0.12), in: Capsule())
                }
            }
            Text(title)
                .dsFont(.intentTitle)
                .foregroundStyle(selected ? DS.Color.accent : DS.Color.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
            Text(subtitle)
                .dsFont(.captionRegular)
                .foregroundStyle(DS.Color.inkTertiary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .padding(DS.Space.sm)
        .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(
                    selected ? DS.Color.accent.opacity(0.45) : DS.Color.hairline,
                    lineWidth: selected ? 1.0 : DS.Border.hairline
                )
        )
        .dsElevation(.card)
    }
}
