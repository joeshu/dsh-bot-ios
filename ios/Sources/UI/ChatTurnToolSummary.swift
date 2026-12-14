import SwiftUI

struct ChatTurnToolSummary: View {
    let receipts: [DSHToolActivity]
    var isStreaming: Bool = false
    var supersededByWorklog: Bool = false
    let onLocate: (DSHToolActivity) -> Void
    @State private var expanded = false
    @State private var visibleCount = 8

    static func orderedReceipts(_ receipts: [DSHToolActivity]) -> [DSHToolActivity] {
        ChatTimelineOrdering.ordered(receipts) {
            .init(id: $0.id, sequence: $0.callSequence, timestamp: $0.startedAt ?? $0.timestamp)
        }
    }

    static func failedReceipts(_ receipts: [DSHToolActivity]) -> [DSHToolActivity] {
        receipts.filter { ChatToolExecutionState(phase: $0.phase) == .failed && !$0.wasBlockedByTextOnlyRetry }
    }

    static func notExecutedReceipts(_ receipts: [DSHToolActivity]) -> [DSHToolActivity] {
        receipts.filter(\.wasBlockedByTextOnlyRetry)
    }

    static func laterSuccessfulCall(in receipts: [DSHToolActivity]) -> DSHToolActivity? {
        let failures = failedReceipts(receipts)
        guard !failures.isEmpty, failures.allSatisfy({ activity in
            guard let call = activity.callSequence, let result = activity.sequence else { return false }
            return result > call
        }), let lastFailureResult = failures.compactMap(\.sequence).max() else { return nil }
        return orderedReceipts(receipts).last {
            ChatToolExecutionState(phase: $0.phase) == .succeeded && ($0.callSequence ?? Int.min) > lastFailureResult
        }
    }

    @ViewBuilder
    var body: some View {
        if supersededByWorklog {
            EmptyView()
        } else {
            summaryContent
        }
    }

    @ViewBuilder
    private var summaryContent: some View {
        let ordered = Self.orderedReceipts(receipts)
        let failed = Self.failedReceipts(ordered)
        let notExecuted = Self.notExecutedReceipts(ordered)
        let cancelled = receipts.filter { ChatToolExecutionState(phase: $0.phase) == .cancelled }.count
        let unknown = receipts.filter { ChatToolExecutionState(phase: $0.phase) == .unknown }.count
        let duration = receipts.compactMap(\.durationMs).filter { $0 >= 0 }.reduce(0) { sum, value in
            sum + min(value, Int.max - sum)
        }
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.xs) {
                    summaryButton(duration: duration, cancelled: cancelled, unknown: unknown)
                    failureButton(failed, hasLaterSuccess: Self.laterSuccessfulCall(in: ordered) != nil)
                    notExecutedButton(notExecuted)
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 0) {
                    summaryButton(duration: duration, cancelled: cancelled, unknown: unknown)
                    failureButton(failed, hasLaterSuccess: Self.laterSuccessfulCall(in: ordered) != nil)
                    notExecutedButton(notExecuted)
                }
            }
            if expanded {
                if !notExecuted.isEmpty {
                    Text("文字重试期间，安全保护拦截了工具调用；这些操作没有执行。需要执行时，请在新消息中明确确认。")
                        .font(.caption)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !failed.isEmpty {
                    Text("请对照失败记录与后续工具结果，确认是否完成复验。")
                        .font(.caption)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let laterSuccess = Self.laterSuccessfulCall(in: ordered) {
                        Button {
                            onLocate(laterSuccess)
                        } label: {
                            Label("后续成功 · \(ToolIntentPresenter.present(laterSuccess).title)", systemImage: "arrow.turn.down.right")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(DS.Color.accent)
                                .frame(minHeight: 32, alignment: .leading)
                        }
                        .accessibilityHint("定位这条后续工具记录，请核实是否为复验")
                    }
                }
                ForEach(Array(ordered.prefix(visibleCount))) { activity in
                    ChatTimelineCompactTool(activity: activity, approval: nil,
                                            onOpen: { onLocate(activity) }, onOpenFile: nil)
                }
                if visibleCount < receipts.count {
                    Button("显示更多工具") { visibleCount += 8 }
                        .frame(minHeight: 32)
                }
            }
        }
        .padding(.horizontal, DS.Space.xs)
        .buttonStyle(.plain)
    }

    private func summaryButton(duration: Int, cancelled: Int, unknown: Int) -> some View {
        let hasMissingDuration = receipts.contains { ($0.durationMs ?? -1) < 0 }
        let stats = ["本轮工具 \(receipts.count) 项",
                     duration > 0 ? "\(hasMissingDuration ? "已记录累计" : "累计") \(ToolIntentPresenter.formatCompactDuration(ms: duration))" : nil,
                     cancelled > 0 ? "\(cancelled) 项已取消" : nil,
                     unknown > 0 ? "\(unknown) 项未确认" : nil]
        return Button { expanded.toggle() } label: {
            Label(stats.compactMap { $0 }.joined(separator: " · "), systemImage: expanded ? "chevron.down" : "chevron.right")
                .font(.caption.weight(.medium))
                .foregroundStyle(DS.Color.inkSecondary)
                .frame(minHeight: 30, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityValue(expanded ? "已展开" : "已折叠")
    }

    @ViewBuilder
    private func failureButton(_ failed: [DSHToolActivity], hasLaterSuccess: Bool) -> some View {
        if let first = failed.first {
            Button { onLocate(first) } label: {
                let text = (isStreaming || hasLaterSuccess) ? "\(failed.count) 项失败" : "\(failed.count) 项失败 · 需核实"
                Label(text, systemImage: "exclamationmark.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Color.statusDanger)
                    .frame(minWidth: DS.Space.minTap, minHeight: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("定位第一项失败工具")
        }
    }

    @ViewBuilder
    private func notExecutedButton(_ items: [DSHToolActivity]) -> some View {
        if let first = items.first {
            Button { onLocate(first) } label: {
                Label("\(items.count) 项未执行 · 文字重试", systemImage: "minus.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(DS.Color.statusWarning)
                    .frame(minWidth: DS.Space.minTap, minHeight: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("定位一项被安全文字重试拦截、没有执行的工具记录")
        }
    }
}
