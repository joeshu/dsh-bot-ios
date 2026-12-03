import SwiftUI

/// Searches only the current in-memory transcript, including unlocked private topics.
/// No query or snippet is sent to a global index or persisted.
struct ChatTopicSearchView: View {
    let messages: [ChatMessageItem]
    let onLocate: (String) -> Void
    @State private var query = ""
    private var matches: [ChatMessageItem] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return Array(messages.lazy.filter {
            $0.content.localizedStandardContains(query) || $0.reasoning.localizedStandardContains(query)
        }.prefix(200))
    }
    private func snippet(_ message: ChatMessageItem) -> String {
        let source = message.content.localizedStandardContains(query) ? message.content : message.reasoning
        guard let match = source.localizedStandardRange(of: query) else { return String(source.prefix(200)) }
        let start = source.index(match.lowerBound, offsetBy: -48, limitedBy: source.startIndex) ?? source.startIndex
        return (start == source.startIndex ? "" : "…") + String(source[start...].prefix(200))
    }
    var body: some View {
        List {
            Section {
                Text("在本话题已加载的 \(messages.count) 条记录中查找，最多展示 200 个结果。需要更早内容时，先在会话加载更早记录。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !query.isEmpty && matches.isEmpty { Text("没有匹配的已加载记录").foregroundStyle(.secondary) }
            ForEach(matches) { message in
                Button { onLocate(message.id) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(message.role == "user" ? "你的消息" : "Bot 回复").font(.body.weight(.medium))
                        Text(snippet(message))
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                    }.frame(minHeight: 44)
                }.buttonStyle(.plain).accessibilityHint("定位原消息")
            }
        }
        .searchable(text: $query, prompt: "查找已加载内容")
        .navigationTitle("查找本话题").navigationBarTitleDisplayMode(.inline)
    }
}
