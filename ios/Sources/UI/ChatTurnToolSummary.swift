import SwiftUI

struct ChatTurnToolSummary: View {
    let receipts: [DSHToolActivity]
    let onLocate: (DSHToolActivity) -> Void
    @State private var expanded = false
    @State private var visibleCount = 8

    var body: some View {
        let failed = receipts.filter { ChatToolExecutionState(phase: $0.phase) == .failed }
        let cancelled = receipts.filter { ChatToolExecutionState(phase: $0.phase) == .cancelled }.count
        let unknown = receipts.filter { ChatToolExecutionState(phase: $0.phase) == .unknown }.count
        let duration = receipts.compactMap(\.durationMs).filter { $0 >= 0 }.reduce(0) { sum, value in
            sum + min(value, Int.max - sum)
        }
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.xs) {
                    summaryButton(duration: duration, cancelled: cancelled, unknown: unknown)
                    failureButton(failed)
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 0) {
                    summaryButton(duration: duration, cancelled: cancelled, unknown: unknown)
                    failureButton(failed)
                }
            }
            if expanded {
                ForEach(Array(receipts.prefix(visibleCount))) { activity in
                    ChatTimelineCompactTool(activity: activity, approval: nil,
                                            onOpen: { onLocate(activity) }, onOpenFile: nil)
                }
                if visibleCount < receipts.count {
                    Button("显示更多工具") { visibleCount += 8 }
                        .frame(minHeight: DS.Space.minTap)
                }
            }
        }
        .padding(.horizontal, DS.Space.xs)
        .buttonStyle(.plain)
    }

    private func summaryButton(duration: Int, cancelled: Int, unknown: Int) -> some View {
        let stats = ["本轮工具 \(receipts.count) 项",
                     duration > 0 ? "累计 \(ToolIntentPresenter.formatCompactDuration(ms: duration))" : nil,
                     cancelled > 0 ? "\(cancelled) 项已取消" : nil,
                     unknown > 0 ? "\(unknown) 项未确认" : nil]
        return Button { expanded.toggle() } label: {
            Label(stats.compactMap { $0 }.joined(separator: " · "), systemImage: expanded ? "chevron.down" : "chevron.right")
                .font(.caption.weight(.medium))
                .foregroundStyle(DS.Color.inkSecondary)
                .frame(minHeight: DS.Space.minTap, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityValue(expanded ? "已展开" : "已折叠")
    }

    @ViewBuilder
    private func failureButton(_ failed: [DSHToolActivity]) -> some View {
        if let first = failed.first {
            Button { onLocate(first) } label: {
                Label("\(failed.count) 项失败", systemImage: "exclamationmark.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Color.statusDanger)
                    .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("定位第一项失败工具")
        }
    }
}
