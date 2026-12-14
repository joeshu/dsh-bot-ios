import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 2. Inline Tool Execution & PTC Dispatch Card

/// Closed cards never parse an arbitrarily large result. The full value
/// remains available for copying or opening the paginated record.
enum ToolCardPreviewSummary {
    static let parseLimit = 16 * 1024

    static func action(_ activity: DSHToolActivity) -> String? {
        return ToolIntentPresenter.present(activity).title
    }

    static func result(_ step: DSHToolActivity) -> String? {
        if step.phase == "failed", let reason = ToolIntentPresenter.present(step).errorSnippet { return reason }
        guard step.result.utf8.prefix(parseLimit + 1).count <= parseLimit else {
            return "输出较长，展开后查看预览"
        }
        return step.resultSummary
    }
}

struct ToolElapsedLabel: View {
    let startedAt: Date
    var body: some View {
        ChatActivityClockView { now in
            let effectiveNow = max(now, Date())
            let runningElapsedSeconds = max(1, Int(effectiveNow.timeIntervalSince(startedAt)))
            Text("\(runningElapsedSeconds)s")
                .conversationFont(.timing)
                .foregroundStyle(.secondary)
                .accessibilityLabel("已运行 \(runningElapsedSeconds) 秒")
        }
    }
}

private struct ToolCardDetails: View {
    let activity: DSHToolActivity
    @State private var preview: Preview?
    @State private var expandedFullOutput = false
    @State private var copiedField: String?

    struct Payload: Equatable {
        let input: String
        let output: String
    }

    struct Preview: Sendable {
        static let inputLimit = 16 * 1024
        let input: String
        let inputClipped: Bool
        let cut: OutputCut

        nonisolated init(_ activity: DSHToolActivity) {
            input = DSPreviewUTF8.prefix(activity.arguments.utf8, limit: Self.inputLimit)
            inputClipped = activity.arguments.utf8.prefix(Self.inputLimit + 1).count > Self.inputLimit
            let cut = OutputCut(activity.result)
            self.cut = cut
        }
    }

