import SwiftUI

/// Recovery stays compact above the keyboard. Full diagnostics are available
/// on request without turning the fixed dock into a scrolling error log.
struct ChatFlowStatusCard: View {
    let text: String
    let icon: String
    let tint: Color
    var detail: String? = nil
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var showsDetail = false
    @State private var detailSnapshot = ""

    var body: some View {
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: DS.Space.xs))
        layout {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(dynamicType.isAccessibilitySize ? 2 : 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: dynamicType.isAccessibilitySize)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(text)
            HStack(spacing: 6) {
                if let detail, !detail.isEmpty {
                    Button {
                        detailSnapshot = detail
                        showsDetail = true
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 13, weight: .medium))
                            .frame(minWidth: 26, minHeight: 24)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("查看中断原因")
                }
                if let actionTitle, let onAction {
                    Button(action: onAction) {
                        Text(actionTitle)
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 9)
                            .frame(minHeight: 24)
                            .background(DS.Color.accent.opacity(0.16), in: Capsule())
                            .overlay(Capsule().strokeBorder(DS.Color.accent.opacity(0.30), lineWidth: DS.Border.hairline))
                            .contentShape(Capsule())
                    }
                }
            }
            .foregroundStyle(DS.Color.accent)
            .buttonStyle(.plain)
        }
        .foregroundStyle(DS.Color.inkSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 3.5)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(tint.opacity(0.07))
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: DS.Border.hairline)
        }
        .dsElevation(.card)
        .padding(.horizontal, DS.Space.sm)
        .padding(.bottom, 5)
        .sheet(isPresented: $showsDetail) {
            SelectableMessageTextSheet(content: detailSnapshot, reasoning: "")
        }
        .onChange(of: showsDetail) { if !$0 { detailSnapshot = "" } }
    }
}
