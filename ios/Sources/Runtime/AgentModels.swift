import Foundation
import Combine

public enum LocalAgentState: Equatable {
    case idle
    case starting
    case ready
    case failed(String)
}

public struct PendingApproval: Identifiable, Equatable {
    public let id: String
    public let sessionId: String
    public let turnId: String
    public let tool: String
    public let summary: String
    public let isDSH: Bool
    public let permissionMode: String

    public var requiresExplicitApproval = false

    public var modeLabel: String {
        switch permissionMode {
        case "autoReview": return "自动审查"
        case "readOnly": return "只读保护"
        default: return "标准审批"
        }
    }

    public var confirmationReason: String {
        if permissionMode == "autoReview" {
            return isDSH
                ? "本次操作触发了人工审批规则；自动审查不会替你批准高危操作。"
                : "本次操作触发了人工审批规则，仍需你确认。"
        }
        if permissionMode == "readOnly" { return "只读保护未自动批准此操作，请核对请求范围。" }
        return "当前档位要求手动确认这项操作。"
    }
}

public struct DSHQuestionOption: Identifiable, Equatable {
    public let label: String
    public let description: String
    public var id: String { label }
}

public struct DSHQuestionItem: Identifiable, Equatable {
    public let id: String
    public let question: String
    public let detail: String
    public let header: String
    public let multiSelect: Bool
    public let options: [DSHQuestionOption]
}

public struct PendingDSHQuestion: Identifiable, Equatable {
    public let id: String
    public let sessionId: String
    public let turnId: String
    public let questions: [DSHQuestionItem]
}

public struct DSHAgentPresetOption: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let description: String
    public let broken: String?

    public var isAvailable: Bool { broken == nil }
}

/// A model task declaration, separate from execution status and tool output.
public struct DSHToolIntent: Equatable, Sendable {
    public let summary: String
    public let source: String