    var body: some View {
        Group {
            if let preview {
                VStack(alignment: .leading, spacing: 10) {
                    if !activity.arguments.isEmpty {
                        detailHeading("输入", field: "输入", fullText: activity.arguments)
                        payloadText(preview.input)
                        if preview.inputClipped {
                            Text("仅显示开头 16 KiB，复制可获取原始输入。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !activity.result.isEmpty {
                        detailHeading("结果", field: "结果", fullText: activity.result)
                        payloadText(expandedFullOutput ? preview.cut.full : preview.cut.folded)
                        if preview.cut.clipped {
                            Text("仅显示末尾预览，最多约 50 KB。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if preview.cut.folds {
                            Button {
                                expandedFullOutput.toggle()
                            } label: {
                                Label(expandedFullOutput ? "收起输出预览" : "展开更多输出（共 \(preview.cut.lines) 行）",
                                      systemImage: expandedFullOutput ? "chevron.up" : "chevron.down")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(DS.Color.accent)
                        }
                    }
                }
            } else {
                ProgressView("正在准备预览…").font(.caption)
            }
        }
        .task(id: Payload(input: activity.arguments, output: activity.result)) {
            preview = nil
            let snapshot = activity
            let worker = Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return nil as Preview? }
                return Preview(snapshot)
            }
            let loaded = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            if !Task.isCancelled { preview = loaded }
        }
        .task(id: copiedField) {
            guard copiedField != nil else { return }
            do { try await Task.sleep(nanoseconds: 1_750_000_000) }
            catch { return }
            copiedField = nil
        }
    }

    private func detailHeading(_ title: String, field: String, fullText: String) -> some View {
        HStack {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            #if canImport(UIKit)
            Button {
                UIPasteboard.general.string = fullText
                DSHaptics.impact(.light)
                copiedField = field
            } label: {
                Label(copiedField == field ? "已复制" : "复制完整\(field)",
                      systemImage: copiedField == field ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(copiedField == field ? DS.Color.statusSuccess : DS.Color.accent)
            #endif
        }
    }

    private func payloadText(_ value: String) -> some View {
        Text(value)
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
    }
}

/// Shared, compact explanation used by live and historical detail surfaces.
private struct ToolParentLocatorKey: EnvironmentKey {
    static let defaultValue: ((String) -> Void)? = nil
}
extension EnvironmentValues {
    var toolParentLocator: ((String) -> Void)? {
        get { self[ToolParentLocatorKey.self] }
        set { self[ToolParentLocatorKey.self] = newValue }
    }
}

struct ToolIntentExplanation: View {
    private static let genericOperations: Set<String> = [
        "运行 Python 脚本", "后台运行 Python 脚本", "运行 Node 脚本", "后台运行 Node 脚本",
        "执行终端命令", "后台执行终端命令", "读取文件", "写入文件", "编辑文件"
    ]
    private static func isRedundantGenericOperation(_ op: String) -> Bool {
        genericOperations.contains(op.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Environment(\.toolParentLocator) private var locateParent
    let activity: DSHToolActivity
    var precomputedIntent: ToolIntentPresenter.IntentPresentation? = nil
    var body: some View {
        let intent = precomputedIntent ?? ToolIntentPresenter.present(activity)
        let cleanOp = ToolIntentPresenter.cleanDisplayOperation(intent.operation)
        VStack(alignment: .leading, spacing: 4) {
            if precomputedIntent != nil {
                HStack(spacing: DS.Space.xs) {
                    Text(activity.displayLabel)
                        .dsFont(.microBadge)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(DS.Color.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                    if !cleanOp.isEmpty && cleanOp != intent.title && !Self.isRedundantGenericOperation(cleanOp) {
                        Text(cleanOp)
                            .foregroundStyle(DS.Color.inkSecondary)
                            .lineLimit(2)
                    }
                }
            } else {
                if let purpose = intent.purpose {
                    Text("目的：\(purpose)")
                }
                if !cleanOp.isEmpty {
                    Text("操作：\(cleanOp)")
                        .foregroundStyle(DS.Color.inkSecondary)
                }
            }
            if let path = activity.fileSummary, !path.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DS.Color.inkTertiary)
                    Text(path)
                        .conversationFont(.timing)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            if let parent = activity.parentTask {
                if let locateParent {
                    Button { locateParent(parent.activityId) } label: {
                        Label(parent.summary.map { "所属任务：" + $0 } ?? "查看上层任务", systemImage: "arrow.turn.up.left")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.Color.accent)
                    .frame(minHeight: DS.Space.minTap)
                } else {
                    Text(parent.summary.map { "所属任务：" + $0 } ?? "所属：上层程序任务")
                        .foregroundStyle(.secondary)
                }
            } else if activity.parentCallId != nil {
                Text("上层任务不在当前已加载记录中").foregroundStyle(.secondary)
            }
        }
        .font(DSTypographySettings.shared.metaCaptionFont)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

public struct DSHToolActivityCard: View {
    let activity: DSHToolActivity
    let approvalSummary: String?
    let onViewFull: () -> Void
    let onOpenFile: ((String) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsDetails = false

    public init(
        activity: DSHToolActivity,
        approvalSummary: String? = nil,
        onViewFull: @escaping () -> Void,
        onOpenFile: ((String) -> Void)? = nil
    ) {
        self.activity = activity
        self.approvalSummary = approvalSummary
        self.onViewFull = onViewFull
        self.onOpenFile = onOpenFile
    }

    private var isFileTool: Bool {
        ["write", "edit", "read", "workspace_read", "workspace_write", "workspace_edit", "apply_patch", "patch"].contains(activity.toolName)
    }

    private var workspacePathSummary: String? {
        if let fileSummary = activity.fileSummary { return fileSummary }
        guard ["write", "edit", "read", "workspace_read", "workspace_write", "workspace_edit", "apply_patch", "patch", "delete"].contains(activity.toolName),
              activity.arguments.utf8.prefix(ToolCardPreviewSummary.parseLimit + 1).count <= ToolCardPreviewSummary.parseLimit,
              let data = activity.arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let arguments = object as? [String: Any] else { return nil }
        let directPath = arguments["file_path"] as? String ?? arguments["path"] as? String
        if let directPath, !directPath.isEmpty { return directPath }
        let patchText = arguments["patch"] as? String ?? arguments["patch_text"] as? String ?? ""
        let paths = patchText.split(separator: "\n").compactMap { line -> String? in
            let value = String(line)
            for prefix in ["*** Add File: ", "*** Update File: ", "*** Delete File: "] where value.hasPrefix(prefix) {
                return String(value.dropFirst(prefix.count))
            }
            return nil
        }
        if !paths.isEmpty { return paths.prefix(3).joined(separator: ", ") + (paths.count > 3 ? " …" : "") }
        return activity.toolName == "apply_patch" || activity.toolName == "patch" ? "多文件 patch" : nil
    }

    private var statusIcon: String {
        if activity.wasBlockedByTextOnlyRetry { return "minus.circle" }
        switch activity.phase {
        case "started": return "gearshape.2.fill"
        case "completed": return "checkmark.circle.fill"
        case "failed": return "exclamationmark.triangle.fill"
        case "cancelled": return "xmark.circle.fill"
        default: return "wrench.and.screwdriver.fill"
        }
    }

    private var statusTint: Color {
        if activity.wasBlockedByTextOnlyRetry { return DS.Color.statusWarning }
        switch activity.phase {
        case "started": return DS.Color.accent
        case "completed": return DS.Color.statusSuccess
        case "failed": return DS.Color.statusDanger
        case "cancelled": return DS.Color.statusWarning
        default: return .secondary
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if activity.phase == "started" && !reduceMotion {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                } else {
                    Image(systemName: statusIcon)
                        .foregroundStyle(statusTint)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(activity.toolName)
                        .font(DSTypographySettings.shared.toolCardFont.monospaced())
                        .lineLimit(1)
                    Text(activity.displayLabel)
                        .font(DSTypographySettings.shared.metaCaptionFont)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                DSStatusBadge(activity.phaseLabel, color: statusTint)
            }
            if activity.phase == "started" {
                ToolElapsedLabel(startedAt: activity.timestamp)
            } else if let duration = activity.formattedDuration {
                Text(duration)
                    .conversationFont(.timing)
                    .foregroundStyle(.secondary)
            }
            if let actionSummary = ToolCardPreviewSummary.action(activity) {
                let openablePath = (isFileTool && activity.phase == "completed") ? workspacePathSummary : nil
                if let openablePath, let onOpenFile {
                    Button {
                        onOpenFile(openablePath)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: activity.categoryIcon)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(DS.Color.accent)
                            Text(actionSummary)
                                .font(DSTypographySettings.shared.metaCaptionFont)
                                .foregroundStyle(DS.Color.accent)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(DS.Color.accent)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(DS.Color.accent.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: activity.phase == "started" ? "play.fill" : activity.categoryIcon)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(activity.phase == "started" ? DS.Color.accent : Color.secondary)
                        Text(actionSummary)
                            .font(DSTypographySettings.shared.metaCaptionFont)
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(DS.Color.canvas.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                }
            } else if let workspacePathSummary {
                Label {
                    Text("工作区 · \(workspacePathSummary)").lineLimit(2)
                } icon: {
                    Image(systemName: "doc.badge.gearshape")
                }
                .font(DSTypographySettings.shared.metaCaptionFont)
                .foregroundStyle(activity.phase == "completed" ? DS.Color.accent : Color.secondary)
            }
            if let approvalSummary, !approvalSummary.isEmpty {
                Label("审批：\(approvalSummary)", systemImage: "checkmark.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if showsDetails, activity.phase == "completed", let resultSummary = ToolCardPreviewSummary.result(activity) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DS.Color.statusSuccess)
                    Text(resultSummary)
                        .font(DSTypographySettings.shared.metaCaptionFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Color.statusSuccess.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
            } else if showsDetails, activity.wasBlockedByTextOnlyRetry {
                Label("安全文字重试未调用工具", systemImage: "info.circle")
                    .font(DSTypographySettings.shared.metaCaptionFont)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Color.statusWarning.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
            } else if showsDetails, activity.phase == "failed", !activity.result.isEmpty {
                Text(ToolCardPreviewSummary.result(activity) ?? "执行失败，展开查看工具结果")
                    .font(DSTypographySettings.shared.metaCaptionFont)
                    .foregroundStyle(DS.Color.statusDanger)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Color.statusDanger.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
            }
            if !activity.arguments.isEmpty || !activity.result.isEmpty || activity.startedAt != nil || activity.finishedAt != nil {
                DisclosureGroup("查看目的、操作与结果", isExpanded: $showsDetails) {
                    // Construct the async preview only when the user opens this card.
                    if showsDetails {
                        ToolIntentExplanation(activity: activity)
                        if let start = activity.startedAt {
                            LabeledContent("开始", value: start.formatted(date: .omitted, time: .standard))
                        }
                        if let end = activity.finishedAt {
                            LabeledContent("结束", value: end.formatted(date: .omitted, time: .standard))
                        }
                        ToolCardDetails(activity: activity).padding(.top, 6)
                    }
                }
                .font(.caption)
                .transaction { if reduceMotion { $0.animation = nil } }
            }
            if activity.callSequence != nil {
                Button {
                    onViewFull()
                } label: {
                    Label("查看完整工具记录（64 KiB 分页）", systemImage: "doc.text.magnifyingglass")
                        .font(.caption.weight(.medium))
                }
            }
        }
        .padding(12)
        .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))

    }
}

// MARK: - 2b. Collapsed Consecutive Tool Burst Card

public struct DSHToolBurstCard: View, Equatable {
    @Environment(\.pauseChatFollow) private var pauseFollow
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.activities == rhs.activities
            && lhs.approvalSummaries == rhs.approvalSummaries
            && lhs.compact == rhs.compact
            && lhs.focusedToolRowID == rhs.focusedToolRowID
            && lhs.toolFocusRequest == rhs.toolFocusRequest
    }

    let activities: [DSHToolActivity]
    let approvalSummaries: [String: String]
    let onViewFull: (DSHToolActivity) -> Void
    let onOpenFile: ((String) -> Void)?
    let compact: Bool
    let focusedToolRowID: String?
    let toolFocusRequest: UUID?
    private let burstStats: (running: DSHToolActivity?, completed: Int, failed: Int, notExecuted: Int, cancelled: Int, unknown: Int)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chatPresentationSession) private var session
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var isExpanded = false
    @State private var visibleActivityCount = 12

    public init(
        activities: [DSHToolActivity],
        approvalSummaries: [String: String] = [:],
        onViewFull: @escaping (DSHToolActivity) -> Void,
        onOpenFile: ((String) -> Void)? = nil,
        compact: Bool = true,
        focusedToolRowID: String? = nil,
        toolFocusRequest: UUID? = nil
    ) {
        self.activities = activities
        self.approvalSummaries = approvalSummaries
        self.onViewFull = onViewFull
        self.onOpenFile = onOpenFile
        self.compact = compact
        self.focusedToolRowID = focusedToolRowID
        self.toolFocusRequest = toolFocusRequest
        _isExpanded = State(initialValue: focusedToolRowID != nil)
        self.burstStats = Self.computeBurstStats(activities)
    }

    private static func computeBurstStats(
        _ activities: [DSHToolActivity]
    ) -> (running: DSHToolActivity?, completed: Int, failed: Int, notExecuted: Int, cancelled: Int, unknown: Int) {
        var running: DSHToolActivity?
        var completed = 0
        var failed = 0
        var notExecuted = 0
        var cancelled = 0
        var unknown = 0
        for item in activities {
            switch item.phase {
            case "started": running = item
            case "completed": completed += 1
            case "failed":
                if item.wasBlockedByTextOnlyRetry { notExecuted += 1 }
                else { failed += 1 }
            case "cancelled": cancelled += 1
            default: unknown += 1
            }
        }
        return (running, completed, failed, notExecuted, cancelled, unknown)
    }

    private var runningActivity: DSHToolActivity? { burstStats.running }
    private var completedCount: Int { burstStats.completed }
    private var failedCount: Int { burstStats.failed }
    private var notExecutedCount: Int { burstStats.notExecuted }
    private var cancelledCount: Int { burstStats.cancelled }
    private var unknownCount: Int { burstStats.unknown }

    private var allCompleted: Bool { !activities.isEmpty && burstStats.completed == activities.count }
    private var outcomeSummary: String {
        if allCompleted { return "全部执行完成" }
        let stats = burstStats
        return [(stats.completed, "成功"), (stats.failed, "失败"), (stats.notExecuted, "未执行"), (stats.cancelled, "取消"), (stats.unknown, "未确认")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
            .joined(separator: " · ")
    }

    private var accessibilityOutcome: String {
        var parts: [String] = []
        if !outcomeSummary.isEmpty { parts.append(outcomeSummary) }
        if let runningActivity { parts.append("正在执行\(runningActivity.displayLabel)") }
        return parts.joined(separator: "，")
    }

    private func stepTint(_ step: DSHToolActivity) -> Color {
        if step.wasBlockedByTextOnlyRetry { return DS.Color.statusWarning }
        switch step.phase {
        case "started": return DS.Color.accent
        case "completed": return DS.Color.statusSuccess
        case "failed": return DS.Color.statusDanger
        default: return .secondary
        }
    }

    private func stepIcon(_ step: DSHToolActivity) -> String {
        if step.wasBlockedByTextOnlyRetry { return "minus.circle" }
        switch step.phase {
        case "started": return step.categoryIcon
        case "completed": return "checkmark.circle.fill"
        case "failed": return "xmark.circle.fill"
        case "cancelled": return "stop.circle"
        default: return "questionmark.circle"
        }
    }

    private var toolSummaryPills: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for item in activities {
            if counts[item.toolName] == nil { order.append(item.toolName) }
            counts[item.toolName, default: 0] += 1
        }
        return order.map { ($0, counts[$0] ?? 1) }
    }

    private var localizedToolPills: [(label: String, icon: String, count: Int)] {
        var counts: [String: Int] = [:]
        var icons: [String: String] = [:]
        var order: [String] = []
        for item in activities {
            let badge = ToolIntentPresenter.localizedToolBadge(for: item.toolName)
            if counts[badge.label] == nil {
                order.append(badge.label)
                icons[badge.label] = badge.icon
            }
            counts[badge.label, default: 0] += 1
        }
        return order.map { ($0, icons[$0] ?? "wrench.and.screwdriver", counts[$0] ?? 1) }
    }

    private var burstDiffCounts: (added: Int, removed: Int)? {
        var added = 0
        var removed = 0
        for item in activities {
            if let counts = ToolIntentPresenter.editDiffCounts(for: item) {
                added += counts.added
                removed += counts.removed
            }
        }
        guard added > 0 || removed > 0 else { return nil }
        return (added, removed)
    }

    private struct CollapsedPreviewStep: Identifiable {
        let id: String
        let icon: String
        let title: String
        let isFailed: Bool
        let reason: String?
        let isNotExecuted: Bool
        let isRunning: Bool
    }

    private var collapsedPreviewSteps: [CollapsedPreviewStep] {
        // A finished burst is a receipt, not another expanded transcript.
        // Keep the user's attention on the reply; all purposes and results
        // remain available from the header disclosure.
        guard !allCompleted else { return [] }
        let failedID = activities.last(where: { $0.phase == "failed" && !$0.wasBlockedByTextOnlyRetry })?.id
        let notExecutedID = activities.last(where: \.wasBlockedByTextOnlyRetry)?.id
        let runningID = runningActivity?.id
        return activities.filter { $0.id == failedID || $0.id == notExecutedID || $0.id == runningID }.map { item in
            let intent = ToolIntentPresenter.present(item)
            return CollapsedPreviewStep(
                id: item.id,
                icon: item.wasBlockedByTextOnlyRetry ? "minus.circle" : (item.phase == "failed" ? "exclamationmark.circle.fill" : intent.icon),
                title: intent.title,
                isFailed: item.phase == "failed" && !item.wasBlockedByTextOnlyRetry,
                reason: intent.errorSnippet,
                isNotExecuted: item.wasBlockedByTextOnlyRetry,
                isRunning: item.phase == "started"
            )
        }
    }

    private var recentActionSteps: [DSHToolActivity] {
        // Repeated calls to one tool are summarized by the count pill; leave
        // individual arguments and receipts available after the user expands.
        if compact {
            // Keep collapsed tool groups to one preview lane; full receipts remain expandable.
            if let runningActivity { return [runningActivity] }
            return []
        }
        if activities.count > 1 && toolSummaryPills.count == 1 { return [] }
        let withSummary = activities.suffix(12).filter { !$0.arguments.isEmpty || $0.fileSummary?.isEmpty == false }
        if !withSummary.isEmpty {
            return Array(withSummary.suffix(3))
        }
        return Array(activities.suffix(2))
    }

    private var totalDurationLabel: String? {
        let total = activities.compactMap(\.durationMs).reduce(0, +)
        guard total > 0 else { return nil }
        return "累计 " + ToolIntentPresenter.formatCompactDuration(ms: total)
    }

    private var compactBurstTitle: String {
        if let runningActivity { return ToolIntentPresenter.present(runningActivity).title }
        if activities.count == 1 { return ToolIntentPresenter.present(activities[0]).title }
        let summary = ToolIntentPresenter.groupSummary(activities)
        if summary.contains("展开查看各步用途") {
            return ToolIntentPresenter.receiptTitle(activities)
        }
        return summary
    }

    private var statusTint: Color {
        let stats = burstStats
        if stats.running != nil { return DS.Color.accent }
        if stats.failed > 0 && stats.completed == 0 { return DS.Color.statusDanger }
        if stats.failed > 0 || stats.notExecuted > 0 || stats.cancelled > 0 || stats.unknown > 0 { return DS.Color.statusWarning }
        return allCompleted ? DS.Color.statusSuccess : .secondary
    }

    private var compactHeaderLeading: some View {
        HStack(spacing: DS.Space.xs) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(allCompleted ? DS.Color.surface : statusTint.opacity(0.14))
                if runningActivity != nil && !reduceMotion {
                    ProgressView().controlSize(.mini).tint(DS.Color.statusRunning).accessibilityHidden(true)
                } else {
                    Image(systemName: runningActivity != nil ? "gearshape" : (allCompleted ? "square.stack.3d.up" : (failedCount > 0 ? "exclamationmark.triangle.fill" : (notExecutedCount > 0 ? "minus.circle" : "square.stack.3d.up"))))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(allCompleted ? DS.Color.inkSecondary : statusTint)
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)

            Text(compactBurstTitle)
                .conversationFont(.streamToolTitle)
                .foregroundStyle(runningActivity == nil ? DS.Color.inkSecondary : DS.Color.inkPrimary)
                .lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
        }
    }

    private var compactCategoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(localizedToolPills, id: \.label) { pill in
                    HStack(spacing: 3) {
                        Image(systemName: pill.icon)
                            .font(.system(size: 9, weight: .semibold))
                        Text(pill.count > 1 ? "\(pill.label) ×\(pill.count)" : pill.label)
                            .dsFont(.microBadge)
                    }
                    .foregroundStyle(DS.Color.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DS.Color.surface, in: Capsule())
                }
            }
        }
        .padding(.leading, 28)
        .padding(.bottom, 4)
    }

    private var previewRailColor: Color {
        if failedCount > 0 || notExecutedCount > 0 { return DS.Color.statusWarning.opacity(0.28) }
        if runningActivity != nil { return DS.Color.statusRunning.opacity(0.28) }
        return DS.Color.hairline
    }

    private var compactHeaderTrailing: some View {
        HStack(spacing: 6) {
            if failedCount > 0 {
                Text("\(failedCount) 项失败")
                    .conversationFont(.metadata)
                    .foregroundStyle(DS.Color.statusDanger)
                    .lineLimit(1)
            }
            if notExecutedCount > 0 {
                Text("\(notExecutedCount) 项未执行")
                    .conversationFont(.metadata)
                    .foregroundStyle(DS.Color.statusWarning)
                    .lineLimit(1)
            }
            if failedCount == 0 && notExecutedCount == 0 && !allCompleted && !outcomeSummary.isEmpty {
                Text(outcomeSummary)
                    .conversationFont(.metadata)
                    .foregroundStyle(statusTint)
                    .lineLimit(1)
            }
            if isExpanded, allCompleted, !dynamicType.isAccessibilitySize, let diff = burstDiffCounts {
                HStack(spacing: 3) {
                    if diff.added > 0 {
                        Text("+\(diff.added)")
                            .conversationFont(.timing)
                            .foregroundStyle(DS.Color.statusSuccess)
                    }
                    if diff.removed > 0 {
                        Text("−\(diff.removed)")
                            .conversationFont(.timing)
                            .foregroundStyle(DS.Color.statusDanger)
                    }
                }
            }
            if (isExpanded || (allCompleted && activities.contains { ($0.durationMs ?? 0) >= 1_000 })),
               let duration = totalDurationLabel {
                Text(duration)
                    .conversationFont(.timing)
                    .foregroundStyle(DS.Color.inkTertiary)
                    .lineLimit(1)
            }
            if allCompleted {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DS.Color.statusSuccess)
                    .accessibilityHidden(true)
            }
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(DS.Color.inkTertiary)
                .accessibilityHidden(true)
        }
    }

    private var compactHeader: some View {
        Group {
            if !dynamicType.isAccessibilitySize {
                HStack(spacing: DS.Space.xs) {
                    compactHeaderLeading
                        .frame(maxWidth: .infinity, alignment: .leading)
                    compactHeaderTrailing
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    compactHeaderLeading
                    compactHeaderTrailing
                }
            }
        }
        .frame(minHeight: 32)
    }

    public var body: some View {
        Group {
            if compact && !isExpanded && allCompleted {
                Button {
                    pauseFollow()
                    isExpanded = true
                    DSHaptics.impact(.soft)
                } label: {
                    CompactToolReceiptLabel(activities: activities)
                }.buttonStyle(.plain).accessibilityHint("展开工具记录")
            } else {
                detailedCard
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: focusedToolRowID) { id in
            if id != nil { isExpanded = true }
        }
        .onChange(of: toolFocusRequest) { _ in
            if focusedToolRowID != nil { isExpanded = true }
        }
    }

    private var detailedCard: some View {
        let preview = collapsedPreviewSteps
        return VStack(alignment: .leading, spacing: compact ? DS.Space.xxs : 8) {
            Button {
                pauseFollow()
                isExpanded.toggle()
                DSHaptics.impact(.soft)
            } label: {
                VStack(alignment: .leading, spacing: compact ? DS.Space.xxs : 7) {
                    if compact {
                        compactHeader
                        if isExpanded && localizedToolPills.count > 1 {
                            compactCategoryStrip
                        }
                    } else {
                        HStack(spacing: 8) {
                            if runningActivity != nil && !reduceMotion {
                                ProgressView().controlSize(.small).accessibilityHidden(true)
                            } else {
                                Image(systemName: runningActivity != nil ? "gearshape" : allCompleted ? "checkmark.circle.fill" : failedCount > 0 ? "exclamationmark.triangle.fill" : notExecutedCount > 0 ? "minus.circle" : "exclamationmark.triangle.fill")
                                    .dsFont(.intentTitle)
                                    .foregroundStyle(statusTint)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                if let running = runningActivity {
                                    Text(ToolIntentPresenter.present(running).title)
                                        .conversationFont(.streamToolTitle)
                                        .foregroundStyle(.primary)
                                    HStack(spacing: 6) {
                                        Text("第 \(activities.count) 步")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        ToolElapsedLabel(startedAt: running.timestamp)
                                    }
                                } else {
                                    Text("工具调用 · \(activities.count) 项")
                                        .conversationFont(.streamToolTitle)
                                        .foregroundStyle(.primary)
                                    Text(outcomeSummary)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(statusTint)
                                    if let duration = totalDurationLabel {
                                        Text(duration).conversationFont(.timing).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    if !compact && !isExpanded && !recentActionSteps.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(recentActionSteps) { step in
                                VStack(alignment: .leading, spacing: 1.5) {
                                    HStack(spacing: 5) {
                                        Image(systemName: stepIcon(step))
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(stepTint(step))
                                            .frame(width: 11)
                                        if let summary = ToolCardPreviewSummary.action(step) {
                                            Text(summary)
                                                .conversationFont(.diagnostic)
                                                .foregroundStyle(.primary.opacity(0.84))
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                        Spacer(minLength: 4)
                                        if let dur = step.formattedDuration {
                                            Text(dur)
                                                .dsFont(.metaMono)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    if step.phase == "failed", let resSummary = ToolCardPreviewSummary.result(step) {
                                        HStack(spacing: 4) {
                                            Text("↳")
                                                .dsFont(.microBadge)
                                                .foregroundStyle(step.phase == "failed" && !step.wasBlockedByTextOnlyRetry ? DS.Color.statusDanger : DS.Color.statusWarning)
                                                .padding(.leading, 14)
                                            Text(resSummary)
                                                .conversationFont(.diagnostic)
                                                .foregroundStyle(step.phase == "failed" && !step.wasBlockedByTextOnlyRetry ? DS.Color.statusDanger : DS.Color.statusWarning)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(DS.Color.canvas.opacity(0.68))
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    }

                    if compact && !isExpanded && !preview.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(previewRailColor)
                                .frame(width: 1.5)
                                .padding(.leading, 9)
                                .padding(.vertical, 2)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(preview) { step in
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                                            Image(systemName: step.icon)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(step.isFailed ? DS.Color.statusDanger : (step.isNotExecuted ? DS.Color.statusWarning : DS.Color.statusRunning))
                                                .frame(width: 12)
                                            Text(step.title)
                                                .conversationFont(.diagnostic)
                                                .foregroundStyle(DS.Color.inkSecondary)
                                                .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            if step.isRunning, let running = runningActivity {
                                                ToolElapsedLabel(startedAt: running.startedAt ?? running.timestamp)
                                            }
                                        }
                                        if step.isFailed || step.isNotExecuted {
                                            Text(step.isNotExecuted ? "未执行 · 安全文字重试未调用工具" : (step.reason ?? "执行失败 · 展开查看详情"))
                                                .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
                                                .dsFont(.navMeta)
                                                .foregroundStyle(step.isFailed ? DS.Color.statusDanger : DS.Color.statusWarning)
                                                .padding(.leading, 18)
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.bottom, 5)
                    }

                    if !compact {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(localizedToolPills, id: \.label) { pill in
                                    HStack(spacing: 4) {
                                        Image(systemName: pill.icon)
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(statusTint.opacity(0.85))
                                        Text(pill.count > 1 ? "\(pill.label) ×\(pill.count)" : pill.label)
                                            .font(DSTypographySettings.shared.toolPillFont)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(DS.Color.canvas.opacity(0.9))
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.6)
                                    )
                                    .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: DS.Space.minTap, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(runningActivity == nil ? "工具调用，共 \(activities.count) 项" : "正在执行工具，共 \(activities.count) 项")
            .accessibilityValue("\(accessibilityOutcome)，\(isExpanded ? "已展开" : "已收起")")
            .accessibilityHint(isExpanded ? "双击收起工具记录" : "双击展开工具记录")

            if isExpanded {
                Divider()
                    .opacity(0.6)
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(DS.Color.hairline)
                        .frame(width: 1.5)
                        .padding(.leading, 9)
                        .padding(.vertical, 4)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        ForEach(visibleActivities) { activity in
                            ChatTimelineProcessTool(
                                activity: activity,
                                approval: approvalSummaries[activity.id],
                                sessionID: session,
                                isCurrentTurn: false,
                                autoExpandFailure: focusedToolRowID == "tool-\(activity.id)",
                                onOpen: { onViewFull(activity) },
                                onOpenFile: activity.fileSummary.flatMap { path in
                                    onOpenFile.map { fn in { fn(path) } }
                                }
                            )
                            .equatable()
                            .background {
                                if focusedToolRowID == "tool-\(activity.id)" {
                                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                        .fill(DS.Color.accentSoft)
                                }
                            }
                            .id("burst-item-\(activity.id)")
                        }
                        if visibleActivityCount < activities.count {
                            Button("再显示 \(min(12, activities.count - visibleActivityCount)) 项工具") {
                                visibleActivityCount += 12
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .padding(.vertical, compact ? DS.Space.xxs : 10)
        .background(allCompleted ? DS.Color.surface : DS.Color.surfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder((runningActivity != nil || failedCount > 0) ? statusTint.opacity(0.42) : DS.Color.hairline, lineWidth: DS.Border.hairline)
        )
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
    }

    private var visibleActivities: [DSHToolActivity] {
        let prefix = activities.prefix(visibleActivityCount)
        guard let focusedToolRowID,
              let activity = activities.dropFirst(visibleActivityCount).first(where: { "tool-\($0.id)" == focusedToolRowID })
        else { return Array(prefix) }
        return Array(prefix) + [activity]
    }
}

