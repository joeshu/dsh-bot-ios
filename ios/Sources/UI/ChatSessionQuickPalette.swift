import SwiftUI

/// Local composer affordance. Selection routes through the existing session dispatcher,
/// which rechecks topic/permission state rather than granting access in this view.
struct ChatSessionQuickPalette: View {
    let groups: [ChatSessionMenu.Group]
    let onDismiss: () -> Void
    let onSelect: (ChatSessionAction) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.verticalSizeClass) private var verticalSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("会话快捷入口")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭会话快捷入口")
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)

            if groups.isEmpty {
                Text("没有匹配的快捷入口")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            } else {
                ViewThatFits(in: .vertical) {
                    rows.fixedSize(horizontal: false, vertical: true)
                    ScrollView { rows }
                        .scrollDismissesKeyboard(.never)
                }
                .frame(maxHeight: verticalSize == .compact ? 104 : (dynamicType.isAccessibilitySize ? 236 : 340))
                .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.leading, 4)
                    ForEach(group.entries) { item in
                        row(item)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
    }

    private func row(_ item: ChatSessionMenu.Entry) -> some View {
        Button {
            guard item.enabled else { return }
            onSelect(item.action)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: item.icon)
                    .foregroundStyle(DSTheme.brand)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let subtitle = supportingText(for: item) {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if dynamicType.isAccessibilitySize, let command = item.command {
                        Text(command).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if !dynamicType.isAccessibilitySize, let command = item.command {
                    Text(command)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.08), in: Capsule())
                        .accessibilityHidden(true)
                }
                Image(systemName: "chevron.forward")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .opacity(item.enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .disabled(!item.enabled)
        .accessibilityIdentifier("chat.sessions.quick.\(item.action.rawValue)")
    }

    private func supportingText(for item: ChatSessionMenu.Entry) -> String? {
        if let reason = item.disabledReason { return reason }
        switch item.action {
        case .plan, .summarize: return item.subtitle
        case .model: return "仅当前话题"
        default: return nil
        }
    }
}
