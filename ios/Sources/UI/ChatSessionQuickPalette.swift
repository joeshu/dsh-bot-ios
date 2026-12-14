import SwiftUI

/// DesignSystem 4.0 Spotlight 2.0 Command Center.
/// Floating Liquid Glass overlay above the composer with:
/// - Category menu and Chinese/English/Pinyin fuzzy search
/// - Inline drill-down for `/permission` and `/file` without breaking typing flow
/// - Keyboard-sized results; secondary controls live in the full command sheet
struct ChatSessionQuickPalette: View {
    enum Drilldown: Equatable {
        case permission
        case file
        case skills
        case model
    }

    struct QuickSkillOption: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let preview: String
        let body: String
    }

    struct QuickModelOption: Identifiable, Equatable, Sendable {
        let id: String
        let providerId: String
        let providerName: String
        let model: String
        let models: [String]
    }

    private static let recentActionsKey = "dsbot.chat.quickPaletteRecentActions.v1"

    static func loadRecentActions(defaults: UserDefaults = .standard) -> [ChatSessionAction] {
        (defaults.stringArray(forKey: recentActionsKey) ?? [])
            .compactMap(ChatSessionAction.init(rawValue:))
    }

    static func recordRecentAction(_ action: ChatSessionAction, defaults: UserDefaults = .standard) {
        var list = (defaults.stringArray(forKey: recentActionsKey) ?? [])
            .filter { $0 != action.rawValue }
        list.insert(action.rawValue, at: 0)
        if list.count > 3 { list = Array(list.prefix(3)) }
        defaults.set(list, forKey: recentActionsKey)
    }

    let groups: [ChatSessionMenu.Group]
    let onDismiss: () -> Void
    let onSelect: (ChatSessionAction) -> Void

    var availableHeight: CGFloat = 220
    var selectedCategory: Binding<ChatSessionMenu.SpotlightCategory>? = nil
    var permissionMode: String = "ask"
    var permissionModeLabel: String = "标准审批"
    var planEnabled: Bool = false
    var toolCount: Int = 0
    var stepCount: Int = 0
    var recentWorkspaceFiles: [String] = []
    var attachedWorkspacePaths: Set<String> = []
    var quickSkills: [QuickSkillOption] = []
    var quickModels: [QuickModelOption] = []
    var activeModelName: String = ""
    var recentActions: [ChatSessionAction] = []
    var onQuickSelectPermission: ((String) -> Void)? = nil
    var onQuickAttachFile: ((String) -> Void)? = nil
    var onQuickSelectSkill: ((QuickSkillOption) -> Void)? = nil
    var onQuickSelectModel: ((QuickModelOption) -> Void)? = nil
    var onExpandFullSheet: (() -> Void)? = nil

    @State private var localCategory: ChatSessionMenu.SpotlightCategory = .all
    @State private var activeDrilldown: Drilldown? = nil
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeCategory: ChatSessionMenu.SpotlightCategory {
        selectedCategory?.wrappedValue ?? localCategory
    }

    private func setCategory(_ category: ChatSessionMenu.SpotlightCategory) {
        if let selectedCategory {
            selectedCategory.wrappedValue = category
        } else {
            localCategory = category
        }
        DSHaptics.impact(.soft)
    }

    private var displayGroups: [ChatSessionMenu.Group] {
        guard activeCategory == .all, groups.count > 1, !recentActions.isEmpty else { return groups }
        let entryByAction = Dictionary(
            groups.flatMap(\.entries).map { ($0.action, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let recentEntries = recentActions.compactMap { entryByAction[$0] }.filter(\.enabled)
        guard !recentEntries.isEmpty else { return groups }
        let recentGroup = ChatSessionMenu.Group(title: "最近常用", entries: recentEntries, submenuIcon: nil)
        return [recentGroup] + groups
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            if activeDrilldown == nil && !groups.isEmpty {
                categoryStrip
            }

            if let drilldown = activeDrilldown {
                ScrollView {
                    drilldownContent(drilldown)
                }
                    .frame(maxHeight: resultHeight)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else {
                if groups.isEmpty {
                    Text("没有匹配的会话指令（支持英文、中文或拼音首字母）")
                        .dsFont(.thinkingBody)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, DS.Space.md)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        rows
                    }
                    .scrollDismissesKeyboard(.never)
                    .frame(maxHeight: resultHeight)
                    .padding(.bottom, DS.Space.xs)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                .allowsHitTesting(false)
        }
        .dsElevation(.floating)
        .padding(.horizontal, DS.Space.sm)
        .padding(.bottom, DS.Space.xs)
        .animation(reduceMotion ? nil : DS.Motion.micro, value: activeDrilldown)
    }

    private var resultHeight: CGFloat {
        max(64, min(verticalSize == .compact ? 116 : 236, availableHeight - 44))
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ChatSessionMenu.SpotlightCategory.allCases) { category in
                    let selected = activeCategory == category
                    Button {
                        setCategory(category)
                    } label: {
                        Text(category.rawValue)
                            .font(.caption2.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? DS.Color.onAccent : DS.Color.inkSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(selected ? DS.Color.accent : DS.Color.surface.opacity(0.85), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(
                                    selected ? Color.clear : DS.Color.hairline.opacity(0.7),
                                    lineWidth: DS.Border.hairline
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, DS.Space.sm)
            .padding(.bottom, 6)
        }
    }

    private var headerBar: some View {
        HStack(spacing: DS.Space.xs) {
            if activeDrilldown != nil {
                Button {
                    withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                        activeDrilldown = nil
                    }
                    DSHaptics.impact(.soft)
                } label: {
                    Label("返回指令", systemImage: "chevron.left")
                        .dsFont(.captionSemibold)
                        .foregroundStyle(DS.Color.accent)
                        .frame(minHeight: 36)
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: "command")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Color.accent)
                Text("指令 · 输入关键词或拼音筛选")
                    .dsFont(.intentTitle)
                    .lineLimit(1)
                    .foregroundStyle(DS.Color.inkPrimary)
                    .accessibilityAddTraits(.isHeader)
            }

            Spacer(minLength: 4)

            if let onExpandFullSheet {
                Button(action: onExpandFullSheet) {
                    Text("全部")
                        .dsFont(.captionSemibold)
                        .foregroundStyle(DS.Color.accent)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 36)
                }
                .buttonStyle(.plain)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DS.Color.inkTertiary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 36, minHeight: 36)
            .accessibilityLabel("关闭会话快捷入口")
        }
        .padding(.leading, DS.Space.md)
        .padding(.trailing, DS.Space.xs)
        .frame(height: 38)
    }

    private var rows: some View {
        let shown = displayGroups
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(shown) { group in
                VStack(alignment: .leading, spacing: 2) {
                    if shown.count > 1 {
                        Text(group.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(DS.Color.inkTertiary)
                            .padding(.horizontal, 6)
                            .padding(.top, 2)
                    }
                    ForEach(group.entries) { item in
                        row(item)
                    }
                }
            }
        }
        .padding(.horizontal, DS.Space.sm)
    }

    private func row(_ item: ChatSessionMenu.Entry) -> some View {
        Button {
            guard item.enabled else { return }
            if item.action == .settings, onQuickSelectPermission != nil {
                activeDrilldown = .permission
                DSHaptics.impact(.soft)
            } else if item.action == .attachFile, onQuickAttachFile != nil, !recentWorkspaceFiles.isEmpty {
                activeDrilldown = .file
                DSHaptics.impact(.soft)
            } else if item.action == .skills, onQuickSelectSkill != nil, !quickSkills.isEmpty {
                activeDrilldown = .skills
                DSHaptics.impact(.soft)
            } else if item.action == .model, onQuickSelectModel != nil, !quickModels.isEmpty {
                activeDrilldown = .model
                DSHaptics.impact(.soft)
            } else {
                Self.recordRecentAction(item.action)
                onSelect(item.action)
            }
        } label: {
            HStack(alignment: .center, spacing: DS.Space.xs) {
                Image(systemName: item.icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(item.enabled ? DS.Color.accent : DS.Color.inkTertiary)
                    .frame(width: 24, height: 24)
                    .background(DS.Color.accentSoft.opacity(item.enabled ? 1 : 0.4), in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.inkPrimary)
                    if let subtitle = supportingText(for: item) {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(DS.Color.inkTertiary)
                            .lineLimit(1)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                if let badge = liveBadge(for: item.action) {
                    Text(badge)
                        .font(DS.Font.microBadge)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(DS.Color.surface, in: Capsule())
                }

                if !dynamicType.isAccessibilitySize, let command = item.command {
                    Text(command)
                        .dsFont(.metaMono)
                        .foregroundStyle(DS.Color.inkTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                        .accessibilityHidden(true)
                }

                Image(systemName: "chevron.forward")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(DS.Color.inkTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DS.Space.xs)
            .padding(.vertical, 4)
            .frame(minHeight: 38)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(item.enabled ? 1 : 0.48)
        }
        .buttonStyle(.plain)
        .frame(minHeight: DS.Space.minTap)
        .disabled(!item.enabled)
        .accessibilityIdentifier("chat.sessions.quick.\(item.action.rawValue)")
    }

    @ViewBuilder
    private func drilldownContent(_ drilldown: Drilldown) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            switch drilldown {
            case .permission:
                Text("切换当前 Bot 审批与运行档位")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.inkTertiary)
                let modes: [(String, String, String)] = [
                    ("ask", "标准审批", "写入与执行均需逐次确认"),
                    ("autoReview", "自动审查", "多数工具审批会自动通过；受保护的操作仍会确认或拦截"),
                    ("readOnly", "只读保护", "禁止工作区写入与终端执行"),
                ]
                ForEach(modes, id: \.0) { mode in
                    Button {
                        onQuickSelectPermission?(mode.0)
                        DSHaptics.impact(.light)
                        onDismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(mode.1).dsFont(.intentTitle).foregroundStyle(DS.Color.inkPrimary)
                                Text(mode.2).dsFont(.captionRegular).foregroundStyle(DS.Color.inkTertiary)
                            }
                            Spacer()
                            if permissionMode == mode.0 {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(DS.Color.accent)
                            }
                        }
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, 6)
                        .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Text("完整会话设置在右上角「更多操作」中。")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkTertiary)
                    .frame(minHeight: 36, alignment: .leading)

            case .file:
                Text("最近工作区文件（点按直接附加）")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.inkTertiary)
                ForEach(recentWorkspaceFiles.prefix(4), id: \.self) { path in
                    let isAlreadyAttached = attachedWorkspacePaths.contains(path)
                    Button {
                        guard !isAlreadyAttached else { return }
                        onQuickAttachFile?(path)
                        onDismiss()
                    } label: {
                        HStack(spacing: DS.Space.xs) {
                            Image(systemName: isAlreadyAttached ? "checkmark.circle.fill" : "doc.text")
                                .font(.system(size: 12))
                                .foregroundStyle(isAlreadyAttached ? DS.Color.statusSuccess : DS.Color.accent)
                            Text(path)
                                .dsFont(.metaMono)
                                .foregroundStyle(isAlreadyAttached ? DS.Color.inkSecondary : DS.Color.inkPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text(isAlreadyAttached ? "已附加" : "附加")
                                .dsFont(.captionSemibold)
                                .foregroundStyle(isAlreadyAttached ? DS.Color.inkTertiary : DS.Color.accent)
                        }
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, 6)
                        .frame(minHeight: 38)
                        .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isAlreadyAttached)
                }
                Button("从系统文件选择器浏览…") {
                    activeDrilldown = nil
                    onSelect(.attachFile)
                }
                .dsFont(.captionSemibold)
                .foregroundStyle(DS.Color.accent)
                .frame(minHeight: 36)

            case .skills:
                Text("可用技能（点按直接载入输入框）")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.inkTertiary)
                ForEach(quickSkills.prefix(6)) { skill in
                    Button {
                        Self.recordRecentAction(.skills)
                        onQuickSelectSkill?(skill)
                        DSHaptics.impact(.light)
                    } label: {
                        HStack(spacing: DS.Space.xs) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 12))
                                .foregroundStyle(DS.Color.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(skill.name)
                                    .dsFont(.intentTitle)
                                    .foregroundStyle(DS.Color.inkPrimary)
                                    .lineLimit(1)
                                if !skill.preview.isEmpty {
                                    Text(skill.preview)
                                        .font(.caption2)
                                        .foregroundStyle(DS.Color.inkTertiary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Text("载入")
                                .dsFont(.captionSemibold)
                                .foregroundStyle(DS.Color.accent)
                        }
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, 6)
                        .frame(minHeight: 38)
                        .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Button("打开技能管理与新建…") {
                    activeDrilldown = nil
                    onSelect(.skills)
                }
                .dsFont(.captionSemibold)
                .foregroundStyle(DS.Color.accent)
                .frame(minHeight: 36)

            case .model:
                Text("快速切换当前会话模型")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.inkTertiary)
                ForEach(quickModels.prefix(8)) { option in
                    let isSelected = option.model == activeModelName
                    Button {
                        Self.recordRecentAction(.model)
                        onQuickSelectModel?(option)
                        DSHaptics.impact(.light)
                        onDismiss()
                    } label: {
                        HStack(spacing: DS.Space.xs) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.model)
                                    .dsFont(.intentTitle)
                                    .foregroundStyle(DS.Color.inkPrimary)
                                    .lineLimit(1)
                                Text(option.providerName)
                                    .font(.caption2)
                                    .foregroundStyle(DS.Color.inkTertiary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(DS.Color.accent)
                            }
                        }
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, 6)
                        .frame(minHeight: 38)
                        .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Button("打开完整模型与服务商配置…") {
                    activeDrilldown = nil
                    onSelect(.model)
                }
                .dsFont(.captionSemibold)
                .foregroundStyle(DS.Color.accent)
                .frame(minHeight: 36)
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .padding(.bottom, DS.Space.sm)
    }

    private func liveBadge(for action: ChatSessionAction) -> String? {
        switch action {
        case .plan: return planEnabled ? "已开" : nil
        case .settings: return permissionModeLabel
        case .model:
            guard !activeModelName.isEmpty else { return nil }
            return activeModelName.split(separator: "/").last.map(String.init) ?? activeModelName
        case .skills: return quickSkills.isEmpty ? nil : "\(quickSkills.count)"
        case .tools: return toolCount > 0 ? "\(toolCount) 个" : nil
        case .trace: return stepCount > 0 ? "\(stepCount) 步" : nil
        default: return nil
        }
    }

    private func supportingText(for item: ChatSessionMenu.Entry) -> String? {
        if let reason = item.disabledReason { return reason }
        switch item.action {
        case .plan, .summarize, .reviewTemplate, .fixTemplate, .explainTemplate, .compact:
            return item.subtitle
        default: return nil
        }
    }
}
