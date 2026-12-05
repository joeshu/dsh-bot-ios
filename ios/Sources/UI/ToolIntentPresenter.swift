import Foundation

/// Pure presentation-layer intent synthesizer for DS Bot streaming tool timelines.
/// Strictly bounded: reads at most 512 UTF-8 bytes of `arguments` for intent synthesis
/// and at most 8 KiB for micro-diff preview. Never mutates or parses full tool payloads.
public enum ToolIntentPresenter {
    public static let maxIntentArgBytes = 512
    public static let maxMicroDiffBytes = 8 * 1024

    public struct IntentPresentation: Equatable, Sendable {
        public let title: String
        public let targetPill: String?
        public let outcomeSummary: String?
        public let errorSnippet: String?
        public let icon: String
    }

    public struct DiffLine: Identifiable, Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case context, added, removed }
        public let id: Int
        public let kind: Kind
        public let text: String
    }

    public struct MicroDiffPreview: Equatable, Sendable {
        public let fileLabel: String?
        public let lines: [DiffLine]
        public let addedCount: Int
        public let removedCount: Int
        public let truncated: Bool
    }

    public struct ActivityCluster: Identifiable, Equatable, Sendable {
        public let id: String
        public let activities: [DSHToolActivity]
        public let isAggregatedSameFileRead: Bool
        public let aggregatedTitle: String?
        public let targetPill: String?
        public let totalDurationMs: Int?
    }

    // MARK: - 1. Primary Intent Synthesis (Bounded <= 512 UTF-8 bytes)

    private final class IntentBox {
        let value: IntentPresentation
        init(_ value: IntentPresentation) { self.value = value }
    }
    private static let intentCache: NSCache<NSString, IntentBox> = {
        let cache = NSCache<NSString, IntentBox>()
        cache.countLimit = 256
        cache.totalCostLimit = 2 * 1024 * 1024
        return cache
    }()

    public static func clearCache() { intentCache.removeAllObjects() }

    public static func present(_ activity: DSHToolActivity) -> IntentPresentation {
        // Key construction and synthesis stay bounded even for multi-megabyte tool records.
        let arguments = utf8Prefix(activity.arguments, maxBytes: maxIntentArgBytes)
        let result = utf8Prefix(activity.result, maxBytes: maxMicroDiffBytes)
        let fields = [activity.id, activity.toolName, activity.phase, arguments, result,
                      utf8Prefix(activity.fileSummary ?? "", maxBytes: 512), activity.formattedDuration ?? ""]
        let keyData = (try? JSONSerialization.data(withJSONObject: fields)) ?? Data()
        let key = keyData.base64EncodedString() as NSString
        if let cached = intentCache.object(forKey: key) { return cached.value }
        let value = synthesize(activity, boundedArgs: arguments)
        intentCache.setObject(IntentBox(value), forKey: key, cost: keyData.count * 3 + 512)
        return value
    }

    private static func synthesize(_ activity: DSHToolActivity, boundedArgs: String) -> IntentPresentation {
        let path = resolvePath(activity: activity, boundedArgs: boundedArgs)
        let fileName = path.map { URL(fileURLWithPath: $0).lastPathComponent }
        let lowerTool = activity.toolName.lowercased()
        let state = ChatToolExecutionState(phase: activity.phase)
        let isRunning = (state == .running || state == .preparing)

        let title: String
        let icon: String

        switch lowerTool {
        case "read", "workspace_read":
            icon = "doc.text"
            let rangeNote = extractLineRange(from: boundedArgs)
            if let fileName {
                if let rangeNote {
                    title = isRunning ? "正在阅读 \(fileName)（\(rangeNote)）" : "阅读 \(fileName)（\(rangeNote)）"
                } else {
                    title = isRunning ? "正在阅读 \(fileName)" : "阅读 \(fileName) 内容"
                }
            } else {
                title = isRunning ? "正在读取工作区文件" : "读取工作区文件"
            }

        case "edit", "workspace_edit", "apply_patch", "patch":
            icon = "pencil.line"
            let symbol = extractFirstCodeSymbol(from: boundedArgs)
            if let fileName, let symbol {
                title = isRunning ? "正在修改 \(fileName) 中的 \(symbol)" : "修改 \(fileName) 中的 \(symbol)"
            } else if let fileName {
                title = isRunning ? "正在更新 \(fileName)" : "更新 \(fileName) 实现"
            } else {
                title = isRunning ? "正在应用代码修改" : "应用代码修改"
            }

        case "write", "workspace_write":
            icon = "doc.badge.plus"
            if let fileName {
                title = isRunning ? "正在写入 \(fileName)" : "写入 \(fileName)"
            } else {
                title = isRunning ? "正在创建文件" : "写入工作区文件"
            }

        case "python_exec", "run_code", "python_job_start":
            icon = "chevron.left.forwardslash.chevron.right"
            let purpose = inferPythonIntent(from: boundedArgs, isJob: lowerTool == "python_job_start")
            title = isRunning ? "正在\(purpose)" : purpose

        case "js_eval", "node_exec", "node_job_start":
            icon = "chevron.left.forwardslash.chevron.right"
            let purpose = extractStringField(["purpose", "description", "title", "summary"], from: boundedArgs)
                ?? "运行 JavaScript 脚本并收集输出"
            title = isRunning ? "正在：\(purpose)" : purpose

        case "terminal_exec", "terminal_session", "terminal_job_start":
            icon = "terminal"
            if let purpose = extractStringField(["purpose", "description", "title"], from: boundedArgs) {
                title = isRunning ? "正在：\(purpose)" : purpose
            } else if let cmd = extractStringField(["command", "cmd"], from: boundedArgs) {
                let shortCmd = truncateSingleLine(cmd, limit: 36)
                title = isRunning ? "正在运行 `\(shortCmd)`" : "执行终端命令 `\(shortCmd)`"
            } else {
                title = isRunning ? "正在执行终端命令" : "执行终端命令"
            }

        case "grep", "glob", "workspace_search", "workspace_list":
            icon = "doc.text.magnifyingglass"
            if let pattern = extractStringField(["pattern", "query", "glob"], from: boundedArgs) {
                let shortPat = truncateSingleLine(pattern, limit: 28)
                title = isRunning ? "正在检索「\(shortPat)」" : "检索工作区「\(shortPat)」"
            } else if let fileName {
                title = isRunning ? "正在列出 \(fileName)" : "浏览目录 \(fileName)"
            } else {
                title = isRunning ? "正在搜索工作区" : "检索工作区文件"
            }

        case "web_search":
            icon = "globe"
            if let q = extractStringField(["query", "q"], from: boundedArgs) {
                title = isRunning ? "正在联网查证「\(truncateSingleLine(q, limit: 26))」" : "联网查证「\(truncateSingleLine(q, limit: 26))」"
            } else {
                title = isRunning ? "正在联网检索" : "联网查证资料"
            }

        case "web_fetch":
            icon = "globe"
            if let urlStr = extractStringField(["url"], from: boundedArgs),
               let host = URL(string: urlStr)?.host {
                title = isRunning ? "正在读取 \(host)" : "读取网页 \(host)"
            } else {
                title = isRunning ? "正在抓取网页" : "读取网页内容"
            }

        case "memory_save":
            icon = "tray.and.arrow.down"
            title = isRunning ? "正在写入记忆" : "保存关键记忆"

        case "memory_list":
            icon = "tray.full"
            title = isRunning ? "正在检索记忆" : "检索历史记忆"

        default:
            icon = activity.categoryIcon
            if let summary = extractStringField(["description", "purpose", "summary", "command"], from: boundedArgs), !summary.isEmpty {
                title = "\(activity.displayLabel) · \(truncateSingleLine(summary, limit: 32))"
            } else {
                title = activity.displayLabel
            }
        }

        let outcome = outcomeMetric(for: activity, state: state)
        let err = (state == .failed) ? extractErrorSnippet(from: activity.result) : nil

        return IntentPresentation(
            title: title,
            targetPill: fileName,
            outcomeSummary: outcome,
            errorSnippet: err,
            icon: icon
        )
    }

    // MARK: - 2. Bounded Micro-Diff Preview (<= 8 KiB)

    public static func microDiff(for activity: DSHToolActivity) -> MicroDiffPreview? {
        let lower = activity.toolName.lowercased()
        guard lower == "edit" || lower == "workspace_edit" || lower == "apply_patch" || lower == "patch" else {
            return nil
        }
        guard !activity.arguments.isEmpty, activity.arguments.utf8.count <= maxMicroDiffBytes else {
            return nil
        }

        let fileLabel = activity.fileSummary.map { URL(fileURLWithPath: $0).lastPathComponent }
        var diffLines: [DiffLine] = []
        var added = 0
        var removed = 0

        if let data = activity.arguments.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let oldStr = (obj["old_string"] ?? obj["oldText"] ?? obj["search"]) as? String,
               let newStr = (obj["new_string"] ?? obj["newText"] ?? obj["replace"]) as? String {
                let oldRows = oldStr.components(separatedBy: .newlines)
                let newRows = newStr.components(separatedBy: .newlines)
                var idCounter = 0
                for row in oldRows.prefix(5) {
                    diffLines.append(DiffLine(id: idCounter, kind: .removed, text: row))
                    idCounter += 1
                    removed += 1
                }
                if oldRows.count > 5 { removed = oldRows.count }
                for row in newRows.prefix(5) {
                    diffLines.append(DiffLine(id: idCounter, kind: .added, text: row))
                    idCounter += 1
                    added += 1
                }
                if newRows.count > 5 { added = newRows.count }
                return MicroDiffPreview(
                    fileLabel: fileLabel,
                    lines: diffLines,
                    addedCount: added,
                    removedCount: removed,
                    truncated: oldRows.count > 5 || newRows.count > 5
                )
            }
            if let patchStr = (obj["patch"] ?? obj["diff"]) as? String {
                return parseUnifiedPatch(patchStr, fileLabel: fileLabel)
            }
        }
        return parseUnifiedPatch(activity.arguments, fileLabel: fileLabel)
    }

    private static func parseUnifiedPatch(_ raw: String, fileLabel: String?) -> MicroDiffPreview? {
        let rows = raw.components(separatedBy: .newlines)
        var out: [DiffLine] = []
        var added = 0
        var removed = 0
        var idx = 0
        for row in rows {
            if row.hasPrefix("+++") || row.hasPrefix("---") || row.hasPrefix("@@") { continue }
            if row.hasPrefix("+") {
                added += 1
                if out.count < 10 {
                    out.append(DiffLine(id: idx, kind: .added, text: String(row.dropFirst())))
                    idx += 1
                }
            } else if row.hasPrefix("-") {
                removed += 1
                if out.count < 10 {
                    out.append(DiffLine(id: idx, kind: .removed, text: String(row.dropFirst())))
                    idx += 1
                }
            } else if !row.trimmingCharacters(in: .whitespaces).isEmpty && out.count < 10 && (added > 0 || removed > 0) {
                out.append(DiffLine(id: idx, kind: .context, text: row))
                idx += 1
            }
        }
        guard added > 0 || removed > 0 else { return nil }
        return MicroDiffPreview(
            fileLabel: fileLabel,
            lines: out,
            addedCount: added,
            removedCount: removed,
            truncated: (added + removed) > out.count
        )
    }

    // MARK: - 3. Consecutive Same-File Read Visual Micro-Aggregation

    /// Groups only consecutive succeeded read calls targeting the exact same file within one turn.
    /// Never merges failed, cancelled, running, or multi-file calls; underlying IDs remain intact.
    public static func cluster(_ activities: [DSHToolActivity]) -> [ActivityCluster] {
        var result: [ActivityCluster] = []
        var index = 0
        while index < activities.count {
            let current = activities[index]
            let isRead = isPureSucceededRead(current)
            if isRead, let file = normalizedFileKey(current) {
                var group = [current]
                var next = index + 1
                while next < activities.count,
                      isPureSucceededRead(activities[next]),
                      activities[next].turnId == current.turnId,
                      normalizedFileKey(activities[next]) == file {
                    group.append(activities[next])
                    next += 1
                }
                if group.count >= 2 {
                    let shortName = URL(fileURLWithPath: file).lastPathComponent
                    let totalMs = group.compactMap(\.durationMs).reduce(0, +)
                    result.append(ActivityCluster(
                        id: "cluster-" + group.map(\.id).joined(separator: "+"),
                        activities: group,
                        isAggregatedSameFileRead: true,
                        aggregatedTitle: "通读 \(shortName)（共 \(group.count) 段）",
                        targetPill: shortName,
                        totalDurationMs: totalMs > 0 ? totalMs : nil
                    ))
                    index = next
                    continue
                }
            }
            let pres = present(current)
            result.append(ActivityCluster(
                id: current.id,
                activities: [current],
                isAggregatedSameFileRead: false,
                aggregatedTitle: nil,
                targetPill: pres.targetPill,
                totalDurationMs: current.durationMs
            ))
            index += 1
        }
        return result
    }

    private static func isPureSucceededRead(_ a: DSHToolActivity) -> Bool {
        let lower = a.toolName.lowercased()
        return (lower == "read" || lower == "workspace_read") && ChatToolExecutionState(phase: a.phase) == .succeeded
    }

    private static func normalizedFileKey(_ a: DSHToolActivity) -> String? {
        if let f = a.fileSummary, !f.isEmpty { return f }
        return extractStringField(["path", "file", "file_path"], from: utf8Prefix(a.arguments, maxBytes: maxIntentArgBytes))
    }

    // MARK: - 4. Cleaned Live Thinking Subtitle Preview

    /// Strips raw Markdown syntax (`**`, `` ` ``, `#`, list markers) and trims cleanly at word/clause boundaries.
    public static func cleanedThinkingTail(
        _ raw: String,
        maxChars: Int = 140,
        knownByteCount: Int? = nil
    ) -> String {
        // Streaming callers pass the accumulated count so deciding whether to
        // bound the preview never scans the full reasoning buffer per flush.
        let byteCount = knownByteCount ?? raw.utf8.count
        let boundedRaw = byteCount > maxChars * 6 ? String(raw.suffix(maxChars * 2)) : raw
        let trimmed = boundedRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let suffixWindow = trimmed.count > maxChars * 2 ? String(trimmed.suffix(maxChars * 2)) : trimmed
        var cleaned = suffixWindow
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "```", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "### ", with: "")
            .replacingOccurrences(of: "## ", with: "")
            .replacingOccurrences(of: "# ", with: "")
        while cleaned.contains("  ") {
            cleaned = cleaned.replacingOccurrences(of: "  ", with: " ")
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > maxChars else { return cleaned }
        let tail = String(cleaned.suffix(maxChars))
        if let boundary = tail.firstIndex(where: { $0 == " " || $0 == "，" || $0 == "。" || $0 == "；" || $0 == "." || $0 == "," }) {
            let nextIdx = tail.index(after: boundary)
            if nextIdx < tail.endIndex {
                return "…" + String(tail[nextIdx...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return "…" + tail
    }

    // MARK: - 5. Short Model Display Name for Slim Top Bar

    public static func shortModelName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "选择模型" }
        let lower = trimmed.lowercased()
        if lower == "deepseek-reasoner" { return "DeepSeek R1" }
        if lower == "deepseek-chat" { return "DeepSeek V3" }
        if lower.hasPrefix("deepseek-") {
            let rest = String(trimmed.dropFirst("deepseek-".count))
            return "DS " + rest
        }
        if lower.hasPrefix("claude-") {
            return String(trimmed.dropFirst("claude-".count))
        }
        if trimmed.count > 18 {
            return String(trimmed.prefix(16)) + "…"
        }
        return trimmed
    }

    /// Formats a brief one-line intent summary for a completed turn's collapsed process pill.
    public static func turnSummaryCaption(thinkingSeconds: Int?, toolCount: Int, activities: [DSHToolActivity]) -> String {
        var parts: [String] = []
        if let sec = thinkingSeconds, sec > 0 {
            parts.append("思考 \(sec)s")
        }
        if let first = activities.first {
            let firstTitle = present(first).title
            if toolCount <= 1 {
                parts.append(firstTitle)
            } else {
                parts.append("\(firstTitle) 等 \(toolCount) 步")
            }
        } else if toolCount > 0 {
            parts.append("\(toolCount) 步操作")
        }
        return parts.isEmpty ? "查看过程" : parts.joined(separator: " · ")
    }

    // MARK: - Internal Bounded Helpers

    public static func utf8Prefix(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.prefix(maxBytes + 1).count > maxBytes else { return text }
        var end = text.startIndex
        var used = 0
        for scalar in text.unicodeScalars {
            let len = scalar.utf8.count
            if used + len > maxBytes { break }
            used += len
            end = text.unicodeScalars.index(after: end)
        }
        return String(text[..<end])
    }

    private static func resolvePath(activity: DSHToolActivity, boundedArgs: String) -> String? {
        if let f = activity.fileSummary, !f.isEmpty { return f }
        return extractStringField(["path", "file", "file_path", "target"], from: boundedArgs)
    }

    private static func extractStringField(_ keys: [String], from boundedArgs: String) -> String? {
        for key in keys {
            let escapedKey = NSRegularExpression.escapedPattern(for: key)
            let pattern = "\"\(escapedKey)\"\\s*:\\s*(\"(?:\\\\.|[^\"\\\\])*\")"
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: boundedArgs, range: NSRange(boundedArgs.startIndex..., in: boundedArgs)),
                  let range = Range(match.range(at: 1), in: boundedArgs),
                  let data = String(boundedArgs[range]).data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(String.self, from: data) else { continue }
            return truncateSingleLine(decoded, limit: 160)
        }
        return nil
    }

    private static func extractLineRange(from boundedArgs: String) -> String? {
        let offset = extractIntField(["offset", "start_line", "startLine"], from: boundedArgs)
        let limit = extractIntField(["limit", "end_line", "endLine"], from: boundedArgs)
        if let o = offset, let l = limit {
            let end = boundedArgs.contains("limit") ? (o + l - 1) : l
            return "L\(o)–\(max(o, end))"
        }
        if let o = offset { return "自 L\(o)" }
        return nil
    }

    private static func extractIntField(_ keys: [String], from boundedArgs: String) -> Int? {
        for key in keys {
            let pattern = "\"\(key)\"\\s*:\\s*([0-9]{1,7})"
            if let range = boundedArgs.range(of: pattern, options: .regularExpression) {
                let match = String(boundedArgs[range])
                if let colon = match.firstIndex(of: ":") {
                    let numStr = match[match.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if let val = Int(numStr) { return val }
                }
            }
        }
        return nil
    }

    private static func extractFirstCodeSymbol(from boundedArgs: String) -> String? {
        let patterns = [
            "(?:def|func|class|struct|enum)\\s+([A-Za-z_][A-Za-z0-9_]{1,40})"
        ]
        for pattern in patterns {
            if let range = boundedArgs.range(of: pattern, options: .regularExpression) {
                let token = String(boundedArgs[range])
                let parts = token.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2 { return String(parts[1]) }
            }
        }
        return nil
    }

    private static func inferPythonIntent(from boundedArgs: String, isJob: Bool) -> String {
        if let purpose = extractStringField(["purpose", "description", "title", "summary"], from: boundedArgs),
           !purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return truncateSingleLine(purpose, limit: 64)
        }
        // PTC run_code has a fixed external schema: accept its explicit first-line label.
        let lines = boundedArgs.replacingOccurrences(of: "\\n", with: "\n")
        if let range = lines.range(of: #"#\s*(?:purpose|目的|用途)\s*[:：]\s*[^\n]+"#, options: [.regularExpression, .caseInsensitive]) {
            let comment = String(lines[range])
            if let colon = comment.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                return truncateSingleLine(String(comment[comment.index(after: colon)...]), limit: 64)
            }
        }
        let lower = boundedArgs.lowercased()
        if lower.contains("pytest") || lower.contains("unittest") || lower.contains("assert") {
            return isJob ? "后台 Python 测试任务" : "执行 Python 语法与自检验证"
        }
        if lower.contains("ast.parse") || lower.contains("compile(") || lower.contains("py_compile") {
            return "执行 Python 语法静态检查"
        }
        if lower.contains("numpy") || lower.contains("pandas") || lower.contains("statistics") {
            return isJob ? "后台 Python 数据分析" : "执行 Python 数值计算"
        }
        if lower.contains("requests.") || lower.contains("urlopen") { return "用 Python 检查接口响应与网络数据" }
        if lower.contains("write_text") || lower.contains("write_bytes") { return "用 Python 生成或更新工作区文件" }
        if lower.contains("read_text") || lower.contains("open(") { return "用 Python 读取并分析文件内容" }
        if lower.contains("re.search") || lower.contains("re.findall") { return "用 Python 核对文本与正则匹配" }
        if let symbol = extractFirstCodeSymbol(from: boundedArgs) { return "用 Python 检查 \(symbol) 的实现" }
        return isJob ? "后台运行 Python 脚本并收集结果" : "运行 Python 脚本并核对输出结果"
    }

    private static func outcomeMetric(for activity: DSHToolActivity, state: ChatToolExecutionState) -> String? {
        var parts: [String] = []
        switch state {
        case .succeeded:
            let lower = activity.toolName.lowercased()
            if (lower == "read" || lower == "workspace_read"), !activity.result.isEmpty {
                let preview = utf8Prefix(activity.result, maxBytes: maxMicroDiffBytes)
                let lineCount = preview.reduce(1) { $0 + ($1 == "\n" ? 1 : 0) }
                if lineCount > 1 {
                    let truncated = activity.result.utf8.prefix(maxMicroDiffBytes + 1).count > maxMicroDiffBytes
                    parts.append("\(truncated ? "预览 " : "")\(lineCount) 行")
                }
            } else if lower == "edit" || lower == "workspace_edit" || lower == "apply_patch" || lower == "patch" {
                parts.append("已更新")
            } else if lower == "python_exec" || lower == "run_code" {
                parts.append("通过")
            }
            if let dur = activity.formattedDuration { parts.append(dur) }
            return parts.isEmpty ? "完成" : parts.joined(separator: " · ")
        case .failed:
            return activity.formattedDuration.map { "失败 · \($0)" } ?? "失败"
        case .cancelled:
            return "已取消"
        case .awaitingApproval:
            return "待审批"
        case .unknown:
            return "回执未知"
        case .preparing:
            return "准备中"
        case .running:
            return nil
        }
    }

    private static func extractErrorSnippet(from result: String) -> String? {
        let prefix = utf8Prefix(result, maxBytes: 256)
        let lines = prefix.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let important = lines.first(where: {
            $0.localizedCaseInsensitiveContains("error") ||
            $0.localizedCaseInsensitiveContains("exception") ||
            $0.localizedCaseInsensitiveContains("failed") ||
            $0.contains("失败")
        }) {
            return truncateSingleLine(important, limit: 64)
        }
        return lines.first.map { truncateSingleLine($0, limit: 64) }
    }

    private static func truncateSingleLine(_ text: String, limit: Int) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard flat.count > limit else { return flat }
        return String(flat.prefix(max(1, limit - 1))) + "…"
    }

    /// D-6: Unified compact duration formatting (`120ms` / `1.4s`) for intent rows & badges.
    public static func formatCompactDuration(ms: Int) -> String {
        guard ms >= 0 else { return "0ms" }
        if ms < 1_000 { return "\(ms)ms" }
        return String(format: "%.1fs", Double(ms) / 1_000.0)
    }
}
