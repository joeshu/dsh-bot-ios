import Foundation

enum ChatSessionAction: String, CaseIterable {
    case memory, connectors, typography
    case search, capabilities, tasks, model, topics, branches, sideChat, settings, tools, files, browser, workbench, plugins
    case schedules, rules, skills, goal, profile, editBot, diagnostics, statistics, compact, export, rewind, clear, lock
    case attachFile, attachPhoto, attachClipboard, quote, plan, showCommands, summarize
    case terminal, trace, reviewTemplate, fixTemplate, explainTemplate
}

/// One catalog for navigation, composer actions, and typed command aliases.
/// Availability never changes permissions; the action dispatcher rechecks it.
enum ChatSessionMenu {
    struct Context {
        let isPrivate: Bool
        let isGroup: Bool
        let sessionBusy: Bool
        let botBusy: Bool
        let hasHistory: Bool
        let hasUserTurn: Bool
        let hasDraft: Bool
        let planEnabled: Bool
        let canPickPhotos: Bool
        let canUseClipboard: Bool
        var isStreaming: Bool = false
    }

    struct Entry: Identifiable, Equatable {
        let action: ChatSessionAction
        let title: String
        let icon: String
        let subtitle: String?
        let enabled: Bool
        let command: String?
        var disabledReason: String? = nil
        var scope: String {
            switch action {
            case .settings, .editBot, .profile, .goal: return "此 Bot 默认"
            case .connectors, .terminal, .plugins, .browser, .workbench, .files, .skills, .rules: return "共享工作区"
            case .attachFile, .attachPhoto, .attachClipboard, .quote, .plan: return "当前消息"
            case .typography: return "应用显示"
            case .memory, .tasks, .schedules: return "当前 Bot"
            default: return "当前话题"
            }
        }
        var id: ChatSessionAction { action }
        var destructive: Bool { action == .clear || action == .rewind }
    }

    struct Group: Identifiable {
        let title: String
        let entries: [Entry]
        let submenuIcon: String?
        var id: String { title }
    }

    static let summaryPrompt = "请总结当前话题，分为主要结论、已完成事项和待跟进事项。只根据本话题已有内容，不确定的部分请标注。"
    static let reviewPrompt = "请审查当前关注的代码文件，指出潜在缺陷、边界风险与可优化点，按严重程度排序。"
    static let fixPrompt = "请结合当前报错与上下文定位根因，给出最小改动修复方案并说明验证步骤。"
    static let explainPrompt = "请拆解当前文件的核心架构、关键状态流转与外部依赖。"

    /// A bare slash opens the local palette; it is not a message to send.
    static func isPaletteTrigger(_ input: String) -> Bool { commandToken(input) == "/" }

    private static let commands: [String: ChatSessionAction] = [
        "/permission": .settings, "/side": .sideChat, "/files": .files,
        "/browser": .browser, "/profile": .profile, "/schedule": .schedules, "/goal": .goal,
        "/compact": .compact, "/export": .export, "/rewind": .rewind, "/clear": .clear,
        "/file": .attachFile, "/quote": .quote, "/plan": .plan, "/rules": .rules, "/skills": .skills, "/summarize": .summarize,
        "/tools": .tools, "/term": .terminal, "/trace": .trace, "/stats": .statistics,
        "/review": .reviewTemplate, "/fix": .fixTemplate, "/explain": .explainTemplate,
    ]

    /// Only a single slash token is a local UI command; /tmp/a, /model X,
    /// Markdown code, and multiline input remain ordinary conversation text.
    static func commandToken(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("/"), text.utf8.prefix(49).count <= 48 else { return nil }
        return text.utf8.dropFirst().allSatisfy { byte in
            (97...122).contains(byte) || (65...90).contains(byte)
                || (48...57).contains(byte) || byte == 45 || byte == 95
        } ? text.lowercased() : nil
    }

    static func exactCommand(_ input: String) -> ChatSessionAction? {
        guard let token = commandToken(input) else { return nil }
        return commands[token]
    }

    static func matches(_ input: String, in context: Context) -> [Entry] {
        palette(input, in: context).flatMap(\.entries)
    }

