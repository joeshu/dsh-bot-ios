import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Dedicated Tab 4 root view ("设置") following Apple HIG 4-layer hierarchical IA
/// and DesignSystem 4.0:
/// - Layer 1: Live Status Overview (Liquid Glass summary + conditional Safe Mode banner)
/// - Layer 2: Everyday Core Settings (Models & Extensions, Agent Capabilities, Appearance & Typography)
/// - Layer 3: Security, Usage & Data Management (Privacy, Budget, Encrypted Backup, Session Organizer)
/// - Layer 4: Diagnostics, Self-Check & Engineering Recovery (Collapsed Self-Check, Diagnostics, Tri-Engine Console)
public struct SettingsAndExploreTabView: View {
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var memoryGovernor = MemoryGovernor.shared
    @ObservedObject private var imageGenStore = ImageGenStore.shared
    @ObservedObject private var safeModeGuard = SafeModeBootGuard.shared
    @ObservedObject private var typography = DSTypographySettings.shared
    @State private var keyConfigured = false
    @State private var showSelfCheckTools = false
    @State private var showSafeModeBannerConfirm = false
    @State private var activeSplitSelection: String = "provider"
    @AppStorage("dsbot.timeline.readingMode") private var timelineReadingMode = "standard"
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(host: LocalAgentHost) {
        self.host = host
    }

    private var activePluginCount: Int {
        host.installedPlugins.filter(\.enabled).count
    }