    public static func decode(_ value: Any?) -> DSHToolIntent? {
        guard let raw = value as? [String: Any], raw["version"] as? Int == 1,
              let summary = raw["summary"] as? String,
              let source = raw["source"] as? String,
              ["argument", "explicitComment"].contains(source) else { return nil }
        let cleaned = SecretRedactor.redactCommonTokens(String(summary.prefix(160)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return DSHToolIntent(summary: cleaned, source: source)
    }
}

public struct DSHToolParent: Equatable, Sendable {
    public let activityId: String
    public let summary: String?
    public static func decode(_ value: Any?) -> DSHToolParent? {
        guard let raw = value as? [String: Any], let id = raw["activityId"] as? String,
              id.hasPrefix("dsh-tool-"), id.count <= 80 else { return nil }
        let summary = (raw["summary"] as? String).map { SecretRedactor.redactCommonTokens(String($0.prefix(160))) }
        return DSHToolParent(activityId: id, summary: summary)
    }
}

public struct DSHToolActivity: Identifiable, Equatable, Sendable {
    public let id: String
    public let callId: String
    public let sessionId: String
    public let turnId: String
    public let toolName: String
    public var phase: String { didSet { presentationRevision = UUID() } }
    public var arguments: String { didSet { presentationRevision = UUID() } }
    public var result: String { didSet { presentationRevision = UUID() } }
    public var errorKind: String? = nil { didSet { presentationRevision = UUID() } }
    public var fileSummary: String? = nil { didSet { presentationRevision = UUID() } }
    public var timestamp: Date
    public var sequence: Int?
    public var callSequence: Int?
    var checkpointTurn: Int? = nil
    public var durationMs: Int? = nil { didSet { presentationRevision = UUID() } }
    /// Optional event times; legacy/PTC result-only rows need not have a start.
    public var startedAt: Date? = nil
    public var finishedAt: Date? = nil
    public var intent: DSHToolIntent? = nil { didSet { presentationRevision = UUID() } }
    public var parentCallId: String? = nil { didSet { presentationRevision = UUID() } }

    public var parentTask: DSHToolParent? = nil { didSet { presentationRevision = UUID() } }
    /// Changes once per input mutation; rendering can hit the cache without scanning payloads.
    public private(set) var presentationRevision = UUID()

    public static func == (lhs: Self, rhs: Self) -> Bool {
        // Cache invalidation identity is not part of durable activity equality.
        lhs.id == rhs.id && lhs.callId == rhs.callId && lhs.sessionId == rhs.sessionId
            && lhs.turnId == rhs.turnId && lhs.toolName == rhs.toolName && lhs.phase == rhs.phase
            && lhs.arguments == rhs.arguments && lhs.result == rhs.result && lhs.errorKind == rhs.errorKind && lhs.fileSummary == rhs.fileSummary
            && lhs.timestamp == rhs.timestamp && lhs.sequence == rhs.sequence && lhs.callSequence == rhs.callSequence
            && lhs.checkpointTurn == rhs.checkpointTurn
            && lhs.durationMs == rhs.durationMs && lhs.startedAt == rhs.startedAt && lhs.finishedAt == rhs.finishedAt
            && lhs.intent == rhs.intent && lhs.parentCallId == rhs.parentCallId && lhs.parentTask == rhs.parentTask
    }

    public var formattedDuration: String? {
        guard let ms = durationMs, ms >= 0 else { return nil }
        if ms < 1_000 { return "\(ms)ms" }
        let seconds = Double(ms) / 1_000.0
        return String(format: "%.1fs", seconds)
    }

    /// A text-only model retry records a guarded tool attempt as a failed
    /// receipt in the event stream. The operation itself was never executed.
    public var wasBlockedByTextOnlyRetry: Bool {
        guard phase == "failed" else { return false }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = trimmed.range(of: "Error:", options: [.anchored, .caseInsensitive])
            .map { String(trimmed[$0.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? trimmed
        return message.hasPrefix("故障恢复只生成文字")
    }

    public var displayLabel: String {
        switch toolName {
        case "web_search": return "联网搜索"
        case "web_fetch": return "网页抓取"
        case "terminal_exec": return "终端命令"
        case "terminal_session": return "终端会话"
        case "terminal_job_start": return "终端后台任务"
        case "python_exec", "run_code": return "Python 执行"
        case "python_job_start": return "Python 后台任务"
        case "python_pkg": return "Python 包管理"
        case "node_exec": return "Node.js 执行"
        case "node_job_start": return "Node.js 后台任务"
        case "js_eval": return "JS 沙盒"
        case "read", "workspace_read": return "读取文件"
        case "write", "workspace_write": return "写入文件"
        case "edit", "workspace_edit", "apply_patch", "patch": return "编辑文件"
        case "glob", "grep", "workspace_list", "workspace_search": return "搜索工作区"
        case "memory_save": return "保存记忆"
        case "memory_list": return "查询记忆"
        case "ios_runtime_inspect": return "运行时自检"
        case "device_status": return "设备状态"
        case "apk_install": return "安装离线包"
        case "remote_mcp_list", "remote_mcp_call": return "远程 MCP"
        case "subagent": return "子智能体"
        case "git_workspace": return "工作区 Git"
        case "browser_open": return "内置浏览器 · 打开网页"
        case "browser_search": return "内置浏览器 · 搜索网页"
        case "browser_snapshot": return "内置浏览器 · 读取页面"
        case "browser_click": return "内置浏览器 · 点击元素"
        case "browser_type": return "内置浏览器 · 填写表单"
        case "browser_select": return "内置浏览器 · 选择下拉项"
        case "browser_press_key": return "内置浏览器 · 发送按键"
        case "browser_scroll": return "内置浏览器 · 滚动页面"
        case "browser_screenshot": return "内置浏览器 · 页面截图与 OCR"
        case "browser_back": return "内置浏览器 · 返回上页"
        case "browser_forward": return "内置浏览器 · 前进下页"
        case "browser_reload": return "内置浏览器 · 刷新页面"
        case "browser_wait": return "内置浏览器 · 等待加载"
        case "browser_eval": return "内置浏览器 · 提取数据"
        case "browser_handoff": return "内置浏览器 · 请求人工接管"
        default:
            if toolName.hasPrefix("redteam_") { return "红队工具" }
            return "插件/扩展工具"
        }
    }

    public var actionSummary: String? {
        Self.extractActionSummary(toolName: toolName, arguments: arguments, fileSummary: fileSummary)
    }

    public static func extractActionSummary(toolName: String, arguments: String, fileSummary: String? = nil) -> String? {
        if let fs = fileSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !fs.isEmpty {
            return compactSummary(fs)
        }
        let trimmedArgs = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedArgs.isEmpty else { return nil }
        guard let data = trimmedArgs.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return compactSummary(trimmedArgs)
        }
        func str(_ keys: [String]) -> String? {
            for k in keys {
                if let v = dict[k] as? String {
                    let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { return t }
                }
            }
            return nil
        }
        switch toolName {
        case "terminal_exec", "terminal_job_start":
            if let cmd = str(["command", "cmd", "script"]) {
                return compactSummary(firstMeaningfulLine(cmd))
            }
        case "terminal_session":
            let act = str(["action"]) ?? "exec"
            if let cmd = str(["command", "input", "cmd"]) {
                return compactSummary("\(act): \(firstMeaningfulLine(cmd))")
            }
            return compactSummary(act)
        case "python_exec", "python_job_start", "run_code", "node_exec", "node_job_start", "js_eval":
            if let code = str(["code", "script", "expression"]) {
                return compactSummary(firstMeaningfulLine(code))
            }
        case "read", "write", "edit", "delete", "workspace_read", "workspace_write", "workspace_edit":
            if let p = str(["file_path", "path", "target_file"]) {
                return compactSummary(p)
            }
        case "grep", "glob", "workspace_search", "workspace_list":
            let pat = str(["pattern", "query", "glob"])
            let p = str(["path", "directory"])
            if let pat, let p { return compactSummary("\(pat) @ \(p)") }
            if let pat { return compactSummary(pat) }
            if let p { return compactSummary(p) }
        case "web_fetch", "browser_open":
            if let u = str(["url", "uri"]) { return compactSummary(u) }
        case "web_search", "browser_search", "memory_list":
            if let q = str(["query", "q", "keyword"]) { return compactSummary(q) }
        case "memory_save":
            if let t = str(["title", "content"]) { return compactSummary(t) }
        case "python_pkg":
            let act = str(["action"]) ?? "list"
            if let pkg = str(["packageName", "package"]) { return compactSummary("\(act) \(pkg)") }
            return compactSummary(act)
        case "apk_install":
            if let pkgs = dict["packages"] as? [String], !pkgs.isEmpty {
                return compactSummary(pkgs.joined(separator: ", "))
            }
            if let p = str(["package", "packages"]) { return compactSummary(p) }
        case "subagent":
            if let d = str(["description", "prompt", "task"]) { return compactSummary(d) }
        default:
            break
        }
        if let fallback = str(["command", "cmd", "file_path", "path", "url", "query", "pattern", "action", "title", "target", "host", "name"]) {
            return compactSummary(firstMeaningfulLine(fallback))
        }
        return nil
    }

    private static func firstMeaningfulLine(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let comment = lines.first(where: { $0.hasPrefix("#") || $0.hasPrefix("//") }) {
            let cleaned = comment.drop(while: { $0 == "#" || $0 == "/" || $0 == " " })
            if !cleaned.isEmpty { return String(cleaned) }
        }
        if let nonImport = lines.first(where: { !$0.hasPrefix("import ") && !$0.hasPrefix("from ") }) {
            return nonImport
        }
        return lines.first ?? text
    }

    private static func compactSummary(_ text: String, maxLength: Int = 72) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if singleLine.count <= maxLength { return singleLine }
        return String(singleLine.prefix(maxLength - 1)) + "…"
    }

    public var categoryIcon: String {
        switch toolName {
        case "terminal_exec", "terminal_session", "terminal_job_start": return "terminal.fill"
        case "python_exec", "python_job_start", "run_code": return "chevron.left.forwardslash.chevron.right"
        case "node_exec", "node_job_start", "js_eval": return "bolt.horizontal.fill"
        case "read", "workspace_read", "write", "workspace_write", "edit", "workspace_edit", "apply_patch", "patch", "delete": return "doc.text.fill"
        case "grep", "glob", "workspace_search", "workspace_list": return "magnifyingglass"
        case "web_fetch", "web_search": return "globe"
        case "memory_save", "memory_list": return "brain.head.profile"
        case "ios_runtime_inspect", "device_status": return "stethoscope"
        case "apk_install", "python_pkg": return "shippingbox.fill"
        case "subagent": return "person.2.fill"
        case "git_workspace": return "arrow.triangle.branch"
        default:
            if toolName.hasPrefix("browser_") { return "safari.fill" }
            if toolName.hasPrefix("redteam_") { return "shield.lefthalf.filled" }
            if toolName.hasPrefix("remote_mcp") { return "network" }
            return "wrench.and.screwdriver.fill"
        }
    }

    public var resultSummary: String? {
        guard phase == "completed" || phase == "failed" || phase == "cancelled" else { return nil }
        if wasBlockedByTextOnlyRetry { return "工具未执行" }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let data = trimmed.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let err = dict["error"] as? String, !err.isEmpty {
                return Self.compactSummary(err, maxLength: 56)
            }
            if let msg = dict["message"] as? String, !msg.isEmpty {
                return Self.compactSummary(msg, maxLength: 56)
            }
            if let status = dict["status"] as? Int {
                return "HTTP \(status)"
            }
            if let exitCode = dict["exitCode"] as? Int {
                return "exit \(exitCode)"
            }
            if let count = dict["count"] as? Int {
                return "共 \(count) 项"
            }
            if let total = dict["total"] as? Int {
                return "共 \(total) 条"
            }
            if let ok = dict["ok"] as? Bool {
                return ok ? "执行成功" : "执行失败"
            }
        }
        // Clean XML-wrapped file tool outputs such as `<path>/private/var/.../files/report.md</path>`
        if trimmed.hasPrefix("<path>"),
           let closeRange = trimmed.range(of: "</path>") {
            let rawPath = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 6)..<closeRange.lowerBound])
            let displayPath = Self.cleanSandboxPath(rawPath)
            switch toolName {
            case "write", "workspace_write": return "已写入 \(displayPath)"
            case "edit", "workspace_edit", "apply_patch", "patch": return "已更新 \(displayPath)"
            case "read", "workspace_read": return "已读取 \(displayPath)"
            default: return displayPath
            }
        }
        let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: true)
            .map { Self.cleanSandboxPath($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        let preview = Self.compactSummary(first, maxLength: 52)
        if lines.count > 1 {
            return "\(preview)（共 \(lines.count) 行）"
        }
        return preview
    }

    private static func cleanSandboxPath(_ text: String) -> String {
        var out = text
        if let filesRange = out.range(of: "/Documents/dsh-home/files/") {
            out = "files/" + String(out[filesRange.upperBound...])
        } else if let homeRange = out.range(of: "/Documents/dsh-home/") {
            out = String(out[homeRange.upperBound...])
        }
        return out
    }

    public var phaseLabel: String {
        if wasBlockedByTextOnlyRetry { return "未执行 · 文字重试" }
        switch phase {
        case "started": return "运行中"
        case "completed": return "已完成"
        case "failed": return "失败"
        case "cancelled": return "已取消"
        case "unknown": return "结果未知"
        default: return phase
        }
    }
}

