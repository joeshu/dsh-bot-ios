import Foundation
import SwiftUI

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
                            .background(isSelected ? DS.Color.accent.opacity(0.08) : DS.Color.canvas.opacity(0.6))
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
    }
}

// MARK: - 2. Inline Tool Execution & PTC Dispatch Card

/// Closed cards never parse an arbitrarily large result. The full value
/// remains available for copying or opening the paginated record.
enum ToolCardPreviewSummary {
    static let parseLimit = 16 * 1024

    static func action(_ activity: DSHToolActivity) -> String? {
        guard activity.arguments.utf8.prefix(parseLimit + 1).count <= parseLimit else {
            return activity.fileSummary.map { DSPreviewUTF8.prefix($0.utf8, limit: 160) }
        }
        return activity.actionSummary
    }

    static func result(_ step: DSHToolActivity) -> String? {
        guard step.result.utf8.prefix(parseLimit + 1).count <= parseLimit else {
            return "输出较长，展开后查看预览"
        }
        return step.resultSummary
    }
}

struct ToolElapsedLabel: View {
    let startedAt: Date
    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 1)) { context in
            let runningElapsedSeconds = max(0, Int(context.date.timeIntervalSince(startedAt)))
            if runningElapsedSeconds > 0 {
                Text("\(runningElapsedSeconds)s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("已运行 \(runningElapsedSeconds) 秒")
            }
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
        switch activity.phase {
        case "started": return "gearshape.2.fill"
        case "completed": return "checkmark.circle.fill"
        case "failed": return "exclamationmark.triangle.fill"
        case "cancelled": return "xmark.circle.fill"
        default: return "wrench.and.screwdriver.fill"
        }
    }

    private var statusTint: Color {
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
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let actionSummary = ToolCardPreviewSummary.action(activity) {
                let openablePath = (isFileTool && activity.phase == "completed") ? (workspacePathSummary ?? actionSummary) : nil
                if let openablePath, let onOpenFile {
                    Button {
                        onOpenFile(openablePath)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: activity.categoryIcon)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(DS.Color.accent)
                            Text(actionSummary)
                                .font(DSTypographySettings.shared.metaCaptionFont.monospaced())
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
                            .font(DSTypographySettings.shared.metaCaptionFont.monospaced())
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
                DisclosureGroup("查看时间与结果", isExpanded: $showsDetails) {
                    // Construct the async preview only when the user opens this card.
                    if showsDetails {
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
        .background(Color.secondary.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))

    }
}

// MARK: - 2b. Collapsed Consecutive Tool Burst Card

public struct DSHToolBurstCard: View {
    let activities: [DSHToolActivity]
    let onViewFull: (DSHToolActivity) -> Void
    let onOpenFile: ((String) -> Void)?
    let compactLive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false
    @State private var visibleActivityCount = 12

    public init(
        activities: [DSHToolActivity],
        onViewFull: @escaping (DSHToolActivity) -> Void,
        onOpenFile: ((String) -> Void)? = nil,
        compactLive: Bool = false
    ) {
        self.activities = activities
        self.onViewFull = onViewFull
        self.onOpenFile = onOpenFile
        self.compactLive = compactLive
    }

    private var runningActivity: DSHToolActivity? {
        activities.last(where: { $0.phase == "started" })
    }

    private var completedCount: Int {
        activities.filter { $0.phase == "completed" }.count
    }

    private var failedCount: Int { activities.filter { $0.phase == "failed" }.count }
    private var cancelledCount: Int { activities.filter { $0.phase == "cancelled" }.count }
    private var unknownCount: Int {
        activities.filter { !["started", "completed", "failed", "cancelled"].contains($0.phase) }.count
    }

    private var allCompleted: Bool { !activities.isEmpty && completedCount == activities.count }
    private var outcomeSummary: String {
        if allCompleted { return "全部成功" }
        return [(completedCount, "成功"), (failedCount, "失败"), (cancelledCount, "取消"), (unknownCount, "未确认")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
            .joined(separator: " · ")
    }

    private func stepTint(_ step: DSHToolActivity) -> Color {
        switch step.phase {
        case "started": return DS.Color.accent
        case "completed": return DS.Color.statusSuccess
        case "failed": return DS.Color.statusDanger
        default: return .secondary
        }
    }

    private func stepIcon(_ step: DSHToolActivity) -> String {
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

    private var recentActionSteps: [DSHToolActivity] {
        if compactLive {
            // While the turn runs, keep one preview lane instead of growing a new card
            // for every call. Prefer the active call, then the latest received result.
            if let item = runningActivity ?? activities.last { return [item] }
            return []
        }
        let withSummary = activities.suffix(12).filter { !$0.arguments.isEmpty || $0.fileSummary?.isEmpty == false }
        if !withSummary.isEmpty {
            return Array(withSummary.suffix(3))
        }
        return Array(activities.suffix(2))
    }

    private var totalDurationLabel: String? {
        let total = activities.compactMap(\.durationMs).reduce(0, +)
        guard total > 0 else { return nil }
        if total < 1_000 { return "累计 \(total)ms" }
        return String(format: "累计 %.1fs", Double(total) / 1_000.0)
    }

    private var statusTint: Color {
        if runningActivity != nil { return DS.Color.accent }
        if failedCount > 0 && completedCount == 0 { return DS.Color.statusDanger }
        if failedCount > 0 || cancelledCount > 0 || unknownCount > 0 { return DS.Color.statusWarning }
        return allCompleted ? DS.Color.statusSuccess : .secondary
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        if runningActivity != nil && !reduceMotion {
                            ProgressView().controlSize(.small).accessibilityHidden(true)
                        } else {
                            Image(systemName: runningActivity != nil ? "gearshape" : allCompleted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(statusTint)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            if let running = runningActivity {
                                Text("正在\(running.displayLabel)")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                HStack(spacing: 6) {
                                    Text("第 \(activities.count) 步")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    ToolElapsedLabel(startedAt: running.timestamp)
                                }
                            } else {
                                Text(compactLive && activities.count == 1
                                     ? (activities.first?.displayLabel ?? "工具调用")
                                     : "工具调用 · \(activities.count) 项")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(outcomeSummary)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(statusTint)
                                if let duration = totalDurationLabel {
                                    Text(duration).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }

                    if !isExpanded && !recentActionSteps.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(recentActionSteps) { step in
                                VStack(alignment: .leading, spacing: 1.5) {
                                    HStack(spacing: 5) {
                                        Image(systemName: stepIcon(step))
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(stepTint(step))
                                            .frame(width: 11)
                                        Text(step.displayLabel)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        if let summary = ToolCardPreviewSummary.action(step) {
                                            Text(summary)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(.primary.opacity(0.84))
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                        Spacer(minLength: 4)
                                        if let dur = step.formattedDuration {
                                            Text(dur)
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    if let resSummary = ToolCardPreviewSummary.result(step) {
                                        HStack(spacing: 4) {
                                            Text("↳")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(step.phase == "failed" ? DS.Color.statusDanger : Color.secondary.opacity(0.65))
                                                .padding(.leading, 14)
                                            Text(resSummary)
                                                .font(.system(size: 10))
                                                .foregroundStyle(step.phase == "failed" ? DS.Color.statusDanger : Color.secondary)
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
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }

                    if !compactLive {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(toolSummaryPills, id: \.name) { pill in
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(statusTint.opacity(0.8))
                                            .frame(width: 5, height: 5)
                                        Text(pill.count > 1 ? "\(pill.name) ×\(pill.count)" : pill.name)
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "已展开" : "已收起")

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(activities.prefix(visibleActivityCount))) { activity in
                        DSHToolActivityCard(
                            activity: activity,
                            onViewFull: { onViewFull(activity) },
                            onOpenFile: onOpenFile
                        )
                    }
                    if visibleActivityCount < activities.count {
                        Button("再显示 \(min(12, activities.count - visibleActivityCount)) 项工具") {
                            visibleActivityCount += 12
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(DS.Color.surface.opacity(0.75))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(statusTint.opacity(0.24), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))

    }
}

// MARK: - 2c. Isolated High-Frequency Streaming Turn Row

// Purely a presentation filter. No marker dispatches a skill or proves it ran.
enum DSChatControlText {
    static func assistantDisplay(_ raw: String, live: Bool = false) -> String {
        guard raw.contains("<skill") || raw.contains("</skill>") else { return raw }
        var output: [String] = []
        var markerBody: [String]?
        var fence: (Character, Int)?
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = trimmed.first, marker == "`" || marker == "~" {
                let length = trimmed.prefix(while: { $0 == marker }).count
                if length >= 3 {
                    if let current = fence {
                        if current.0 == marker, length >= current.1,
                           String(trimmed.dropFirst(length)).trimmingCharacters(in: .whitespaces).isEmpty { fence = nil }
                    } else {
                        fence = (marker, length)
                    }
                    output.append(line)
                    continue
                }
            }
            if fence != nil {
                output.append(line)
            } else if trimmed == "</skill>" {
                if let body = markerBody { output.append(contentsOf: visibleBody(body)) }
                markerBody = nil
            } else if trimmed.range(of: #"^<skill tool="[a-zA-Z0-9_.-]+">$"#, options: .regularExpression) != nil {
                if let body = markerBody { output.append(contentsOf: visibleBody(body)) }
                markerBody = []
            } else if trimmed.range(of: #"^<skill:\s*[a-zA-Z0-9_.-]+>$"#, options: .regularExpression) != nil {
                continue
            } else if markerBody != nil {
                markerBody?.append(line)
            } else if live, trimmed.hasPrefix("<skill"), !trimmed.contains(">") {
                continue
            } else {
                output.append(line)
            }
        }
        if let body = markerBody { output.append(contentsOf: visibleBody(body)) }
        return output.joined(separator: "\n")
    }

    private static func visibleBody(_ lines: [String]) -> [String] {
        let prose = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if prose.lowercased().hasPrefix("loading "),
           prose.lowercased().contains(" skill") || prose.count < 20 { return [] }
        return lines
    }
}

private struct StreamingTextSegmentCard: View {
    let rawText: String
    let fullTurnText: String
    let stableBlocks: [String]
    let liveTail: String
    let isComplete: Bool
    let controlTextFiltered: Bool
    let phaseAccent: Color
    var onSelectToSteer: ((String) -> Void)? = nil

    private func inlineMarkdownText(_ raw: String) -> Text {
        let cursor = isComplete ? Text("") : Text(" ▎").foregroundColor(phaseAccent)
        if let attr = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(attr) + cursor
        }
        return Text(raw) + cursor
    }

    @ViewBuilder
    private var evolvingTail: some View {
        switch controlTextFiltered ? StreamingMarkdownPresentation.Tail.plain(liveTail)
                                   : StreamingMarkdownPresentation.classify(liveTail) {
        case .inline(let text):
            inlineMarkdownText(text)
                .font(DSTypographySettings.shared.chatBodyFont)
                .lineSpacing(DSTypographySettings.shared.lineSpacing)
                .textSelection(.enabled)
        case .plain(let text):
            (Text(verbatim: text) + (isComplete ? Text("") : Text(" ▎").foregroundColor(phaseAccent)))
                .font(DSTypographySettings.shared.chatBodyFont)
                .lineSpacing(DSTypographySettings.shared.lineSpacing)
                .textSelection(.enabled)
        case .code(let code):
            // Zero-jump unified code shell matching DSMarkdownText.codeBlockView
            let lineCount = max(1, code.body.components(separatedBy: .newlines).count)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.caption2)
                        Text(code.language.isEmpty ? "CODE" : code.language.uppercased())
                            .font(.caption2.weight(.semibold))
                        Text("· \(lineCount) 行 · 生成中")
                            .font(DS.Font.microBadge)
                            .foregroundStyle(DS.Color.statusRunning)
                    }
                    .foregroundStyle(DS.Color.inkSecondary)
                    Spacer()
                }
                .frame(minHeight: 20)
                Divider().opacity(0.45)
                if !code.body.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(verbatim: code.body)
                            .font(DSTypographySettings.shared.codeBlockFont)
                            .lineSpacing(2)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(DS.Space.sm)
            .background(DS.Color.codeSurface)
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
            )
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ForEach(stableBlocks.indices, id: \.self) { index in
                DSMarkdownText(stableBlocks[index]).equatable()
            }
            if !liveTail.isEmpty {
                evolvingTail
                    .foregroundStyle(DS.Color.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        #if canImport(UIKit)
        .contextMenu {
            if let onSelectToSteer, !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    let snippet = String(rawText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
                    onSelectToSteer(snippet)
                    DSHaptics.impact(.soft)
                } label: {
                    Label("引用此句插话", systemImage: "arrow.triangle.turn.up.right.circle")
                }
            }
            Button {
                UIPasteboard.general.string = rawText
                DSHaptics.impact(.light)
            } label: {
                Label("复制本段内容", systemImage: "doc.on.doc")
            }
            if fullTurnText != rawText && !fullTurnText.isEmpty {
                Button {
                    UIPasteboard.general.string = DSChatControlText.assistantDisplay(fullTurnText, live: !isComplete)
                    DSHaptics.impact(.light)
                } label: {
                    Label("复制整轮已生成内容", systemImage: "doc.on.doc.fill")
                }
            }
        }
        #endif
    }
}

/// Keeps a periodic clock's invalidations out of the streaming message and
/// its interleaved timeline of text, reasoning, and tool cards.
struct StreamingTurnTelemetry: View {
    let startedAt: Date?
    let firstResponseMs: Int?
    let outputBytes: Int
    let reasoningBytes: Int
    let bytesPerSecond: Int

    var body: some View {
        if let startedAt {
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                summary(elapsed: max(0, Int(context.date.timeIntervalSince(startedAt))))
            }
        } else {
            summary(elapsed: 0)
        }
    }

    @ViewBuilder
    private func summary(elapsed: Int) -> some View {
        let parts = parts(elapsed: elapsed)
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(parts.joined(separator: "，"))
        }
    }

    private func parts(elapsed: Int) -> [String] {
        var values: [String] = []
        if let firstResponseMs {
            values.append(firstResponseMs >= 1_000
                ? String(format: "首响应 %.1f 秒", Double(firstResponseMs) / 1_000)
                : "首响应 \(firstResponseMs) 毫秒")
        }
        if bytesPerSecond > 0 { values.append("平均 \(size(bytesPerSecond))/秒") }
        if outputBytes > 0 { values.append("正文 \(size(outputBytes))") }
        else if reasoningBytes > 0 { values.append("思考 \(size(reasoningBytes))") }
        if elapsed >= 2 { values.append("已用 \(elapsed) 秒") }
        return values
    }

    private func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        return String(format: "%.1f KiB", Double(bytes) / 1024)
    }
}

public struct StreamingTurnRow: View {
    let botName: String
    @ObservedObject var liveStream: StreamingTurnState
    let activeTurnActivities: [DSHToolActivity]
    let showsOnlyPendingText: Bool
    let showsBotIdentity: Bool
    let onViewToolFull: ((DSHToolActivity) -> Void)?
    let onOpenFile: ((String) -> Void)?
    let onSelectToSteer: ((String) -> Void)?
    let onStreamGrowth: () -> Void

    @State private var lastProgressDate: Date = Date()

    public init(
        botName: String,
        liveStream: StreamingTurnState,
        activeTurnActivities: [DSHToolActivity] = [],
        showsOnlyPendingText: Bool = false,
        showsBotIdentity: Bool = true,
        onViewToolFull: ((DSHToolActivity) -> Void)? = nil,
        onOpenFile: ((String) -> Void)? = nil,
        onSelectToSteer: ((String) -> Void)? = nil,
        onStreamGrowth: @escaping () -> Void
    ) {
        self.botName = botName
        self.liveStream = liveStream
        self.activeTurnActivities = activeTurnActivities
        self.showsOnlyPendingText = showsOnlyPendingText
        self.showsBotIdentity = showsBotIdentity
        self.onViewToolFull = onViewToolFull
        self.onOpenFile = onOpenFile
        self.onSelectToSteer = onSelectToSteer
        self.onStreamGrowth = onStreamGrowth
    }

    private var phaseAccent: Color {
        switch liveStream.phase {
        case .thinking: return .indigo
        case .preparingTool, .toolRunning: return DS.Color.statusRunning
        case .awaitingApproval, .cancelling: return .orange
        case .connecting, .generating: return DS.Color.accent
        }
    }

    private var streamHeader: some View {
        ChatAssistantIdentity(name: botName, timestamp: liveStream.startedAt)
    }

    public var body: some View {
        if !showsOnlyPendingText || !liveStream.segments.isEmpty {
            provisionalTimeline
        }
    }

    private var provisionalTimeline: some View {
        let activitiesByID = Dictionary(activeTurnActivities.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return VStack(alignment: .leading, spacing: 9) {
            if let steer = liveStream.recentSteerNote, !steer.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("已插话引导：\(steer)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            }

            if showsBotIdentity { streamHeader }

            // Chronological interleaved timeline: thinking -> speech -> toolGroup -> thinking -> speech ...
            if !liveStream.segments.isEmpty {
                ForEach(liveStream.segments) { segment in
                    switch segment.kind {
                    case .thinking(let text, let isComplete, let durationSeconds):
                        ChatThinkingDisclosure(
                            content: text,
                            presentationID: liveStream.presentationID(for: segment),
                            isComplete: isComplete,
                            durationSeconds: durationSeconds,
                            isCurrentTurn: true
                        )
                    case .text(let rawText, let blocks, let tail, let isComplete):
                        let visible = DSChatControlText.assistantDisplay(rawText, live: !isComplete)
                        if !visible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let filtered = visible != rawText
                            StreamingTextSegmentCard(
                                rawText: visible,
                                fullTurnText: liveStream.content,
                                stableBlocks: filtered ? (isComplete ? [visible] : []) : blocks,
                                liveTail: filtered ? (isComplete ? "" : visible) : tail,
                                isComplete: isComplete,
                                controlTextFiltered: filtered,
                                phaseAccent: phaseAccent,
                                onSelectToSteer: onSelectToSteer
                            )
                        }
                    case .toolGroup(let callIds):
                        let items = callIds.compactMap { activitiesByID[$0] }
                        if !items.isEmpty {
                            ChatParallelToolClusterView(
                                activities: items,
                                sessionID: liveStream.sessionId,
                                isCurrentTurn: true,
                                onOpen: { activity in onViewToolFull?(activity) },
                                onOpenFile: onOpenFile
                            )
                        }
                    }
                }
            }

            // Live tool draft / approval indicator appears at the chronological bottom where the next tool will run,
            // suppressed when an in-place running tool card is already visible in `segments`.
            let hasVisibleRunningToolCard: Bool = {
                guard case .toolRunning = liveStream.phase else { return false }
                return liveStream.segments.contains { segment in
                    guard case .toolGroup(let identifiers) = segment.kind else { return false }
                    return identifiers.contains { activitiesByID[$0]?.phase == "started" }
                }
            }()
            if let toolSummary = liveStream.liveToolSummary, !toolSummary.isEmpty, !hasVisibleRunningToolCard {
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(phaseAccent)
                        .frame(width: 2.5, height: 18)
                    Image(systemName: liveStream.phase.icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(phaseAccent)
                    Text(toolSummary)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.88))
                        .lineLimit(2)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(phaseAccent.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(phaseAccent.opacity(0.20), lineWidth: 0.65)
                )
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            // Stall & Resume Clarity: isolated 1s timer only shown when >8s silent
            StreamStallNoticeRow(lastProgressDate: lastProgressDate)
        }
        .padding(.vertical, DS.Space.xs)
        .onChange(of: liveStream.contentByteCount) { _ in
            lastProgressDate = Date()
            onStreamGrowth()
        }
        .onChange(of: liveStream.reasoningByteCount) { _ in
            lastProgressDate = Date()
            onStreamGrowth()
        }
        .onChange(of: liveStream.segments.count) { _ in
            onStreamGrowth()
        }
        .onChange(of: liveStream.liveToolSummary) { _ in
            onStreamGrowth()
        }
        .onChange(of: activeTurnActivities.map { $0.id + ":" + $0.phase }) { _ in
            onStreamGrowth()
        }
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
            return ("红队演练", .red)
        }
        if lower == "python_exec" || lower == "run_code" || lower == "python_job_start" || lower == "terminal_exec" {
            return ("代码/命令执行", .orange)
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
            if approval.tool.lowercased() == "terminal_exec" {
                Text("Bot 生成的每条命令都需单独批准；「沙盒免打扰」不会跳过终端审批。请完整检查下方命令。")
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
            if (riskTier == .l1ScopedMutation && onApproveSessionLease != nil)
                || (riskTier != .l2HighRiskSupplyChain && canUpgradeToSandboxAuto && onApproveAndTrustSandbox != nil) {
                DisclosureGroup("其他审批选项") {
                    if riskTier == .l1ScopedMutation, let onApproveSessionLease {
                        DSActionButton("本会话信任该工具（30 分钟 · 限当前工作区）", icon: "lock.shield.fill", variant: .glass) {
                            onApproveSessionLease()
                        }
                    } else if let onApproveAndTrustSandbox {
                        DSActionButton("批准并将本 Bot 切至「沙盒免打扰」", icon: "bolt.shield.fill", variant: .glass) {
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
private struct StreamStallNoticeRow: View {
    let lastProgressDate: Date

    var body: some View {
        TimelineView(.periodic(from: lastProgressDate, by: 2)) { context in
            let silent = Int(context.date.timeIntervalSince(lastProgressDate))
            if silent >= 8 {
                HStack(spacing: DS.Space.xs) {
                    Circle()
                        .fill(DS.Color.statusWarning)
                        .frame(width: 5, height: 5)
                    Text(silent >= 20 ? "连接保持中 · 距上次响应 \(silent)s（可检查网络或停止）" : "等待模型响应 · \(silent)s")
                        .font(DS.Font.metaMono)
                        .foregroundStyle(DS.Color.inkTertiary)
                }
                .padding(.top, 2)
                .accessibilityLabel("已等待模型响应 \(silent) 秒")
            }
        }
    }
}

/// DesignSystem 4.0 Thumb-Zone Bottom Approval & Question Dock.
/// Anchored directly above the composer so readers inspecting history can approve/deny
/// without scrolling the transcript or losing context. Zero height when idle.
struct BottomApprovalDockView: View {
    let approvals: [PendingApproval]
    let questions: [PendingDSHQuestion]
    let onRespondApproval: (PendingApproval, Bool) -> Void
    let onApproveAndTrustSandbox: (PendingApproval) -> Void
    let onApproveSessionLease: (PendingApproval) -> Void
    let onSubmitQuestion: (PendingDSHQuestion, [String: String]) -> Void
    let onOpenFullSheet: () -> Void

    @State private var selectedIndex: Int = 0
    @State private var isCollapsed: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Color.statusWarning)
                Text(approvals.isEmpty ? "等待回答（\(questions.count) 项）· 点此展开" : "等待审批（\(approvals.count) 项）· 点此处理")
                    .font(.system(size: 12.5, weight: .semibold))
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
        .buttonStyle(.plain)
        .frame(minHeight: DS.Space.minTap)
    }

    @ViewBuilder
    private var expandedDock: some View {
        let clamped = min(max(0, selectedIndex), max(0, totalCount - 1))
        if clamped < approvals.count {
            approvalDockCard(approvals[clamped], index: clamped)
        } else if (clamped - approvals.count) < questions.count {
            questionDockCard(questions[clamped - approvals.count], index: clamped)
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
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(DS.Color.inkPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if totalCount > 1 {
                    HStack(spacing: 2) {
                        Button {
                            selectedIndex = max(0, index - 1)
                        } label: {
                            Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                                .frame(width: 24, height: 24)
                        }
                        .disabled(index <= 0)
                        Text("\(index + 1)/\(totalCount)")
                            .font(DS.Font.microBadge)
                            .foregroundStyle(DS.Color.inkSecondary)
                        Button {
                            selectedIndex = min(totalCount - 1, index + 1)
                        } label: {
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                                .frame(width: 24, height: 24)
                        }
                        .disabled(index >= totalCount - 1)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(reduceMotion ? nil : DS.Motion.dock) {
                        isCollapsed = true
                    }
                    DSHaptics.impact(.soft)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.Color.inkTertiary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起审批面板")
            }

            // Bounded inspectable preview (never blind approval)
            VStack(alignment: .leading, spacing: 3) {
                if isCodeLike {
                    HStack {
                        Text(approval.tool.lowercased() == "terminal_exec"
                             ? "终端命令需逐条批准（免打扰不会跳过）"
                             : "隔离 Python Worker 执行 · 请核对源码")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.Color.inkSecondary)
                        Spacer()
                        Button("全屏审阅", action: onOpenFullSheet)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.Color.accent)
                            .buttonStyle(.plain)
                    }
                } else {
                    Text(approval.confirmationReason)
                        .font(.system(size: 11))
                        .foregroundStyle(DS.Color.inkSecondary)
                        .lineLimit(1)
                }

                ScrollView(.vertical, showsIndicators: true) {
                    Text(approval.summary)
                        .font(.system(size: 11.5, design: .monospaced))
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

            // Thumb-zone action row
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.xs) {
                    Button {
                        DSHaptics.impact(.medium)
                        onRespondApproval(approval, false)
                    } label: {
                        Text("拒绝")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.Color.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(DS.Color.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: DS.Space.minTap)

                    Button {
                        DSHaptics.impact(.medium)
                        onRespondApproval(approval, true)
                    } label: {
                        Text(isL2 ? "确认批准 [L2]" : "仅本次允许")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(isL2 ? DS.Color.statusDanger : DS.Color.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: DS.Space.minTap)

                    if !isL2 && approval.tool.lowercased() != "terminal_exec" {
                        Menu {
                            if tier == .l1ScopedMutation {
                                Button("本会话信任该工具（30 分钟）") {
                                    onApproveSessionLease(approval)
                                }
                            }
                            Button("批准并切至「沙盒免打扰」") {
                                onApproveAndTrustSandbox(approval)
                            }
                            Button("查看完整审批详情", action: onOpenFullSheet)
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DS.Color.inkSecondary)
                                .frame(width: 36, height: 36)
                                .background(DS.Color.surface, in: Circle())
                                .overlay(Circle().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                        }
                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                        .accessibilityLabel("更多审批选项")
                    }
                }

                VStack(spacing: DS.Space.xs) {
                    DSActionButton(isL2 ? "确认批准 [L2]" : "仅本次允许", variant: isL2 ? .dangerL2 : .prominent) {
                        onRespondApproval(approval, true)
                    }
                    DSActionButton("拒绝", variant: .glass) {
                        onRespondApproval(approval, false)
                    }
                }
            }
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
    }

    private func questionDockCard(_ question: PendingDSHQuestion, index: Int) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack {
                Label("待回答问题", systemImage: "questionmark.bubble.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Color.accent)
                Spacer()
                Button {
                    withAnimation(reduceMotion ? nil : DS.Motion.dock) { isCollapsed = true }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.Color.inkTertiary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
            DSHUserQuestionCard(request: question) { answers in
                onSubmitQuestion(question, answers)
            }
        }
        .padding(DS.Space.sm)
        .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.accent.opacity(0.35), lineWidth: DS.Border.hairline)
        )
    }
}

// MARK: - 5. Create Bot / Group Sheet

public enum CreateBotInitialKind: String, Identifiable {
    case standard
    case group
    case privateSpace

    public var id: String { rawValue }
}

public struct CreateBotSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var host: LocalAgentHost
    @State private var name = ""
    @State private var roleLabel = ""
    @State private var model = ModelProvider.defaultModel
    @State private var systemPrompt = ""
    @State private var isPrivate: Bool
    @State private var isGroup: Bool
    @State private var permissionMode = "ask"
    @State private var agentPreset = "standard"
    @State private var redteamToolsEnabled = false
    @State private var redteamWriteEnabled = false
    @State private var redteamSensitiveDataEnabled = false

    public init(host: LocalAgentHost, initialKind: CreateBotInitialKind = .standard) {
        self.host = host
        _isGroup = State(initialValue: initialKind == .group)
        _isPrivate = State(initialValue: initialKind == .privateSpace)
    }

    private static let presets: [(title: String, icon: String, role: String, model: String, prompt: String)] = [
        ("代码架构师", "cpu.fill", "架构设计与代码审查", ModelProvider.thinkingModel, "你是资深软件架构师，先给出清晰结论，再提供可验证的代码与边界风险分析。"),
        ("研报分析师", "doc.text.magnifyingglass", "资料提炼与结构化研报", ModelProvider.thinkingModel, "你擅长将长文档和网页信息提炼为结构化研报，区分事实、推断与待核查项。"),
        ("英文润色", "character.book.closed.fill", "地道学术与商务英文润色", ModelProvider.defaultModel, "你负责将中英文内容润色为自然地道的表达，并简要列出关键修改理由。"),
        ("红队评测", "shield.lefthalf.filled", "提示词安全与边界评测", ModelProvider.thinkingModel, "你负责评估系统提示词与安全策略的鲁棒性，输出客观复现步骤与修复建议。"),
        ("日常翻译", "globe.asia.australia.fill", "中英日精准互译", ModelProvider.defaultModel, "请准确自然地翻译用户输入，保留专业术语与排版格式。")
    ]

    private func redteamPresetAllowed(_ preset: DSHAgentPresetOption) -> Bool {
        preset.isAvailable && !isPrivate && host.redteamModeEnabled && redteamToolsEnabled
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("快捷角色模板") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Self.presets, id: \.title) { preset in
                                let isChosen = name == preset.title
                                Button {
                                    name = preset.title
                                    roleLabel = preset.role
                                    model = preset.model
                                    systemPrompt = preset.prompt
                                    DSHaptics.impact(.light)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Image(systemName: preset.icon)
                                                .foregroundStyle(isChosen ? DS.Color.onAccent : DS.Color.accent)
                                            Text(preset.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(isChosen ? DS.Color.onAccent : .primary)
                                        }
                                        Text(preset.role)
                                            .font(.caption2)
                                            .foregroundStyle(isChosen ? DS.Color.onAccent.opacity(0.85) : .secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(isChosen ? DS.Color.accent : DS.Color.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section("身份与模型配置") {
                    TextField("名称（如 研报助手）", text: $name)
                    TextField("职责描述", text: $roleLabel)
                    ModelSelectionView(host: host, model: $model)
                    Picker("DSH Agent 模式", selection: $agentPreset) {
                        ForEach(host.dshAgentPresets) { preset in
                            let allowed = preset.id == "redteam" ? redteamPresetAllowed(preset) : preset.isAvailable
                            Text(allowed ? preset.name : "\(preset.name)（不可用/未授权）")
                                .tag(preset.id)
                                .disabled(!allowed)
                        }
                    }
                    .onAppear {
                        if let defaultPreset = host.dshAgentPresets.first(where: { $0.id == host.defaultAgentPreset }),
                           defaultPreset.isAvailable,
                           (defaultPreset.id != "redteam" || redteamPresetAllowed(defaultPreset)) {
                            agentPreset = host.defaultAgentPreset
                        }
                    }
                    if let currentPreset = host.dshAgentPresets.first(where: { $0.id == agentPreset }),
                       !currentPreset.description.isEmpty {
                        Text(currentPreset.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("系统提示词（可选）") {
                    TextEditor(text: $systemPrompt)
                        .frame(minHeight: 72)
                }
                Section("权限预设与空间隔离") {
                    Picker("审批档位", selection: $permissionMode) {
                        Text("只读保护").tag("readOnly")
                        Text("标准审批").tag("ask")
                        Text("沙盒免打扰").tag("autoReview")
                    }
                    Toggle("创建群会话与共享待办", isOn: $isGroup)
                        .onChange(of: isGroup) { v in if v { isPrivate = false } }
                    Toggle("锁定私密会话（面容解锁，Web 隔离）", isOn: $isPrivate)
                        .onChange(of: isPrivate) { v in
                            if v {
                                isGroup = false
                                redteamToolsEnabled = false
                                redteamWriteEnabled = false
                                redteamSensitiveDataEnabled = false
                            }
                        }
                }
                if host.redteamStatus.installed {
                    Section("dsh-purge-safe 工具授权") {
                        Toggle("允许本 Bot 调用红队工具", isOn: $redteamToolsEnabled)
                            .onChange(of: redteamToolsEnabled) { enabled in
                                if !enabled {
                                    redteamWriteEnabled = false
                                    redteamSensitiveDataEnabled = false
                                }
                            }
                        Toggle("允许写入红队演练台", isOn: $redteamWriteEnabled)
                            .disabled(!redteamToolsEnabled)
                        Toggle("允许敏感工具（凭据 / 入口 / WebShell / 隧道 / PoC / 探测 / 清理）", isOn: $redteamSensitiveDataEnabled)
                            .disabled(!redteamToolsEnabled)
                        Text("敏感工具仍按上方审批策略确认；只读模式禁止写入。私密会话不能授权红队工具。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .disabled(isPrivate || !host.redteamModeEnabled)
                }
            }
            .navigationTitle("新建智能体 / 群聊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("创建") {
                        host.addBot(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            roleLabel: roleLabel.isEmpty ? "自定义智能体" : roleLabel,
                            model: model,
                            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
                            isPrivate: isPrivate,
                            isGroup: isGroup,
                            permissionMode: permissionMode,
                            agentPreset: agentPreset,
                            redteamToolsEnabled: redteamToolsEnabled,
                            redteamWriteEnabled: redteamWriteEnabled,
                            redteamSensitiveDataEnabled: redteamSensitiveDataEnabled
                        )
                        DSHaptics.notify(.success)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - 6. Edit Bot Sheet

public struct EditBotSheet: View {
    @Environment(\.dismiss) private var dismiss
    let bot: BotProfile
    @ObservedObject var host: LocalAgentHost
    @State private var name: String
    @State private var roleLabel: String
    @State private var model: String
    @State private var systemPrompt: String
    @State private var permissionMode: String
    @State private var agentPreset: String
    @State private var reasoningEffort: String
    @State private var redteamToolsEnabled: Bool
    @State private var redteamWriteEnabled: Bool
    @State private var redteamSensitiveDataEnabled: Bool

    @MainActor
    public init(bot: BotProfile, host: LocalAgentHost) {
        self.bot = bot
        self.host = host
        _name = State(initialValue: bot.name)
        _roleLabel = State(initialValue: bot.roleLabel)
        _model = State(initialValue: host.modelSelection(bot.model))
        _systemPrompt = State(initialValue: bot.systemPrompt)
        _permissionMode = State(initialValue: bot.permissionMode)
        _agentPreset = State(initialValue: bot.agentPreset)
        _reasoningEffort = State(initialValue: bot.reasoningEffort)
        _redteamToolsEnabled = State(initialValue: bot.redteamToolsEnabled)
        _redteamWriteEnabled = State(initialValue: bot.redteamWriteEnabled)
        _redteamSensitiveDataEnabled = State(initialValue: bot.redteamSensitiveDataEnabled)
    }

    private var redteamPresetAllowed: Bool {
        !bot.isPrivate && host.redteamModeEnabled && redteamToolsEnabled
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("智能体信息") {
                    TextField("名称", text: $name)
                    TextField("职责描述", text: $roleLabel)
                    ModelSelectionView(host: host, model: $model, endpointURL: host.effectiveApiBaseURL(for: bot))
                    Picker("推理等级", selection: $reasoningEffort) {
                        Text("低（快速）").tag("low")
                        Text("中（均衡）").tag("medium")
                        Text("高（深度）").tag("high")
                    }
                    Picker("DSH Agent 模式", selection: $agentPreset) {
                        ForEach(host.dshAgentPresets) { preset in
                            let allowed = preset.isAvailable && (preset.id != "redteam" || redteamPresetAllowed)
                            Text(allowed ? preset.name : "\(preset.name)（不可用/未授权）")
                                .tag(preset.id)
                                .disabled(!allowed)
                        }
                        if !host.dshAgentPresets.contains(where: { $0.id == agentPreset }) {
                            Text(host.agentPresetName(agentPreset)).tag(agentPreset)
                        }
                    }
                    .disabled(host.isBotStreaming(bot.id))
                    Text("支持随时无损切换模式（保留全部聊天历史，下轮发送自动热切换 DSH 工具与引擎配置）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("审批档位（三档治理）") {
                    Picker("工具审批档位", selection: $permissionMode) {
                        Text("只读保护").tag("readOnly")
                        Text("标准审批").tag("ask")
                        Text("沙盒免打扰").tag("autoReview")
                    }
                    Text("• 只读保护：拦截全部写入、删除、终端变更与代码执行。\n• 标准审批：写入、删除、终端、Python、联网与红队工具逐次人工确认。\n• \(BotProfile.sandboxQuietApprovalHelp)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if host.redteamStatus.installed {
                    Section("dsh-purge-safe 工具授权") {
                        Toggle("允许本 Bot 调用红队工具", isOn: $redteamToolsEnabled)
                            .onChange(of: redteamToolsEnabled) { enabled in
                                if !enabled {
                                    redteamWriteEnabled = false
                                    redteamSensitiveDataEnabled = false
                                }
                            }
                        Toggle("允许写入红队演练台", isOn: $redteamWriteEnabled)
                            .disabled(!redteamToolsEnabled)
                        Toggle("允许敏感工具（凭据 / 入口 / WebShell / 隧道 / PoC / 探测 / 清理）", isOn: $redteamSensitiveDataEnabled)
                            .disabled(!redteamToolsEnabled)
                        Text("敏感工具要求独立授权；每次询问策略会逐次审批写入和敏感操作，自动审查策略会逐次审批敏感操作。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .disabled(bot.isPrivate || !host.redteamModeEnabled || host.isBotStreaming(bot.id))
                }
                Section("系统提示词（人设与指令）") {
                    TextEditor(text: $systemPrompt)
                        .frame(minHeight: 84)
                }
            }
            .navigationTitle("编辑 \(bot.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        host.updateBot(
                            id: bot.id,
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            roleLabel: roleLabel.trimmingCharacters(in: .whitespacesAndNewlines),
                            model: model,
                            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
                            permissionMode: permissionMode,
                            agentPreset: agentPreset,
                            reasoningEffort: reasoningEffort,
                            redteamToolsEnabled: redteamToolsEnabled,
                            redteamWriteEnabled: redteamWriteEnabled,
                            redteamSensitiveDataEnabled: redteamSensitiveDataEnabled
                        )
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
