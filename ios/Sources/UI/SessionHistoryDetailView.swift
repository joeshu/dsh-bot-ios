import SwiftUI

enum SessionHistoryPresentation: Identifiable {
    case export
    case message(ChatMessageItem)
    case tool(DSHToolActivity)

    var id: String {
        switch self {
        case .export: return "export"
        case .message(let message): return "message-" + message.id
        case .tool(let activity): return "tool-" + activity.id
        }
    }
}

struct SessionHistoryDetailView: View {
    let host: LocalAgentHost
    let bot: BotProfile
    let presentation: SessionHistoryPresentation
    var sessionId: String? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var content: String?
    @State private var reasoning = ""
    @State private var showsReasoning = false
    @State private var toolName = ""
    @State private var toolArguments = ""
    @State private var toolResult = ""
    @State private var terminalPreview: String?
    @State private var toolPhase = ""
    @State private var toolArgumentsNext = 0
    @State private var toolArgumentsTotalBytes = 0
    @State private var toolResultNext = 0
    @State private var toolResultTotalBytes = 0
    @State private var isLoadingMoreToolRecord = false
    @State private var failure: String?
    @State private var nextPageFailed = false
    @State private var additionalPage = 0
    @State private var retry = 0

    private var showsTerminalPreview: Bool {
        ChatOutputPreview.supports(toolName) && !toolResult.isEmpty
    }