public struct DSHToolActivityHistoryPage: Equatable {
    public let arguments: String
    public let argumentsNext: Int
    public let argumentsTotalBytes: Int
    public let result: String
    public let resultNext: Int
    public let resultTotalBytes: Int
    public let phase: String
}

public struct DSHApprovalAudit: Identifiable, Equatable {
    public let id: String
    public let sessionId: String
    public var toolName: String
    public var outcome: String
    public var timestamp: Date
    public var sequence: Int?
    public var callId: String? = nil
    public var toolActivityId: String? = nil
    public var decisionSequence: Int? = nil
    public var decidedAt: Date? = nil

    public var outcomeLabel: String {
        switch outcome {
        case "allowed-once": return "已批准"
        case "rejected": return "已拒绝"
        case "cancelled": return "已取消"
        case "unavailable": return "审批不可用，已拒绝"
        default: return "结果未知"
        }
    }
}

public struct SessionLiveTelemetry: Equatable, Sendable {
    public var latestRequestInputTokens: Int?
    var latestContextLimit: Int?
    var contextFraction: Double? {
        guard let tokens = latestRequestInputTokens, let limit = latestContextLimit, limit > 0 else { return nil }
        return Double(tokens) / Double(limit)
    }
    public var latestRequestModel: String?
    public var inputTokens: Int = 0
    public var cacheReadTokens: Int = 0
    public var outputTokens: Int = 0
    public var modelDurationMs: Int = 0
    public var ttftSumMs: Int = 0
    public var ttftSamples: Int = 0

    public var totalTokens: Int { inputTokens + cacheReadTokens + outputTokens }
    public var uncachedInputTokens: Int { inputTokens }
    public var cacheHitPercent: Int {
        let totalInput = inputTokens + cacheReadTokens
        guard totalInput > 0 else { return 0 }
        return min(100, Int((Double(cacheReadTokens) / Double(totalInput) * 100.0).rounded()))
    }
    public var averageTtftMs: Int? {
        guard ttftSamples > 0 else { return nil }
        return ttftSumMs / ttftSamples
    }
    public var tokensPerSecond: Double? {
        guard outputTokens > 0, modelDurationMs >= 200 else { return nil }
        return Double(outputTokens) / (Double(modelDurationMs) / 1000.0)
    }
}

public struct DSHPluginSource: Identifiable, Decodable, Equatable {
    public let id: String
    public let name: String
    public let url: String
    public let enabled: Bool
    public let builtIn: Bool
}

public struct DSHPluginCatalogItem: Identifiable, Decodable, Equatable {
    public let name: String
    public let title: String
    public let description: String
    public let version: String
    public let homepage: String
    public let repositoryURL: String
    public let category: String
    public let sourceId: String
    public let sourceName: String
    public let installable: Bool
    public let installSource: String

    public var id: String { "\(sourceId):\(name)" }
}

public struct RedteamPluginStatus: Equatable {
    public var installed: Bool = false
    public var pluginActive: Bool = false
    public var storeReady: Bool = false
    public var redteamModeActive: Bool = false
    public var toolCount: Int = 0
    public var tools: [String] = []
    public var skillCount: Int = 0
    public var rootPatchDisabled: Bool = true
    public var hostEnabled: Bool = false
    public var webWorkbenchSupported: Bool = false
    public var compatibilityWarning: String = ""
    public var mountError: String = ""
    public var mountDurationMs: Int = 0
    public var mountAttempted: Bool = false
    public var mainSessionBindingAllowed: Bool = false
    public var mainSessionBindingTools: [String] = []
    public var webReadAllowed: Bool = false
    public var webWriteAllowed: Bool = false
    public var webSensitiveAllowed: Bool = false

    public init() {}

    init(_ dict: [String: Any]) {
        installed = dict["installed"] as? Bool ?? false
        pluginActive = dict["pluginActive"] as? Bool ?? false
        storeReady = dict["storeReady"] as? Bool ?? false
        redteamModeActive = dict["redteamModeActive"] as? Bool ?? false
        toolCount = dict["toolCount"] as? Int ?? 0
        tools = dict["tools"] as? [String] ?? []
        skillCount = dict["skillCount"] as? Int ?? 0
        rootPatchDisabled = dict["rootPatchDisabled"] as? Bool ?? true
        hostEnabled = dict["hostEnabled"] as? Bool ?? false
        webWorkbenchSupported = dict["webWorkbenchSupported"] as? Bool ?? false
        compatibilityWarning = dict["compatibilityWarning"] as? String ?? ""
        mountError = dict["mountError"] as? String ?? ""
        mountDurationMs = dict["mountDurationMs"] as? Int ?? 0
        mountAttempted = dict["mountAttempted"] as? Bool ?? false
        mainSessionBindingAllowed = dict["mainSessionBindingAllowed"] as? Bool ?? false
        mainSessionBindingTools = dict["mainSessionBindingTools"] as? [String] ?? []
        let webPermissions = dict["webPermissions"] as? [String: Any] ?? [:]
        webReadAllowed = webPermissions["read"] as? Bool ?? false
        webWriteAllowed = webPermissions["write"] as? Bool ?? false
        webSensitiveAllowed = webPermissions["sensitive"] as? Bool ?? false
    }
}

public struct DSHBuiltinPluginItem: Identifiable, Equatable {
    public var id: String { name }
    public let name: String
    public let version: String
    public let enabled: Bool
    public let userDisabled: Bool

    public init(name: String, version: String, enabled: Bool, userDisabled: Bool = false) {
        self.name = name
        self.version = version
        self.enabled = enabled
        self.userDisabled = userDisabled
    }

