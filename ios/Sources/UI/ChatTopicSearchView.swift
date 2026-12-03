import SwiftUI

/// Public history uses exact-session event search. Private queries remain in memory.
struct ChatTopicSearchView: View {
    @ObservedObject var host: LocalAgentHost
    let bot: BotProfile
    let sessionID: String
    let messages: [ChatMessageItem]
    let onLocate: (String) -> Void
    @State private var query = ""
    @State private var historyScope = true
    @State private var hits: [Hit] = []
    @State private var nextCursor: String?
    @State private var loading = false
    @State private var failed = false
    @State private var revision = 0
    @State private var requestMore = false
    @State private var searchedQuery = ""
    private struct Hit: Identifiable {
        let sequence: Int
        let snippet: String
        var id: Int { sequence }
    }
    private struct Request: Hashable {
        let query: String
        let history: Bool
        let revision: Int
    }
    private var remoteAllowed: Bool {
        !bot.isPrivate && host.bots.first(where: { $0.id == bot.id })?.isPrivate == false
    }
    private var normalizedQuery: String {
        String(String.UnicodeScalarView(query.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(160)))
    }
    private var request: Request { .init(query: normalizedQuery, history: historyScope && remoteAllowed, revision: revision) }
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
                if remoteAllowed {
                    Picker("查找范围", selection: $historyScope) {
                        Text("完整历史").tag(true)
                        Text("已加载").tag(false)
                    }.pickerStyle(.segmented)
                    Text("历史检索仅查询当前话题，可分页查看匹配消息及上下文；查询最多使用 160 个字符。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Label("私密查询仅在已加载记录中执行", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if request.history {
                if normalizedQuery.isEmpty { Text("输入关键词，检索本话题完整历史").foregroundStyle(.secondary) }
                ForEach(hits) { hit in
                    NavigationLink {
                        SessionSearchContextView(host: host, bot: bot, sessionKey: sessionID, sequence: hit.sequence)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("匹配消息 · 记录 \(hit.sequence)").font(.body.weight(.medium))
                            Text(hit.snippet).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                        }.frame(minHeight: 44)
                    }
                }
                if loading { ProgressView("正在检索历史…") }
                else if failed {
                    Text("历史检索失败，已读取的结果仍保留。").font(.footnote).foregroundStyle(.secondary)
                    Button("重试检索") { requestMore = !hits.isEmpty && nextCursor != nil; revision += 1 }
                } else if nextCursor != nil {
                    Button("更多匹配消息") { requestMore = true; revision += 1 }
                } else if !normalizedQuery.isEmpty && hits.isEmpty {
                    Text("当前话题没有匹配的历史消息").foregroundStyle(.secondary)
                }
            } else {
                Text("已加载 \(messages.count) 条记录，最多显示 200 个匹配结果。")
                    .font(.footnote).foregroundStyle(.secondary)
                if !query.isEmpty && matches.isEmpty { Text("没有匹配的已加载记录").foregroundStyle(.secondary) }
                ForEach(matches) { message in
                    Button { onLocate(message.id) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(message.role == "user" ? "你的消息" : "Bot 回复").font(.body.weight(.medium))
                            Text(snippet(message)).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                        }.frame(minHeight: 44)
                    }.buttonStyle(.plain).accessibilityHint("定位原消息")
                }
            }
        }
        .searchable(text: $query, prompt: "查找本话题内容")
        .navigationTitle("查找本话题").navigationBarTitleDisplayMode(.inline)
        .task(id: request) { await search(request) }
    }
    @MainActor private func search(_ key: Request) async {
        guard key.history, !key.query.isEmpty else {
            hits = []; nextCursor = nil; loading = false; failed = false
            return
        }
        let append = requestMore && searchedQuery == key.query
        requestMore = false
        if !append { hits = []; nextCursor = nil }
        searchedQuery = key.query
        failed = false
        loading = true
        do {
            if !append { try await Task.sleep(nanoseconds: 300_000_000) }
            guard remoteAllowed, let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
            let generation = host.runtimeGeneration
            var params: [String: Any] = ["sessionId": sessionID, "query": key.query]
            if append { params["cursor"] = nextCursor }
            let response = try await rpc.request("session.topic.search", params: params, timeoutSeconds: 30)
            try Task.checkCancellation()
            guard request == key, remoteAllowed, generation == host.runtimeGeneration,
                  response["sessionId"] as? String == sessionID,
                  let rows = response["results"] as? [[String: Any]] else { throw ModelProviderError.invalidResponse }
            var seen = Set(hits.map(\.sequence))
            hits += rows.compactMap { row -> Hit? in
                guard let sequence = row["sequence"] as? Int, sequence >= 0,
                      let snippet = row["snippet"] as? String, seen.insert(sequence).inserted else { return nil }
                return Hit(sequence: sequence, snippet: snippet)
            }
            nextCursor = response["nextCursor"] as? String
            loading = false
        } catch {
            if !Task.isCancelled && request == key { failed = true; loading = false }
        }
    }
}