    var body: some View {
        NavigationStack {
            Group {
                if let failure {
                    VStack(spacing: 12) {
                        Text(failure)
                        Button("重试") { retry += 1 }
                    }
                    .padding()
                } else if let content {
                    switch presentation {
                    case .export:
                        VStack(spacing: 12) {
                            Text("已生成 Markdown · 不含思考过程")
                                .foregroundStyle(.secondary)
                            ShareLink(item: content) {
                                Label("分享 Markdown", systemImage: "square.and.arrow.up")
                            }
                        }
                        .padding()
                    case .message:
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                if !reasoning.isEmpty {
                                    DisclosureGroup("深度思考", isExpanded: $showsReasoning) {
                                        Text(reasoning).conversationFont(.reasoningBody).textSelection(.enabled)
                                    }
                                    .conversationFont(.reasoningTitle)
                                }
                                DSMarkdownText(content).textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                        }
                    case .tool:
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                Label(toolName, systemImage: "wrench.and.screwdriver")
                                    .conversationFont(.toolTitle)
                                if case .tool(let activity) = presentation {
                                    ToolIntentExplanation(activity: activity)
                                    if let parent = activity.parentTask,
                                       let item = host.dshToolActivities.first(where: { $0.sessionId == activity.sessionId && $0.id == parent.activityId }) {
                                        NavigationLink("查看上层任务完整记录") {
                                            SessionHistoryDetailView(host: host, bot: bot, presentation: .tool(item), sessionId: sessionId)
                                        }
                                    }
                                }
                                Text("执行状态：\(toolPhase)")
                                    .conversationFont(.metadata)
                                    .foregroundStyle(.secondary)
                                Text("完整输入 · \(byteCount(toolArgumentsNext)) / \(byteCount(toolArgumentsTotalBytes))")
                                    .font(.subheadline.weight(.semibold))
                                Text(toolArguments)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if showsTerminalPreview {
                                    Button {
                                        terminalPreview = terminalPreview == nil ? ChatOutputPreview.render(toolResult, complete: toolResultNext >= toolResultTotalBytes) : nil
                                    } label: {
                                        Label(terminalPreview == nil ? "预览终端输出" : "收起终端预览",
                                              systemImage: "terminal")
                                            .frame(minHeight: DS.Space.minTap)
                                    }
                                    if let preview = terminalPreview {
                                        ScrollView(.horizontal) {
                                            Text(verbatim: preview)
                                                .font(.caption.monospaced())
                                                .foregroundStyle(.white)
                                                .textSelection(.enabled)
                                                .fixedSize(horizontal: true, vertical: false)
                                                .padding(12)
                                        }
                                        .background(Color(red: 0.08, green: 0.10, blue: 0.14),
                                                    in: RoundedRectangle(cornerRadius: DS.Radius.sm))
                                        Text("已加载输出的片段。完整记录见下方。")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text("完整结果 · \(byteCount(toolResultNext)) / \(byteCount(toolResultTotalBytes))")
                                    .font(.subheadline.weight(.semibold))
                                Text(toolResult)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if nextPageFailed {
                                    Text("下一段未能加载，已经读取的内容仍可使用。")
                                        .foregroundStyle(.secondary)
                                        .font(.footnote)
                                }
                                if hasMoreToolRecord {
                                    Button {
                                        additionalPage += 1
                                    } label: {
                                        if isLoadingMoreToolRecord {
                                            ProgressView("正在读取下一段…")
                                        } else {
                                            Label(nextPageFailed ? "重试这一段" : "继续读取下一段", systemImage: "text.append")
                                        }
                                    }
                                    .disabled(isLoadingMoreToolRecord)
                                }
                            }
                            .padding()
                        }
                    }
                } else {
                    ProgressView("正在读取记录…")
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task(id: retry) { await load() }
        .task(id: additionalPage) {
            if additionalPage > 0 { await loadMoreToolRecord() }
        }
    }

    private var title: String {
        switch presentation {
        case .export: return "导出会话"
        case .message: return "完整消息"
        case .tool: return "完整工具记录"
        }
    }

    private func load() async {
        failure = nil
        terminalPreview = nil
        do {
            switch presentation {
            case .export:
                let markdown = try await host.exportSessionMarkdown(sessionId: sessionId ?? bot.id, botName: bot.name)
                try Task.checkCancellation()
                content = markdown
            case .message(let message):
                let full = try await host.loadFullHistoryMessage(message)
                try Task.checkCancellation()
                content = full.content
                reasoning = full.reasoning
                showsReasoning = message.fullReasoningCount != nil || full.content.isEmpty
            case .tool(let activity):
                let page = try await host.loadHistoryToolActivityPage(activity)
                try Task.checkCancellation()
                toolName = activity.toolName
                toolArguments = page.arguments
                toolArgumentsNext = page.argumentsNext
                toolArgumentsTotalBytes = page.argumentsTotalBytes
                toolResult = page.result
                toolResultNext = page.resultNext
                toolResultTotalBytes = page.resultTotalBytes
                toolPhase = activity.wasBlockedByTextOnlyRetry ? "未执行 · 文字重试"
                    : page.phase == "completed" ? "已完成"
                    : page.phase == "failed" ? "失败" : "结果未知"
                content = ""
            }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private var hasMoreToolRecord: Bool {
        toolArgumentsNext < toolArgumentsTotalBytes || toolResultNext < toolResultTotalBytes
    }

    private func byteCount(_ value: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    private func loadMoreToolRecord() async {
        guard case .tool(let activity) = presentation, hasMoreToolRecord, !isLoadingMoreToolRecord else { return }
        nextPageFailed = false
        isLoadingMoreToolRecord = true
        defer { isLoadingMoreToolRecord = false }
        do {
            let page = try await host.loadHistoryToolActivityPage(
                activity, argumentsFrom: toolArgumentsNext, resultFrom: toolResultNext
            )
            try Task.checkCancellation()
            toolArguments += page.arguments
            toolArgumentsNext = page.argumentsNext
            toolArgumentsTotalBytes = page.argumentsTotalBytes
            toolResult += page.result
            terminalPreview = nil
            toolResultNext = page.resultNext
            toolResultTotalBytes = page.resultTotalBytes
            toolPhase = activity.wasBlockedByTextOnlyRetry ? "未执行 · 文字重试"
                : page.phase == "completed" ? "已完成"
                : page.phase == "failed" ? "失败" : "结果未知"
        } catch {
            if !Task.isCancelled { nextPageFailed = true }
        }
    }
}


enum ChatOutputPreview {
    static func supports(_ name: String) -> Bool {
        ["terminal_exec", "terminal_session", "terminal_job_start", "python_exec", "python_job_start",
         "node_exec", "node_job_start", "run_code"].contains(name)
    }

    private static func cleanTerminalControls(_ source: String) -> String {
        // Tool output may contain color, cursor, title, or hyperlink escapes.
        // Render it as plain text and remove non-printing controls before SwiftUI sees it.
        let patterns = [
            "\u{001B}\\][\\s\\S]*?(?:\u{0007}|\u{001B}\\\\)", // OSC, including OSC 8 links
            "\u{001B}\\[[0-?]*[ -/]*[@-~]",                        // CSI
            "\u{001B}[ -/]*[@-~]",                                  // single ESC sequence
            "\u{001B}\\][\\s\\S]*$",                            // incomplete OSC at the page edge
            "\u{001B}\\[[0-?]*[ -/]*$",                            // incomplete CSI at the page edge
            "\u{001B}[ -/]*$"
        ]
        let stripped = patterns.reduce(source) { text, pattern in
            text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        let normalized = stripped.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var printable = ""
        for scalar in normalized.unicodeScalars {
            if scalar.value == 10 || scalar.value == 9 || !CharacterSet.controlCharacters.contains(scalar) {
                printable.append(String(scalar))
            }
        }
        return printable
    }

    static func render(_ toolResult: String, complete: Bool, lineLimit: Int = 12) -> String {
        var source = toolResult
        if complete, toolResult.utf8.count <= 64 * 1024,
           let payload = try? JSONSerialization.jsonObject(with: Data(toolResult.utf8)) as? [String: Any] {
            let streams = [payload["stdout"] as? String, payload["stderr"] as? String].compactMap { $0 }.filter { !$0.isEmpty }
            if !streams.isEmpty { source = streams.joined(separator: "\n") }
        }
        let suffix = source.utf8.suffix(4_096).drop(while: { $0 & 0xC0 == 0x80 })
        let clean = SecretRedactor.redactCommonTokens(cleanTerminalControls(String(decoding: suffix, as: UTF8.self)))
        let lines = clean.trimmingCharacters(in: .newlines).split(separator: "\n", omittingEmptySubsequences: false)
        let useful = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && trimmed.range(of: #"^dsbot:[^#\n]*#(?:\s*>\s*)*$"#, options: .regularExpression) == nil
        }
        let limit = max(1, lineLimit)
        var visible = Array(useful.suffix(limit))
        if limit > 1, let status = useful.first, status.hasPrefix("[exit "), useful.count > limit {
            visible[0] = status
        }
        let preview = visible.map { String($0.prefix(160)) }.joined(separator: "\n")
        return preview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "这段记录没有可显示的输出。" : preview
    }
}
