import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 1. DSH Structured User Question Card (`ask_user_question`)

public struct DSHUserQuestionCard: View {
    let request: PendingDSHQuestion
    let onSubmit: ([[String: Any]]) -> Void
    @State private var selected: [String: Set<String>] = [:]
    @State private var customText: [String: String] = [:]

    public init(request: PendingDSHQuestion, onSubmit: @escaping ([[String: Any]]) -> Void) {
        self.request = request
        self.onSubmit = onSubmit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("DSH 需要你的回答", systemImage: "questionmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Color.accent)
                Spacer()
                DSStatusBadge("\(request.questions.count) 项提问", color: DS.Color.accent)
            }

            ForEach(request.questions) { item in
                VStack(alignment: .leading, spacing: 8) {
                    if !item.header.isEmpty {
                        Text(item.header.uppercased())
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    Text(item.question)
                        .font(.subheadline.weight(.semibold))
                    if !item.detail.isEmpty {
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    ForEach(item.options) { option in
                        let isSelected = selected[item.id, default: []].contains(option.label)
                        Button {
                            var values = selected[item.id, default: []]
                            if item.multiSelect {
                                if isSelected { values.remove(option.label) } else { values.insert(option.label) }
                            } else {
                                values = [option.label]
                            }
                            selected[item.id] = values
                            DSHaptics.impact(.light)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: isSelected
                                      ? (item.multiSelect ? "checkmark.square.fill" : "largecircle.fill.circle")
                                      : (item.multiSelect ? "square" : "circle"))
                                    .foregroundStyle(isSelected ? DS.Color.accent : Color.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.label).font(.callout.weight(.medium))
                                    if !option.description.isEmpty {
                                        Text(option.description).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(8)
                            .background(isSelected ? DS.Color.accent.opacity(0.10) : DS.Color.surfaceElevated.opacity(0.75))
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                    .strokeBorder(isSelected ? DS.Color.accent.opacity(0.35) : DS.Color.hairline, lineWidth: DS.Border.hairline)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.98))
                    }
                    TextField("补充说明（可选）", text: Binding(
                        get: { customText[item.id, default: ""] },
                        set: { customText[item.id] = $0 }
                    ), axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                }
                .padding(10)
                .background(DS.Color.canvas.opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            }

            Button {
                let answers: [[String: Any]] = request.questions.map { item in
                    var answer: [String: Any] = [
                        "id": item.id,
                        "selected": item.options.filter { selected[item.id, default: []].contains($0.label) }.map(\.label),
                    ]
                    let custom = customText[item.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !custom.isEmpty { answer["custom"] = custom }
                    return answer
                }
                DSHaptics.impact(.medium)
                onSubmit(answers)
            } label: {
                Label("提交回答", systemImage: "paperplane.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(DS.Color.accent.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .stroke(DS.Color.accent.opacity(0.24), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .dsElevation(.card)
    }
}


// MARK: - 3. Inline Approval Audit History Card

public struct DSHApprovalAuditCard: View {
    let audit: DSHApprovalAudit

    public init(audit: DSHApprovalAudit) {
        self.audit = audit
    }

    private var tint: Color {
        switch audit.outcome {
        case "allowed-once": return DS.Color.accent
        case "rejected", "unavailable": return DS.Color.statusDanger
        case "cancelled": return DS.Color.statusWarning
        default: return .secondary
        }
    }

    private var icon: String {
        switch audit.outcome {
        case "allowed-once": return "checkmark.shield.fill"
        case "rejected", "unavailable": return "xmark.shield.fill"
        case "cancelled": return "nosign"
        default: return "questionmark.shield"
        }
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("审批 · \(audit.toolName)")
                    .font(.caption.weight(.semibold))
                Text(audit.outcomeLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(tint)
            }
            Spacer(minLength: 0)
            Text(audit.timestamp.formatted(date: .omitted, time: .shortened))
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(tint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 4. Live Pending Approval Card

public struct DSHPendingApprovalCard: View {
    let approval: PendingApproval
    let onRespond: (Bool) -> Void
    let onApproveAndTrustSandbox: (() -> Void)?
    let onApproveSessionLease: (() -> Void)?

    public init(
        approval: PendingApproval,
        onRespond: @escaping (Bool) -> Void,
        onApproveAndTrustSandbox: (() -> Void)? = nil,
        onApproveSessionLease: (() -> Void)? = nil
    ) {
        self.approval = approval
        self.onRespond = onRespond
        self.onApproveAndTrustSandbox = onApproveAndTrustSandbox
        self.onApproveSessionLease = onApproveSessionLease
    }

    private var riskTier: ToolRiskTier {
        let lower = approval.tool.lowercased()
        let sum = approval.summary.lowercased()
        if lower.hasPrefix("redteam_") || lower.contains("install") || lower.contains("provision")
            || lower == "terminal_exec" || lower == "curl" || sum.contains("[l2]") || sum.contains("..") {
            return .l2HighRiskSupplyChain
        }
        if lower == "read" || lower == "glob" || lower == "grep" || lower == "tool_search" || sum.contains("[l0]") {
            return .l0ReadOnly
        }
        return .l1ScopedMutation
    }

    private var canUpgradeToSandboxAuto: Bool {
        approval.tool.lowercased() != "terminal_exec"
    }

    private var riskBadge: (label: String, color: Color) {
        let lower = approval.tool.lowercased()
        if lower.hasPrefix("redteam_") {
            return ("红队演练", DS.Color.statusDanger)
        }
        if lower == "python_exec" || lower == "run_code" || lower == "python_job_start" || lower == "terminal_exec" {
            return ("代码/命令执行", DS.Color.statusWarning)
        }
        if lower == "web_search" || lower == "web_fetch" || lower.hasPrefix("remote_mcp") {
            return ("联网/外部调用", DS.Color.accent)
        }
        if lower.contains("write") || lower.contains("edit") || lower.contains("patch") || lower.contains("delete") {
            return ("工作区写入", DS.Color.statusWarning)
        }
        return (approval.isDSH ? "DSH 插件/工具" : "iOS 沙盒", DS.Color.statusWarning)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "hand.raised.fill")
                    .foregroundColor(riskBadge.color)
                let tierBadge = DS.Style.riskBadge(for: riskTier)
                Text("\(tierBadge.prefix) 需要审批：\(approval.tool)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer()
                DSStatusBadge("\(tierBadge.prefix) \(riskBadge.label)", color: tierBadge.color, icon: tierBadge.icon)
            }
            LabeledContent("请求时档位", value: approval.modeLabel)
                .font(.caption)
            Text(approval.confirmationReason)
                .font(.caption)
                .foregroundStyle(.secondary)
            if ["terminal_exec", "node_exec", "node_job_start"].contains(approval.tool.lowercased()) {
                Text(approval.tool.lowercased() == "terminal_exec"
                     ? "当前这项命令仍需批准。自动审查会自动放行多数非高危操作；请完整检查下方命令。"
                     : "请完整检查下方程序后决定是否运行。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView(.vertical) {
                    Text(approval.summary)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 280)
                .padding(8)
                .background(DS.Color.canvas.opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
            } else if approval.tool == "run_code" || approval.tool == "python_job_start" {
                Text(approval.tool == "run_code"
                     ? "本次运行将在本机隔离 Python Worker 中执行；嵌套文件修改、联网等工具仍会按各自规则审批。"
                     : "本次运行将在本机隔离 Python Worker 中执行，作为后台任务最多运行 120 秒，不会访问应用文件、网络、进程、MCP 或 DSH 工具。App 切到后台后是否继续运行由 iOS 决定。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                DisclosureGroup(approval.tool == "run_code" ? "查看完整 Python 程序" : "查看完整后台任务程序") {
                    ScrollView(.vertical) {
                        Text(approval.summary)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 320)
                }
                .font(.caption)
            } else {
                Text(approval.summary)
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Color.canvas.opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
            }
            Text("工具结果会返回当前模型服务。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    denyButton
                    Spacer(minLength: 8)
                    approveButton
                }
                VStack(alignment: .leading, spacing: 10) {
                    approveButton
                    denyButton
                }
            }
            if !approval.requiresExplicitApproval, (riskTier == .l1ScopedMutation && onApproveSessionLease != nil)
                || (riskTier != .l2HighRiskSupplyChain && canUpgradeToSandboxAuto && onApproveAndTrustSandbox != nil) {
                DisclosureGroup("其他审批选项") {
                    if riskTier == .l1ScopedMutation, let onApproveSessionLease {
                        DSActionButton("本会话信任该工具（30 分钟 · 限当前工作区）", icon: "lock.shield.fill", variant: .glass) {
                            onApproveSessionLease()
                        }
                    } else if let onApproveAndTrustSandbox {
                        DSActionButton("批准并将本 Bot 切至「自动审查」", icon: "bolt.shield.fill", variant: .glass) {
                            onApproveAndTrustSandbox()
                        }
                    }
                }
                .font(.subheadline)
            }
        }
        .padding(14)
        .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .stroke(
                    (riskTier == .l2HighRiskSupplyChain ? DS.Color.statusDanger : DS.Color.accent).opacity(0.45),
                    lineWidth: riskTier == .l2HighRiskSupplyChain ? 1.5 : 1
                )
        )
        .dsElevation(.card)
    }

    private var denyButton: some View {
        DSActionButton("拒绝", icon: "xmark.circle", variant: .glass) { onRespond(false) }
    }

    private var approveButton: some View {
        DSActionButton(
            riskTier == .l2HighRiskSupplyChain ? "确认批准 [L2]" : "仅本次允许",
            icon: riskTier == .l2HighRiskSupplyChain ? "exclamationmark.shield.fill" : "checkmark.circle.fill",
            variant: riskTier == .l2HighRiskSupplyChain ? .dangerL2 : .prominent
        ) { onRespond(true) }
    }
}


/// Isolated stall notice row: never invalidates parent streaming transcript.

struct BottomApprovalDockView: View {
    let approvals: [PendingApproval]
    let questions: [PendingDSHQuestion]
    let onRespondApproval: (PendingApproval, Bool) -> Void
    let onApproveAndTrustSandbox: (PendingApproval) -> Void
    let onApproveSessionLease: (PendingApproval) -> Void
    let onSubmitQuestion: (PendingDSHQuestion, [[String: Any]]) -> Void
    let onOpenFullSheet: () -> Void
    var inFlightIDs: Set<String> = []
    var isCancelling: Bool = false
    var approvalErrorIDs: Set<String> = []
    var questionErrorIDs: Set<String> = []
    var onOpenQuestion: ((String) -> Void)? = nil

    @State private var selectedIndex: Int = 0
    @State private var isCollapsed: Bool = false
    @State private var previousTotalCount: Int = 0
    @State private var recentFeedbackNotice: String? = nil
    @State private var feedbackClearTask: Task<Void, Never>? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func showApprovalFeedback(_ message: String) {
        feedbackClearTask?.cancel()
        withAnimation(reduceMotion ? nil : DS.Motion.micro) {
            recentFeedbackNotice = message
        }
        feedbackClearTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                recentFeedbackNotice = nil
            }
        }
    }

    private var totalCount: Int { approvals.count + questions.count }

    private func intentTitle(for approval: PendingApproval) -> String {
        let lower = approval.tool.lowercased()
        switch lower {
        case "terminal_exec": return "允许在终端执行命令吗？"
        case "run_code", "python_exec": return "允许在沙盒运行 Python 吗？"
        case "python_job_start": return "允许启动后台 Python 作业吗？"
        case "write", "workspace_write": return "允许写入工作区文件吗？"
        case "edit", "workspace_edit", "apply_patch", "patch": return "允许修改工作区代码吗？"
        case "web_search": return "允许发送此次联网搜索吗？"
        case "web_fetch": return "允许抓取外部网页吗？"
        default: return "允许执行「\(approval.tool)」吗？"
        }
    }

    private func riskTier(for approval: PendingApproval) -> ToolRiskTier {
        let lower = approval.tool.lowercased()
        let sum = approval.summary.lowercased()
        if lower.hasPrefix("redteam_") || lower.contains("install") || lower.contains("provision")
            || lower == "terminal_exec" || lower == "curl" || sum.contains("[l2]") || sum.contains("..") {
            return .l2HighRiskSupplyChain
        }
        if lower == "read" || lower == "glob" || lower == "grep" || lower == "tool_search" || sum.contains("[l0]") {
            return .l0ReadOnly
        }
        return .l1ScopedMutation
    }

    var body: some View {
        if let notice = recentFeedbackNotice {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "checkmark.circle.fill")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.statusSuccess)
                Text(notice)
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.inkPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Space.sm)
            .padding(.vertical, DS.Space.xs)
            .dsLiquidGlass(in: Capsule())
            .overlay(Capsule().strokeBorder(DS.Color.statusSuccess.opacity(0.32), lineWidth: DS.Border.hairline))
            .padding(.horizontal, DS.Space.sm)
            .padding(.bottom, DS.Space.xs)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
        if totalCount > 0 {
            if isCollapsed {
                collapsedPill
                    .padding(.horizontal, DS.Space.sm)
                    .padding(.bottom, DS.Space.xs)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else {
                expandedDock
                    .padding(.horizontal, DS.Space.sm)
                    .padding(.bottom, DS.Space.xs)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        // C-4 & D-3: Clamp pagination index and announce arrival once for VoiceOver
        Color.clear.frame(width: 0, height: 0)
            .onAppear {
                previousTotalCount = totalCount
            }
            .onDisappear {
                feedbackClearTask?.cancel()
                feedbackClearTask = nil
            }
            .onChange(of: totalCount) { count in
                let increased = count > previousTotalCount
                previousTotalCount = count
                if count == 0 {
                    selectedIndex = 0
                } else if selectedIndex >= count {
                    selectedIndex = max(0, count - 1)
                }
                #if canImport(UIKit)
                if increased {
                    UIAccessibility.post(notification: .announcement, argument: "有新的审批或提问请求，位于输入框上方")
                }
                #endif
            }
    }

    private var collapsedPill: some View {
        Button {
            withAnimation(reduceMotion ? nil : DS.Motion.dock) {
                isCollapsed = false
            }
            DSHaptics.impact(.soft)
        } label: {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: approvals.isEmpty ? "questionmark.bubble.fill" : "hand.raised.fill")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.statusWarning)
                Text(
                    !approvals.isEmpty && !questions.isEmpty
                        ? "等待处理（\(totalCount) 项：\(approvals.count) 审批 · \(questions.count) 提问）· 点此展开"
                        : (approvals.isEmpty
                            ? "等待回答（\(questions.count) 项）· 点此展开"
                            : "等待审批（\(approvals.count) 项）· 点此处理")
                )
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.inkPrimary)
                Spacer()
                Image(systemName: "chevron.up")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DS.Color.inkTertiary)
            }
            .padding(.horizontal, DS.Space.sm)
            .frame(height: 34)
            .dsLiquidGlass(in: Capsule())
            .overlay(Capsule().strokeBorder(DS.Color.statusWarning.opacity(0.42), lineWidth: DS.Border.hairline))
        }
        .buttonStyle(DSPressableButtonStyle())
        .dsElevation(.floating)
        .frame(minHeight: DS.Space.minTap)
    }

