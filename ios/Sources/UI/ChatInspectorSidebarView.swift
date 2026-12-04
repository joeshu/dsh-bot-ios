import SwiftUI

/// A-3 & C-3: Extracted iPad 320 pt 3-Tab Workstation Inspector (`轨迹` / `工具` / `统计`).
/// Reduces `ChatView.body` expression complexity and isolates Inspector redraws.
struct ChatInspectorSidebarView<StatisticsContent: View>: View {
    @ObservedObject var host: LocalAgentHost
    let activeSessionId: String
    let timeline: ChatTranscriptProjection.Snapshot
    @Binding var inspectorTab: Int
    let onClose: () -> Void
    let onLocateEntry: (ChatProcessEntry) -> Void
    @ViewBuilder let statisticsContent: () -> StatisticsContent

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.xs) {
                Picker("侧栏视图", selection: $inspectorTab) {
                    Text("轨迹").tag(0)
                    Text("工具").tag(1)
                    Text("统计").tag(2)
                }
                .pickerStyle(.segmented)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 32, height: 32)
                }
                .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                .accessibilityLabel("关闭过程侧栏")
            }
            .padding(.horizontal, DS.Space.sm)
            .padding(.vertical, DS.Space.xs)

            Divider()

            if inspectorTab == 0 {
                ChatProcessTimelineView(snapshot: timeline, onLocate: onLocateEntry)
            } else if inspectorTab == 1 {
                SessionToolsDrawerView(host: host, sessionId: activeSessionId)
            } else {
                statisticsContent()
            }
        }
        .frame(width: 320)
        .background(DS.Color.canvas)
    }
}
