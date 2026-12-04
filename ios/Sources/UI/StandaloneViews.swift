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

    private var pulseSessionId: String? {
        host.streamingSessionId ?? host.pendingApprovals.first?.sessionId
    }

    private var activePulseTarget: PulseOpenTarget? {
        guard let sid = pulseSessionId,
              let address = host.resolveAddress(sid),
              let bot = host.bot(for: address) else { return nil }
        return PulseOpenTarget(bot: bot, address: address)
    }

    private var showPulseBar: Bool {
        guard let sid = pulseSessionId else { return false }
        if host.visibleChatSessionId != nil { return false }
        if let activeTurn = host.activeTurnId, dismissedPulseTurnId == activeTurn, host.pendingApprovals.isEmpty {
            return false
        }
        return host.isStreaming || !host.pendingApprovals.isEmpty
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

            if showPulseBar {
                GlobalBotPulseBar(
                    host: host,
                    onTapOpen: {
                        if let target = activePulseTarget {
                            pulseOpenTarget = target
                        }
                    },
                    onDismiss: {
                        dismissedPulseTurnId = host.activeTurnId
                    }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 58)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .tint(DS.Color.accent)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showPulseBar)
        .onChange(of: host.activeTurnId) { _ in
            dismissedPulseTurnId = nil
        }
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
    let onTapOpen: () -> Void
    let onDismiss: () -> Void

    private var primarySessionId: String? {
        host.streamingSessionId ?? host.pendingApprovals.first?.sessionId
    }

    private var isPrivatePrimaryBot: Bool {
        guard let sid = primarySessionId,
              let address = host.resolveAddress(sid),
              let bot = host.bot(for: address) else { return false }
        return bot.isPrivate
    }

    private var activeBotName: String {
        guard let sid = primarySessionId,
              let address = host.resolveAddress(sid),
              let bot = host.bot(for: address) else { return "智能体" }
        let baseName = bot.isPrivate ? "私密会话" : bot.name
        let threadSuffix = (!bot.isPrivate ? BotThreadStore.shared.threadTitle(for: address).map { " · \($0)" } : nil) ?? ""
        let extra = host.activeStreamingSessionIds.count > 1 ? " (+\(host.activeStreamingSessionIds.count - 1))" : ""
        return baseName + threadSuffix + extra
    }

    private var statusSubtitle: String {
        if isPrivatePrimaryBot {
            return host.pendingApprovals.isEmpty ? "正在执行后台任务…" : "需解锁私密会话后查看并处理"
        }
        if let approval = host.pendingApprovals.first {
            return "待审批：\(approval.tool)"
        }
        if let sid = primarySessionId,
           let activeTool = host.dshToolActivities.last(where: { $0.sessionId == sid && $0.phase == "started" }) {
            return "正在执行：\(activeTool.toolName)"
        }
        return "正在生成回复…"
    }

    private var barContent: some View {
        HStack(spacing: 10) {
            Button(action: onTapOpen) {
                HStack(spacing: 10) {
                    Image(systemName: host.pendingApprovals.isEmpty ? "waveform" : "exclamationmark.shield.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(host.pendingApprovals.isEmpty ? DS.Color.accent : DS.Color.statusWarning)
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
            if !host.pendingApprovals.isEmpty {
                Button("查看") {
                    DSHaptics.impact(.light)
                    onTapOpen()
                }
                .font(.system(size: 11.5, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(DS.Color.statusWarning)
                .controlSize(.mini)
                .accessibilityLabel("打开原话题核对并处理审批")
            }
            if host.isStreaming {
                Button("停止") {
                    Task { await host.abortActiveTurn(sessionId: primarySessionId) }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(DS.Color.statusDanger)
                .controlSize(.mini)
            }
            if host.pendingApprovals.isEmpty {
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
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.dynamicTypeSize) private var dynamicType

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        if horizontalSize == .regular && !dynamicType.isAccessibilitySize {
            NavigationSplitView {
                workbenchList
                    .navigationTitle("工作台")
                    .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 360)
            } detail: {
                NavigationStack {
                    CapabilityCenterView(host: host)
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack {
                workbenchList
                    .navigationTitle("工作台")
            }
        }
    }

    private var workbenchList: some View {
        List {
                // P2: Bento 2-Column Live Telemetry (Tri-Engine Memory + Budget)
                Section {
                    HStack(spacing: DS.Space.sm) {
                        NavigationLink {
                            DiagnosticsDashboardView(host: host)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 4) {
                                    Image(systemName: "waveform.path.ecg")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(DS.Color.statusRunning)
                                    Text("三引擎内存")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(DS.Color.inkSecondary)
                                }
                                Text(String(format: "%.0f MB", memoryGovernor.snapshot.physFootprintMB))
                                    .font(DS.Font.display)
                                    .foregroundStyle(DS.Color.inkPrimary)
                                Text(memoryGovernor.snapshot.tier.displayName)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(memoryGovernor.snapshot.tier == .normal ? DS.Color.statusSuccess : DS.Color.statusWarning)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(DS.Space.sm)
                            .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous).strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                        }
                        .buttonStyle(.plain)

                        NavigationLink {
                            UsageDashboardView(host: host)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 4) {
                                    Image(systemName: "chart.bar.xaxis")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(DS.Color.accent)
                                    Text("用量与预算")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(DS.Color.inkSecondary)
                                }
                                Text(budgetGovernor.activeBudgetWarning != nil ? "接近上限" : "状态正常")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(DS.Color.inkPrimary)
                                Text("点击查看 Token 明细")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(DS.Color.inkTertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(DS.Space.sm)
                            .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous).strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                    .listRowBackground(Color.clear)
                }

                // P2: Horizontal Recents Pill Rail
                if !recents.items.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: DS.Space.xs) {
                                ForEach(recents.items) { item in
                                    NavigationLink {
                                        WorkbenchDestinationView(host: host, destination: item)
                                    } label: {
                                        Text(item.title)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(DS.Color.inkPrimary)
                                            .padding(.horizontal, 10)
                                            .frame(height: 30)
                                            .background(DS.Color.surfaceElevated, in: Capsule())
                                            .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                                    }
                                    .buttonStyle(.plain)
                                }
                                Button("清除") { recents.clear() }
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(DS.Color.inkTertiary)
                                    .padding(.horizontal, 8)
                                    .frame(height: 30)
                            }
                            .padding(.horizontal, 2)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                        .listRowBackground(Color.clear)
                    } header: { Text("最近使用") }
                }

                // P2: 2x2 Core Workspace Bento Grid
                Section("核心工作区") {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: DS.Space.sm), GridItem(.flexible(), spacing: DS.Space.sm)], spacing: DS.Space.sm) {
                        NavigationLink { DSBotTeamHubView() } label: {
                            bentoCoreTile(icon: "person.3.sequence.fill", tint: .indigo, title: "团队与审批", subtitle: "群聊房间与审批")
                        }
                        .buttonStyle(.plain)

                        Button { showWebWorkbench = true } label: {
                            bentoCoreTile(icon: "macwindow.on.rectangle", tint: DS.Color.accent, title: "Web 工作台", subtitle: "本地回环 Web UI")
                        }
                        .buttonStyle(.plain)

                        NavigationLink { TerminalWorkspaceView(host: host) } label: {
                            bentoCoreTile(icon: "terminal.fill", tint: DS.Color.statusRunning, title: "终端工作区", subtitle: "ARM64 Alpine PTY")
                        }
                        .buttonStyle(.plain)

                        NavigationLink { WorkbenchDestinationView(host: host, destination: .capabilities) } label: {
                            bentoCoreTile(icon: "square.grid.2x2.fill", tint: DS.Color.statusThinking, title: "能力中心", subtitle: "工具登记与授权")
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                    .listRowBackground(Color.clear)
                }
                // Hero Section: Embedded DSH Web Workbench + Built-in Agent Browser
                Section {
                    NavigationLink {
                        DSBotTeamHubView()
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                    .fill(Color.indigo.gradient)
                                    .frame(width: 48, height: 48)
                                Image(systemName: "person.3.sequence.fill")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(DS.Color.onAccent)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text("团队群聊与审批")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    DSStatusBadge("ds-bot 0.3.8", color: .indigo)
                                }
                                Text("接入 ds-bot 插件后端：Bot 团队对话、群聊房间（group-rows）与三类团队审批")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }

                    Button {
                        showWebWorkbench = true
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                    .fill(DS.Color.accent.gradient)
                                    .frame(width: 48, height: 48)
                                Image(systemName: "macwindow.on.rectangle")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(DS.Color.onAccent)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text("打开 DSH Web 工作台")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    DSStatusBadge("本机", color: DS.Color.accent)
                                }
                                Text("内嵌官方 Web UI、会话 ZIP/Markdown 导出与社区 dsh-client-ui-* 插件")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)

                    Button {
                        showAgentBrowser = true
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                    .fill(Color.cyan.gradient)
                                    .frame(width: 48, height: 48)
                                Image(systemName: "safari.fill")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(DS.Color.onAccent)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text("内置受控浏览器")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    DSStatusBadge("可接管", color: .cyan)
                                }
                                Text("独立 WKWebView 沙盒，供智能体检索、填表、截图 OCR 与人工接管登录")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }

                Section {
                    let memMB = memoryGovernor.snapshot.physFootprintMB
                    let memText = memMB > 0
                        ? String(format: "%.0f MB · %@", memMB, memoryGovernor.tier.displayName)
                        : host.appVersion
                    let spendText = CostDisplayState.exact(budgetGovernor.todayEstimatedSpendUSD).formattedLabel
                    WidgetBlueprintCardView(
                        title: "端侧运行态势（实时）",
                        metrics: [
                            WidgetMetricItem(label: "端侧内存", value: memText),
                            WidgetMetricItem(label: "今日花费", value: spendText),
                            WidgetMetricItem(label: "智能体 / 群", value: "\(host.bots.count)"),
                            WidgetMetricItem(label: "待处理项", value: "\(host.pendingApprovals.count + host.pendingDSHQuestions.count)")
                        ]
                    )
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)

                Section("开发工作台") {
                    NavigationLink {
                        WorkbenchDestinationView(host: host, destination: .terminal)
                    } label: {
                        toolRow(
                            icon: "apple.terminal.fill",
                            color: DS.Color.accent,
                            title: "终端工作区",
                            subtitle: "多会话并行标签、深浅高对比主题、命令历史收藏与文件一键跳转"
                        )
                    }
                    NavigationLink {
                        VirtualTerminalFeatureView(host: host)
                    } label: {
                        toolRow(
                            icon: "terminal.fill",
                            color: .teal,
                            title: "终端说明与设置",
                            subtitle: "交互式 Alpine Linux 客体终端；每个终端隔离运行，退出后清理临时目录"
                        )
                    }

                    NavigationLink {
                        WorkbenchDestinationView(host: host, destination: .git)
                    } label: {
                        toolRow(
                            icon: "arrow.triangle.branch",
                            color: .indigo,
                            title: "Git 工作树与 PR 追踪",
                            subtitle: "查看本地变更 Diff、快照提交与 GitHub Pull Requests"
                        )
                    }
                }

                Section("任务与自动化") {
                    NavigationLink {
                        WorkbenchDestinationView(host: host, destination: .jobs)
                    } label: {
                        toolRow(
                            icon: "hourglass",
                            color: .purple,
                            title: "运行任务",
                            subtitle: "按 Bot 查看离线 Python/NumPy 计算任务、流式输出与取消控制"
                        )
                    }

                    NavigationLink {
                        WorkbenchDestinationView(host: host, destination: .schedules)
                    } label: {
                        toolRow(
                            icon: "calendar.badge.clock",
                            color: .orange,
                            title: "定时任务",
                            subtitle: "按 Bot 查看、编辑 RRULE 规则、暂停恢复与投递回执"
                        )
                    }

                    NavigationLink {
                        JSSandboxPlaygroundView(host: host)
                    } label: {
                        toolRow(
                            icon: "chevron.left.forwardslash.chevron.right",
                            color: DS.Color.statusSuccess,
                            title: "端侧 QuickJS 沙盒与设备探针",
                            subtitle: "免 JIT 离线运行脚本，探测本机电量与温控状态"
                        )
                    }
                }

                Section("文件与知识") {
                    NavigationLink {
                        WorkbenchDestinationView(host: host, destination: .memory)
                    } label: {
                        toolRow(
                            icon: "brain.head.profile",
                            color: .purple,
                            title: "智能体记忆中心",
                            subtitle: "按 Bot 切换管理常驻/本机记忆、一键撤销及旧记忆认领"
                        )
                    }

                    NavigationLink {
                        WorkbenchDestinationView(host: host, destination: .files)
                    } label: {
                        toolRow(
                            icon: "folder.fill",
                            color: .orange,
                            title: "沙盒工作区文件 (files/)",
                            subtitle: "管理智能体可安全读写的本地文档、代码片段与导入附件"
                        )
                    }

                    NavigationLink {
                        WorkbenchDestinationView(host: host, destination: .skills)
                    } label: {
                        toolRow(
                            icon: "wand.and.stars",
                            color: .pink,
                            title: "Skill 技能管理 (SKILL.md)",
                            subtitle: "新建与编辑本机 DSH 技能，对话中自动发现并调用"
                        )
                    }
                }

                Section("工具与连接") {
                    NavigationLink {
                        WorkbenchDestinationView(host: host, destination: .connections)
                    } label: {
                        toolRow(
                            icon: "puzzlepiece.extension.fill",
                            color: .indigo,
                            title: "Remote MCP 连接器市场",
                            subtitle: "38 个官方 MCP 目录（GitHub / Notion / Exa 等）与自定义接入"
                        )
                    }
                }

                Section("DSH Agent 模式与审批说明") {
                    Label("运行模式与审批在 Bot 默认配置中管理；生成期间部分设置不可切换", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.medium))
                    Text("• 标准模式：工作区读写/补丁/搜索、Skill、计划、提问、待办、Schedule 与 Jobs。\n• 创造模式：额外挂载只读 Cordis API 检查器，适合插件研发。\n• PTC 开发模式：在离线 Pyodide Worker 中运行经源码审批的 Python/NumPy 程序并编排受控工具。\n• 轻量模式：仅只读文件与轻量对话，节省上下文与开销。\n• 红队演练模式：已安装并授权 dsh-purge-safe 后按三档审批可控挂载。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("工作台")
            .sheet(isPresented: $showAgentBrowser) {
                AgentBrowserSheet(workspace: host.workspace)
            }
            .fullScreenCover(isPresented: $showWebWorkbench) {
                DSHWebUIView(host: host)
            }
    }

    private func toolRow(icon: String, color: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(color)
                .frame(width: 36, height: 36)
                .background(color.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func bentoCoreTile(icon: String, tint: Color, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DS.Color.onAccent)
                .frame(width: 32, height: 32)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: DS.Radius.xs + 2, style: .continuous))
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(DS.Color.inkPrimary)
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(DS.Color.inkTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
        .padding(DS.Space.sm)
        .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous).strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
    }
}