    static func palette(_ input: String, in context: Context) -> [Group] {
        guard let token = commandToken(input) else { return [] }
        var result: [Group] = []
        let sections: [(String, [ChatSessionAction])] = [
            ("模式与审批", [.plan, .settings]),
            ("文件与上下文", [.attachFile, .quote, .skills]),
            ("AI 功能", [.summarize]),
        ]
        for (title, actions) in sections {
            let entries = actions.compactMap { entry($0, in: context) }
                .filter { $0.command?.hasPrefix(token) == true }
            if !entries.isEmpty { result.append(Group(title: title, entries: entries, submenuIcon: nil)) }
        }
        // Keep the initial surface small. Older local aliases remain discoverable by typing
        // and explicitly activating a match, except destructive history actions.
        if token != "/" {
            let other: [ChatSessionAction] = [.sideChat, .goal, .files, .browser, .schedules, .rules, .profile, .compact, .export]
            let entries = other.compactMap { entry($0, in: context) }
                .filter { $0.command?.hasPrefix(token) == true }
            if !entries.isEmpty { result.append(Group(title: "其他会话指令", entries: entries, submenuIcon: nil)) }
        }
        return result
    }

    static func toolbar(in context: Context) -> [Group] {
        var sessionConfig: [ChatSessionAction] = [.typography, .sideChat, .editBot]
        if context.isGroup { sessionConfig.append(.goal) }
        if context.isPrivate { sessionConfig.append(.lock) }
        return groups([
            ("本话题", nil, [.topics, .search, .export]),
            ("任务与进度", "checklist", [.trace, .tasks]),
            ("上下文与用量", "chart.bar", [.statistics, .compact]),
            ("会话环境", "desktopcomputer", [.capabilities, .files, .terminal, .browser]),
            ("能力与权限", "wrench.and.screwdriver", [.tools, .settings, .skills, .connectors, .memory, .plugins]),
            ("会话设置", "slider.horizontal.3", sessionConfig),
            ("维护与历史", "arrow.uturn.backward.circle", [.diagnostics, .rewind, .clear]),
        ], in: context)
    }

    static func composer(in context: Context) -> [Group] {
        groups([
            ("添加到消息", nil, [.attachFile, .attachPhoto, .attachClipboard, .quote]),
        ], in: context)
    }

    private static func groups(_ template: [(String, String?, [ChatSessionAction])], in context: Context) -> [Group] {
        template.compactMap { title, icon, actions in
            let entries = actions.compactMap { entry($0, in: context) }
            return entries.isEmpty ? nil : Group(title: title, entries: entries, submenuIcon: icon)
        }
    }

