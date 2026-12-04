import Foundation
import SwiftUI

/// Same ordinal as the tray; the row remains identified by its immutable event ID.
struct ChatTimelineRail<Content: View>: View {
    let number: Int?
    @ViewBuilder let content: () -> Content

    var body: some View {
        if let number {
            HStack(alignment: .top, spacing: 8) {
                Text(String(format: "%02d", number))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 4)
                    .background(DSTheme.surfaceSecondary, in: Capsule())
                    .padding(.top, 7)
                    .accessibilityLabel("第 \(number) 步")
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(alignment: .leading) {
                Rectangle().fill(Color.secondary.opacity(0.15))
                    .frame(width: 1)
                    .padding(.leading, 13)
                    .accessibilityHidden(true)
            }
        } else {
            content()
        }
    }
}

/// The active turn opens by default; explicit reader choices remain scoped to this row.
struct ChatThinkingDisclosure: View {
    let content: String
    var presentationID: String = ""
    var isComplete: Bool = true
    var durationSeconds: Int? = nil
    var isCurrentTurn: Bool = false
    @Environment(\.chatPresentationSession) private var session
    @ObservedObject private var presentation = ChatPresentationState.shared
    @State private var localExpanded: Bool?
    private var expanded: Bool {
        presentation.expanded(session: session, item: presentationID)
            ?? localExpanded ?? (isCurrentTurn || readingMode == "detailed")
    }
    @AppStorage("dsbot.timeline.readingMode") private var readingMode = "standard"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                localExpanded = !expanded
                presentation.setExpanded(localExpanded ?? false, session: session, item: presentationID)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb").accessibilityHidden(true)
                    Text(isComplete ? "思考" : "正在思考")
                        .font(.subheadline.weight(.semibold))
                    if let durationSeconds = durationSeconds ?? presentation.duration(session: session, item: presentationID) {
                        Text("\(durationSeconds) 秒").font(.caption.monospacedDigit())
                    }
                    Spacer(minLength: 3)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "已展开" : "已折叠")
            if !expanded && readingMode == "standard" && !content.isEmpty {
                Text(String(content.prefix(180)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
            if expanded {
                Text(content)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
        .background(DSTheme3.contentSecondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Full current-turn process card. The event order and result remain visible in
/// the transcript; the full audit payload stays available from the detail sheet.
struct ChatTimelineProcessTool: View {
    let activity: DSHToolActivity
    let approval: String?
    let sessionID: String
    let isCurrentTurn: Bool
    let onOpen: () -> Void
    let onOpenFile: (() -> Void)?

    @ObservedObject private var presentation = ChatPresentationState.shared
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var expanded: Bool {
        presentation.expanded(session: sessionID, item: activity.id) ?? isCurrentTurn
    }

    private var tint: Color {
        switch ChatToolExecutionState(phase: activity.phase) {
        case .preparing, .awaitingApproval, .running: DSTheme.brand
        case .succeeded: DSTheme.success
        case .failed: DSTheme.danger
        case .cancelled: DSTheme.warning
        case .unknown: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if activity.phase == "started" && !reduceMotion {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                } else {
                    Image(systemName: ChatToolExecutionState(phase: activity.phase).icon)
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
                Button(action: onOpen) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activity.displayLabel).font(.subheadline.weight(.semibold))
                        if let action = activity.actionSummary, !action.isEmpty {
                            Text(action).font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(activity.phaseLabel).font(.caption.weight(.semibold)).foregroundStyle(tint)
                    if activity.phase == "started" {
                        ToolElapsedLabel(startedAt: activity.startedAt ?? activity.timestamp)
                    } else if let duration = activity.formattedDuration {
                        Text(duration).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Button {
                    presentation.setExpanded(!expanded, session: sessionID, item: activity.id)
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "收起工具过程" : "展开工具过程")
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 52)

            if let approval, !approval.isEmpty {
                Label("审批：\(approval)", systemImage: "checkmark.shield")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 9) {
                    if !activity.arguments.isEmpty {
                        payloadSection("输入", value: activity.arguments, limit: 1_200)
                    }
                    if !activity.result.isEmpty {
                        payloadSection(activity.phase == "started" ? "已收到的输出" : "结果", value: activity.result, limit: 2_400)
                    } else if activity.phase == "started" {
                        Label("等待工具结果", systemImage: "ellipsis")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if ChatToolExecutionState(phase: activity.phase) == .unknown {
                        Label("结果回执未知", systemImage: "questionmark.circle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        Button(action: onOpen) {
                            Label("完整记录", systemImage: "doc.text.magnifyingglass")
                        }
                        if let onOpenFile {
                            Button(action: onOpenFile) { Label("打开文件", systemImage: "doc") }
                        }
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(DSTheme.brand)
                    .frame(minHeight: 44)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(DSTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.18), lineWidth: 0.8))
    }

    private func payloadSection(_ title: String, value: String, limit: Int) -> some View {
        let bounded = String(value.prefix(limit + 1))
        let truncated = bounded.count > limit
        let preview = String(bounded.prefix(limit))
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(preview + (truncated ? "\n…预览已截断，完整内容见记录" : ""))
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(DSTheme.surfacePrimary, in: RoundedRectangle(cornerRadius: 9))
        }
    }
}

struct ChatTimelineCompactTool: View {
    let activity: DSHToolActivity
    let approval: String?
    let onOpen: () -> Void
    let onOpenFile: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicType

    private var tint: Color {
        switch activity.phase {
        case "started": DSTheme.brand
        case "completed": DSTheme.success
        case "failed": DSTheme.danger
        case "cancelled": DSTheme.warning
        default: .secondary
        }
    }

    var body: some View {
        Button(action: onOpen) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    name
                    Spacer(minLength: 6)
                    status
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    name
                    status
                }
                .padding(.vertical, 6)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .background(DSTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([activity.displayLabel, activity.actionSummary].compactMap { $0 }.joined(separator: "，"))
        .accessibilityValue([activity.phaseLabel, activity.formattedDuration, approval].compactMap { $0 }.joined(separator: "，"))
        .accessibilityHint("查看工具详情")
        .contextMenu {
            Button(action: onOpen) { Label("查看工具详情", systemImage: "info.circle") }
            if let onOpenFile {
                Button(action: onOpenFile) { Label("打开工作区文件", systemImage: "doc") }
            }
        }
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(activity.displayLabel, systemImage: activity.categoryIcon)
                .font(.subheadline.weight(.medium)).foregroundStyle(.primary)
            if let summary = activity.actionSummary, !summary.isEmpty {
                Text(summary).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
            }
        }
    }

    private var status: some View {
        HStack(spacing: 5) {
            Image(systemName: ChatToolExecutionState(phase: activity.phase).icon)
            Text(activity.phaseLabel)
                .fontWeight(.semibold)
            if let duration = activity.formattedDuration { Text(duration).monospacedDigit() }
            if let approval, !approval.isEmpty {
                Image(systemName: "checkmark.shield").accessibilityHidden(true)
            }
        }
        .font(.caption)
        .foregroundStyle(tint)
    }
}

struct ChatTimelineNavigator: View {
    let position: Int
    let count: Int
    let onStep: (Int) -> Void
    let onOpenTrajectory: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if count > 1 {
                Button { onStep(position - 1) } label: {
                    Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("上一步")
                .disabled(position <= 1)
                Text("\(position)/\(count)").font(.caption.monospacedDigit().weight(.semibold))
                    .accessibilityLabel("第 \(position) 步，共 \(count) 步")
                Button { onStep(position + 1) } label: {
                    Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("下一步")
                .disabled(position >= count)
            }
            Spacer(minLength: 6)
            Button(action: onOpenTrajectory) {
                Label("运行轨迹", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(DSTheme.brand)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 44)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .background(DSTheme.surfaceSecondary.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Shared identity chrome keeps provisional and saved answers the same height.
struct ChatAssistantIdentity: View {
    let name: String
    let timestamp: Date?
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(DSTheme3.brandAdaptive)
                .frame(width: 18, height: 18).accessibilityHidden(true)
            Text(name).font(DSTypographySettings.shared.metaCaptionFont.weight(.semibold))
                .foregroundStyle(.secondary)
            if let timestamp {
                Text(timestamp.formatted(date: .omitted, time: .shortened))
                    .font(DSTypographySettings.shared.metaCaptionFont).foregroundStyle(.secondary)
            }
        }
    }
}
