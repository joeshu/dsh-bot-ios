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

/// Expanded only by the reader; no summaries or timing are fabricated.
struct ChatThinkingDisclosure: View {
    let content: String
    var presentationID: String = ""
    var isComplete: Bool = true
    var durationSeconds: Int? = nil
    @Environment(\.chatPresentationSession) private var session
    @ObservedObject private var presentation = ChatPresentationState.shared
    @State private var localExpanded: Bool?
    private var expanded: Bool {
        presentation.expanded(session: session, item: presentationID)
            ?? localExpanded ?? (readingMode == "detailed")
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