    static func entry(_ action: ChatSessionAction, in context: Context) -> Entry? {
        switch action {
        case .memory, .connectors, .terminal, .tasks, .branches, .files, .browser, .workbench, .plugins, .schedules, .rules, .skills, .attachFile, .quote, .attachPhoto, .attachClipboard:
            if context.isPrivate { return nil }
        case .lock:
            if !context.isPrivate { return nil }
        case .goal:
            if context.isPrivate && context.isGroup { return nil }
        default:
            break
        }
        if action == .attachPhoto && !context.canPickPhotos { return nil }
        if action == .attachClipboard && !context.canUseClipboard { return nil }

        let historyOrStreamBusy = context.sessionBusy || context.isStreaming
        let spec: (String, String, String?, String?, Bool)
        switch action {
        case .search: spec = ("查找本话题", "magnifyingglass", "公开话题检索完整历史；私密话题仅查已加载记录", nil,
                              context.isPrivate ? context.hasHistory : true)
        case .typography: spec = ("外观与字体", "textformat.size", "应用全局显示设置", nil, true)
        case .memory: spec = ("Bot 记忆", "brain", "当前 Bot 的跨话题记忆", nil, true)
        case .connectors: spec = ("MCP 与外部连接器", "network", "共享连接配置", nil, true)
        case .capabilities: spec = ("环境与工具链", "square.grid.2x2", "会话工具链、工具登记与授权方式", nil, true)
        case .tasks: spec = ("任务中心", "calendar.badge.clock", "运行任务与定时规则按 Bot 隔离", nil, true)
        case .model: spec = ("切换模型", "cpu", "更改当前话题后续请求使用的模型与厂商", nil, true)
        case .topics: spec = ("切换或新建话题", "bubble.left.and.bubble.right", "保留其他话题的记录", nil, true)
        case .branches: spec = ("对话分支记录", "arrow.triangle.branch", "只读查看已登记的分支", nil, true)
        case .sideChat: spec = ("旁路对话", "bubble.left.and.exclamationmark.bubble.right", "另开临时对话，不打断主线", "/side", true)
        case .settings: spec = ("模式与审批", "shield.lefthalf.filled", "查看智能体默认执行模式、推理和审批设置", "/permission", true)
        case .tools: spec = ("会话工具状态", "wrench.and.screwdriver", "查看此话题的动态工具登记", "/tools", true)
        case .files: spec = ("工作区文件", "folder", "浏览文件，不会把文件自动加入消息", "/files", true)
        case .browser: spec = ("内置浏览器", "safari", nil, "/browser", true)
        case .workbench: spec = ("DSH 工作台", "macwindow.on.rectangle", nil, nil, true)
        case .plugins: spec = ("插件管理", "puzzlepiece.extension", nil, nil, true)
        case .schedules: spec = ("定时任务", "clock", nil, "/schedule", true)
        case .rules: spec = ("工作区规则", "doc.badge.gearshape", "查看或编辑 AGENTS.md", "/rules", !historyOrStreamBusy)
        case .skills: spec = ("本地技能", "sparkles", "浏览本地技能", "/skills", !context.sessionBusy && !context.hasDraft)
        case .goal: spec = (context.isGroup ? "群目标与待办" : "撰写目标",
                            "target", context.isGroup ? nil : "填入目标提示，不会自动发送",
                            "/goal", context.isGroup || (!context.sessionBusy && !context.hasDraft))
        case .profile: spec = ("智能体档案", "person.text.rectangle", nil, "/profile", true)
        case .editBot: spec = ("Bot 默认设置", "slider.horizontal.3", "修改智能体默认配置", nil, !context.botBusy)
        case .diagnostics: spec = ("会话诊断", "waveform.path.ecg", nil, nil, true)
        case .statistics: spec = ("会话统计", "chart.bar.xaxis", "查看已加载记录和实际用量", "/stats", true)
        case .compact: spec = ("压缩上下文", "arrow.down.right.and.arrow.up.left", "压缩模型上下文，不清空历史", "/compact", !historyOrStreamBusy && context.hasHistory)
        case .export: spec = ("导出 Markdown", "square.and.arrow.up", context.isPrivate ? "导出前需再次确认" : "导出当前话题", "/export", !historyOrStreamBusy && context.hasHistory)
        case .rewind: spec = ("撤回上一轮", "arrow.uturn.backward", "确认后截断上一轮并回填原问题", "/rewind", !historyOrStreamBusy && context.hasUserTurn && !context.hasDraft)
        case .clear: spec = ("清空当前话题", "trash", "需再次确认，其他话题不受影响", "/clear", !historyOrStreamBusy && context.hasHistory)
        case .lock: spec = ("锁定私密会话", "lock", nil, nil, true)
        case .attachFile: spec = ("添加文件", "paperclip", "选择本地文件作为附件", "/file", !context.sessionBusy)
        case .attachPhoto: spec = ("添加照片", "photo", nil, nil, !context.sessionBusy)
        case .attachClipboard: spec = ("粘贴为文本附件", "doc.on.clipboard", "只在点按后读取剪贴板", nil, !context.sessionBusy)
        case .quote: spec = ("引用对话", "quote.bubble", "附上其他非私密会话的近期内容", "/quote", !context.sessionBusy)
        case .plan: spec = (context.planEnabled ? "关闭计划模式" : "开启计划模式",
                           "list.bullet.clipboard", "提示模型先给计划，不更改工具审批", "/plan", !context.sessionBusy)
        case .summarize: spec = ("总结会话", "doc.text", "填入输入框，不自动发送", "/summarize",
                                 context.hasHistory && !context.sessionBusy && !context.hasDraft)
        case .showCommands: spec = ("浏览会话指令", "command", "在输入框显示 / 指令列表", nil, !context.hasDraft)
        case .terminal: spec = ("终端工作区", "terminal", "打开隔离 Alpine Linux PTY", "/term", true)
        case .trace: spec = ("运行轨迹", "point.topleft.down.to.point.bottomright.curvepath", "查看本轮步骤与工具审计", "/trace", true)
        case .reviewTemplate: spec = ("审查代码", "checkmark.seal", "填入审查提示，不自动发送", "/review", !context.sessionBusy && !context.hasDraft)
        case .fixTemplate: spec = ("排查修复", "wrench.and.screwdriver", "填入排错提示，不自动发送", "/fix", !context.sessionBusy && !context.hasDraft)
        case .explainTemplate: spec = ("拆解架构", "doc.text.magnifyingglass", "填入拆解提示，不自动发送", "/explain", !context.sessionBusy && !context.hasDraft)
        }
        let reason: String?
        if spec.4 { reason = nil }
        else if action == .editBot && context.botBusy { reason = "此 Bot 仍有话题运行，请等待结束" }
        else if historyOrStreamBusy { reason = "当前话题正在运行或处理历史变更" }
        else if context.hasDraft && [.skills, .summarize, .rewind, .showCommands, .goal, .reviewTemplate, .fixTemplate, .explainTemplate].contains(action) { reason = "请先发送或清空当前草稿" }
        else { reason = "当前话题尚无此操作所需的记录" }
        return Entry(action: action, title: spec.0, icon: spec.1, subtitle: spec.2,
                     enabled: spec.4, command: spec.3, disabledReason: reason)
    }
}