    init?(_ dict: [String: Any]) {
        guard let name = dict["name"] as? String, !name.isEmpty else { return nil }
        self.name = name
        self.version = dict["version"] as? String ?? ""
        self.enabled = dict["enabled"] as? Bool ?? false
        self.userDisabled = dict["userDisabled"] as? Bool ?? false
    }
}

public struct DSHPluginComponent: Identifiable, Decodable, Equatable {
    public let id: String
    public let name: String
    public let description: String
    public let active: Bool

    enum CodingKeys: String, CodingKey { case id, name, description, active }

    public init(id: String, name: String, description: String = "", active: Bool = false) {
        self.id = id
        self.name = name
        self.description = description
        self.active = active
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
    }
}

public struct DSHInstalledPlugin: Identifiable, Decodable, Equatable {
    public let name: String
    public let version: String
    public let enabled: Bool
    public let desiredEnabled: Bool
    public let compatibility: String
    public let description: String
    public let sourceLabel: String
    public let components: [DSHPluginComponent]
    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name, version, enabled, desiredEnabled, compatibility, description, sourceLabel, components
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? "0.0.0"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        desiredEnabled = try c.decodeIfPresent(Bool.self, forKey: .desiredEnabled) ?? enabled
        compatibility = try c.decodeIfPresent(String.self, forKey: .compatibility) ?? "unverified"
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        sourceLabel = try c.decodeIfPresent(String.self, forKey: .sourceLabel) ?? "npm"
        components = try c.decodeIfPresent([DSHPluginComponent].self, forKey: .components) ?? []
    }

    var compatibilityLabel: String {
        switch compatibility {
        case "web-ui": return "Web UI 插件"
        case "host-only": return "仅 Host 功能"
        case "verified": return "已验证"
        default: return "待验证"
        }
    }
}

struct ChatAssistantPart: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case text, thinking }
    let kind: Kind
    let length: Int
}

struct ChatAssistantSlice: Identifiable {
    let id: String
    let kind: ChatAssistantPart.Kind
    let value: String
}

public struct ChatMessageItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let sessionId: String
    public let role: String // "user" | "assistant"
    public let content: String
    public let reasoning: String
    public let timestamp: Date
    public var sequence: Int?
    var checkpointTurn: Int?
    var historyPreview: Bool?
    var fullReasoningCount: Int?
    var contentTruncated: Bool?
    var presentationOrder: [ChatAssistantPart]?
    var retried: Bool?
    var transcript: [ProviderMessage]?
    var providerProfile: String?
    var incomplete: Bool?

    func assistantSlices() -> [ChatAssistantSlice]? {
        guard let order = presentationOrder, order.count <= 96, !order.isEmpty else { return nil }
        let text = Array(content.utf16)
        let thoughts = Array(reasoning.utf16)
        var textOffset = 0
        var thoughtOffset = 0
        var slices: [ChatAssistantSlice] = []
        for (index, part) in order.enumerated() {
            let buffer = part.kind == .text ? text : thoughts
            let start = part.kind == .text ? textOffset : thoughtOffset
            guard part.length > 0, start <= buffer.count, part.length <= buffer.count - start else { return nil }
            let end = start + part.length
            // Never split a surrogate pair when interpreting server-supplied UTF-16 ranges.
            if end < buffer.count, (0xDC00...0xDFFF).contains(buffer[end]) { return nil }
            slices.append(.init(id: "\(id):part:\(index)", kind: part.kind,
                                value: String(decoding: buffer[start..<end], as: UTF16.self)))
            if part.kind == .text { textOffset = end } else { thoughtOffset = end }
        }
        return textOffset == text.count && thoughtOffset == thoughts.count ? slices : nil
    }

    public init(id: String = UUID().uuidString, sessionId: String, role: String, content: String, reasoning: String = "", timestamp: Date = Date(), sequence: Int? = nil) {
        self.id = id
        self.sessionId = sessionId
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.timestamp = timestamp
        self.sequence = sequence
    }
}

public struct BotProfile: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var roleLabel: String
    public var model: String
    public var systemPrompt: String
    public var isMain: Bool
    public var isPrivate: Bool
    public var isGroup: Bool
    public var section: String
    public var permissionMode: String // "ask" | "autoReview" | "readOnly"
    public var agentPreset: String // "standard" | "cordis" | "ptc-python" | "minimal" | "redteam"
    public var reasoningEffort: String // "low" | "medium" | "high"
    public var disabledTools: [String]
    public var redteamToolsEnabled: Bool
    public var redteamWriteEnabled: Bool
    public var redteamSensitiveDataEnabled: Bool
    public var providerProfileId: String?

    enum CodingKeys: String, CodingKey {
        case id, name, roleLabel, model, systemPrompt, isMain, isPrivate, isGroup, section, permissionMode, agentPreset, reasoningEffort, disabledTools
        case redteamToolsEnabled, redteamWriteEnabled, redteamSensitiveDataEnabled, providerProfileId
    }

    public init(id: String, name: String, roleLabel: String, model: String = "deepseek-flash", systemPrompt: String = "", isMain: Bool = false, isPrivate: Bool = false, isGroup: Bool = false, section: String = "默认团队", permissionMode: String = "ask", agentPreset: String = "standard", reasoningEffort: String = "medium", disabledTools: [String] = [], redteamToolsEnabled: Bool = false, redteamWriteEnabled: Bool = false, redteamSensitiveDataEnabled: Bool = false, providerProfileId: String? = nil) {
        self.id = id
        self.name = name
        self.roleLabel = roleLabel
        self.model = model
        self.systemPrompt = systemPrompt
        self.isMain = isMain
        self.isPrivate = isPrivate
        self.isGroup = isGroup
        self.section = section
        self.permissionMode = permissionMode
        self.agentPreset = agentPreset
        self.reasoningEffort = ["low", "medium", "high"].contains(reasoningEffort) ? reasoningEffort : "medium"
        self.disabledTools = disabledTools
        self.redteamToolsEnabled = !isPrivate && redteamToolsEnabled
        self.redteamWriteEnabled = !isPrivate && redteamToolsEnabled && redteamWriteEnabled
        self.redteamSensitiveDataEnabled = !isPrivate && redteamToolsEnabled && redteamSensitiveDataEnabled
        self.providerProfileId = providerProfileId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        roleLabel = try c.decode(String.self, forKey: .roleLabel)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ModelProvider.defaultModel
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        isMain = try c.decodeIfPresent(Bool.self, forKey: .isMain) ?? false
        isPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        isGroup = try c.decodeIfPresent(Bool.self, forKey: .isGroup) ?? false
        section = try c.decodeIfPresent(String.self, forKey: .section) ?? "默认团队"
        permissionMode = try c.decodeIfPresent(String.self, forKey: .permissionMode) ?? "ask"
        agentPreset = try c.decodeIfPresent(String.self, forKey: .agentPreset) ?? "standard"
        let storedEffort = try c.decodeIfPresent(String.self, forKey: .reasoningEffort) ?? "medium"
        reasoningEffort = ["low", "medium", "high"].contains(storedEffort) ? storedEffort : "medium"
        disabledTools = try c.decodeIfPresent([String].self, forKey: .disabledTools) ?? []
        let storedRedteamToolsEnabled = try c.decodeIfPresent(Bool.self, forKey: .redteamToolsEnabled) ?? false
        let storedRedteamWriteEnabled = try c.decodeIfPresent(Bool.self, forKey: .redteamWriteEnabled) ?? false
        let storedRedteamSensitiveDataEnabled = try c.decodeIfPresent(Bool.self, forKey: .redteamSensitiveDataEnabled) ?? false
        redteamToolsEnabled = !isPrivate && storedRedteamToolsEnabled
        redteamWriteEnabled = !isPrivate && redteamToolsEnabled && storedRedteamWriteEnabled
        redteamSensitiveDataEnabled = !isPrivate && redteamToolsEnabled && storedRedteamSensitiveDataEnabled
        providerProfileId = try c.decodeIfPresent(String.self, forKey: .providerProfileId)
    }

    public var reasoningEffortLabel: String {
        switch reasoningEffort {
        case "low": return "低（快速）"
        case "high": return "高（深度）"
        default: return "中（均衡）"
        }
    }

    public static let autoReviewApprovalHelp = "自动审查会跳过多数工具审批。触发高风险规则或系统保护的操作仍会要求确认或被拦截。该档位可能自动运行 Python、终端、联网和远程工具；需要每项操作都确认时请选择标准审批。"

    public var permissionModeLabel: String {
        switch permissionMode {
        case "autoReview": return "自动审查"
        case "readOnly": return "只读保护"
        default: return "标准审批"
        }
    }

    public var agentPresetLabel: String {
        switch agentPreset {
        case "cordis": return "创造模式"
        case "ptc-python": return "PTC 开发模式"
        case "minimal": return "轻量模式"
        case "redteam": return "红队演练"
        case "standard": return "标准模式"
        default: return agentPreset
        }
    }
}

