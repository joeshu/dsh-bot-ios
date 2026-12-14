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
            Label {
                Text(text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: icon).foregroundStyle(tint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(text)
            HStack(spacing: DS.Space.xs) {
                if let detail, !detail.isEmpty {
                    Button {
                        detailSnapshot = detail
                        showsDetail = true
                    } label: {
                        Image(systemName: "info.circle")
                            .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("查看中断原因")
                }
                if let actionTitle, let onAction {
                    Button(action: onAction) {
                        Text(actionTitle)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10)
                            .frame(minHeight: DS.Space.minTap)
                            .background(DS.Color.surfaceElevated, in: Capsule())
                            .contentShape(Capsule())
                    }
                }
            }
            .foregroundStyle(DS.Color.accent)
            .buttonStyle(.plain)
        }
        .font(.footnote)
        .foregroundStyle(DS.Color.inkSecondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: DS.Space.minTap, alignment: .leading)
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
