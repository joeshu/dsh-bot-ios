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
        public let purpose: String?
        public let purposeSource: String?
        public let operation: String
        public let addedLines: Int
        public let removedLines: Int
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
        let key = activity.presentationRevision.uuidString as NSString
        if let cached = intentCache.object(forKey: key) { return cached.value }
        let arguments = utf8Prefix(activity.arguments, maxBytes: maxIntentArgBytes)
        let value = synthesize(activity, boundedArgs: arguments)
        intentCache.setObject(IntentBox(value), forKey: key, cost: maxIntentArgBytes + maxMicroDiffBytes + 1024)
        return value
    }

    private static func synthesize(_ activity: DSHToolActivity, boundedArgs: String) -> IntentPresentation {
        let path = resolvePath(activity: activity, boundedArgs: boundedArgs)
        let fileName = path.map { URL(fileURLWithPath: $0).lastPathComponent }
        let lowerTool = activity.toolName.lowercased()
        let state = ChatToolExecutionState(phase: activity.phase)
        let isRunning = (state == .running || state == .preparing)

        var title: String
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
            title = isRunning ? "正在运行 JavaScript 脚本" : "运行 JavaScript 脚本"

        case "terminal_exec", "terminal_session", "terminal_job_start":
            icon = "terminal"
            if let cmd = extractStringField(["command", "cmd"], from: boundedArgs) {
                let shortCmd = truncateSingleLine(SecretRedactor.redactCommonTokens(cmd), limit: 36)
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
                title = isRunning ? "正在联网搜索「\(truncateSingleLine(q, limit: 26))」" : "联网搜索「\(truncateSingleLine(q, limit: 26))」"
            } else {
                title = isRunning ? "正在联网检索" : "联网搜索资料"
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
            if let summary = extractStringField(["command", "action"], from: boundedArgs), !summary.isEmpty {
                title = "\(activity.displayLabel) · \(truncateSingleLine(summary, limit: 32))"
            } else {
                title = activity.displayLabel
            }
        }

        let operation = title
        let purposeKeys = ["run_code", "python_job_start", "node_job_start", "terminal_job_start"].contains(lowerTool)
            ? ["purpose", "description"] : ["purpose"]
        let argumentPurpose = extractStringField(purposeKeys, from: boundedArgs).flatMap(validPurpose)
        let commentPurpose = explicitCommentPurpose(from: boundedArgs, tool: lowerTool)
        let supplied = argumentPurpose ?? commentPurpose
        let purpose = (activity.intent.flatMap { validPurpose($0.summary) } ?? supplied).map { SecretRedactor.redactCommonTokens($0) }
        if let purpose {
            title = purpose
        } else if ["terminal_exec", "terminal_job_start", "terminal_session"].contains(lowerTool),
                  let cmd = extractStringField(["command", "cmd"], from: boundedArgs),
                  let action = terminalAction(cmd) {
            title = isRunning ? "正在" + action : action
        }

        let outcome = outcomeMetric(for: activity, state: state)
        let err = (state == .failed && !activity.wasBlockedByTextOnlyRetry) ? extractErrorSnippet(from: activity.result, kind: activity.errorKind).map { SecretRedactor.redactCommonTokens($0) } : nil
        let diffCounts: (added: Int, removed: Int)
        if state == .succeeded,
           (lowerTool == "edit" || lowerTool == "workspace_edit" || lowerTool == "apply_patch" || lowerTool == "patch"),
           let diff = microDiff(for: activity) {
            diffCounts = (diff.addedCount, diff.removedCount)
        } else {
            diffCounts = (0, 0)
        }

        return IntentPresentation(
            title: title,
            targetPill: fileName,
            outcomeSummary: outcome,
            errorSnippet: err,
            icon: icon,
            purpose: purpose,
            purposeSource: activity.intent?.source ?? (argumentPurpose != nil ? "argument" : (commentPurpose == nil ? nil : "explicitComment")),
            operation: operation,
            addedLines: diffCounts.added,
            removedLines: diffCounts.removed
        )
    }

    private static func terminalAction(_ command: String) -> String? {
        guard command.rangeOfCharacter(from: CharacterSet(charactersIn: "|;&\n<>$\u{60}")) == nil else { return nil }
        let words = command.split(whereSeparator: { $0.isWhitespace })
        guard let first = words.first else { return nil }
        switch first {
        case "ls": return "列出目录内容"
        case "rg", "grep": return "检索文本内容"
        case "find": return "查找文件与目录"
        case "du": return "统计磁盘占用"
        case "wc": return "统计文本数量"
        case "git" where words.dropFirst().first == "log": return "查看提交历史"
        case "git" where words.dropFirst().first == "branch" && words.count == 2: return "列出 Git 分支"
        case "node" where words.dropFirst().first == "--check": return "检查 JavaScript 语法"
        case "pwd": return "确认工作目录"
        case "which": return "检查命令路径"
        case "file": return "识别文件类型"
        case "git" where words.dropFirst().first == "status": return "检查 Git 工作区状态"
        case "git" where words.dropFirst().first == "diff": return "查看 Git 变更"
        case "unzip" where words.dropFirst().first == "-l": return "查看压缩包目录"
        case "python", "python3":
            if words.dropFirst().prefix(2).elementsEqual(["-m", "py_compile"]) { return "检查 Python 语法" }
            return nil
        default: return nil
        }
    }

    static func receiptTitle(_ items: [DSHToolActivity]) -> String {
        guard let first = items.first else { return "工具记录" }
        let summary = groupSummary(items)
        guard summary.hasSuffix("项工具操作 · 展开查看各步用途") else { return summary }
        if items.allSatisfy({ $0.toolName == first.toolName }) {
            if items.allSatisfy({ present($0).title == present(first).title }) {
                return "\(present(first).title) · \(items.count) 次"
            }
            return compactGroupLabel(items)
        }
        var labels: [String] = []
        for item in items {
            let label = localizedToolBadge(for: item.toolName).label
            if !labels.contains(label) { labels.append(label) }
            if labels.count == 3 { break }
        }
        return labels.prefix(2).joined(separator: "、") + (labels.count > 2 ? "等" : "") + " · \(items.count) 项"
    }

    static func receiptDuration(_ items: [DSHToolActivity]) -> String? {
        guard !items.isEmpty else { return nil }
        var total = 0
        for item in items {
            guard let ms = item.durationMs, ms >= 0, ms <= Int.max - total else { return nil }
            total += ms
        }
        guard total >= 1000 else { return nil }
        let label = (10_000..<60_000).contains(total) ? "\(total / 1000)s" : formatCompactDuration(ms: total)
        return items.count > 1 ? "累计 " + label : label
    }

    static func compactGroupLabel(_ activities: [DSHToolActivity]) -> String {
        guard let first = activities.first,
              activities.allSatisfy({ $0.toolName == first.toolName }) else {
            return "\(activities.count) 项工具操作"
        }
        let badge = localizedToolBadge(for: first.toolName).label
        guard ["read", "workspace_read", "edit", "workspace_edit", "write", "workspace_write"].contains(first.toolName) else {
            return "\(badge) ×\(activities.count)"
        }
        let names = activities.compactMap { present($0).targetPill }
        guard names.count == activities.count, let name = names.first else {
            return "\(badge) ×\(activities.count)"
        }
        let files = Set(names)
        let target = files.count == 1 ? name : "\(name) 等"
        return "\(badge) \(target) · \(activities.count) 次"
    }

    /// Only shared explicit purposes may name an entire group. Mixed and
    /// missing purposes remain a factual count rather than the first task.
    public static func groupSummary(_ activities: [DSHToolActivity]) -> String {
        guard let first = activities.first else { return "工具步骤" }
        if activities.count == 1 { return present(first).title }
        if let purpose = present(first).purpose,
           activities.allSatisfy({ present($0).purpose == purpose && $0.parentCallId == first.parentCallId }) {
            return "\(purpose) · \(activities.count) 步"
        }
        return "\(activities.count) 项工具操作 · 展开查看各步用途"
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
            if let patchStr = (obj["patch"] ?? obj["patch_text"] ?? obj["diff"] ?? obj["input"]) as? String {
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
            if row.hasPrefix("+++") || row.hasPrefix("---") || row.hasPrefix("@@") || row.hasPrefix("*** ") { continue }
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
                      normalizedFileKey(activities[next]) == file,
                      activities[next].parentCallId == current.parentCallId,
                      present(activities[next]).purpose == present(current).purpose {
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
                        aggregatedTitle: (present(current).purpose ?? "分段读取 \(shortName)") + "（共 \(group.count) 段）",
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
        if !activities.isEmpty, activities.count == toolCount {
            parts.append(groupSummary(activities))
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

    private static func validPurpose(_ raw: String) -> String? {
        let value = String(raw.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = value.replacingOccurrences(of: #"[`"'“”「」]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[。.!！]+$"#, with: "", options: .regularExpression)
        let target = #"(?:[^\s，,；;。]+\.[a-zA-Z0-9]{1,12}|(?:files|src|ios|workspace)/[^\s，,；;。]+)"#
        let range = #"(?:\s*[（(]?L?\d+(?:[–—:-]\d+)?[）)]?)?"#
        let patterns = [
            #"^(?:(?:正在)?(?:读取|阅读|查看|写入|创建|修改|更新|编辑|保存|运行|执行|打开|搜索|检索)(?:并(?:分析|查看))?\s*(?:(?:工作区|本地)?(?:文件|脚本|代码|目录)|Python 脚本|JavaScript 脚本)?|(?:read|write|edit|update|run|execute|open|inspect)(?: the)?(?: file| script| code)?)$"#,
            #"^(?:正在)?(?:读取|阅读|查看|写入|创建|修改|更新|编辑|保存|运行|执行|打开)(?:并(?:分析|查看))?\s*(?:文件\s*)?"# + target + range + "$",
            #"^(?:read|write|edit|update|run|execute|open|inspect)(?: the)?(?: file)?\s+"# + target + range + "$"
        ]
        guard !value.isEmpty, !patterns.contains(where: {
            normalized.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
        }) else { return nil }
        return value
    }

    /// Scan only complete top-level JSON strings; nested fields and code
    /// literals must never become task declarations. Works on clipped JSON.
    private static func extractStringField(_ keys: [String], from boundedArgs: String) -> String? {
        var depth = 0
        var inString = false
        var escaped = false
        var keyExpected = true
        var currentKey = ""
        var token = ""
        var kind = 0 // 1: root key, 2: root value, 0: ignored
        var values: [String: String] = [:]
        for char in boundedArgs {
            if inString {
                if char == "\"" && !escaped {
                    if kind != 0, let data = ("\"" + token + "\"").data(using: .utf8),
                       let decoded = try? JSONDecoder().decode(String.self, from: data) {
                        if kind == 1 { currentKey = decoded }
                        else { values[currentKey] = decoded }
                    }
                    inString = false
                    kind = 0
                } else {
                    if kind != 0 { token.append(char) }
                    escaped = char == "\\" && !escaped
                }
                continue
            }
            switch char {
            case "\"":
                inString = true; escaped = false; token = ""
                kind = depth == 1 ? (keyExpected ? 1 : (keys.contains(currentKey) ? 2 : 0)) : 0
            case "{", "[": depth += 1
            case "}", "]": depth -= 1
            case ":" where depth == 1: keyExpected = false
            case "," where depth == 1: keyExpected = true; currentKey = ""
            default: break
            }
        }
        return keys.compactMap { values[$0] }.first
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

    private static func explicitCommentPurpose(from args: String, tool: String) -> String? {
        guard ["python_exec", "python_job_start", "run_code", "node_exec", "node_job_start", "js_eval", "terminal_exec", "terminal_job_start"].contains(tool),
              let code = extractStringField(["code", "script", "command"], from: args),
              let first = code.components(separatedBy: .newlines).first else { return nil }
        let pattern = #"^\s*(?:#|//)\s*(?:purpose|目的|用途)\s*[:：]\s*(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: first, range: NSRange(first.startIndex..., in: first)),
              let range = Range(match.range(at: 1), in: first) else { return nil }
        return validPurpose(String(first[range]))
    }

    private static func inferPythonIntent(from boundedArgs: String, isJob: Bool) -> String {
        isJob ? "后台运行 Python 脚本" : "运行 Python 脚本"
    }

    private static func outcomeMetric(for activity: DSHToolActivity, state: ChatToolExecutionState) -> String? {
        if activity.wasBlockedByTextOnlyRetry { return "未执行 · 文字重试" }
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
            } else if (lower == "grep" || lower == "workspace_search" || lower == "glob" || lower == "workspace_list"), !activity.result.isEmpty {
                let preview = utf8Prefix(activity.result, maxBytes: maxMicroDiffBytes)
                let nonEmptyCount = preview.split(separator: "\n", omittingEmptySubsequences: true).count
                if nonEmptyCount > 0 {
                    let unit = (lower == "grep" || lower == "workspace_search") ? "处" : "项"
                    parts.append("\(nonEmptyCount) \(unit)")
                }
            }
            if let dur = activity.formattedDuration { parts.append(dur) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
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

    public static func localizedToolBadge(for toolName: String) -> (label: String, icon: String) {
        let lower = toolName.lowercased()
        switch lower {
        case "read", "workspace_read":
            return ("读取", "doc.text")
        case "edit", "workspace_edit", "apply_patch", "patch":
            return ("修改", "pencil.line")
        case "write", "workspace_write":
            return ("写入", "doc.badge.plus")
        case "python_exec", "run_code", "python_job_start":
            return ("Python", "chevron.left.forwardslash.chevron.right")
        case "node_exec", "js_eval", "node_job_start":
            return ("JS", "bolt.horizontal")
        case "terminal_exec", "terminal_session", "terminal_job_start":
            return ("终端", "terminal")
        case "grep", "glob", "workspace_search", "workspace_list":
            return ("检索", "magnifyingglass")
        case "web_search", "web_fetch":
            return ("联网", "globe")
        case "subagent":
            return ("子智能体", "person.2")
        case "git_workspace":
            return ("Git", "arrow.triangle.branch")
        case "memory_save", "memory_list":
            return ("记忆", "tray.full")
        default:
            if lower.hasPrefix("browser_") {
                return ("浏览器", "safari")
            }
            if lower.hasPrefix("redteam_") {
                return ("安全演练", "shield.lefthalf.filled")
            }
            if lower.hasPrefix("remote_mcp") {
                return ("MCP", "network")
            }
            return ("工具", "wrench.and.screwdriver")
        }
    }

    public static func editDiffCounts(for activity: DSHToolActivity) -> (added: Int, removed: Int)? {
        let pres = present(activity)
        guard pres.addedLines > 0 || pres.removedLines > 0 else { return nil }
        return (pres.addedLines, pres.removedLines)
    }

    public static func cleanDisplayOperation(_ raw: String) -> String {
        var cleaned = raw.replacingOccurrences(of: "`", with: "")
        while cleaned.contains("  ") {
            cleaned = cleaned.replacingOccurrences(of: "  ", with: " ")
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractErrorSnippet(from result: String, kind: String?) -> String? {
        switch kind {
        case "transport_unknown": return "未收到运行时回执。请先核对任务和文件状态，避免重复执行。"
        case "memory_pressure": return "内存不足，任务暂未启动。请释放内存或减小处理批次。"
        case "execution_timeout": return "执行超时，请先核对已产生的结果，再分批处理或改用后台任务。"
        default: break
        }
        let prefix = utf8Prefix(result, maxBytes: 1024)
        if prefix.contains("超过 IPC 上限") || prefix.contains("IPC 数据过大") {
            return truncateSingleLine(prefix, limit: 180)
        }
        if prefix.contains("IPC frame exceeds max size") {
            return "IPC 数据超过 16 MiB，请分页读取或保存为文件，先核对执行结果。"
        }
        if prefix.contains("IPC request timeout") || prefix.contains("IPC request timed out") || prefix.contains("IPC channel closed") {
            return "运行时未返回回执，请先核对文件和任务状态，避免重复执行。"
        }
        if prefix.contains("MemoryGovernor") && prefix.contains("内存") {
            return "设备内存不足，任务暂未启动。请释放内存或减小处理批次。"
        }
        if prefix.contains("Local Python execution timed out") {
            return "Python 执行超时，请核对已写入的文件，再分批处理或改用后台任务。"
        }
        let end = String(decoding: result.utf8.suffix(2048), as: UTF8.self)
        if prefix.contains("Traceback") || prefix.contains("[Python Error") || prefix.contains("IPC error (-32000)") {
            if let cause = end.split(separator: "\n").last(where: { $0.contains("ModuleNotFoundError: No module named") }),
               let module = cause.split(separator: "'").dropFirst().first,
               String(module).range(of: #"^[A-Za-z_][A-Za-z0-9_.]{0,79}$"#, options: .regularExpression) != nil {
                return "Python 缺少模块 \(module)，请检查当前环境中的依赖。"
            }
        }
        // DSH may wrap the receipt in "Error:" or "Tool failed:".
        if let marker = prefix.range(of: #"^(?:(?:Error|Tool failed):\s*)?\[exit -?\d+\]"#, options: .regularExpression) {
            let code = prefix[marker].split(separator: "[").last?.dropFirst(5).dropLast() ?? ""
            let detail = prefix[marker.upperBound...].split(separator: "\n").map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if code == "127" {
                if let line = detail.first(where: { $0.contains("not found") }) {
                    if line.contains("python3:") || line.contains("python:") || line.contains("plutil:") {
                        return "iSH 未找到所需命令（127）。请改用 python_exec，读取 plist 可用 plistlib。"
                    }
                    return truncateSingleLine("iSH · " + line, limit: 120)
                }
                return "iSH 找不到命令（127），请检查工具是否已安装及 PATH。"
            }
            let reason = detail.first { !$0.isEmpty && !$0.hasPrefix("dsbot:") && !$0.allSatisfy { $0 == ">" || $0 == " " } }
            return truncateSingleLine("iSH · 退出码 \(code) · " + (reason ?? "没有错误详情，请检查命令和文件路径。"), limit: 120)
        }
        if prefix.contains("[Python Error (exit ") || prefix.contains("Traceback (most recent call last)") ||
            prefix.hasPrefix("Tool failed: IPC error (-32000):") {
            let tail = String(decoding: result.utf8.suffix(2048), as: UTF8.self)
            let lines = (prefix + "\n" + tail).split(separator: "\n")
            if let marker = lines.firstIndex(where: { $0.contains("[Python Error (exit ") }),
               marker + 1 < lines.count, !lines[marker + 1].hasPrefix("Traceback") {
                let reason = String(lines[marker + 1])
                if reason.contains("PermissionError") && reason.contains("/tmp/") {
                    return "iOS 无权写入 /tmp，请用 tempfile.TemporaryDirectory() 或 WORKSPACE。"
                }
                return truncateSingleLine(reason, limit: 120)
            }
            if let cause = lines.last(where: {
                $0.range(of: #"^[\w.]+(?:Error|Exception|Interrupt|Exit):"#, options: .regularExpression) != nil
            }) {
                if cause.hasPrefix("PermissionError:") && cause.contains("/tmp/") {
                    return "iOS 无权写入 /tmp，请用 tempfile.TemporaryDirectory() 或 WORKSPACE。"
                }
                return truncateSingleLine(String(cause), limit: 120)
            }
            if prefix.contains("Traceback") || tail.contains("Traceback") {
                return "Python 执行异常，请打开完整工具记录查看堆栈。"
            }
            if prefix.hasPrefix("Tool failed: IPC error (-32000):") {
                return truncateSingleLine(String(prefix.dropFirst("Tool failed: IPC error (-32000):".count)), limit: 120)
            }
        }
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

    /// Compact durations for tool receipts, including long-running work.
    public static func formatCompactDuration(ms: Int) -> String {
        guard ms >= 0 else { return "0ms" }
        if ms < 1_000 { return "\(ms)ms" }
        let seconds = ms / 1_000
        if seconds >= 3_600 { return "\(seconds / 3_600)h \((seconds % 3_600) / 60)m" }
        if seconds >= 60 { return "\(seconds / 60)m \(seconds % 60)s" }
        return String(format: "%.1fs", Double(ms) / 1_000.0)
    }
}