public enum StreamTurnPhase: Equatable, Sendable {
    case connecting
    case thinking
    case preparingTool(String, Int)
    case toolRunning(String)
    case awaitingApproval(String)
    case generating
    case cancelling

    public var label: String {
        switch self {
        case .connecting: return "正在连接模型…"
        case .thinking: return "深度思考中…"
        case .preparingTool(let name, let chars):
            return chars > 0 ? "正在编写 \(name) 参数（\(chars) 字）…" : "正在准备调用 \(name)…"
        case .toolRunning(let name): return "正在执行 \(name)…"
        case .awaitingApproval(let tool): return "等待审批 \(tool)"
        case .generating: return "正在生成"
        case .cancelling: return "正在安全停止…"
        }
    }

    public var icon: String {
        switch self {
        case .connecting: return "antenna.radiowaves.left.and.right"
        case .thinking: return "brain"
        case .preparingTool: return "wand.and.stars"
        case .toolRunning: return "gearshape.2.fill"
        case .awaitingApproval: return "checkmark.shield"
        case .generating: return "sparkles"
        case .cancelling: return "stop.circle"
        }
    }
}

/// Isolated high-frequency observable for the active streaming turn so 60fps token
/// One chronological item inside an active streaming turn, preserving exact
/// interleaved order: thinking -> speech -> tool group -> thinking -> speech -> ...
public enum StreamingSegmentKind: Equatable {
    case thinking(text: String, isComplete: Bool, durationSeconds: Int?)
    case text(text: String, stableBlocks: [String], liveTail: String, isComplete: Bool)
    case toolGroup(callIds: [String])
}

public struct StreamingSegment: Identifiable, Equatable {
    public let id: String
    public var kind: StreamingSegmentKind
    /// Incremented with each delta so views can compare a small value instead of
    /// comparing an ever-growing transcript string on every stream flush.
    public var revision: Int
    public var utf8ByteCount: Int
    public var characterCount: Int
    var possibleRepetition = false
    public var containsControlMarkers: Bool
    public var hasVisibleCharacters: Bool

    public init(
        id: String,
        kind: StreamingSegmentKind,
        revision: Int = 0,
        utf8ByteCount: Int = 0,
        characterCount: Int = 0,
        containsControlMarkers: Bool = false,
        hasVisibleCharacters: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.revision = revision
        self.utf8ByteCount = utf8ByteCount
        self.characterCount = characterCount
        self.containsControlMarkers = containsControlMarkers
        self.hasVisibleCharacters = hasVisibleCharacters
    }
}

/// flushes only re-render `StreamingTurnRow` and never invalidate the entire chat history.
@MainActor
public final class StreamingTurnState: ObservableObject {
    @MainActor
    public final class LiveMetrics: ObservableObject {
        @Published public var isCancelling: Bool = false
        @Published public var firstTokenMs: Int? = nil
        @Published public var bytesPerSecond: Int = 0
        @Published public var phase: StreamTurnPhase = .connecting
        public init() {}
        func reset() {
            if isCancelling { isCancelling = false }
            if firstTokenMs != nil { firstTokenMs = nil }
            if bytesPerSecond != 0 { bytesPerSecond = 0 }
            if phase != .connecting { phase = .connecting }
        }
    }

    public let liveMetrics = LiveMetrics()

    private var batchDepth = 0
    private var sentWillChangeInBatch = false
    private func willMutateState() {
        if batchDepth > 0 {
            if !sentWillChangeInBatch {
                sentWillChangeInBatch = true
                objectWillChange.send()
            }
        } else {
            objectWillChange.send()
        }
    }

    public func performBatchUpdate(_ updates: () -> Void) {
        batchDepth += 1
        defer {
            batchDepth -= 1
            if batchDepth == 0 {
                sentWillChangeInBatch = false
            }
        }
        updates()
    }

    public var sessionId: String? {
        willSet { if newValue != sessionId { willMutateState() } }
    }
    public var turnId: String? {
        willSet { if newValue != turnId { willMutateState() } }
    }
    public private(set) var content: String = "" {
        willSet { willMutateState() }
    }
    /// Presentation of the active chronological text segment, not a second parser.
    public var stableBlocks: [String] { markdown.stableBlocks }
    public var liveTail: String { markdown.liveTail }
    public private(set) var reasoning: String = "" {
        willSet { willMutateState() }
    }
    /// These counters are advanced from each delta; reading them stays constant-time.
    public private(set) var contentByteCount: Int = 0
    public private(set) var reasoningByteCount: Int = 0
    public private(set) var textSegmentCount: Int = 0
    public private(set) var hasCommittedStepInTurn: Bool = false {
        willSet { if newValue != hasCommittedStepInTurn { willMutateState() } }
    }
    public var segments: [StreamingSegment] = [] {
        willSet { willMutateState() }
    }
    public var phase: StreamTurnPhase = .connecting {
        willSet { if newValue != phase { willMutateState() } }
        didSet {
            if phase != oldValue {
                let now = Date()
                lastProgressDate = now
                // A growing argument draft stays in the same preparation phase.
                if case .preparingTool(let nextTool, _) = phase,
                   case .preparingTool(let previousTool, _) = oldValue,
                   nextTool == previousTool {
                    // Keep the start time of the existing call draft.
                } else {
                    phaseStartedAt = now
                }
                let cancelling = (phase == .cancelling)
                if liveMetrics.isCancelling != cancelling { liveMetrics.isCancelling = cancelling }
                if liveMetrics.phase != phase { liveMetrics.phase = phase }
            }
        }
    }
    public var firstTokenMs: Int? {
        didSet {
            if firstTokenMs != oldValue, liveMetrics.firstTokenMs != firstTokenMs {
                liveMetrics.firstTokenMs = firstTokenMs
            }
        }
    }
    public var bytesPerSecond: Int = 0 {
        didSet {
            if bytesPerSecond != oldValue, liveMetrics.bytesPerSecond != bytesPerSecond {
                liveMetrics.bytesPerSecond = bytesPerSecond
            }
        }
    }
    public var elapsedSeconds: Int = 0
    /// Updated on every content/reasoning/phase progression without sending objectWillChange.
    public private(set) var lastProgressDate: Date = Date()
    public private(set) var phaseStartedAt: Date = Date()
    public var startedAt: Date? {
        willSet { if newValue != startedAt { willMutateState() } }
    }
    public var recentSteerNote: String? {
        willSet { if newValue != recentSteerNote { willMutateState() } }
    }
    @Published public var liveToolSummary: String?