// MARK: - Spotlight 2.0 (Chinese / English / Pinyin 3-Mode Fuzzy Command Center)

extension ChatSessionMenu {
    enum SpotlightCategory: String, CaseIterable, Identifiable {
        case all = "全部"
        case modeAndApproval = "模式与审批"
        case filesAndContext = "文件与上下文"
        case agentAndTools = "智能体与工具"
        case productivity = "提效与模板"
        var id: String { rawValue }
    }

    /// Supports leading `/` followed by ASCII or CJK query characters (up to 48 UTF-8 bytes).
    /// Strictly rejects file paths (`/tmp/a`), spaces (`/plan ask`), and multiline input.
    static func spotlightQueryToken(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("/"), text.utf8.count <= 48 else { return nil }
        guard !text.contains("\n"), !text.contains("\r"), !text.contains(" "), !text.contains("\t") else { return nil }
        let body = text.dropFirst()
        if body.contains("/") { return nil }
        guard body.unicodeScalars.allSatisfy({ scalar in
            let v = scalar.value
            let isAsciiToken = (97...122).contains(v) || (65...90).contains(v)
                || (48...57).contains(v) || v == 45 || v == 95
            let isCJK = (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
            return isAsciiToken || isCJK
        }) else { return nil }
        return text.lowercased()
    }

    /// Pinyin initial aliases and Chinese keywords for 3-mode fuzzy matching.
    private static let searchKeywords: [ChatSessionAction: [String]] = [
        .plan: ["计划", "方案", "jh", "plan"],
        .settings: ["审批", "沙盒", "权限", "免打扰", "模式", "sp", "sh", "qx", "permission"],
        .attachFile: ["文件", "附件", "添加文件", "wj", "fj", "file"],
        .quote: ["引用", "对话", "yy", "quote"],
        .files: ["工作区", "目录", "浏览", "gzq", "files"],
        .rules: ["规则", "agents", "gz", "rules"],
        .compact: ["压缩", "上下文", "ys", "sxw", "compact"],
        .skills: ["技能", "jn", "skills"],
        .tools: ["工具", "插件", "cli", "gj", "tools"],
        .sideChat: ["旁路", "临时", "pl", "side"],
        .browser: ["浏览器", "网页", "llq", "browser"],
        .terminal: ["终端", "命令行", "pty", "zd", "term", "terminal"],
        .trace: ["轨迹", "步骤", "时间线", "gj", "bz", "trace"],
        .summarize: ["总结", "摘要", "zj", "zy", "summarize"],
        .reviewTemplate: ["审查", "代码审查", "sc", "review"],
        .fixTemplate: ["修复", "排错", "报错", "xf", "pc", "fix"],
        .explainTemplate: ["解释", "拆解", "架构", "js", "cj", "explain"],
        .goal: ["目标", "mb", "goal"],
        .schedules: ["定时", "排期", "ds", "pq", "schedule"],
        .export: ["导出", "markdown", "dc", "export"],
        .statistics: ["统计", "用量", "tj", "yl", "stats"],
    ]

    /// Full discoverable Spotlight 2.0 groups (never includes destructive `.clear` or `.rewind`).
    static func spotlightGroups(
        input: String,
        category: SpotlightCategory = .all,
        in context: Context
    ) -> [Group] {
        guard let token = spotlightQueryToken(input) else { return [] }
        let query = String(token.dropFirst())

        let allSections: [(SpotlightCategory, [ChatSessionAction])] = [
            (.modeAndApproval, [.plan, .settings]),
            (.filesAndContext, [.attachFile, .quote, .files, .rules, .compact]),
            (.agentAndTools, [.skills, .tools, .sideChat, .browser, .terminal, .trace]),
            (.productivity, [.summarize, .reviewTemplate, .fixTemplate, .explainTemplate, .goal, .schedules, .export, .statistics]),
        ]

        let targetSections = (category == .all || !query.isEmpty)
            ? allSections
            : allSections.filter { $0.0 == category }

        var groups: [Group] = []
        for (cat, actions) in targetSections {
            let entries = actions.compactMap { entry($0, in: context) }.filter { item in
                guard !item.destructive else { return false }
                if query.isEmpty { return true }
                if let cmd = item.command?.lowercased(), cmd.contains(query) { return true }
                if item.title.lowercased().contains(query) { return true }
                if let keywords = searchKeywords[item.action],
                   keywords.contains(where: { $0.contains(query) }) {
                    return true
                }
                return false
            }
            if !entries.isEmpty {
                groups.append(Group(title: cat.rawValue, entries: entries, submenuIcon: nil))
            }
        }
        return groups
    }

    static func inlineDrilldownSupported(for action: ChatSessionAction) -> Bool {
        action == .settings || action == .attachFile || action == .skills
    }
}