    private var hasPendingPluginRestart: Bool {
        !host.isDSHRecoveryMode && host.installedPlugins.contains(where: { $0.desiredEnabled != $0.enabled })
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

    public var body: some View {
        if isSplitRegular {
            NavigationSplitView {
                settingsList
                    .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 360)
            } detail: {
                NavigationStack {
                    ProviderSettingsView(host: host)
                        .transition(.opacity)
                }
                .animation(reduceMotion ? nil : DS.Motion.micro, value: activeSplitSelection)
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack {
                settingsList
            }
        }
    }

    private var settingsList: some View {
        List {
            // MARK: Layer 1 · 顶部运行状态总览（安全模式告警 + 紧凑液态玻璃摘要条）
            if safeModeGuard.isSafeModeRequested || host.isDSHRecoveryMode {
                Section {
                    DSBannerCard(
                        icon: "shield.lefthalf.filled.badge.checkmark",
                        tint: DS.Color.statusWarning,
                        message: "当前处于安全恢复模式（第三方插件已暂停），可先排查或禁用异常插件后重启恢复。",
                        actionTitle: "重置并重启"
                    ) {
                        DSHaptics.impact(.light)
                        showSafeModeBannerConfirm = true
                    }
                }
                .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                .listRowBackground(Color.clear)
            }

            Section {
                settingsStatusHeaderCard
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
            }

            // MARK: Layer 2A · 模型与扩展（高频核心）
            Section {
                NavigationLink {
                    ProviderSettingsView(host: host)
                        .onAppear { recordNavigation("provider", haptic: .light) }
                } label: {
                    settingsRow(
                        icon: "cpu.fill",
                        color: keyConfigured ? DS.Color.statusSuccess : DS.Color.statusWarning,
                        title: "模型服务、厂商与凭据",
                        subtitle: host.usesOfficialModels ? "DeepSeek 官方 · 支持多厂商一键切换" : host.apiBaseURL,
                        badge: keyConfigured ? "已保存密钥" : "待配置",
                        badgeColor: keyConfigured ? DS.Color.statusSuccess : DS.Color.statusWarning,
                        selected: isSplitRegular && activeSplitSelection == "provider"
                    )
                }

                NavigationLink {
                    ImageGenSettingsView()
                        .onAppear { recordNavigation("imageGen", haptic: .light) }
                } label: {
                    settingsRow(
                        icon: "wand.and.stars",
                        color: DS.Color.statusThinking,
                        title: "智能体生图（ImageGen）",
                        subtitle: imageGenStore.application == .active
                            ? "运行中：\(imageGenStore.defaultProvider.title) · 多提供方与 ComfyUI"
                            : (imageGenStore.waitingForRestart ? "已保存，等待应用" : "多提供方与 ComfyUI"),
                        badge: imageGenStore.application == .active ? "运行中" : nil,
                        badgeColor: DS.Color.accent,
                        selected: isSplitRegular && activeSplitSelection == "imageGen"
                    )
                }

                NavigationLink {
                    PluginManagerView(host: host)
                        .onAppear { recordNavigation("plugins", haptic: .light) }
                } label: {
                    settingsRow(
                        icon: "puzzlepiece.extension.fill",
                        color: DS.Color.statusThinking,
                        title: "插件与红队宿主",
                        subtitle: host.redteamStatus.installed
                            ? "已安装 \(host.installedPlugins.count) 个插件 · 红队工具 \(host.redteamStatus.toolCount) 项"
                            : "已启用 \(activePluginCount) / \(host.installedPlugins.count) 个 Cordis 插件",
                        badge: hasPendingPluginRestart ? "需重启" : (host.redteamModeEnabled ? "红队就绪" : nil),
                        badgeColor: hasPendingPluginRestart ? DS.Color.statusWarning : DS.Color.statusDanger,
                        selected: isSplitRegular && activeSplitSelection == "plugins"
                    )
                }
            } header: {
                settingsSectionHeader("模型与扩展", subtitle: "服务接入与插件")
            }

            // MARK: Layer 2B · 智能体能力策略
            Section {
                NavigationLink {
                    SubagentSettingsView(host: host)
                        .onAppear { recordNavigation("subagent", haptic: .soft) }
                } label: {
                    capabilityRow(
                        icon: "person.2.fill",
                        color: DS.Color.accent,
                        title: "子智能体 (Subagent)",
                        subtitle: "递归深度 \(host.subagentMaxDepth) · 并行上限 \(host.subagentMaxActive)",
                        enabled: host.subagentEnabled,
                        selected: isSplitRegular && activeSplitSelection == "subagent"
                    )
                }

                NavigationLink {
                    WebSearchSettingsView(host: host)
                        .onAppear { recordNavigation("webSearch", haptic: .soft) }
                } label: {
                    capabilityRow(
                        icon: "magnifyingglass.circle.fill",
                        color: DS.Color.accent,
                        title: "网页搜索与抓取",
                        subtitle: "单次 \(host.webSearchCount) 条 · 每次查询前逐次审批",
                        enabled: host.webSearchEnabled && (host.usesOfficialModels || host.customTools),
                        selected: isSplitRegular && activeSplitSelection == "webSearch"
                    )
                }

                NavigationLink {
                    SmartRecommendationsSettingsView(host: host)
                        .onAppear { recordNavigation("smartRecommendations", haptic: .soft) }
                } label: {
                    capabilityRow(
                        icon: "sparkles.rectangle.stack.fill",
                        color: DS.Color.statusThinking,
                        title: "上下文操作推荐卡片",
                        subtitle: "回答末尾自动浮现旁白追问、存记忆、压缩与导出代码",
                        enabled: host.smartActionCardsEnabled,
                        selected: isSplitRegular && activeSplitSelection == "smartRecommendations"
                    )
                }

                NavigationLink {
                    AutoReviewDetailView(host: host)
                        .onAppear { recordNavigation("autoReview", haptic: .soft) }
                } label: {
                    capabilityRow(
                        icon: "checkmark.shield.fill",
                        color: DS.Color.statusRunning,
                        title: "自动授权审查",
                        subtitle: "低风险工具调用自动放行并记录审计日志",
                        enabled: host.autoReviewEnabled,
                        selected: isSplitRegular && activeSplitSelection == "autoReview"
                    )
                }
            } header: {
                settingsSectionHeader("智能体能力", subtitle: "编排与审批策略")
            }

            // MARK: Layer 2C · 外观与排版（高频日常偏好）
            Section {
                NavigationLink {
                    TypographySettingsView()
                        .onAppear { recordNavigation("typography", haptic: .soft) }
                } label: {
                    settingsRow(
                        icon: "textformat.size",
                        color: DS.Color.statusThinking,
                        title: "外观与各构件字体",
                        subtitle: typography.summaryLabel,
                        badge: "三档预设",
                        badgeColor: DS.Color.statusThinking,
                        selected: isSplitRegular && activeSplitSelection == "typography"
                    )
                }

                Picker(selection: $timelineReadingMode) {
                    Text("标准 · 思考预览").tag("standard")
                    Text("简洁 · 折叠思考").tag("compact")
                    Text("详细 · 展开思考").tag("detailed")
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("默认过程展示")
                            .dsFont(.intentTitle)
                            .foregroundStyle(DS.Color.inkPrimary)
                        Text("控制思考过程与工具轨迹的默认展开密度")
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                    }
                }
                .frame(minHeight: DS.Space.minTap)
                .onChange(of: timelineReadingMode) { _ in
                    DSHaptics.impact(.soft)
                }

                DSSettingsToggleRow(
                    title: "消息气泡布局（关闭则为文档流）",
                    subtitle: "只调整展示密度与排版，不改变工具权限或模型推理设置。",
                    isOn: $host.useBubbleLayout
                )
            } header: {
                settingsSectionHeader("外观与排版", subtitle: "阅读密度与字号")
            }

            // MARK: Layer 3 · 安全、用量与数据管理
            Section {
                NavigationLink {
                    PrivacyCenterView(host: host)
                        .onAppear { recordNavigation("privacy", haptic: .soft) }
                } label: {
                    settingsRow(
                        icon: "hand.raised.shield.fill",
                        color: DS.Color.statusSuccess,
                        title: "安全与隐私中心",
                        subtitle: "脱敏预览、凭据边界与本地权限审计",
                        badge: nil,
                        badgeColor: DS.Color.statusSuccess,
                        selected: isSplitRegular && activeSplitSelection == "privacy"
                    )
                }

                NavigationLink {
                    UsageDashboardView(host: host)
                        .onAppear { recordNavigation("usage", haptic: .soft) }
                } label: {
                    settingsRow(
                        icon: "chart.bar.xaxis",
                        color: DS.Color.accent,
                        title: "用量与预算",
                        subtitle: "成本图表、按模型明细与日/月消费上限",
                        badge: nil,
                        badgeColor: DS.Color.accent,
                        selected: isSplitRegular && activeSplitSelection == "usage"
                    )
                }

                NavigationLink {
                    BackupRestoreView(host: host)
                        .onAppear { recordNavigation("backup", haptic: .soft) }
                } label: {
                    settingsRow(
                        icon: "externaldrive.fill.badge.icloud",
                        color: DS.Color.statusRunning,
                        title: "加密备份与恢复",
                        subtitle: "全量会话与配置加密归档（本地 / iCloud Drive）",
                        badge: nil,
                        badgeColor: DS.Color.statusRunning,
                        selected: isSplitRegular && activeSplitSelection == "backup"
                    )
                }

                NavigationLink {
                    SessionOrganizerView(host: host)
                        .onAppear { recordNavigation("organizer", haptic: .soft) }
                } label: {
                    settingsRow(
                        icon: "folder.badge.gearshape",
                        color: DS.Color.statusWarning,
                        title: "会话整理与导出",
                        subtitle: "文件夹归类、标签筛选与 Markdown 导出",
                        badge: nil,
                        badgeColor: DS.Color.statusWarning,
                        selected: isSplitRegular && activeSplitSelection == "organizer"
                    )
                }
            } header: {
                settingsSectionHeader("安全、用量与数据", subtitle: "隐私、预算与归档")
            }

            // MARK: Layer 4 · 诊断、自检与工程恢复（低频与危险操作安全隔离区）
            Section {
                DisclosureGroup(
                    isExpanded: Binding(
                        get: { showSelfCheckTools },
                        set: { next in
                            DSHaptics.impact(.soft)
                            withAnimation(reduceMotion ? nil : DS.Motion.expand) {
                                showSelfCheckTools = next
                            }
                        }
                    )
                ) {
                    NavigationLink {
                        AppSelfCheckView(host: host, initialMode: .routine)
                            .onAppear { recordNavigation("selfCheckRoutine", haptic: .soft) }
                    } label: {
                        settingsRow(
                            icon: "checkmark.shield.fill",
                            color: DS.Color.statusSuccess,
                            title: "普通自检",
                            subtitle: "本地检查引擎、Web 工作台、插件、iSH、内存、权限与网络（不调用模型）",
                            badge: "本地",
                            badgeColor: DS.Color.statusSuccess,
                            selected: isSplitRegular && activeSplitSelection == "selfCheckRoutine"
                        )
                    }

                    NavigationLink {
                        AppSelfCheckView(host: host, initialMode: .aiModels)
                            .onAppear { recordNavigation("selfCheckAI", haptic: .soft) }
                    } label: {
                        settingsRow(
                            icon: "cpu.fill",
                            color: DS.Color.accent,
                            title: "AI 模型自检",
                            subtitle: "仅探测你已配置的端点与模型（极小提示词、首字延迟、流式与清洗）",
                            badge: "模型",
                            badgeColor: DS.Color.accent,
                            selected: isSplitRegular && activeSplitSelection == "selfCheckAI"
                        )
                    }

                    NavigationLink {
                        AppSelfCheckView(host: host, initialMode: .all)
                            .onAppear { recordNavigation("selfCheckAll", haptic: .soft) }
                    } label: {
                        settingsRow(
                            icon: "stethoscope",
                            color: DS.Color.statusRunning,
                            title: "运行全部自检（普通 + AI 模型）",
                            subtitle: "一键运行完整诊断并可复制脱敏 Markdown 报告",
                            badge: nil,
                            badgeColor: DS.Color.statusRunning,
                            selected: isSplitRegular && activeSplitSelection == "selfCheckAll"
                        )
                    }
                } label: {
                    settingsRow(
                        icon: "stethoscope",
                        color: DS.Color.statusSuccess,
                        title: "应用自检（3 项）",
                        subtitle: "按需手动触发，绝不后台定时或弹窗申请权限",
                        badge: showSelfCheckTools ? "已展开" : "按需",
                        badgeColor: DS.Color.inkTertiary
                    )
                }

                NavigationLink {
                    DiagnosticsDashboardView(host: host)
                        .onAppear { recordNavigation("diagnosticsDashboard", haptic: .soft) }
                } label: {
                    settingsRow(
                        icon: "waveform.path.ecg.rectangle",
                        color: DS.Color.statusRunning,
                        title: "诊断仪表盘",
                        subtitle: "三引擎运行曲线、内存压力与工具耗时分布",
                        badge: nil,
                        badgeColor: DS.Color.statusRunning,
                        selected: isSplitRegular && activeSplitSelection == "diagnosticsDashboard"
                    )
                }

                NavigationLink {
                    DiagnosticsFeatureDetailView(host: host)
                        .onAppear { recordNavigation("sessionDiagnostics", haptic: .soft) }
                } label: {
                    capabilityRow(
                        icon: "doc.text.magnifyingglass",
                        color: DS.Color.statusThinking,
                        title: "会话数据诊断与统计",
                        subtitle: "在会话统计中显示打开详细诊断的入口",
                        enabled: host.sessionDiagnosticsEnabled,
                        selected: isSplitRegular && activeSplitSelection == "sessionDiagnostics"
                    )
                }

                NavigationLink {
                    RuntimeDiagnosticsAndBackupView(host: host)
                        .onAppear { recordNavigation("runtimeRecovery", haptic: .light) }
                } label: {
                    let snap = memoryGovernor.snapshot
                    let memText = snap.physFootprintMB > 0
                        ? String(format: "%.0f MB", snap.physFootprintMB)
                        : "— MB"
                    settingsRow(
                        icon: "wrench.and.screwdriver.fill",
                        color: snap.tier == .normal ? DS.Color.statusSuccess : DS.Color.statusWarning,
                        title: "系统诊断与工程恢复",
                        subtitle: String(
                            format: "v%@ · %@ / V8 %d MB · SQLite %@（含安全模式、重启与重置）",
                            host.appVersion,
                            memText,
                            snap.nodeHeapLimitMB,
                            ByteCountFormatter.string(fromByteCount: host.sqliteDatabaseSizeBytes(), countStyle: .file)
                        ),
                        badge: snap.tier.displayName,
                        badgeColor: snap.tier == .normal ? DS.Color.statusSuccess : DS.Color.statusWarning,
                        selected: isSplitRegular && activeSplitSelection == "runtimeRecovery"
                    )
                }
            } header: {
                settingsSectionHeader("诊断与工程恢复", subtitle: "低频维护与危险操作区")
            }

            // Embedded Tri-Engine live console moved to Layer 4 so Layer 1-2 stay uncluttered
            TriEngineDashboardSection(host: host)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DS.Color.surfaceGrouped)
        .modifier(SettingsBottomScrollClearance())
        .navigationTitle("设置")
        .onAppear {
            memoryGovernor.refreshSnapshot()
            Task { keyConfigured = await host.hasSavedAPIKey() }
        }
        .task {
            keyConfigured = await host.hasSavedAPIKey()
            memoryGovernor.refreshSnapshot()
            try? await imageGenStore.load()
        }
        .confirmationDialog("确认重置安全模式并重启引擎？", isPresented: $showSafeModeBannerConfirm, titleVisibility: .visible) {
            Button("重置并重启引擎", role: .destructive) {
                DSHaptics.impact(.medium)
                safeModeGuard.resetCrashCounter()
                Task { _ = await host.restartRuntime() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除连续崩溃计数并恢复正常插件加载，本地引擎会短暂重启。")
        }
    }

    private var settingsStatusHeaderCard: some View {
        let snap = memoryGovernor.snapshot
        let memText = snap.physFootprintMB > 0 ? String(format: "%.0f MB", snap.physFootprintMB) : "— MB"
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.sm) {
                Label(
                    keyConfigured ? "模型凭据已就绪" : "待配置模型密钥",
                    systemImage: keyConfigured ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                )
                .dsFont(.captionSemibold)
                .foregroundStyle(keyConfigured ? DS.Color.statusSuccess : DS.Color.statusWarning)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

                Spacer(minLength: DS.Space.s4)

                Text("v\(host.appVersion)")
                    .dsFont(.metaMono)
                    .foregroundStyle(DS.Color.inkTertiary)
            }

            HStack(spacing: DS.Space.sm) {
                Label("插件 \(activePluginCount)/\(host.installedPlugins.count)", systemImage: "puzzlepiece.extension")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineLimit(dynamicType.isAccessibilitySize ? 2 : 1)
                Spacer(minLength: DS.Space.s4)
                Label("\(memText) · \(snap.tier.displayName)", systemImage: "waveform.path.ecg")
                    .dsFont(.captionRegular)
                    .foregroundStyle(snap.tier == .normal ? DS.Color.inkSecondary : DS.Color.statusWarning)
                    .lineLimit(dynamicType.isAccessibilitySize ? 2 : 1)
            }

            if case .failed(let message) = host.state {
                Label("运行异常：\(message)", systemImage: "exclamationmark.triangle.fill")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.statusDanger)
                    .lineLimit(2)
            } else if let wsError = host.workspaceError, !wsError.isEmpty {
                Label("工作区异常：\(wsError)", systemImage: "externaldrive.badge.exclamationmark")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.statusWarning)
                    .lineLimit(2)
            } else if host.runtimeRecovering || host.state == .starting {
                Label(
                    host.runtimeRecovering ? "运行环境恢复中…" : "运行环境启动中…",
                    systemImage: "arrow.triangle.2.circlepath"
                )
                .dsFont(.captionRegular)
                .foregroundStyle(DS.Color.statusRunning)
                .lineLimit(1)
            }
        }
        .padding(.horizontal, DS.Space.s12)
        .padding(.vertical, DS.Space.sm)
        .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
        )
        .dsElevation(.floating)
        .accessibilityElement(children: .combine)
    }

    private func settingsRow(
        icon: String,
        color: Color,
        title: String,
        subtitle: String,
        badge: String?,
        badgeColor: Color,
        selected: Bool = false
    ) -> some View {
        HStack(spacing: DS.Space.s12) {
            ZStack {
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(color.opacity(selected ? 0.22 : 0.14))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .dsFont(.intentTitle)
                    .foregroundStyle(selected ? DS.Color.accent : DS.Color.inkPrimary)
                    .lineLimit(dynamicType.isAccessibilitySize ? 3 : 1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineLimit(dynamicType.isAccessibilitySize ? 4 : 2)
                    .truncationMode(.middle)
            }
            .layoutPriority(1)
            Spacer(minLength: DS.Space.xs)
            if let badge {
                DSStatusBadge(badge, color: badgeColor)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .frame(minHeight: DS.Space.minTap)
        .padding(.vertical, DS.Space.xxs)
        .contentShape(Rectangle())
    }

    private func capabilityRow(
        icon: String,
        color: Color,
        title: String,
        subtitle: String,
        enabled: Bool,
        selected: Bool = false
    ) -> some View {
        settingsRow(
            icon: icon,
            color: color,
            title: title,
            subtitle: subtitle,
            badge: enabled ? "已开启" : "已停用",
            badgeColor: enabled ? DS.Color.statusSuccess : DS.Color.inkTertiary,
            selected: selected
        )
    }
}

/// Unified DS 4.0 Settings Section Header (3-tier visual hierarchy, shared across Settings detail views).
func settingsSectionHeader(_ title: String, subtitle: String? = nil) -> some View {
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

/// Unified DS 4.0 Toggle Row with title, explanation subtitle, accent tint, 44pt minTap, and soft haptic feedback.
struct DSSettingsToggleRow: View {
    let title: String
    let subtitle: String?
    @Binding var isOn: Bool

    init(title: String, subtitle: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .dsFont(.intentTitle)
                    .foregroundStyle(DS.Color.inkPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(DS.Color.accent)
        .frame(minHeight: DS.Space.minTap)
        .onChange(of: isOn) { _ in
            DSHaptics.impact(.soft)
        }
    }
}

/// Reusable DS 4.0 Liquid Glass Empty / Loading / Error State Card shared across all Settings views.
struct DSSettingsEmptyCard: View {
    let icon: String
    let title: String
    let subtitle: String
    var tint: Color = DS.Color.inkTertiary
    var isLoading: Bool = false

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            ZStack {
                Circle()
                    .fill(DS.Color.surface)
                    .frame(width: 32, height: 32)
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
        .padding(DS.Space.sm)
        .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
        )
        .dsElevation(.card)
        .accessibilityElement(children: .combine)
    }
}

/// Dedicated Model Service & Keychain Credentials screen.
public struct ModelServiceSettingsView: View {
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var providerStore = ProviderProfileStore.shared
    @State private var apiKey = ""
    @State private var status = ""
    @State private var keyConfigured = false
    @State private var isTestingConnection = false
    @State private var modelSearch = ""
    @State private var editingProfile: ProviderProfile?

    public init(host: LocalAgentHost) {
        self.host = host
    }

    private var displayedEndpointModels: [String] {
        let ordered = host.orderedAvailableModels.filter { host.models.contains($0) || !host.usesOfficialModels }
        let q = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? ordered : ordered.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    @ViewBuilder
    private func modelRow(modelId: String, isSelected: Bool) -> some View {
        let isFav = host.isFavoriteModel(modelId)
        HStack(spacing: DS.Space.sm) {
            Button {
                host.toggleFavoriteModel(modelId)
                DSHaptics.impact(.light)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .foregroundStyle(isFav ? DS.Color.statusWarning : DS.Color.inkTertiary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(DSPressableButtonStyle(scale: 0.92))
            .accessibilityLabel(isFav ? "取消置顶模型 \(modelId)" : "置顶模型 \(modelId)")

            Button {
                host.applyModelToAllBots(modelId)
                let trimmed = host.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                if let existing = providerStore.profiles.first(where: { $0.apiBaseURL == trimmed }) {
                    providerStore.upsert(ProviderProfile(
                        id: existing.id,
                        name: existing.name,
                        apiBaseURL: existing.apiBaseURL,
                        defaultModel: modelId,
                        protocolKind: existing.protocolKind,
                        supportsTools: existing.supportsTools
                    ))
                }
                status = "已将「\(modelId)」设为默认模型并同步应用到全部智能体。"
                DSHaptics.notify(.success)
            } label: {
                HStack {
                    Text(modelId)
                        .font(DS.Font.monoFootnote)
                        .foregroundStyle(isSelected ? DS.Color.accent : DS.Color.inkPrimary)
                        .lineLimit(2)
                    Spacer()
                    if isSelected {
                        DSStatusBadge("当前默认", color: DS.Color.accent, icon: "checkmark.circle.fill")
                    }
                }
                .frame(minHeight: DS.Space.minTap)
                .contentShape(Rectangle())
            }
            .buttonStyle(DSPressableButtonStyle(scale: 0.985))
        }
    }

    public var body: some View {
        Form {
            Section {
                LabeledContent("当前地址密钥") {
                    DSStatusBadge(
                        keyConfigured ? "Keychain 已配置" : "未配置密钥",
                        color: keyConfigured ? DS.Color.statusSuccess : DS.Color.statusWarning,
                        icon: keyConfigured ? "key.fill" : "exclamationmark.triangle.fill"
                    )
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.s8) {
                        providerPresetButton("DeepSeek 官方", url: ModelProvider.defaultAddress)
                        providerPresetButton("OpenRouter", url: "https://openrouter.ai/api")
                        providerPresetButton("智谱 Anthropic", url: "https://open.bigmodel.cn/api/anthropic")
                    }
                    .padding(.vertical, DS.Space.xxs)
                }
                TextField("API Base URL（支持 HTTP / HTTPS）", text: $host.apiBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onChange(of: host.apiBaseURL) { _ in
                        apiKey = ""
                        status = ""
                        Task { keyConfigured = await host.hasSavedAPIKey() }
                    }
                if !host.usesOfficialModels {
                    Button("恢复官方地址（api.deepseek.com）") {
                        DSHaptics.impact(.soft)
                        host.apiBaseURL = ModelProvider.defaultAddress
                    }
                    .dsFont(.captionSemibold)
                    .buttonStyle(DSPressableButtonStyle(scale: 0.98))

                    DSSettingsToggleRow(
                        title: "服务支持工具调用",
                        subtitle: "DSH 自定义服务需兼容 Anthropic Messages API；模型 ID 可在智能体设置中手动填写。",
                        isOn: $host.customTools
                    )
                }
                SecureField("输入当前服务地址的 API Key", text: $apiKey)
                HStack(spacing: DS.Space.s12) {
                    Button("保存至 Keychain") {
                        do {
                            try host.saveAPIKey(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
                            apiKey = ""
                            status = "已为当前服务地址安全保存密钥至 iOS Keychain。"
                            DSHaptics.notify(.success)
                            Task {
                                keyConfigured = await host.hasSavedAPIKey()
                                await host.syncProviderModelCatalogToDSH()
                            }
                        } catch {
                            status = error.localizedDescription
                            DSHaptics.notify(.error)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button(isTestingConnection ? "测试中…" : "测试连接并拉取模型") {
                        isTestingConnection = true
                        status = "正在连接并读取服务模型…"
                        Task {
                            defer { isTestingConnection = false }
                            do {
                                let result = try await host.refreshModels()
                                status = "连接成功：读到 \(result.count) 个模型，首包耗时 \(result.latency) ms。"
                                DSHaptics.notify(.success)
                            } catch {
                                status = "\(error.localizedDescription) 自定义服务可在智能体设置手填模型 ID。"
                                DSHaptics.notify(.warning)
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isTestingConnection || host.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .dsFont(.captionSemibold)
            } header: {
                settingsSectionHeader("模型服务与 Keychain 凭据")
            } footer: {
                Text("官方 DeepSeek 地址会自动映射至 Anthropic 兼容路径；API Key 按服务域名隔离存储在 iOS Keychain（AfterFirstUnlockThisDeviceOnly）。")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkTertiary)
            }

            if !status.isEmpty {
                Section {
                    HStack(spacing: DS.Space.sm) {
                        Text(status)
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                            .accessibilityAddTraits(.updatesFrequently)
                        Spacer(minLength: DS.Space.xs)
                        Button {
                            DSHaptics.impact(.soft)
                            status = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(DS.Color.inkTertiary)
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.92))
                        .accessibilityLabel("清除操作状态提示")
                    }
                } header: {
                    settingsSectionHeader("操作状态")
                }
            }

            Section {
                if isTestingConnection && host.models.isEmpty {
                    DSSettingsEmptyCard(
                        icon: "arrow.triangle.2.circlepath",
                        title: "正在拉取模型列表…",
                        subtitle: "正在连接当前端点并同步可用模型目录，请稍候。",
                        tint: DS.Color.statusRunning,
                        isLoading: true
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                } else if host.models.isEmpty {
                    DSSettingsEmptyCard(
                        icon: "cpu",
                        title: "尚未拉取模型列表",
                        subtitle: "配置密钥后点击上方“测试连接并拉取模型”，即可同步当前端点的可用模型。"
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                } else {
                    if host.models.count > 5 {
                        HStack(spacing: DS.Space.s8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(DS.Color.inkSecondary)
                            TextField("筛选模型 ID…", text: $modelSearch)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !modelSearch.isEmpty {
                                Button {
                                    DSHaptics.impact(.soft)
                                    modelSearch = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(DS.Color.inkTertiary)
                                }
                                .buttonStyle(DSPressableButtonStyle(scale: 0.92))
                                .accessibilityLabel("清空模型筛选")
                            }
                        }
                    }
                    if displayedEndpointModels.isEmpty {
                        DSSettingsEmptyCard(
                            icon: "magnifyingglass",
                            title: "无匹配模型",
                            subtitle: "请调整筛选关键字，或清空搜索条件查看全部 \(host.models.count) 个模型。"
                        )
                        .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                        .listRowBackground(Color.clear)
                    } else {
                        let currentMainModel = host.bots.first(where: \.isMain)?.model ?? host.bots.first?.model ?? ""
                        ForEach(displayedEndpointModels, id: \.self) { (modelId: String) in
                            modelRow(modelId: modelId, isSelected: currentMainModel == modelId)
                        }
                    }
                }
            } header: {
                settingsSectionHeader(
                    host.models.isEmpty ? "当前端点模型目录" : "当前端点已拉取模型（\(host.models.count) 个）",
                    subtitle: host.models.isEmpty ? nil : "星标置顶 / 点名称设为默认"
                )
            } footer: {
                Text("拉取到的模型列表会按服务地址自动缓存并同步至 DSH Web 工作台，重启 App 后在对话顶部与智能体设置中均可直接选择。")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkTertiary)
            }

            Section {
                if providerStore.profiles.isEmpty {
                    DSSettingsEmptyCard(
                        icon: "server.rack",
                        title: "暂无已保存的端点档案",
                        subtitle: "输入服务地址后点击下方按钮，可按域名独立保存多套端点与默认模型。"
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(providerStore.profiles) { profile in
                        let active = host.apiBaseURL == profile.apiBaseURL
                        Button {
                            host.apiBaseURL = profile.apiBaseURL
                            DSHaptics.impact(.light)
                            if !profile.defaultModel.isEmpty {
                                host.applyModelToAllBots(profile.defaultModel)
                                status = "已切换至档案「\(profile.name)」，默认模型：\(profile.defaultModel)"
                            } else {
                                status = "已切换至档案「\(profile.name)」"
                            }
                            if host.models.isEmpty {
                                Task {
                                    if let res = try? await host.refreshModels() {
                                        status = "已切换至「\(profile.name)」，自动拉取到 \(res.count) 个模型并同步至 Web 工作台。"
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .dsFont(.intentTitle)
                                        .foregroundStyle(active ? DS.Color.accent : DS.Color.inkPrimary)
                                    Text(profile.defaultModel.isEmpty ? profile.apiBaseURL : "\(profile.apiBaseURL) · 默认：\(profile.defaultModel)")
                                        .dsFont(.captionRegular)
                                        .foregroundStyle(DS.Color.inkSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if active {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(DS.Color.accent)
                                }
                            }
                            .frame(minHeight: DS.Space.minTap)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                        .swipeActions(edge: .trailing) {
                            if profile.id != "deepseek-official" {
                                Button(role: .destructive) {
                                    DSHaptics.impact(.medium)
                                    providerStore.delete(id: profile.id)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            Button {
                                editingProfile = profile
                            } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                            .tint(DS.Color.accent)
                        }
                    }
                }
                Button {
                    let trimmed = host.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    let hostName = URL(string: trimmed)?.host ?? "自定义端点"
                    let newProfile = ProviderProfile(
                        name: hostName,
                        apiBaseURL: trimmed,
                        defaultModel: host.models.first ?? ModelProvider.defaultModel,
                        supportsTools: host.customTools
                    )
                    providerStore.upsert(newProfile)
                    editingProfile = newProfile
                    status = "已将 \(hostName) 保存到端点档案列表，可继续自定义名称与默认模型。"
                    DSHaptics.notify(.success)
                } label: {
                    Label("保存当前地址为新档案", systemImage: "plus.circle")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.accent)
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                .disabled(host.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                settingsSectionHeader("已保存的多端点档案", subtitle: "按域名隔离 Keychain")
            }
        }
        .scrollContentBackground(.hidden)
        .background(DS.Color.surfaceGrouped)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("模型服务与凭据")
        .navigationBarTitleDisplayMode(.inline)
        .task { keyConfigured = await host.hasSavedAPIKey() }
        .sheet(item: $editingProfile) { target in
            EditProviderProfileSheet(profile: target, host: host) { updated in
                providerStore.upsert(updated)
                status = "已更新档案「\(updated.name)」。"
                DSHaptics.notify(.success)
            }
        }
    }

    private func providerPresetButton(_ title: String, url: String) -> some View {
        let isSelected = host.apiBaseURL == url
        return Button {
            host.apiBaseURL = url
            DSHaptics.impact(.light)
        } label: {
            Text(title)
                .dsFont(isSelected ? .captionSemibold : .captionRegular)
                .padding(.horizontal, DS.Space.sm)
                .padding(.vertical, DS.Space.xs)
                .background(isSelected ? DS.Color.accent : DS.Color.surfaceElevated)
                .foregroundStyle(isSelected ? DS.Color.onAccent : DS.Color.inkPrimary)
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? DS.Color.accent.opacity(0.45) : DS.Color.hairline,
                        lineWidth: isSelected ? 1.0 : DS.Border.hairline
                    )
                )
        }
        .buttonStyle(DSPressableButtonStyle(scale: 0.96))
    }
}

private struct EditProviderProfileSheet: View {
    let profile: ProviderProfile
    @ObservedObject var host: LocalAgentHost
    let onSave: (ProviderProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var apiBaseURL: String
    @State private var defaultModel: String
    @State private var supportsTools: Bool
    @State private var validationError: String?

    init(profile: ProviderProfile, host: LocalAgentHost, onSave: @escaping (ProviderProfile) -> Void) {
        self.profile = profile
        self.host = host
        self.onSave = onSave
        _name = State(initialValue: profile.name)
        _apiBaseURL = State(initialValue: profile.apiBaseURL)
        _defaultModel = State(initialValue: profile.defaultModel)
        _supportsTools = State(initialValue: profile.supportsTools)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("档案名称（如 香港自建 V4 网关）", text: $name)
                    TextField("API Base URL", text: $apiBaseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .disabled(profile.id == "deepseek-official")
                    ModelSelectionView(host: host, model: $defaultModel, endpointURL: apiBaseURL)
                    DSSettingsToggleRow(
                        title: "支持工具调用 (Tool Calling)",
                        subtitle: "启用后允许该端点参与标准工具调用与多步编排。",
                        isOn: $supportsTools
                    )
                } header: {
                    settingsSectionHeader("端点档案信息")
                }
                if let validationError {
                    Section { Text(validationError).foregroundStyle(.red) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DS.Color.surfaceGrouped)
            .navigationTitle("编辑端点档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanURL = apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleanName.isEmpty, !cleanURL.isEmpty else { return }
                        guard (try? ModelProvider(cleanURL)) != nil else {
                            validationError = "请输入有效的 HTTP 或 HTTPS 服务地址，不含用户名或密码。"
                            return
                        }
                        guard !defaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            validationError = "请填写或选择默认模型。"
                            return
                        }
                        onSave(ProviderProfile(
                            id: profile.id,
                            name: cleanName,
                            apiBaseURL: cleanURL,
                            defaultModel: defaultModel.trimmingCharacters(in: .whitespacesAndNewlines),
                            protocolKind: profile.protocolKind,
                            supportsTools: supportsTools
                        ))
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

/// Dedicated Runtime Diagnostics, Jetsam Telemetry, Safe Mode & Workspace Backup screen.
/// Separates read-only telemetry and safe exports from dangerous recovery/reset actions.
public struct RuntimeDiagnosticsAndBackupView: View {
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var memoryGovernor = MemoryGovernor.shared
    @ObservedObject private var safeModeGuard = SafeModeBootGuard.shared
    @State private var status = ""
    @State private var isRestarting = false
    @State private var isMigratingRootfs = false
    @State private var rootfsRecoveryState: RootfsRecoveryState = .none
    @State private var rootfsRecoveryError: String?
    @State private var isExportingDiag = false
    @State private var pendingDangerAction: RuntimeDangerAction?

    private enum RuntimeDangerAction: String, Identifiable {
        case restartRuntime
        case safeModeRestart
        case migrateRootfs
        case resetCrashCounter
        var id: String { rawValue }
        var title: String {
            switch self {
            case .restartRuntime: return "确认重启 DSH 引擎？"
            case .safeModeRestart: return "确认以安全模式重启？"
            case .migrateRootfs: return "确认备份并修复 iSH 根文件系统？"
            case .resetCrashCounter: return "确认重置崩溃计数并恢复正常启动？"
            }
        }
        var message: String {
            switch self {
            case .restartRuntime: return "会短暂中断当前本地引擎连接，已保存的会话与配置不会丢失。"
            case .safeModeRestart: return "重启后将暂不加载第三方插件；排查完成后可重启引擎恢复正常加载。"
            case .migrateRootfs: return "完全退出并重新打开 App 后，下次启动 iSH 时将备份现有根文件系统并安装内置镜像。"
            case .resetCrashCounter: return "将清除安全模式标记与崩溃计数，下次重启恢复常规插件加载。"
            }
        }
        var confirmLabel: String {
            switch self {
            case .restartRuntime: return "立即重启引擎"
            case .safeModeRestart: return "以安全模式重启"
            case .migrateRootfs: return "备份并修复"
            case .resetCrashCounter: return "重置并恢复正常"
            }
        }
    }

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        let snap = memoryGovernor.snapshot
        let memSummary = snap.physFootprintMB > 0
            ? String(format: "%.1f MB (%@)", snap.physFootprintMB, snap.tier.displayName)
            : "— MB（待采集）"
        Form {
            // 1. Read-Only Runtime Telemetry & Safe Inspection
            Section {
                LabeledContent("应用版本", value: "\(host.appVersion) (\(host.buildNumber))")
                LabeledContent("内嵌引擎", value: host.embeddedRuntimeLabel ?? "Node.js + DSH 0.2.3-alpha.2")
                LabeledContent("物理内存 / 压力档位", value: memSummary)
                LabeledContent("剩余可用配额", value: snap.availableMB > 0 ? String(format: "%.0f MB", snap.availableMB) : "模拟器/未知")
                LabeledContent("V8 Worker 堆上限", value: "\(snap.nodeHeapLimitMB) MB")
                LabeledContent("活跃文件描述符 (FD)", value: "\(snap.openFDCount)")
                LabeledContent("MetricKit 遥测", value: snap.lastMetricSummary)
                LabeledContent("本地 SQLite 存储", value: ByteCountFormatter.string(fromByteCount: host.sqliteDatabaseSizeBytes(), countStyle: .file))
                LabeledContent("Web 工作台", value: "Loopback 认证端口（支持 dsh-client-ui-*）")

                Button {
                    DSHaptics.impact(.soft)
                    memoryGovernor.refreshSnapshot()
                    host.trimMemoryCachesForPressure()
                    status = "已刷新内存遥测，并回收渲染缓存与非活跃会话内存。"
                } label: {
                    Label("刷新遥测并清理渲染缓存", systemImage: "arrow.clockwise")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.accent)
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))

                NavigationLink {
                    BackendDevToolsInspectorView(host: host)
                } label: {
                    Label("打开后端 DevTools 与 Cordis 调试器", systemImage: "ladybug.fill")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.inkPrimary)
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
            } header: {
                settingsSectionHeader("运行态与 Jetsam 内存遥测")
            }

            // 2. Redacted Diagnostics & Config Snapshot Export
            Section {
                Button {
                    isExportingDiag = true
                    DSHaptics.impact(.light)
                    Task {
                        defer { isExportingDiag = false }
                        do {
                            guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
                            let info = try await rpc.request("agent.info")
                            let data = try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
                            let rawJSON = String(decoding: data, as: UTF8.self)
                            #if canImport(UIKit)
                            UIPasteboard.general.string = SecretRedactor.redactCommonTokens(rawJSON)
                            #endif
                            status = "已复制脱敏运行时诊断 JSON 到剪贴板。"
                            DSHaptics.notify(.success)
                        } catch {
                            status = error.localizedDescription
                            DSHaptics.notify(.warning)
                        }
                    }
                } label: {
                    Label(isExportingDiag ? "正在采集诊断 JSON…" : "复制运行时诊断 JSON（已脱敏）", systemImage: "doc.on.doc")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.inkPrimary)
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                .disabled(isExportingDiag)

                ShareLink(
                    item: host.exportWorkspaceBackupJSON(),
                    subject: Text("DS Bot 工作区配置备份"),
                    message: Text("包含智能体团队配置与服务地址（不含 Keychain 密钥）")
                ) {
                    Label("导出工作区配置备份 (JSON)", systemImage: "square.and.arrow.up")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.inkPrimary)
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
            } header: {
                settingsSectionHeader("脱敏诊断与配置备份", subtitle: "只读导出，不含 Keychain 密钥")
            }

            // 3. Rollout Feature Toggle
            Section {
                DSSettingsToggleRow(
                    title: "启用统一导航与多话题架构 (V2)",
                    subtitle: "关闭后可安全回滚到经典会话列表视图，不会丢失已创建的话题与聊天记录，且始终保留 SessionAddress 地址校验与隐私边界保护。",
                    isOn: $host.unifiedNavigationV2
                )
            } header: {
                settingsSectionHeader("页面重构灰度开关 (P2-02)")
            }

            // 4. Isolated Dangerous / Recovery Operations
            Section {
                LabeledContent("连续未完成启动计数", value: "\(safeModeGuard.consecutiveBootCrashes)")
                LabeledContent("当前安全恢复态", value: (host.isDSHRecoveryMode || safeModeGuard.isSafeModeRequested) ? "已开启" : "正常")

                if rootfsRecoveryState != .none {
                    LabeledContent("iSH 根文件系统修复", value: rootfsRecoveryLabel)
                    if let rootfsRecoveryError {
                        Text(SecretRedactor.redactCommonTokens(rootfsRecoveryError))
                            .font(.caption)
                            .foregroundStyle(DS.Color.statusDanger)
                    }
                }

                Button {
                    DSHaptics.impact(.light)
                    pendingDangerAction = .restartRuntime
                } label: {
                    Label(isRestarting ? "正在重启 DSH 引擎…" : "重启 DSH 引擎", systemImage: "power.circle")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.statusWarning)
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                .disabled(isRestarting)

                Button {
                    DSHaptics.impact(.light)
                    pendingDangerAction = .safeModeRestart
                } label: {
                    Label("以安全模式重启（暂不加载第三方插件）", systemImage: "shield.lefthalf.filled")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.statusWarning)
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                .disabled(isRestarting)

                Button {
                    DSHaptics.impact(.light)
                    pendingDangerAction = .migrateRootfs
                } label: {
                    Label(
                        rootfsRecoveryActionTitle,
                        systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard"
                    )
                    .dsFont(.intentTitle)
                    .foregroundStyle(DS.Color.statusDanger)
                    .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                .disabled(isMigratingRootfs || (rootfsRecoveryState != .none
                    && rootfsRecoveryState != .invalid
                    && rootfsRecoveryState != .awaitingMount))

                if safeModeGuard.consecutiveBootCrashes > 0 || safeModeGuard.isSafeModeRequested {
                    Button {
                        DSHaptics.impact(.light)
                        pendingDangerAction = .resetCrashCounter
                    } label: {
                        Label("重置崩溃计数并恢复正常启动", systemImage: "arrow.counterclockwise.circle")
                            .dsFont(.intentTitle)
                            .foregroundStyle(DS.Color.statusDanger)
                            .frame(minHeight: DS.Space.minTap, alignment: .leading)
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.985))
                }
            } header: {
                settingsSectionHeader("安全模式与危险恢复控制", subtitle: "影响运行态，请谨慎操作")
            }

            if !status.isEmpty {
                Section {
                    HStack(spacing: DS.Space.sm) {
                        Text(status)
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                            .accessibilityAddTraits(.updatesFrequently)
                        Spacer(minLength: DS.Space.xs)
                        Button {
                            DSHaptics.impact(.soft)
                            status = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(DS.Color.inkTertiary)
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.92))
                        .accessibilityLabel("清除操作状态提示")
                    }
                } header: {
                    settingsSectionHeader("操作状态")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DS.Color.surfaceGrouped)
        .navigationTitle("系统诊断与工程恢复")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            memoryGovernor.refreshSnapshot()
            Task { await refreshRootfsRecoveryStatus() }
        }
        .confirmationDialog(
            pendingDangerAction?.title ?? "",
            isPresented: Binding(
                get: { pendingDangerAction != nil },
                set: { if !$0 { pendingDangerAction = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDangerAction
        ) { action in
            Button(action.confirmLabel, role: .destructive) {
                executeDangerAction(action)
            }
            Button("取消", role: .cancel) {
                pendingDangerAction = nil
            }
        } message: { action in
            Text(action.message)
        }
    }

    private var rootfsRecoveryLabel: String {
        switch rootfsRecoveryState {
        case .none: return "无"
        case .awaitingAppRestart: return "等待重新打开 App"
        case .awaitingStart: return "等待启动 iSH"
        case .awaitingMount: return "等待新根文件系统挂载成功"
        case .invalid: return "修复请求无法读取"
        }
    }

    private var rootfsRecoveryActionTitle: String {
        if isMigratingRootfs { return "正在安排 iSH 根文件系统修复…" }
        switch rootfsRecoveryState {
        case .invalid: return "重建修复请求并备份 iSH 根文件系统"
        case .awaitingMount: return "重新安排 iSH 根文件系统修复"
        default: return "备份并升级/修复 iSH Linux 根文件系统"
        }
    }

    private func refreshRootfsRecoveryStatus() async {
        let snapshot = await ISHRootfsStore.shared.status()
        rootfsRecoveryState = snapshot.recoveryState
        rootfsRecoveryError = snapshot.recoveryError
    }

    private func executeDangerAction(_ action: RuntimeDangerAction) {
        DSHaptics.impact(.medium)
        switch action {
        case .restartRuntime:
            isRestarting = true
            status = "正在重启 DSH 引擎…"
            Task {
                defer { isRestarting = false }
                status = await host.restartRuntime()
                DSHaptics.notify(.success)
            }
        case .safeModeRestart:
            isRestarting = true
            status = "正在以安全模式重启…"
            Task {
                defer { isRestarting = false }
                status = await host.restartRuntime(safeMode: true)
                DSHaptics.notify(.warning)
            }
        case .migrateRootfs:
            isMigratingRootfs = true
            status = "正在安排 iSH Linux 根文件系统修复…"
            Task {
                defer { isMigratingRootfs = false }
                do {
                    try await ISHRootfsStore.shared.scheduleRecovery()
                    await refreshRootfsRecoveryStatus()
                    status = "已安排修复。请完全退出并重新打开 App，然后启动 iSH。"
                    DSHaptics.notify(.success)
                } catch {
                    await refreshRootfsRecoveryStatus()
                    status = "无法安排 iSH Linux 根文件系统修复：\(SecretRedactor.redactCommonTokens(error.localizedDescription))"
                    DSHaptics.notify(.error)
                }
            }
        case .resetCrashCounter:
            safeModeGuard.resetCrashCounter()
            status = "已重置崩溃计数，下次重启将恢复正常模式。"
            DSHaptics.notify(.success)
        }
    }
}

/// Ensures the bottom rows of the Settings list scroll cleanly above the iOS 26 floating
/// Liquid Glass Tab Bar and optional GlobalBotPulseBar without text clipping or overlap.
private struct SettingsBottomScrollClearance: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.contentMargins(.bottom, 88, for: .scrollContent)
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: 76)
            }
        }
    }
}

/// Backward-compatible wrapper preserving `AgentSettingsView` symbol.
public struct AgentSettingsView: View {
    @ObservedObject var host: LocalAgentHost

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        SettingsAndExploreTabView(host: host)
    }
}