    private var markdown = SegmentMarkdownParser()
    private var renderTrailingCR = false
    private var activeTextControlScanTail = ""
    private var activeTextContainsControlMarkers = false
    public private(set) var activeThinkingStartedAt: Date? = nil
    public private(set) var activeStepStartedAt: Date? = nil
    private var recordedToolCallIDs: Set<String> = []
    private var nextSegmentCounter: Int = 0

    public init() {}

    public func begin(sessionId: String, turnId: String? = nil, steerNote: String? = nil) {
        performBatchUpdate {
            self.sessionId = sessionId
            self.turnId = turnId
            self.content = ""
            self.contentByteCount = 0
            self.reasoning = ""
            self.reasoningByteCount = 0
            self.textSegmentCount = 0
            self.hasCommittedStepInTurn = false
            self.segments = []
            self.phase = .connecting
            self.firstTokenMs = nil
            self.bytesPerSecond = 0
            self.elapsedSeconds = 0
            let now = Date()
            self.startedAt = now
            self.activeStepStartedAt = now
            self.lastProgressDate = now
            self.phaseStartedAt = now
            self.recentSteerNote = steerNote
            if self.liveToolSummary != nil { self.liveToolSummary = nil }
            self.liveMetrics.reset()
            self.markdown = SegmentMarkdownParser()
            self.renderTrailingCR = false
            self.resetActiveTextControlScan()
            self.activeThinkingStartedAt = nil
            self.nextSegmentCounter = 0
            self.recordedToolCallIDs.removeAll()
        }
    }

    // Drop the provisional rendering once the same step has a durable row.
    // Keep raw turn content for copying, checkpoint recovery and legacy completion.
    func retireCommittedPresentation() {
        performBatchUpdate {
            textSegmentCount = 0
            hasCommittedStepInTurn = true
            segments.removeAll(keepingCapacity: true)
            markdown = SegmentMarkdownParser()
            renderTrailingCR = false
            resetActiveTextControlScan()
            activeThinkingStartedAt = nil
            activeStepStartedAt = Date()
            if liveToolSummary != nil { liveToolSummary = nil }
            if phase == .generating || phase == .thinking {
                phase = .connecting
            }
        }
    }

    public func resetStepClock() {
        let now = Date()
        activeStepStartedAt = now
        lastProgressDate = now
        phaseStartedAt = now
    }

    public func presentationID(for segment: StreamingSegment) -> String {
        "\(turnId ?? "unbound"):\(segment.id)"
    }

    private func makeSegmentId(_ prefix: String) -> String {
        nextSegmentCounter += 1
        return "\(prefix)_\(nextSegmentCounter)"
    }

    public func sealLastSegmentIfNeeded() {
        guard let lastIndex = segments.indices.last else { return }
        switch segments[lastIndex].kind {
        case .thinking(let text, let isComplete, _):
            if !isComplete {
                let dur: Int? = activeThinkingStartedAt.map { max(1, Int(Date().timeIntervalSince($0).rounded())) }
                activeThinkingStartedAt = nil
                var segment = segments[lastIndex]
                segment.kind = .thinking(text: text, isComplete: true, durationSeconds: dur)
                // Grapheme clusters can span deltas (for example an accent or emoji joiner).
                // Recount once when sealed so the final displayed count is exact.
                segment.characterCount = text.count
                segments[lastIndex] = segment
            }
        case .text(let text, var blocks, let tail, let isComplete):
            if !isComplete {
                let remaining = tail.trimmingCharacters(in: .whitespacesAndNewlines)
                if !remaining.isEmpty {
                    blocks.append(remaining)
                }
                var segment = segments[lastIndex]
                segment.kind = .text(text: text, stableBlocks: blocks, liveTail: "", isComplete: true)
                segment.characterCount = text.count
                segments[lastIndex] = segment
                markdown = SegmentMarkdownParser()
            }
            resetActiveTextControlScan()
        case .toolGroup:
            break
        }
    }

    /// A warning only. Never trim model deltas based on similarities in natural text.
    nonisolated static func repetitiveReasoningTail(_ text: String) -> Bool {
        guard text.utf8.count >= 16_384 else { return false }
        let recent = String(decoding: text.utf8.suffix(8192), as: UTF8.self)
        let lines = recent.split(separator: "\n").suffix(6)
        guard lines.count == 6, let last = lines.last, last.utf8.count >= 64 else { return false }
        return lines.allSatisfy { $0 == last }
    }

    /// Appends reasoning delta in exact chronological order.
    public func appendReasoning(_ delta: String) {
        guard !delta.isEmpty else { return }
        lastProgressDate = Date()
        performBatchUpdate {
            reasoning += delta
            reasoningByteCount += delta.utf8.count
            if let lastIndex = segments.indices.last,
               case .thinking(var existing, false, _) = segments[lastIndex].kind {
                var segment = segments[lastIndex]
                segments[lastIndex].kind = .toolGroup(callIds: [])
                segment.kind = .toolGroup(callIds: [])
                existing.append(delta)
                segment.kind = .thinking(text: existing, isComplete: false, durationSeconds: nil)
                segment.revision += 1
                segment.utf8ByteCount += delta.utf8.count
                segment.characterCount += delta.count
                if !segment.possibleRepetition, segment.utf8ByteCount >= 16_384,
                   segment.utf8ByteCount / 2048 != (segment.utf8ByteCount - delta.utf8.count) / 2048 {
                    segment.possibleRepetition = Self.repetitiveReasoningTail(existing)
                }
                segments[lastIndex] = segment
            } else {
                sealLastSegmentIfNeeded()
                activeThinkingStartedAt = Date()
                var thinking = StreamingSegment(
                    id: makeSegmentId("think"),
                    kind: .thinking(text: delta, isComplete: false, durationSeconds: nil),
                    revision: 1,
                    utf8ByteCount: delta.utf8.count,
                    characterCount: delta.count
                )
                thinking.possibleRepetition = Self.repetitiveReasoningTail(delta)
                segments.append(thinking)
            }
        }
    }

