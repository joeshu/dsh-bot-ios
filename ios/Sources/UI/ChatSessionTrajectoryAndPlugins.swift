import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Dedicated Execution Trajectory (轨迹) timeline view for a session.
struct ChatTrajectoryView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case current = "本轮"
        case all = "全部"
        case failed = "仅失败"
        case files = "含文件"
        case approvals = "审批记录"
        var id: String { rawValue }
    }

    /// Presented only while the runtime exposes a retry request for this session.
    struct RetryAction {
        let isSubmitting: Bool
        let receiptUnconfirmed: Bool
        let onRetry: () -> Void
    }

    private enum ToolDetailTab: String, CaseIterable, Identifiable {
        case input = "输入"
        case result = "结果"
        case log = "日志"
        var id: String { rawValue }
    }

    let activities: [DSHToolActivity]
    let audits: [DSHApprovalAudit]
    let turnCount: Int
    let stepNumbers: [String: Int]
    let retry: RetryAction?
    let onViewFullTool: ((DSHToolActivity) -> Void)?
    let onLocateTool: ((DSHToolActivity) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filter: Filter = .all
    @State private var expandedID: String?
    @State private var detailTab: ToolDetailTab = .result

    init(activities: [DSHToolActivity], audits: [DSHApprovalAudit], turnCount: Int,
         stepNumbers: [String: Int] = [:], retry: RetryAction? = nil,
         onViewFullTool: ((DSHToolActivity) -> Void)? = nil,
         onLocateTool: ((DSHToolActivity) -> Void)? = nil) {
        self.activities = activities
        self.audits = audits
        self.turnCount = turnCount
        self.stepNumbers = stepNumbers
        self._filter = State(initialValue: stepNumbers.isEmpty ? .all : .current)
        self.retry = retry
        self.onViewFullTool = onViewFullTool
        self.onLocateTool = onLocateTool
    }

    private var visibleSteps: [ChatTrajectoryProjection.Step] {
        guard filter != .approvals else { return [] }
        return ChatTrajectoryProjection.steps(activities, numbers: stepNumbers).filter { step in
            switch filter {
            case .current: return stepNumbers[step.activity.id] != nil
            case .all: return true
            case .failed: return step.activity.phase == "failed" && !step.activity.wasBlockedByTextOnlyRetry
            case .files: return !(step.activity.fileSummary ?? "").isEmpty
            case .approvals: return false
            }
        }
    }

    private var orderedAudits: [DSHApprovalAudit] {
        ChatTimelineOrdering.ordered(audits) {
            .init(id: $0.id, sequence: $0.sequence, timestamp: $0.timestamp)
        }
    }

    private var totalDurationText: String {
        let durations = activities.compactMap(\.durationMs).filter { $0 >= 0 }
        guard !durations.isEmpty else { return "—" }
        let totalMs = durations.reduce(0, +)
        return ToolIntentPresenter.formatCompactDuration(ms: totalMs)
    }

    private var successCount: Int {
        activities.filter { $0.phase == "completed" }.count
    }

    private var failedCount: Int {
        activities.filter { ($0.phase == "failed" || $0.phase == "error") && !$0.wasBlockedByTextOnlyRetry }.count
    }

    private var fileCount: Int {
        activities.filter { !($0.fileSummary ?? "").isEmpty }.count
    }

    private var effectiveTurnCount: Int {
        if turnCount > 0 { return turnCount }
        guard !activities.isEmpty else { return 0 }
        let distinctTurns = Set(activities.map(\.turnId).filter { !$0.isEmpty }).count
        return max(1, distinctTurns)
    }

    private func filterBadgeCount(for item: Filter) -> Int? {
        switch item {
        case .current: return stepNumbers.isEmpty ? nil : stepNumbers.count
        case .all: return activities.isEmpty ? nil : activities.count
        case .failed: return failedCount > 0 ? failedCount : nil
        case .files: return fileCount > 0 ? fileCount : nil
        case .approvals: return audits.isEmpty ? nil : audits.count
        }
    }

    var body: some View {
        let steps = visibleSteps
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    trajectoryTotals
                    Label("耗时 \(totalDurationText)", systemImage: "clock")
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 4) {
                    trajectoryTotals
                    Label("工具耗时合计 \(totalDurationText)", systemImage: "clock")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(DS.Color.surface.opacity(0.6))

            // Filter pills with live counts
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases.filter { $0 != .current || !stepNumbers.isEmpty || filter == .current }) { item in
                        let selected = filter == item
                        let count = filterBadgeCount(for: item)
                        Button {
                            filter = item
                        } label: {
                            HStack(spacing: 4) {
                                Text(item.rawValue)
                                if let count {
                                    Text("\(count)")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(selected ? DS.Color.onAccent.opacity(0.88) : (item == .failed ? DS.Color.statusDanger : .secondary))
                                }
                            }
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? DS.Color.onAccent : .primary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(selected ? DS.Color.accent : DS.Color.surface)
                            .clipShape(Capsule())
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
            }

            Divider()

            if filter == .approvals {
                if audits.isEmpty {
                    DSEmptyStateView(
                        icon: "checkmark.shield",
                        title: "暂无审批审计记录",
                        subtitle: "高风险或需要人工授权的工具调用将在此按时间留痕。"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(orderedAudits) { audit in
                                HStack(spacing: 10) {
                                    let approved = audit.outcome == "allowed-once" || audit.outcome == "allowed-session"
                                    let rejected = audit.outcome == "rejected"
                                    Image(systemName: approved ? "checkmark.shield.fill" : rejected ? "xmark.shield.fill" : "shield")
                                        .foregroundStyle(approved ? DS.Color.statusSuccess : rejected ? DS.Color.statusDanger : Color.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(audit.toolName)
                                            .font(.subheadline.weight(.semibold))
                                        Text(audit.outcomeLabel)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(audit.timestamp, style: .time)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(12)
                                .background(DS.Color.surface)
                                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                            }
                        }
                        .padding(14)
                    }
                }
            } else if steps.isEmpty {
                DSEmptyStateView(
                    icon: "point.topleft.down.curvedto.point.bottomright.up",
                    title: activities.isEmpty ? "暂无执行轨迹" : "当前筛选条件下无记录",
                    subtitle: activities.isEmpty
                        ? "已记录的工具调用会显示在这里。"
                        : "切换上方筛选条件以查看完整执行步骤。"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(steps) { step in
                            trajectoryRow(step: step.number, item: step.activity)
                        }
                    }
                    .padding(14)
                }
            }
            if let retry, filter != .approvals { retryFooter(retry) }
        }
        .background(DS.Color.canvas)
    }

    private func retryFooter(_ retry: RetryAction) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    retryLabel(retry)
                    Spacer(minLength: 0)
                    retryButton(retry)
                }
                VStack(alignment: .leading, spacing: 6) {
                    retryLabel(retry)
                    retryButton(retry)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func retryLabel(_ retry: RetryAction) -> some View {
        Label(retry.receiptUnconfirmed ? "文字重试回执未到" : "模型中断 · 文字重试不会调用工具", systemImage: "exclamationmark.circle")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(DS.Color.statusWarning)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func retryButton(_ retry: RetryAction) -> some View {
        Button(action: retry.onRetry) {
            Text(retry.isSubmitting ? "确认中…" : "文字重试")
                .frame(minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(DS.Color.accent)
        .disabled(retry.isSubmitting)
        .accessibilityHint("只重试模型文本生成，不调用工具")
    }

    private var trajectoryTotals: some View {
        let turns = effectiveTurnCount
        if turns > 0 {
            return Text("\(turns) 轮 · \(activities.count) 步 · \(successCount) 成功")
        }
        return Text("\(activities.count) 步 · \(successCount) 成功")
    }

    private func trajectoryRow(step: Int?, item: DSHToolActivity) -> some View {
        let isExpanded = expandedID == item.id
        let intent = ToolIntentPresenter.present(item)
        let badge = ToolIntentPresenter.localizedToolBadge(for: item.toolName)
        let isFailed = (item.phase == "error" || item.phase == "failed") && !item.wasBlockedByTextOnlyRetry
        let statusColor: Color = switch item.phase {
        case "completed": DS.Color.statusSuccess
        case "failed" where item.wasBlockedByTextOnlyRetry: DS.Color.statusWarning
        case "failed", "error": DS.Color.statusDanger
        case "started": DS.Color.accent
        default: .secondary
        }
        return HStack(alignment: .top, spacing: 8) {
            if let step {
                Text(step < 10 ? "0\(step)" : String(step))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 28, minHeight: 22)
                    .background(DS.Color.surface, in: Capsule())
                    .padding(.top, 11)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        expandedID = isExpanded ? nil : item.id
                        if !isExpanded { detailTab = item.result.isEmpty ? .input : .result }
                    }
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: toolGlyph(item.toolName))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(statusColor)
                            .frame(width: 20, height: 20)
                            .background(statusColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(intent.title)
                                .conversationFont(.toolTitle)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 6) {
                                Text(badge.label)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(DS.Color.canvas.opacity(0.9), in: Capsule())

                                if intent.addedLines > 0 || intent.removedLines > 0 {
                                    HStack(spacing: 3) {
                                        if intent.addedLines > 0 {
                                            Text("+\(intent.addedLines)")
                                                .foregroundStyle(DS.Color.statusSuccess)
                                        }
                                        if intent.removedLines > 0 {
                                            Text("-\(intent.removedLines)")
                                                .foregroundStyle(DS.Color.statusDanger)
                                        }
                                    }
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                }

                                if item.phase != "completed" {
                                    Text(phaseLabel(item))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(statusColor)
                                }

                                if let duration = item.formattedDuration {
                                    let isSlow = (item.durationMs ?? 0) >= 1000
                                    let durationColor: Color = isSlow ? DS.Color.statusWarning : DS.Color.inkTertiary
                                    Text(duration)
                                        .font(.caption2.weight(isSlow ? .semibold : .regular).monospacedDigit())
                                        .foregroundStyle(durationColor)
                                }

                                if item.phase == "completed" {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(DS.Color.statusSuccess)
                                        .accessibilityHidden(true)
                                }
                            }

                            if isFailed, let reason = intent.errorSnippet ?? intent.outcomeSummary, !reason.isEmpty {
                                Text(reason)
                                    .conversationFont(.diagnostic)
                                    .foregroundStyle(DS.Color.statusDanger)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(step.map { "第 \($0) 步，\(item.displayLabel)" } ?? item.displayLabel)
                .accessibilityValue([phaseLabel(item), item.formattedDuration].compactMap { $0 }.joined(separator: "，"))
                .accessibilityHint(isExpanded ? "收起工具详情" : "展开工具详情")

                if isExpanded {
                    Divider()
                    trajectoryDetail(item)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(
                        isFailed ? DS.Color.statusDanger.opacity(0.28) : DS.Color.hairline,
                        lineWidth: DS.Border.hairline
                    )
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func trajectoryDetail(_ item: DSHToolActivity) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let file = item.fileSummary, !file.isEmpty {
                Label(file, systemImage: "doc.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { detailTabButtons }
                VStack(alignment: .leading, spacing: 2) { detailTabButtons }
            }
            switch detailTab {
            case .input:
                toolPreview(item.arguments, missing: "未记录工具输入")
            case .result:
                toolPreview(item.result, missing: item.phase == "started" ? "正在等待结果" : "未记录工具结果")
            case .log:
                toolTimeDetails(item)
                Text("未记录独立日志。工具返回的输出在「结果」中。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { detailActions(item) }
                VStack(alignment: .leading, spacing: 0) { detailActions(item) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 7)
    }

    private var detailTabButtons: some View {
        ForEach(ToolDetailTab.allCases) { tab in
            let selected = detailTab == tab
            Button { detailTab = tab } label: {
                Text(tab.rawValue)
                    .font(.caption.weight(selected ? .semibold : .medium))
                    .foregroundStyle(selected ? DS.Color.accent : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(selected ? DS.Color.accent.opacity(0.11) : Color.clear, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private func toolPreview(_ text: String, missing: String) -> some View {
        // Display a bounded preview; use the existing paginated sheet for complete content.
        let preview = text.prefix(1_200)
        let didClipPreview = preview.endIndex != text.endIndex
        return Text(text.isEmpty ? missing : String(preview) + (didClipPreview ? "…" : ""))
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .lineLimit(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(DS.Color.canvas, in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
    }

    @ViewBuilder
    private func detailActions(_ item: DSHToolActivity) -> some View {
        if let onLocateTool {
            Button { onLocateTool(item) } label: {
                Label("定位到消息", systemImage: "location")
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.Color.accent)
            .font(.footnote.weight(.medium))
        }
        if let onViewFullTool {
            Button { onViewFullTool(item) } label: {
                Label("完整记录", systemImage: "doc.text")
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.Color.accent)
            .font(.footnote.weight(.medium))
        }
    }

    private func toolGlyph(_ name: String) -> String {
        switch name {
        case "read", "write", "edit", "workspace_read", "workspace_write", "workspace_edit": return "doc.text"
        case "python_exec", "python_job_start", "node_exec", "node_job_start", "js_eval", "run_code": return "chevron.left.forwardslash.chevron.right"
        case "terminal_exec", "terminal_session", "terminal_job_start": return "terminal"
        case "web_search", "web_search_backup", "web_fetch": return "globe"
        case let tool where tool.hasPrefix("browser_"): return "safari"
        default: return "wrench.and.screwdriver"
        }
    }

    private func stepStatus(item: DSHToolActivity, color: Color) -> some View {
        let glyph: String? = switch item.phase {
        case "completed": "checkmark.circle.fill"
        case "failed" where item.wasBlockedByTextOnlyRetry: "minus.circle"
        case "failed": "exclamationmark.circle.fill"
        case "cancelled": "minus.circle"
        default: nil
        }
        return HStack(spacing: 6) {
            HStack(spacing: 3) {
                if let glyph { Image(systemName: glyph).accessibilityHidden(true) }
                Text(phaseLabel(item))
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            if let duration = item.formattedDuration {
                Text(duration)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func phaseLabel(_ item: DSHToolActivity) -> String {
        if item.wasBlockedByTextOnlyRetry { return "未执行 · 文字重试" }
        switch item.phase {
        case "started": return "运行中"
        case "completed": return "已完成"
        case "failed": return "失败"
        case "cancelled": return "已取消"
        default: return "结果未确认"
        }
    }

    private func toolTimeDetails(_ item: DSHToolActivity) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let startedAt = item.startedAt {
                LabeledContent("开始时间") { Text(startedAt, style: .time) }
            }
            if let finishedAt = item.finishedAt {
                LabeledContent("结束时间") { Text(finishedAt, style: .time) }
            }
            if item.startedAt == nil && item.finishedAt == nil {
                LabeledContent("记录时间") { Text(item.timestamp, style: .time) }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

}

/// Compact bottom session configuration sheet inspired by IMG_1006:
/// Model + Safety Permission Mode + Agent Teamwork toggle + Web Search / Tools.
struct ChatSessionConfigSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var providerStore = ProviderProfileStore.shared
    let bot: BotProfile
    let selectedModel: String

    private var liveBot: BotProfile {
        host.bots.first(where: { $0.id == bot.id }) ?? bot
    }

    var body: some View {
        NavigationStack {
            List {
                Section("当前话题") {
                    LabeledContent("模型", value: selectedModel)
                    Text("点输入框旁的模型按钮，即可切换本话题使用的厂商和模型。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("智能体默认设置 · 所有话题") {
                    Text(host.isBotStreaming(liveBot.id)
                        ? "此 Bot 仍有话题正在运行，默认配置暂不可修改。"
                        : "这些选项修改此 Bot 的默认配置；已有话题的模型绑定保持独立。具体工具仍受运行时限制。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Picker("执行模式", selection: Binding(
                        get: { liveBot.agentPreset },
                        set: { host.setAgentPreset(sessionId: liveBot.id, presetId: $0) }
                    )) {
                        let presets = host.dshAgentPresets.filter { preset in
                            if preset.id == "redteam" {
                                return !liveBot.isPrivate && (preset.isAvailable || host.redteamStatus.installed || liveBot.agentPreset == "redteam")
                            }
                            return preset.isAvailable
                        }
                        ForEach(presets) { preset in Text(preset.name).tag(preset.id) }
                        if !presets.contains(where: { $0.id == liveBot.agentPreset }) {
                            Text(host.agentPresetName(liveBot.agentPreset)).tag(liveBot.agentPreset)
                        }
                    }
                    .disabled(host.isBotStreaming(liveBot.id))
                    Picker("推理等级", selection: Binding(
                        get: { liveBot.reasoningEffort },
                        set: { host.setReasoningEffort(sessionId: liveBot.id, effort: $0) }
                    )) {
                        Text("低（快速）").tag("low")
                        Text("中（均衡）").tag("medium")
                        Text("高（深度）").tag("high")
                    }
                    .disabled(host.isBotStreaming(liveBot.id))
                    Picker("执行安全级别", selection: Binding(
                        get: { liveBot.permissionMode },
                        set: { host.setPermissionMode(sessionId: liveBot.id, mode: $0) }
                    )) {
                        Text("只读保护").tag("readOnly")
                        Text("标准审批").tag("ask")
                        Text("自动审查").tag("autoReview")
                    }
                    .disabled(host.isBotStreaming(liveBot.id))
                    if let profileId = liveBot.providerProfileId,
                       let profile = providerStore.profiles.first(where: { $0.id == profileId }) {
                        LabeledContent("专属服务商", value: profile.name)
                    }
                }

                if !liveBot.isPrivate {
                    Section {
                        let redteamActive = liveBot.redteamToolsEnabled || liveBot.agentPreset == "redteam"
                        Toggle(isOn: Binding(
                            get: { redteamActive },
                            set: { enabled in
                                host.setBotRedteamPermissions(
                                    sessionId: liveBot.id,
                                    enabled: enabled,
                                    writeEnabled: enabled ? liveBot.redteamWriteEnabled : false,
                                    sensitiveEnabled: enabled ? liveBot.redteamSensitiveDataEnabled : false
                                )
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("启用红队演练模式")
                                Text(host.redteamStatus.installed
                                     ? (host.redteamStatus.redteamModeActive
                                        ? "已挂载 \(host.redteamStatus.toolCount) 项红队工具，开启后同步授权本 Bot"
                                        : "开启后将自动挂载红队工具宿主并授权本 Bot")
                                     : "未检测到 dsh-purge-safe 插件，请先在插件管理中安装")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(host.isBotStreaming(liveBot.id) || (!host.redteamStatus.installed && !redteamActive))

                        if redteamActive {
                            Toggle(isOn: Binding(
                                get: { liveBot.redteamWriteEnabled },
                                set: { enabled in
                                    host.setBotRedteamPermissions(
                                        sessionId: liveBot.id,
                                        enabled: true,
                                        writeEnabled: enabled,
                                        sensitiveEnabled: liveBot.redteamSensitiveDataEnabled
                                    )
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("允许写入演练数据")
                                    Text("允许保存资产评估、凭证、打点与链路记录")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .disabled(host.isBotStreaming(liveBot.id) || liveBot.permissionMode == "readOnly")

                            Toggle(isOn: Binding(
                                get: { liveBot.redteamSensitiveDataEnabled },
                                set: { enabled in
                                    host.setBotRedteamPermissions(
                                        sessionId: liveBot.id,
                                        enabled: true,
                                        writeEnabled: liveBot.redteamWriteEnabled,
                                        sensitiveEnabled: enabled
                                    )
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("允许访问敏感演练数据")
                                    Text("允许读取/记录高敏感凭证与会话凭据")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .disabled(host.isBotStreaming(liveBot.id) || liveBot.permissionMode == "readOnly")

                            if !host.redteamStatus.mountError.isEmpty
                                || (!host.redteamStatus.redteamModeActive && host.redteamStatus.installed) {
                                let detail = !host.redteamStatus.mountError.isEmpty
                                    ? host.redteamStatus.mountError
                                    : (!host.redteamStatus.compatibilityWarning.isEmpty
                                        ? host.redteamStatus.compatibilityWarning
                                        : "红队宿主尚未挂载，点击下方按钮立即挂载。")
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(DS.Color.statusWarning)
                                        .font(.caption)
                                    Text(detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Button {
                                    Task { await host.setRedteamMode(true) }
                                } label: {
                                    Label("重新挂载红队工具", systemImage: "arrow.clockwise")
                                        .font(.subheadline)
                                }
                                .disabled(host.isBotStreaming(liveBot.id))
                            }
                        }
                    } header: {
                        Text("红队模式 · 授权与护栏")
                    } footer: {
                        Text("仅在明确授权的演练范围内生效；标准审批模式下写入与敏感红队工具仍会弹窗确认，只读保护模式自动禁用。")
                    }
                }

                if !liveBot.isPrivate {
                Section("应用全局能力 · 所有智能体") {
                    Toggle(isOn: $host.subagentEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("启用智能体团队协作")
                            Text("允许主 Bot 派生子代理并行处理复杂任务")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $host.webSearchEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("联网搜索增强")
                            Text("允许在回答前检索最新网页信息")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $host.customTools) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("工作区与插件工具")
                            Text("允许读写工作区文件、内置浏览器及已挂载插件")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                } else {
                    Section("应用全局能力") {
                        Text("私密话题不在此修改共享工具配置。请返回应用设置管理全局能力。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if !liveBot.isPrivate {
                    Section("本 Bot 逐工具白名单") {
                        let toggleableTools: [(id: String, title: String)] = [
                            ("web_fetch", "联网抓取网页 (web_fetch)"),
                            ("browser_open", "App 内置浏览器 (browser_*)"),
                            ("terminal_exec", "沙盒虚拟终端 (terminal_exec)"),
                            ("git_workspace", "工作区 Git 追踪 (git_workspace)"),
                            ("python_exec", "离线 Python 沙盒 (python_exec)"),
                            ("js_eval", "QuickJS 沙盒 (js_eval)"),
                        ]
                        ForEach(toggleableTools, id: \.id) { tool in
                            let isAllowed = !liveBot.disabledTools.contains(tool.id)
                            Toggle(tool.title, isOn: Binding(
                                get: { isAllowed },
                                set: { enabled in
                                    var next = Set(liveBot.disabledTools)
                                    if enabled {
                                        next.remove(tool.id)
                                        if tool.id == "browser_open" {
                                            for name in ["browser_open", "browser_search", "browser_snapshot", "browser_click", "browser_type", "browser_select", "browser_press_key", "browser_scroll", "browser_screenshot", "browser_back", "browser_forward", "browser_reload", "browser_wait", "browser_eval", "browser_handoff"] {
                                                next.remove(name)
                                            }
                                        }
                                    } else {
                                        next.insert(tool.id)
                                        if tool.id == "browser_open" {
                                            for name in ["browser_open", "browser_search", "browser_snapshot", "browser_click", "browser_type", "browser_select", "browser_press_key", "browser_scroll", "browser_screenshot", "browser_back", "browser_forward", "browser_reload", "browser_wait", "browser_eval", "browser_handoff"] {
                                                next.insert(name)
                                            }
                                        }
                                    }
                                    host.setDisabledTools(botId: liveBot.id, disabledTools: Array(next))
                                }
                            ))
                        }
                    }

                    Section("模板与备份") {
                        Button {
                            exportBotJSON()
                        } label: {
                            Label("导出本 Bot 配置（JSON，不含密钥）", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .navigationTitle("模式与审批")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            if !liveBot.isPrivate {
                await host.refreshRedteamStatus()
            }
        }
    }

    private func exportBotJSON() {
        let payload = BotExportPayload(from: liveBot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload) else { return }
        let safe = liveBot.name.replacingOccurrences(of: "/", with: "_")
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(safe)-bot-config.json")
        guard (try? data.write(to: dest, options: .atomic)) != nil else { return }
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
}

struct SessionRulesEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: URL
    @State private var content: String = ""
    @State private var statusMessage: String = ""

    private static let presets: [(name: String, body: String)] = [
        ("中文严谨工程模式", "# AGENTS.md\n\n- 始终使用简体中文简洁回复。\n- 修改代码前先阅读上下文，保持改动最小且可验证。\n- 每次修改后运行语法校验与单元测试。\n"),
        ("极简直出模式", "# AGENTS.md\n\n- 直接给出结论、命令或代码，省略寒暄与铺垫。\n- 列表优先，重点加粗。\n"),
        ("深度研究分析模式", "# AGENTS.md\n\n- 回答前先拆解问题维度，对比多种方案的优缺点与风险。\n- 所有结论标注依据与来源。\n"),
        ("安全审计优先模式", "# AGENTS.md\n\n- 优先检查权限边界、注入风险、SSRF 与敏感数据泄露。\n- 严禁未经确认执行破坏性写操作。\n"),
    ]

    private var rulesURL: URL {
        workspace.appendingPathComponent("files/AGENTS.md")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.presets, id: \.name) { preset in
                            Button(preset.name) {
                                content = preset.body
                                statusMessage = "已载入预设「\(preset.name)」，点击右上角保存生效。"
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                Divider()
                TextEditor(text: $content)
                    .font(.system(.callout, design: .monospaced))
                    .padding(10)
                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(DS.Color.accent)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                }
            }
            .navigationTitle("规则集 (files/AGENTS.md)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        saveRules()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                content = (try? String(contentsOf: rulesURL, encoding: .utf8)) ?? ""
            }
        }
    }

    private func saveRules() {
        do {
            try FileManager.default.createDirectory(at: rulesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: rulesURL, atomically: true, encoding: .utf8)
            statusMessage = "已写入 files/AGENTS.md（\(content.utf8.count) 字节）"
            DSHaptics.notify(.success)
        } catch {
            statusMessage = "保存失败：\(error.localizedDescription)"
        }
    }
}

/// Real user Skills manager (`skills` command in IMG_1013) backed by `<workspace>/skills/`.
struct SessionSkillsSheet: View {
    struct SkillEntry: Identifiable {
        let id: String
        let name: String
        let url: URL
        let preview: String
        let isCustom: Bool
    }

    @Environment(\.dismiss) private var dismiss
    let workspace: URL
    let onUseSkill: (String, String) -> Void

    @State private var skills: [SkillEntry] = []
    @State private var showCreate = false
    @State private var newName = ""
    @State private var newBody = "# Skill 说明\n\n当用户调用本技能时，请按以下步骤执行：\n1. \n2. \n"
    @State private var statusMessage = ""

    var body: some View {
        NavigationStack {
            List {
                if !statusMessage.isEmpty {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(DS.Color.accent)
                    }
                }
                if skills.isEmpty {
                    Section {
                        DSEmptyStateView(
                            icon: "wand.and.stars",
                            title: "暂无本地 Skill",
                            subtitle: "点击右上角「新建」创建你的专属工作流 Skill，随时在任意会话中一键调用。"
                        )
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section("可用 Skill（\(skills.count)）") {
                        ForEach(skills) { skill in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(skill.name)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Button("在当前会话使用") {
                                        let body = (try? String(contentsOf: skill.url, encoding: .utf8)) ?? skill.preview
                                        dismiss()
                                        onUseSkill(skill.name, body)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.mini)
                                }
                                Text(skill.preview)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 2)
                            .swipeActions(edge: .trailing) {
                                if skill.isCustom {
                                    Button(role: .destructive) {
                                        let target = skill.url.lastPathComponent == "SKILL.md"
                                            ? skill.url.deletingLastPathComponent()
                                            : skill.url
                                        try? FileManager.default.removeItem(at: target)
                                        reloadSkills()
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("用户 Skills")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCreate = true
                    } label: {
                        Label("新建", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showCreate) {
                NavigationStack {
                    Form {
                        Section("Skill 名称") {
                            TextField("例如：code-review 或 daily-brief", text: $newName)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        Section("Skill 指令内容 (SKILL.md)") {
                            TextEditor(text: $newBody)
                                .font(.system(.callout, design: .monospaced))
                                .frame(minHeight: 180)
                        }
                    }
                    .navigationTitle("新建用户 Skill")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") { showCreate = false }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("创建") {
                                createSkill()
                            }
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
            .onAppear { reloadSkills() }
        }
    }

    private func reloadSkills() {
        var found: [SkillEntry] = []
        var seenNames = Set<String>()
        let dirs: [(URL, Bool)] = [
            (workspace.appendingPathComponent("files/skills", isDirectory: true), true),
            (workspace.appendingPathComponent("skills", isDirectory: true), true),
            (workspace.appendingPathComponent("redteam/skills", isDirectory: true), false),
        ]
        for (dir, isCustom) in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for item in items {
                let skillFile = item.hasDirectoryPath ? item.appendingPathComponent("SKILL.md") : item
                guard skillFile.pathExtension.lowercased() == "md",
                      let text = try? String(contentsOf: skillFile, encoding: .utf8) else { continue }
                let name = item.hasDirectoryPath ? item.lastPathComponent : item.deletingPathExtension().lastPathComponent
                guard seenNames.insert(name.lowercased()).inserted else { continue }
                let preview = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                found.append(SkillEntry(id: skillFile.path, name: name, url: skillFile, preview: String(preview.prefix(120)), isCustom: isCustom))
            }
        }
        skills = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func createSkill() {
        let cleaned = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: " ", with: "-")
        guard !cleaned.isEmpty else { return }
        let dir = workspace
            .appendingPathComponent("files", isDirectory: true)
            .appendingPathComponent("skills", isDirectory: true)
            .appendingPathComponent(cleaned, isDirectory: true)
        let file = dir.appendingPathComponent("SKILL.md")
        let trimmedBody = newBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let fullContent = trimmedBody.hasPrefix("---")
            ? newBody
            : "---\nname: \(cleaned)\ndescription: Custom iOS workspace skill\n---\n\n\(newBody)"
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try fullContent.write(to: file, atomically: true, encoding: .utf8)
            showCreate = false
            newName = ""
            statusMessage = "已创建 Skill：files/skills/\(cleaned)/SKILL.md"
            reloadSkills()
        } catch {
            statusMessage = "创建失败：\(error.localizedDescription)"
        }
    }
}

/// Renders clickable workspace file artifact cards extracted from assistant messages
/// (similar to the file preview cards in IMG_1005).
struct MessageWorkspaceFileCards: View {
    let text: String
    let workspace: URL
    @State private var previewFile: ResolvedFile?
    @State private var files: [ResolvedFile] = []
    private struct FileInput: Equatable, Sendable {
        let text: String
        let workspace: URL
    }

    private struct ResolvedFile: Identifiable, Sendable {
        let id: String
        let relativePath: String
        let fileName: String
        let url: URL
        let byteCount: Int64
    }

    private nonisolated static let fileRefRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:files/[A-Za-z0-9._/\-]+)"#
    )

    private nonisolated static func resolveFiles(text: String, workspace: URL) -> [ResolvedFile] {
        guard let regex = Self.fileRefRegex else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var out: [ResolvedFile] = []
        regex.enumerateMatches(in: text, range: range) { match, _, stop in
            guard let match else { return }
            guard let swiftRange = Range(match.range, in: text) else { return }
            let raw = String(text[swiftRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)]}>\"'`"))
            guard !raw.isEmpty, !raw.contains(".."), seen.insert(raw).inserted else { return }
            let url = workspace.appendingPathComponent(raw).standardizedFileURL
            let filesRoot = workspace.appendingPathComponent("files", isDirectory: true).standardizedFileURL.path
            guard url.path.hasPrefix(filesRoot) else { return }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                  !isDir.boolValue,
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber else { return }
            out.append(ResolvedFile(
                id: raw,
                relativePath: raw,
                fileName: url.lastPathComponent,
                url: url,
                byteCount: size.int64Value
            ))
            if out.count >= 4 { stop.pointee = true }
        }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
        if !files.isEmpty {
            VStack(spacing: 6) {
                ForEach(files) { file in
                    HStack(spacing: 10) {
                        Button {
                            previewFile = file
                        } label: {
                            HStack(spacing: 10) {
                                fileBadge(for: file.fileName)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.fileName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("\((file.fileName as NSString).pathExtension.uppercased()) · \(ByteCountFormatter.string(fromByteCount: file.byteCount, countStyle: .file))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "eye")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("预览文件 \(file.fileName)")

                        Button {
                            shareFile(file.url)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("分享文件 \(file.fileName)")
                    }
                    .padding(.leading, 8)
                    .padding(.vertical, 2)
                    .background(DS.Color.surface)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 0.75)
                    )
                }
            }
            .padding(.top, 4)
            .sheet(item: $previewFile) { file in
                CodeEditorPreviewSheet(
                    fileURL: file.url,
                    fileName: file.fileName,
                    onSaved: {}
                )
            }
        }
        }
        .task(id: FileInput(text: text, workspace: workspace)) {
            let input = FileInput(text: text, workspace: workspace)
            let resolved = await Task.detached(priority: .utility) {
                Self.resolveFiles(text: input.text, workspace: input.workspace)
            }.value
            guard !Task.isCancelled else { return }
            files = resolved
        }
    }

    private func fileBadge(for name: String) -> some View {
        let ext = (name as NSString).pathExtension.uppercased()
        let badgeText = ext.isEmpty ? "FILE" : String(ext.prefix(4))
        let color: Color = {
            switch ext {
            case "MD", "TXT": return .blue
            case "PY", "JS", "TS", "SWIFT", "JSON": return .indigo
            case "JPG", "JPEG", "PNG", "WEBP", "GIF": return .teal
            case "SVG", "HTML", "HTM": return .purple
            case "PDF": return .red
            case "ZIP", "IPA", "TGZ": return .orange
            default: return .secondary
            }
        }()
        return Text(badgeText)
            .dsFont(.microBadge)
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(color.gradient)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
    }

    private func shareFile(_ url: URL) {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let root = scenes.first(where: { $0.activationState == .foregroundActive })?.windows.first(where: \.isKeyWindow)?.rootViewController
            ?? scenes.first?.windows.first?.rootViewController
        var presenter = root
        while let next = presenter?.presentedViewController { presenter = next }
        guard let presenter else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = presenter.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
        presenter.present(sheet, animated: true)
        #endif
    }
}

/// Compact Web-parity footer action bar below assistant messages (`[Copy] [Regenerate] [More] ... [UsagePill] [Time]`).
struct MessageFooterActionBar: View {
    let text: String
    let timestamp: Date
    let canRegenerate: Bool
    let onRegenerate: () -> Void
    var onSelectCopy: (() -> Void)? = nil
    var onSaveMemory: (() -> Void)? = nil
    var onSaveFile: (() -> Void)? = nil
    var turnTelemetry: SessionLiveTelemetry? = nil
    var onOpenTelemetry: (() -> Void)? = nil
    @State private var copied = false
    @State private var copyFeedbackGeneration = UUID()

    var body: some View {
        compactActionRow
            .padding(.top, 2)
            .padding(.horizontal, 2)
            .task(id: copyFeedbackGeneration) {
                guard copied else { return }
                do { try await Task.sleep(nanoseconds: 1_500_000_000) }
                catch { return }
                withAnimation(.easeInOut(duration: 0.16)) { copied = false }
            }
    }

    private var compactActionRow: some View {
        HStack(spacing: 4) {
            copyButton
            if canRegenerate {
                regenerateButton
            }
            Menu {
                if let onSelectCopy {
                    Button(action: onSelectCopy) { Label("自由选字复制", systemImage: "text.cursor") }
                }
                if let onSaveMemory {
                    Button(action: onSaveMemory) { Label("存为记忆", systemImage: "brain") }
                }
                if let onSaveFile {
                    Button(action: onSaveFile) { Label("存为工作区文件", systemImage: "doc.badge.plus") }
                }
                Button { shareText(text) } label: { Label("分享回复", systemImage: "square.and.arrow.up") }
                if canRegenerate {
                    Button(action: onRegenerate) { Label("重新生成", systemImage: "arrow.clockwise") }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DS.Color.inkTertiary)
                    .frame(minWidth: 28, minHeight: 26)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多回复操作")
            .accessibilityHint(moreActionHint)

            Spacer(minLength: 4)

            if let usageText = turnUsageLabel {
                Button {
                    DSHaptics.impact(.soft)
                    onOpenTelemetry?()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 8.5, weight: .medium))
                            .accessibilityHidden(true)
                        Text(usageText)
                            .font(DS.Font.metaMono)
                            .lineLimit(1)
                    }
                    .foregroundStyle(DS.Color.inkTertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DS.Color.surface.opacity(0.6), in: Capsule())
                    .overlay(Capsule().strokeBorder(DS.Color.hairline.opacity(0.8), lineWidth: DS.Border.hairline))
                    .frame(minHeight: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(onOpenTelemetry == nil)
                .accessibilityLabel("查看会话累计用量详情")
                .accessibilityValue(usageText)
            }

            timestampLabel
        }
    }

    private var turnUsageLabel: String? {
        guard let metrics = turnTelemetry, metrics.totalTokens > 0 else { return nil }
        let total = Self.compactTokens(metrics.totalTokens)
        if let tps = metrics.tokensPerSecond {
            return String(format: "累计 %@ · %.1f/s", total, tps)
        }
        return "累计 \(total)"
    }

    private static func compactTokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000) }
        return "\(count)"
    }

    private static func compactMessageTimestamp(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return "昨天 " + date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits)) + " " + date.formatted(date: .omitted, time: .shortened)
    }

    private var copyButton: some View {
        Button {
            #if canImport(UIKit)
            UIPasteboard.general.string = text
            #endif
            DSHaptics.impact(.light)
            withAnimation(.easeInOut(duration: 0.16)) { copied = true }
            copyFeedbackGeneration = UUID()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                if copied {
                    Text("已复制")
                        .font(DSTypographySettings.shared.metaCaptionFont.weight(.medium))
                }
            }
            .foregroundStyle(copied ? DS.Color.statusSuccess : DS.Color.inkTertiary)
            .padding(.horizontal, copied ? 6 : 4)
            .frame(minWidth: 28, minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "已复制回复" : "复制回复")
    }

    private var regenerateButton: some View {
        Button(action: onRegenerate) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DS.Color.inkTertiary)
                .frame(minWidth: 28, minHeight: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("重新生成")
    }

    private var timestampLabel: some View {
        let formatted = Self.compactMessageTimestamp(timestamp)
        return Text(formatted)
            .font(DSTypographySettings.shared.metaCaptionFont.monospacedDigit())
            .foregroundStyle(.tertiary)
            .accessibilityLabel("回复时间：\(formatted)")
    }

    private var moreActionHint: String {
        var actions: [String] = []
        if onSelectCopy != nil { actions.append("选字复制") }
        actions.append("分享")
        if canRegenerate { actions.append("重新生成") }
        return "显示\(actions.joined(separator: "、"))操作"
    }

    private func shareText(_ content: String) {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let root = scenes.first(where: { $0.activationState == .foregroundActive })?.windows.first(where: \.isKeyWindow)?.rootViewController
            ?? scenes.first?.windows.first?.rootViewController
        var presenter = root
        while let next = presenter?.presentedViewController { presenter = next }
        guard let presenter else { return }
        let sheet = UIActivityViewController(activityItems: [content], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = presenter.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
        presenter.present(sheet, animated: true)
        #endif
    }
}

/// Web-parity minimal right-aligned footer below user bubbles (`[Time] [Copy] [Rewrite]`).
struct UserMessageFooterBar: View {
    let text: String
    let timestamp: Date
    let canRewrite: Bool
    let onRewrite: () -> Void
    @State private var copied = false
    @State private var copyFeedbackGeneration = UUID()

    private static func compactTimestamp(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return "昨天 " + date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits)) + " " + date.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        let formatted = Self.compactTimestamp(timestamp)
        HStack(spacing: 4) {
            Text(formatted)
                .font(DS.Font.metaMono)
                .foregroundStyle(DS.Color.inkTertiary)
                .accessibilityLabel("发送时间：\(formatted)")

            Button {
                #if canImport(UIKit)
                UIPasteboard.general.string = text
                #endif
                DSHaptics.impact(.light)
                withAnimation(.easeInOut(duration: 0.16)) { copied = true }
                copyFeedbackGeneration = UUID()
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .medium))
                    if copied {
                        Text("已复制")
                            .font(DS.Font.metaMono)
                    }
                }
                .foregroundStyle(copied ? DS.Color.statusSuccess : DS.Color.inkTertiary)
                .padding(.horizontal, copied ? 4 : 2)
                .frame(minWidth: 24, minHeight: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copied ? "已复制消息" : "复制消息")

            if canRewrite {
                Button(action: onRewrite) {
                    Image(systemName: "pencil")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(DS.Color.inkTertiary)
                        .frame(minWidth: 24, minHeight: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("从这里重写")
            }
        }
        .padding(.horizontal, 2)
        .padding(.top, 1)
        .task(id: copyFeedbackGeneration) {
            guard copied else { return }
            do { try await Task.sleep(nanoseconds: 1_500_000_000) }
            catch { return }
            withAnimation(.easeInOut(duration: 0.16)) { copied = false }
        }
    }
}

/// Native `UITextView`-backed sheet allowing free partial drag-selection and copying of any
/// exact word, line, command, or paragraph from a chat message (plus optional reasoning tab).
public struct SelectableMessageTextSheet: View {
    let content: String
    let reasoning: String
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: Int = 0
    @State private var selectedExcerpt: String = ""
    @State private var copiedBanner: String?

    public init(content: String, reasoning: String = "") {
        self.content = content
        self.reasoning = reasoning
    }

    private var activeText: String {
        selectedTab == 1 && !reasoning.isEmpty ? reasoning : content
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !reasoning.isEmpty {
                    Picker("内容区", selection: $selectedTab) {
                        Text("回复正文（\(content.count) 字）").tag(0)
                        Text("深度思考（\(reasoning.count) 字）").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                HStack(spacing: 6) {
                    Image(systemName: "text.cursor")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(DS.Color.accent)
                    Text(
                        selectedExcerpt.isEmpty
                            ? "长按或双击任意文字，拖动蓝色选区句柄即可自由选择复制"
                            : "已选中 \(selectedExcerpt.count) 字"
                    )
                    .font(.caption)
                    .foregroundStyle(selectedExcerpt.isEmpty ? Color.secondary : DS.Color.accent)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(DS.Color.surface.opacity(0.65))
                .overlay(alignment: .bottom) { Divider() }

                #if canImport(UIKit)
                SelectableNativeTextView(text: activeText, selectedText: $selectedExcerpt)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                #else
                ScrollView {
                    Text(activeText)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                #endif

                if let copiedBanner {
                    Text(copiedBanner)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(DS.Color.statusSuccess)
                        .padding(.vertical, 6)
                }

                HStack(spacing: 10) {
                    Button {
                        #if canImport(UIKit)
                        UIPasteboard.general.string = activeText
                        #endif
                        DSHaptics.notify(.success)
                        copiedBanner = "已复制全文（\(activeText.count) 字）"
                    } label: {
                        Label("复制全文", systemImage: "doc.on.doc")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(DS.Color.surface)
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        let target = selectedExcerpt.isEmpty ? activeText : selectedExcerpt
                        #if canImport(UIKit)
                        UIPasteboard.general.string = target
                        #endif
                        DSHaptics.notify(.success)
                        copiedBanner = selectedExcerpt.isEmpty
                            ? "已复制全文（\(target.count) 字）"
                            : "已复制所选内容（\(target.count) 字）"
                    } label: {
                        Label(
                            selectedExcerpt.isEmpty ? "复制所选" : "复制所选（\(selectedExcerpt.count) 字）",
                            systemImage: "checkmark.circle.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DS.Color.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(selectedExcerpt.isEmpty ? DS.Color.accent.opacity(0.45) : DS.Color.accent)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedExcerpt.isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(DS.Color.canvas)
                .overlay(alignment: .top) { Divider() }
            }
            .navigationTitle("自由选字复制")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

#if canImport(UIKit)
private struct SelectableNativeTextView: UIViewRepresentable {
    let text: String
    @Binding var selectedText: String

    func makeCoordinator() -> Coordinator {
        Coordinator(selectedText: $selectedText)
    }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.alwaysBounceVertical = true
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 14, left: 12, bottom: 24, right: 12)
        tv.delegate = context.coordinator
        applyStyledText(to: tv)
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            applyStyledText(to: uiView)
            uiView.selectedRange = NSRange(location: 0, length: 0)
            DispatchQueue.main.async { selectedText = "" }
        }
    }

    private func applyStyledText(to tv: UITextView) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        tv.attributedText = NSAttributedString(
            string: text,
            attributes: [
                .font: UIFont.preferredFont(forTextStyle: .body),
                .foregroundColor: UIColor.label,
                .paragraphStyle: style,
            ]
        )
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var selectedText: String
        init(selectedText: Binding<String>) { _selectedText = selectedText }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            guard range.length > 0,
                  let swiftRange = Range(range, in: textView.text ?? "") else {
                if !selectedText.isEmpty {
                    DispatchQueue.main.async { self.selectedText = "" }
                }
                return
            }
            let picked = String((textView.text ?? "")[swiftRange])
            if picked != selectedText {
                DispatchQueue.main.async { self.selectedText = picked }
            }
        }
    }
}
#endif

/// Live `@` mention autocomplete palette for referencing workspace `files/` or other non-private chats.
struct ChatAtMentionPalette: View {
    let query: String
    let workspace: URL
    let bots: [BotProfile]
    let currentBotId: String
    let onSelectFile: (String) -> Void
    let onSelectBot: (BotProfile) -> Void

    @State private var indexedFiles: [String] = []

    private var matchingFiles: [String] {
        let needle = query.lowercased()
        if needle.isEmpty {
            return Array(indexedFiles.prefix(8))
        }
        return Array(indexedFiles.filter { $0.lowercased().contains(needle) }.prefix(8))
    }

    private var matchingBots: [BotProfile] {
        let needle = query.lowercased()
        return bots.filter { bot in
            !bot.isPrivate && bot.id != currentBotId && (needle.isEmpty || bot.name.lowercased().contains(needle))
        }.prefix(6).map { $0 }
    }

    var body: some View {
        let files = matchingFiles
        let chats = matchingBots
        Group {
            if !files.isEmpty || !chats.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if !files.isEmpty {
                            Text("工作区文件")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 4)
                            ForEach(files, id: \.self) { rel in
                                Button {
                                    onSelectFile(rel)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "doc.text")
                                            .font(.caption)
                                            .foregroundStyle(DS.Color.accent)
                                        Text(rel)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if !chats.isEmpty {
                            Text("引用对话 / 提及 Bot")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 4)
                            ForEach(chats) { candidate in
                                Button {
                                    onSelectBot(candidate)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "quote.bubble")
                                            .font(.caption)
                                            .foregroundStyle(.indigo)
                                        Text(candidate.name)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        Text(candidate.isGroup ? "群聊" : "会话")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 200)
                .background(DS.Color.surface)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 0.75)
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .task(id: workspace) {
            let root = workspace.appendingPathComponent("files", isDirectory: true)
            let loaded: [String] = await Task.detached(priority: .utility) {
                guard let enumerator = FileManager.default.enumerator(
                    at: root,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else { return [] }
                var collected: [String] = []
                let prefix = root.path + "/"
                while let url = enumerator.nextObject() as? URL {
                    guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                    let rel = url.path.replacingOccurrences(of: prefix, with: "")
                    collected.append("files/\(rel)")
                    if collected.count >= 256 { break }
                }
                return collected.sorted()
            }.value
            indexedFiles = loaded
        }
    }
}

/// Multi-thread switcher & organizer sheet for a Bot (P1-1: 一 Bot 多会话 + 置顶/归档/重命名/删除).
struct BotThreadsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let bot: BotProfile
    @ObservedObject var threadStore: BotThreadStore
    let hasUnsentInput: Bool
    let onSelectThread: (BotThread) -> Void
    let onDeleteSession: (String) async -> Bool
    var embedded = false

    @State private var newTitle = ""
    @State private var showingCreate = false
    @State private var showArchived = false
    @State private var search = ""
    @State private var pendingSwitch: BotThread?
    @State private var renamingThread: BotThread?
    @State private var renameText = ""
    @State private var pendingDeletion: BotThread?
    @State private var deletingID: String?
    @State private var deletionNotice: String?

    var body: some View {
        NavigationStack {
            List {
                if let deletionNotice {
                    Section {
                        Label(deletionNotice, systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                topicSections
                Section {
                    Toggle("显示已归档话题", isOn: $showArchived)
                        .tint(DS.Color.accent)
                }
            }
            .listStyle(.insetGrouped)
            .disabled(deletingID != nil)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索话题")
            .navigationTitle("\(bot.name) 的话题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("关闭话题列表").disabled(deletingID != nil)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newTitle = ""
                        showingCreate = true
                    } label: {
                        Text("新话题")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(DS.Color.onAccent)
                            .background(DS.Color.accent, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(deletingID != nil)
                }
            }
            .interactiveDismissDisabled(deletingID != nil)
            .confirmationDialog(pendingDeletion != nil ? "删除此话题及其记录？" : "离开当前话题？",
                                isPresented: Binding(
                get: { pendingDeletion != nil || pendingSwitch != nil },
                set: {
                    if !$0 {
                        pendingDeletion = nil
                        pendingSwitch = nil
                    }
                }
            ), titleVisibility: .visible) {
                if let target = pendingDeletion {
                    Button(target.isDefault ? "清空记录" : "删除话题", role: .destructive) { deleteConfirmedThread(target) }
                } else if let target = pendingSwitch {
                    Button("放弃输入并切换", role: .destructive) { openThread(target) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                if let target = pendingDeletion {
                    Text(target.isDefault
                         ? "「\(target.title)」的聊天记录会被清空，智能体与其他话题不受影响。"
                         : "「\(target.title)」的记录会被删除，其他话题不受影响。")
                } else {
                    Text("未发送的文字、附件和引用不会保存。")
                }
            }
            .alert("新建独立话题", isPresented: $showingCreate) {
                TextField("名称（可留空）", text: $newTitle)
                Button("取消", role: .cancel) {}
                if hasUnsentInput {
                    Button("放弃输入并新建", role: .destructive) { createAndOpen() }
                } else {
                    Button("新建") { createAndOpen() }
                }
            } message: {
                Text(hasUnsentInput
                     ? "未发送的文字、附件和引用不会保存。"
                     : "当前话题的记录会保留，留空则自动命名。")
            }
            .alert("重命名话题", isPresented: Binding(
                get: { renamingThread != nil },
                set: { if !$0 { renamingThread = nil } }
            )) {
                TextField("输入新名称", text: $renameText)
                Button("取消", role: .cancel) { renamingThread = nil }
                Button("保存") {
                    if let target = renamingThread {
                        threadStore.renameThread(botId: bot.id, threadId: target.id, title: renameText)
                    }
                    renamingThread = nil
                }
                .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    @ViewBuilder
    private var topicSections: some View {
        let activeID = threadStore.activeThread(for: bot.id).id
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = threadStore.threads(for: bot.id, includeArchived: showArchived)
            .filter { query.isEmpty || $0.title.localizedStandardContains(query) }

        if matches.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label("没有匹配的话题", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                    Text(showArchived ? "试试其他名称，或清除搜索。" : "试试其他名称，也可以打开「显示已归档话题」。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if !query.isEmpty {
                        Button("清除搜索") { search = "" }
                            .font(.footnote.weight(.semibold))
                    }
                }
                .padding(.vertical, 8)
            }
        } else {
            topicSection("置顶", threads: matches.filter { $0.isPinned && !$0.isArchived }, activeID: activeID)
            topicSection("最近", threads: matches.filter { !$0.isPinned && !$0.isArchived }, activeID: activeID)
            topicSection("已归档", threads: matches.filter(\.isArchived), activeID: activeID)
        }
    }

    @ViewBuilder
    private func topicSection(_ title: String, threads: [BotThread], activeID: String) -> some View {
        if !threads.isEmpty {
            Section(title) {
                ForEach(threads) { thread in
                    topicRow(thread, isCurrent: thread.id == activeID)
                }
            }
            .textCase(nil)
        }
    }

    private func topicRow(_ thread: BotThread, isCurrent: Bool) -> some View {
        HStack(spacing: 4) {
            Button {
                if !isCurrent && hasUnsentInput { pendingSwitch = thread }
                else { openThread(thread) }
            } label: {
                HStack(alignment: .center, spacing: 11) {
                    Image(systemName: thread.isPinned ? "pin.fill" : (thread.isDefault ? "bubble.left.and.bubble.right.fill" : "bubble.left"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isCurrent ? DS.Color.accent : Color.secondary)
                        .frame(width: 28, height: 28)
                        .background(isCurrent ? DS.Color.accentSoft : DS.Color.surfaceGrouped,
                                    in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(thread.title)
                            .font(.body.weight(isCurrent ? .semibold : .medium))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if isCurrent {
                            Text("当前话题")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DS.Color.accent)
                        } else if !thread.isDefault {
                            Text("创建于 \(thread.createdAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 50)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            Menu {
                topicActions(thread)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("「\(thread.title)」更多操作")
        }
        .listRowBackground(isCurrent ? DS.Color.accentSoft : DS.Color.surface)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                threadStore.togglePin(botId: bot.id, threadId: thread.id)
            } label: {
                Label(thread.isPinned ? "取消置顶" : "置顶", systemImage: thread.isPinned ? "pin.slash" : "pin")
            }
            .tint(DS.Color.accent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !thread.isDefault {
                Button(role: .destructive) { pendingDeletion = thread } label: {
                    Label("删除…", systemImage: "trash")
                }
                Button { archiveThread(thread) } label: {
                    Label(thread.isArchived ? "取消归档" : "归档", systemImage: "archivebox")
                }
                .tint(.indigo)
            } else {
                Button(role: .destructive) { pendingDeletion = thread } label: {
                    Label("清空记录…", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func topicActions(_ thread: BotThread) -> some View {
        Button {
            threadStore.togglePin(botId: bot.id, threadId: thread.id)
        } label: {
            Label(thread.isPinned ? "取消置顶" : "置顶", systemImage: thread.isPinned ? "pin.slash" : "pin")
        }
        Button {
            renameText = thread.title
            renamingThread = thread
        } label: {
            Label("重命名", systemImage: "pencil")
        }
        if !thread.isDefault {
            Button { archiveThread(thread) } label: {
                Label(thread.isArchived ? "取消归档" : "归档", systemImage: "archivebox")
            }
            Button(role: .destructive) { pendingDeletion = thread } label: {
                Label("删除话题…", systemImage: "trash")
            }
        } else {
            Button(role: .destructive) { pendingDeletion = thread } label: {
                Label("清空主会话记录…", systemImage: "trash")
            }
        }
    }

    private func openThread(_ thread: BotThread) {
        threadStore.selectThread(thread)
        onSelectThread(thread)
        if !embedded { dismiss() }
    }

    private func createAndOpen() {
        let created = threadStore.createThread(for: bot.id, title: newTitle)
        newTitle = ""
        openThread(created)
    }

    private func archiveThread(_ thread: BotThread) {
        let wasCurrent = threadStore.activeThread(for: bot.id).id == thread.id
        if wasCurrent && !thread.isArchived && hasUnsentInput {
            deletionNotice = "先处理未发送内容，再归档当前话题。"
            return
        }
        threadStore.toggleArchive(botId: bot.id, threadId: thread.id)
        if wasCurrent && !thread.isArchived {
            onSelectThread(threadStore.activeThread(for: bot.id))
        }
    }

    private func deleteConfirmedThread(_ target: BotThread) {
        pendingDeletion = nil
        guard deletingID == nil,
              threadStore.threads(for: bot.id, includeArchived: true).contains(where: {
                  $0.id == target.id && $0.sessionId == target.sessionId
              }) else { return }
        if hasUnsentInput && threadStore.activeThread(for: bot.id).id == target.id {
            deletionNotice = "先处理未发送内容，再删除当前话题。"
            return
        }
        deletingID = target.id
        deletionNotice = target.isDefault ? "正在清空「\(target.title)」记录…" : "正在删除「\(target.title)」…"
        Task { @MainActor in
            defer { deletingID = nil }
            guard await onDeleteSession(target.sessionId) else {
                deletionNotice = "未确认清空记录，话题仍保留。请刷新核对后再试。"
                return
            }
            if !target.isDefault {
                let wasCurrent = threadStore.activeThread(for: bot.id).id == target.id
                _ = threadStore.deleteThread(botId: bot.id, threadId: target.id)
                if wasCurrent { onSelectThread(threadStore.activeThread(for: bot.id)) }
                deletionNotice = "已删除话题。"
            } else {
                deletionNotice = "已清空主会话记录。"
            }
        }
    }
}


