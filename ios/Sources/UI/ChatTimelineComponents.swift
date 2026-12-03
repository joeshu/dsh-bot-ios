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
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb").accessibilityHidden(true)
                    Text("思考")
                        .font(.subheadline.weight(.semibold))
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
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ChatTimelineCompactTool: View {
    let activity: DSHToolActivity
    let approval: String?
    let onOpen: () -> Void
    let onOpenFile: (() -> Void)?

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
        .accessibilityLabel(activity.displayLabel)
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
        Label(activity.displayLabel, systemImage: activity.categoryIcon)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
    }

    private var status: some View {
        HStack(spacing: 5) {
            Image(systemName: activity.phase == "completed" ? "checkmark.circle.fill" :
                    activity.phase == "started" ? "clock" : "exclamationmark.circle")
            Text(activity.phaseLabel)
                .fontWeight(.semibold)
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