    /// Records a tool call at its exact chronological position in the turn timeline,
    /// sealing any preceding thinking or speech segment first.
    public func recordToolCall(callId: String) {
        // A completion updates the existing card even if the next answer has begun.
        // It must not seal or split that answer a second time.
        guard !callId.isEmpty, recordedToolCallIDs.insert(callId).inserted else { return }
        performBatchUpdate {
            if let lastIndex = segments.indices.last,
               case .toolGroup(var ids) = segments[lastIndex].kind {
                ids.append(callId)
                segments[lastIndex].kind = .toolGroup(callIds: ids)
            } else {
                sealLastSegmentIfNeeded()
                segments.append(StreamingSegment(
                    id: makeSegmentId("tools"),
                    kind: .toolGroup(callIds: [callId])
                ))
            }
        }
    }

    nonisolated private static func parseFenceMarker(_ trimmed: String) -> (Character, Int, Bool)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmed {
            if ch == first { count += 1 } else { break }
        }
        guard count >= 3 else { return nil }
        let rest = trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces)
        guard first != "`" || !rest.contains("`") else { return nil }
        return (first, count, rest.isEmpty)
    }

    nonisolated private static func isHeadingOrRule(_ trimmed: String) -> Bool {
        if let first = trimmed.first, first == "#" {
            let hashes = trimmed.prefix(while: { $0 == "#" }).count
            if hashes >= 1 && hashes <= 6 {
                let tail = trimmed.dropFirst(hashes)
                if tail.isEmpty || tail.first == " " || tail.first == "\t" {
                    return true
                }
            }
        }
        let compact = trimmed.filter { $0 != " " && $0 != "\t" }
        if compact.count >= 3, let marker = compact.first,
           (marker == "-" || marker == "*" || marker == "_"),
           compact.allSatisfy({ $0 == marker }) {
            return true
        }
        return false
    }

    private func resetActiveTextControlScan() {
        activeTextControlScanTail = ""
        activeTextContainsControlMarkers = false
    }

    /// Keep original bytes for copy/history; parse only the currently active speech segment.
    public func appendContent(_ delta: String) {
        guard !delta.isEmpty else { return }
        lastProgressDate = Date()
        performBatchUpdate {
            content += delta
            let renderDelta = StreamingMarkdownPresentation.normalizeNewlines(delta, trailingCR: &renderTrailingCR)
            contentByteCount += delta.utf8.count

            if let lastIndex = segments.indices.last,
               case .text(var existing, _, _, false) = segments[lastIndex].kind {
                var segment = segments[lastIndex]
                segments[lastIndex].kind = .toolGroup(callIds: [])
                segment.kind = .toolGroup(callIds: [])
                markdown.append(renderDelta)
                let containsControlMarkers = markdown.hasUnfencedControlMarkers
                existing.append(delta)
                segment.kind = .text(
                    text: existing, stableBlocks: markdown.stableBlocks,
                    liveTail: markdown.liveTail, isComplete: false
                )
                segment.revision += 1
                segment.utf8ByteCount += delta.utf8.count
                segment.characterCount += delta.count
                segment.containsControlMarkers = containsControlMarkers
                segment.hasVisibleCharacters = segment.hasVisibleCharacters
                    || delta.contains(where: { !$0.isWhitespace })
                segments[lastIndex] = segment
            } else {
                // Leading stream separators do not create a visually empty bubble.
                // Keep the raw turn bytes independent of this presentation decision.
                let rendered = String(renderDelta.drop(while: \.isNewline))
                guard !rendered.isEmpty else { return }
                sealLastSegmentIfNeeded()
                markdown = SegmentMarkdownParser()
                markdown.append(rendered)
                resetActiveTextControlScan()
                let containsControlMarkers = markdown.hasUnfencedControlMarkers
                textSegmentCount += 1
                segments.append(StreamingSegment(
                    id: makeSegmentId("text"),
                    kind: .text(
                        text: delta, stableBlocks: markdown.stableBlocks,
                        liveTail: markdown.liveTail, isComplete: false
                    ),
                    revision: 1,
                    utf8ByteCount: delta.utf8.count,
                    characterCount: delta.count,
                    containsControlMarkers: containsControlMarkers,
                    hasVisibleCharacters: delta.contains(where: { !$0.isWhitespace })
                ))
            }
        }
    }

    private struct SegmentMarkdownParser {
        private enum BlockKind { case none, prose, list, quote, table }

        private var fenceChar: Character?
        private var fenceLength = 0
        private var currentBlockKind: BlockKind = .none
        private var completedByteCount = 0
        private var completedLineCount = 0
        private var pendingLine = ""
        private var controlScanTail = ""
        private(set) var hasUnfencedControlMarkers = false
        private(set) var stableBlocks: [String] = []
        private(set) var liveTail = ""

        var isInsideFence: Bool { fenceChar != nil }

        private mutating func scanUnfencedControlFragment(_ fragment: String) {
            guard !hasUnfencedControlMarkers else { return }
            if fenceChar != nil {
                controlScanTail = ""
                return
            }
            let window = controlScanTail + fragment
            if window.contains("<skill") || window.contains("</skill>") {
                hasUnfencedControlMarkers = true
                controlScanTail = ""
                return
            }
            controlScanTail = String(window.suffix(7))
        }

        private mutating func appendPendingFragment(_ fragment: Substring) {
            guard !fragment.isEmpty else { return }
            if pendingLine.isEmpty && completedLineCount > 0 {
                liveTail.append("\n")
            }
            liveTail.append(contentsOf: fragment)
            pendingLine.append(contentsOf: fragment)
        }

        mutating func append(_ delta: String) {
            guard !delta.isEmpty else { return }
            // Scan the new bytes, not the potentially giant pending line.
            guard delta.utf8.contains(0x0A) else {
                appendPendingFragment(delta[...])
                scanUnfencedControlFragment(delta)
                return
            }

            let parts = delta.split(separator: "\n", omittingEmptySubsequences: false)
            let last = parts.index(before: parts.endIndex)
            for index in parts.indices {
                let part = parts[index]
                appendPendingFragment(part)
                if index != last {
                    let line = pendingLine
                    pendingLine = ""
                    controlScanTail = ""
                    consumeLine(line)
                } else if !part.isEmpty {
                    scanUnfencedControlFragment(String(part))
                }
            }
        }

        private mutating func addLine(_ line: String) {
            let suffixBytes = liveTail.utf8.count - completedByteCount
            if suffixBytes > 0 {
                completedByteCount = liveTail.utf8.count
                completedLineCount += 1
            } else {
                if completedLineCount > 0 {
                    liveTail.append("\n")
                }
                if !line.isEmpty {
                    liveTail.append(line)
                }
                completedByteCount = liveTail.utf8.count
                completedLineCount += 1
            }
        }

        private mutating func sealBlock() {
            if completedByteCount > 0 {
                let trailingBytes = liveTail.utf8.count - completedByteCount
                let endIdx = trailingBytes > 0
                    ? liveTail.utf8.index(liveTail.utf8.endIndex, offsetBy: -trailingBytes)
                    : liveTail.endIndex
                let block = liveTail[..<endIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !block.isEmpty { stableBlocks.append(block) }
            }
            liveTail = ""
            completedByteCount = 0
            completedLineCount = 0
            currentBlockKind = .none
        }

        private static func isSetextUnderline(_ trimmed: String) -> Bool {
            guard let first = trimmed.first, first == "-" || first == "=" else { return false }
            let minLen = first == "-" ? 3 : 1
            return trimmed.count >= minLen && trimmed.allSatisfy { $0 == first }
        }

        private static func isListItemStart(_ trimmed: String) -> Bool {
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") || trimmed.hasPrefix("• ") {
                return true
            }
            if trimmed == "-" || trimmed == "*" || trimmed == "+" {
                return true
            }
            var digits = 0
            for ch in trimmed {
                if ch.isASCII && ch.isNumber {
                    digits += 1
                    if digits > 9 { return false }
                } else if digits > 0 && (ch == "." || ch == ")") {
                    let after = trimmed.index(after: trimmed.index(trimmed.startIndex, offsetBy: digits))
                    return after == trimmed.endIndex || trimmed[after] == " " || trimmed[after] == "\t"
                } else {
                    return false
                }
            }
            return false
        }

        private mutating func consumeLine(_ line: String) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indentation = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            if let active = fenceChar {
                addLine(line)
                if indentation <= 3,
                   let (marker, count, closingOnly) = StreamingTurnState.parseFenceMarker(trimmed),
                   marker == active, count >= fenceLength, closingOnly {
                    fenceChar = nil
                    fenceLength = 0
                    sealBlock()
                }
                return
            }

            if indentation <= 3, let (marker, count, _) = StreamingTurnState.parseFenceMarker(trimmed) {
                sealBlock()
                fenceChar = marker
                fenceLength = count
                addLine(line)
                return
            }

            if !hasUnfencedControlMarkers, line.contains("<skill") || line.contains("</skill>") {
                hasUnfencedControlMarkers = true
            }

            if trimmed.isEmpty {
                sealBlock()
            } else if currentBlockKind == .prose && completedLineCount > 0 && Self.isSetextUnderline(trimmed) {
                addLine(line)
                sealBlock()
            } else if StreamingTurnState.isHeadingOrRule(trimmed) {
                sealBlock()
                addLine(line)
                sealBlock()
            } else if trimmed.hasPrefix(">") {
                if currentBlockKind != .none && currentBlockKind != .quote { sealBlock() }
                currentBlockKind = .quote
                addLine(line)
            } else if Self.isListItemStart(trimmed) || (currentBlockKind == .list && (line.hasPrefix(" ") || line.hasPrefix("\t"))) {
                if currentBlockKind != .none && currentBlockKind != .list { sealBlock() }
                currentBlockKind = .list
                addLine(line)
            } else if trimmed.hasPrefix("|") || trimmed.contains(" | ") {
                if currentBlockKind != .none && currentBlockKind != .table { sealBlock() }
                currentBlockKind = .table
                addLine(line)
            } else {
                if currentBlockKind == .none { currentBlockKind = .prose }
                addLine(line)
                if currentBlockKind == .prose && completedLineCount >= 32 {
                    sealBlock()
                }
            }
        }
    }

    public func reset() {
        performBatchUpdate {
            sessionId = nil
            turnId = nil
            content = ""
            contentByteCount = 0
            reasoning = ""
            reasoningByteCount = 0
            textSegmentCount = 0
            hasCommittedStepInTurn = false
            segments = []
            recordedToolCallIDs.removeAll()
            phase = .connecting
            firstTokenMs = nil
            bytesPerSecond = 0
            elapsedSeconds = 0
            startedAt = nil
            recentSteerNote = nil
            if liveToolSummary != nil { liveToolSummary = nil }
            liveMetrics.reset()
            markdown = SegmentMarkdownParser()
            renderTrailingCR = false
            resetActiveTextControlScan()
            activeThinkingStartedAt = nil
            nextSegmentCounter = 0
        }
    }
}