    @ViewBuilder
    private var expandedDock: some View {
        let clamped = min(max(0, selectedIndex), max(0, totalCount - 1))
        if clamped < approvals.count {
            let approval = approvals[clamped]
            approvalDockCard(approval, index: clamped)
                .id(approval.id)
        } else if (clamped - approvals.count) < questions.count {
            let question = questions[clamped - approvals.count]
            questionDockCard(question, index: clamped)
                .id(question.id)
        }
    }

    private func approvalDockCard(_ approval: PendingApproval, index: Int) -> some View {
        let tier = riskTier(for: approval)
        let badge = DS.Style.riskBadge(for: tier)
        let isL2 = (tier == .l2HighRiskSupplyChain)
        let isCodeLike = ["terminal_exec", "run_code", "python_job_start", "python_exec"].contains(approval.tool.lowercased())

        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            // Top bar: risk badge + intent title + pagination + collapse
            HStack(spacing: DS.Space.xs) {
                Text(badge.prefix)
                    .font(DS.Font.microBadge)
                    .foregroundStyle(badge.color)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(badge.color.opacity(0.12), in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))

                Text(intentTitle(for: approval))
                    .dsFont(.intentTitle)
                    .foregroundStyle(DS.Color.inkPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if totalCount > 1 {
                    dockPaginationControls(index: index)
                }

                Button {
                    withAnimation(reduceMotion ? nil : DS.Motion.dock) {
                        isCollapsed = true
                    }
                    DSHaptics.impact(.soft)
                } label: {
                    Image(systemName: "chevron.down")
                        .dsFont(.navMeta)
                        .foregroundStyle(DS.Color.inkTertiary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(DSPressableButtonStyle())
                .accessibilityLabel("收起审批面板")
            }

            if approvalErrorIDs.contains(approval.id) {
                Label("未收到审批回执，可重新提交本次决定。", systemImage: "exclamationmark.triangle.fill")
                    .dsFont(.navMeta)
                    .foregroundStyle(DS.Color.statusWarning)
            }
            // Bounded inspectable preview (never blind approval)
            VStack(alignment: .leading, spacing: 3) {
                if isCodeLike {
                    HStack {
                        Text(approval.tool.lowercased() == "terminal_exec"
                             ? "Linux 终端命令 · 请核对下方完整指令"
                             : "隔离 Python Worker 执行 · 请核对源码")
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                        Spacer()
                        Button {
                            DSHaptics.impact(.soft)
                            onOpenFullSheet()
                        } label: {
                            Text("全屏审阅")
                                .dsFont(.navMeta)
                                .foregroundStyle(DS.Color.accent)
                        }
                        .buttonStyle(DSPressableButtonStyle())
                    }
                } else {
                    Text(approval.confirmationReason)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .lineLimit(1)
                }

                ScrollView(.vertical, showsIndicators: true) {
                    Text(approval.summary)
                        .dsFont(.codeBlock)
                        .foregroundStyle(DS.Color.inkPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 92)
                .padding(7)
                .background(DS.Color.codeSurface, in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                )
            }

            let isBusy = inFlightIDs.contains(approval.id) || isCancelling
            // Thumb-zone action row
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.xs) {
                    Button {
                        DSHaptics.impact(.medium)
                        showApprovalFeedback("已拒绝本次执行")
                        onRespondApproval(approval, false)
                    } label: {
                        Text("拒绝")
                            .dsFont(.intentTitle)
                            .foregroundStyle(DS.Color.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(DS.Color.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                    }
                    .buttonStyle(DSPressableButtonStyle())
                    .frame(minHeight: DS.Space.minTap)

                    Button {
                        DSHaptics.impact(.medium)
                        showApprovalFeedback("已批准本次执行")
                        onRespondApproval(approval, true)
                    } label: {
                        HStack(spacing: 4) {
                            if isBusy { ProgressView().controlSize(.mini).tint(DS.Color.onAccent) }
                            Text(isBusy ? "提交中…" : (isL2 ? "确认批准 [L2]" : "仅本次允许"))
                                .dsFont(.intentTitle)
                        }
                        .foregroundStyle(DS.Color.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(isL2 ? DS.Color.statusDanger : DS.Color.accent, in: Capsule())
                    }
                    .buttonStyle(DSPressableButtonStyle())
                    .frame(minHeight: DS.Space.minTap)

                    if !isL2 && approval.tool.lowercased() != "terminal_exec" && !approval.requiresExplicitApproval {
                        Menu {
                            if tier == .l1ScopedMutation {
                                Button("本会话信任该工具（30 分钟）") {
                                    DSHaptics.impact(.medium)
                                    showApprovalFeedback("已授信 30 分钟")
                                    onApproveSessionLease(approval)
                                }
                            }
                            Button("批准并切至「自动审查」") {
                                DSHaptics.impact(.medium)
                                showApprovalFeedback("已批准并切至自动审查")
                                onApproveAndTrustSandbox(approval)
                            }
                            Button("查看完整审批详情", action: onOpenFullSheet)
                        } label: {
                            Image(systemName: "ellipsis")
                                .dsFont(.intentTitle)
                                .foregroundStyle(DS.Color.inkSecondary)
                                .frame(width: 36, height: 36)
                                .background(DS.Color.surfaceElevated, in: Circle())
                                .overlay(Circle().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                                .dsElevation(.card)
                        }
                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                        .accessibilityLabel("更多审批选项")
                    }
                }

                VStack(spacing: DS.Space.xs) {
                    DSActionButton(isL2 ? "确认批准 [L2]" : "仅本次允许", variant: isL2 ? .dangerL2 : .prominent) {
                        showApprovalFeedback("已批准本次执行")
                        onRespondApproval(approval, true)
                    }
                    DSActionButton("拒绝", variant: .glass) {
                        showApprovalFeedback("已拒绝本次执行")
                        onRespondApproval(approval, false)
                    }
                    if !isL2 && approval.tool.lowercased() != "terminal_exec" && !approval.requiresExplicitApproval {
                        Menu {
                            if tier == .l1ScopedMutation {
                                Button("本会话信任该工具（30 分钟）") {
                                    DSHaptics.impact(.medium)
                                    showApprovalFeedback("已授信 30 分钟")
                                    onApproveSessionLease(approval)
                                }
                            }
                            Button("批准并切至「自动审查」") {
                                DSHaptics.impact(.medium)
                                showApprovalFeedback("已批准并切至自动审查")
                                onApproveAndTrustSandbox(approval)
                            }
                            Button("查看完整审批详情", action: onOpenFullSheet)
                        } label: {
                            Label("更多审批选项", systemImage: "ellipsis.circle")
                                .dsFont(.captionSemibold)
                                .foregroundStyle(DS.Color.inkSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: DS.Space.minTap)
                                .background(DS.Color.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                        }
                        .accessibilityLabel("更多审批选项")
                    }
                }
            }
            .disabled(isBusy)
            .opacity(isBusy ? 0.65 : 1.0)
        }
        .padding(DS.Space.sm)
        .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(
                    (isL2 ? DS.Color.statusDanger : DS.Color.statusWarning).opacity(0.45),
                    lineWidth: isL2 ? 1.2 : DS.Border.hairline
                )
        )
        .dsElevation(.dock)
    }

    private func questionDockCard(_ question: PendingDSHQuestion, index: Int) -> some View {
        let isBusy = inFlightIDs.contains(question.id) || isCancelling

        @ViewBuilder
        func questionTitle() -> some View {
            Label("待回答问题", systemImage: "questionmark.bubble.fill")
                .dsFont(.intentTitle)
                .foregroundStyle(DS.Color.accent)
        }

        @ViewBuilder
        func questionControls() -> some View {
            HStack(spacing: DS.Space.xs) {
                if totalCount > 1 { dockPaginationControls(index: index) }
                Button {
                    DSHaptics.impact(.soft)
                    withAnimation(reduceMotion ? nil : DS.Motion.dock) { isCollapsed = true }
                } label: {
                    Image(systemName: "chevron.down")
                        .dsFont(.navMeta)
                        .foregroundStyle(DS.Color.inkTertiary)
                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DSPressableButtonStyle())
                .accessibilityLabel("收起问题面板")
            }
        }

        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.xs) {
                    questionTitle().fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    questionControls().fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 0) {
                    questionTitle()
                    HStack {
                        Spacer(minLength: 0)
                        questionControls()
                    }
                }
            }
            if questionErrorIDs.contains(question.id) {
                Label("未收到回答回执，原问题仍保留，可再次提交。", systemImage: "exclamationmark.triangle.fill")
                    .dsFont(.navMeta)
                    .foregroundStyle(DS.Color.statusWarning)
                    .lineLimit(2)
            }
            if let first = question.questions.first {
                Text(first.question)
                    .font(.subheadline)
                    .foregroundStyle(DS.Color.inkPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(first.question)
            }
            HStack(spacing: DS.Space.xs) {
                Text("\(question.questions.count) 项提问")
                    .font(.caption)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    DSHaptics.impact(.soft)
                    if let onOpenQuestion { onOpenQuestion(question.id) }
                    else { onOpenFullSheet() }
                } label: {
                    Text("回答问题")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(DS.Color.onAccent)
                        .padding(.horizontal, DS.Space.s12)
                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                        .background(DS.Color.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(DSPressableButtonStyle())
                .disabled(isBusy)
                .accessibilityValue(inFlightIDs.contains(question.id) ? "正在提交回答" : isCancelling ? "正在停止" : "")
                .accessibilityHint("打开完整问题面板，选择选项或输入补充说明")
            }
        }
        .padding(DS.Space.sm)
        .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.accent.opacity(0.35), lineWidth: DS.Border.hairline)
        )
        .dsElevation(.dock)
    }

    private func dockPaginationControls(index: Int) -> some View {
        HStack(spacing: 0) {
            Button {
                selectedIndex = max(0, index - 1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                    .contentShape(Rectangle())
            }
            .disabled(index <= 0)
            .accessibilityLabel("上一项待办")
            Text("\(index + 1)/\(totalCount)")
                .font(DS.Font.microBadge)
                .foregroundStyle(DS.Color.inkSecondary)
            Button {
                selectedIndex = min(totalCount - 1, index + 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                    .contentShape(Rectangle())
            }
            .disabled(index >= totalCount - 1)
            .accessibilityLabel("下一项待办")
        }
        .buttonStyle(DSPressableButtonStyle())
    }
}