enum TaskInterruption: String, Codable, Sendable {
    case network = "网络中断", model = "模型请求失败", context = "上下文超限", python = "Python 执行异常"
    case ipc = "运行时连接中断", memory = "内存不足", stopped = "用户已停止", incomplete = "回复未完成"
    case reasoning = "推理无进展", budget = "输出预算不足", restart = "运行中断"

    static func classify(_ message: String?, status: String?) -> Self {
        let text = (message ?? "").lowercased()
        func has(_ terms: String...) -> Bool { terms.contains { text.contains($0) } }
        if has("内存", "out of memory", "memory pressure") { return .memory }
        if has("context_length", "context window", "maximum context", "上下文超", "上下文长度", "too many input tokens", "prompt is too long", "context length", "context overflow") { return .context }
        if has("输出预算", "max_tokens", "output token limit") { return .budget }
        if has("重复推理", "仅有思考") { return .reasoning }
        if has("python", "traceback") { return .python }
        if has("ipc", "channel closed", "channelclosed", "运行时连接", "引擎断开") { return .ipc }
        if has("model timeout", "model timed out", "model request timeout", "model request timed out",
               "provider timeout", "provider timed out", "模型超时", "模型请求超时") { return .model }
        if has("network", "connection", "timed out", "timeout", "网络", "超时", "无新数据") { return .network }
        if status == "aborted" { return .stopped }
        if status == "incomplete" { return .incomplete }
        if has("model", "模型", "provider", "api key", "rate limit", "429", "401") { return .model }
        return .restart
    }
}

struct TaskCheckpoint: Codable, Sendable {
    var goal: String
    var sequence: Int?
    var messageID: String?
    var latestID: String?
    var cause: TaskInterruption = .restart

    var anchored: Bool { sequence != nil && messageID != nil && latestID != nil }
    var payload: [String: Any] {
        guard let sequence, let messageID, let latestID else { return [:] }
        return ["sequence": sequence, "messageID": messageID, "latestID": latestID, "compact": cause == .context]
    }
}

struct StreamingDraftRecord: Codable, Sendable {
    var task: TaskCheckpoint? = nil
    let sessionId: String
    let content: String
    let reasoning: String
    let updatedAt: Date
    var checkpointTurn: Int? = nil
}

public struct RuntimePluginTool: Identifiable, Codable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let description: String
}

public struct WebSessionSummary: Identifiable, Equatable, Sendable {
    public let sessionId: String
    public let lastActivityAt: Date
    public let lastMessagePreview: String
    public let eventCount: Int
    public var id: String { sessionId }

    public init(sessionId: String, lastActivityAt: Date, lastMessagePreview: String, eventCount: Int) {
        self.sessionId = sessionId
        self.lastActivityAt = lastActivityAt
        self.lastMessagePreview = lastMessagePreview
        self.eventCount = eventCount
    }
}

