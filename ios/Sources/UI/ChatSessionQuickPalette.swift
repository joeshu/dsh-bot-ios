import SwiftUI

/// DesignSystem 4.0 Spotlight 2.0 Command Center.
/// Floating Liquid Glass overlay above the composer with:
/// - Recent & live status quick-control bar (`计划`, `沙盒`, `模型`)
/// - 4-category filter chips + Chinese/English/Pinyin 3-mode fuzzy search
/// - Inline drill-down for `/model`, `/permission`, and `/file` without breaking typing flow
/// - Guaranteed >= 4 rows visible without keyboard clipping
struct ChatSessionQuickPalette: View {
    enum Drilldown: Equatable {
        case model
        case permission
        case file
    }

    let groups: [ChatSessionMenu.Group]
    let onDismiss: () -> Void
    let onSelect: (ChatSessionAction) -> Void

    var selectedCategory: Binding<ChatSessionMenu.SpotlightCategory>? = nil
    var currentModel: String = ""
    var permissionMode: String = "ask"
    var permissionModeLabel: String = "标准审批"
    var planEnabled: Bool = false
    var toolCount: Int = 0
    var stepCount: Int = 0
    var recentModels: [String] = []
    var recentWorkspaceFiles: [String] = []
    var attachedWorkspacePaths: Set<String> = []
    var onQuickSelectModel: ((String) -> Void)? = nil
    var onQuickSelectPermission: ((String) -> Void)? = nil
    var onQuickAttachFile: ((String) -> Void)? = nil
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            if let drilldown = activeDrilldown {
                drilldownContent(drilldown)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else {
                quickStatusStrip
                categoryChipsStrip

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
                    .frame(maxHeight: verticalSize == .compact ? 156 : (dynamicType.isAccessibilitySize ? 240 : 260))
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
                Text("会话指令中心")
                    .dsFont(.intentTitle)
                    .foregroundStyle(DS.Color.inkPrimary)
                    .accessibilityAddTraits(.isHeader)
            }

            Spacer(minLength: 4)

            if verticalSize == .compact, let onExpandFullSheet {
                Button(action: onExpandFullSheet) {
                    Text("全屏")
                        .dsFont(.captionSemibold)
                        .foregroundStyle(DS.Color.accent)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DS.Color.inkTertiary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
            .accessibilityLabel("关闭会话快捷入口")
        }
        .padding(.leading, DS.Space.md)
        .padding(.trailing, DS.Space.xs)
        .frame(height: 36)
    }

    private var quickStatusStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.xs) {
                Button {
                    DSHaptics.impact(.soft)
                    onSelect(.plan)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "list.bullet.clipboard")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(planEnabled ? "计划: 开" : "计划: 关")
                            .dsFont(.captionSemibold)
                    }
                    .foregroundStyle(planEnabled ? DS.Color.onAccent : DS.Color.inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(minHeight: 28)
                    .background(planEnabled ? DS.Color.accent : DS.Color.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                }
                .buttonStyle(.plain)

                if !currentModel.isEmpty {
                    Button {
                        if onQuickSelectModel != nil && !recentModels.isEmpty {
                            activeDrilldown = .model
                        } else {
                            onSelect(.model)
                        }
                        DSHaptics.impact(.soft)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "cpu")
                                .font(.system(size: 10.5, weight: .medium))
                            Text(ToolIntentPresenter.shortModelName(currentModel))
                                .dsFont(.navMeta)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .foregroundStyle(DS.Color.inkPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    .frame(minHeight: 28)
                        .background(DS.Color.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    if onQuickSelectPermission != nil {
                        activeDrilldown = .permission
                    } else {
                        onSelect(.settings)
                    }
                    DSHaptics.impact(.soft)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(permissionModeLabel)
                            .dsFont(.navMeta)
                    }
                    .foregroundStyle(DS.Color.inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(minHeight: 28)
                    .background(DS.Color.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, DS.Space.sm)
        }
        .padding(.bottom, DS.Space.xs)
    }

    private var categoryChipsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.xs) {
                ForEach(ChatSessionMenu.SpotlightCategory.allCases) { cat in
                    let selected = (cat == activeCategory)
                    Button {
                        setCategory(cat)
                    } label: {
                        Text(cat.rawValue)
                            .dsFont(selected ? .captionSemibold : .navMeta)
                            .foregroundStyle(selected ? DS.Color.accent : DS.Color.inkTertiary)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(selected ? DS.Color.accentSoft : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, DS.Space.sm)
        }
        .padding(.bottom, DS.Space.xs)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title)
                        .dsFont(.microBadge)
                        .foregroundStyle(DS.Color.inkTertiary)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.leading, 6)
                        .padding(.top, 2)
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
            if item.action == .model, onQuickSelectModel != nil, !recentModels.isEmpty {
                activeDrilldown = .model
                DSHaptics.impact(.soft)
            } else if item.action == .settings, onQuickSelectPermission != nil {
                activeDrilldown = .permission
                DSHaptics.impact(.soft)
            } else if item.action == .attachFile, onQuickAttachFile != nil, !recentWorkspaceFiles.isEmpty {
                activeDrilldown = .file
                DSHaptics.impact(.soft)
            } else {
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

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(item.title)
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.inkPrimary)
                    if let subtitle = supportingText(for: item) {
                        Text(subtitle)
                            .dsFont(.captionRegular)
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
            case .model:
                Text("快速切换当前话题模型")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.inkTertiary)
                ForEach(recentModels.prefix(4), id: \.self) { model in
                    Button {
                        onQuickSelectModel?(model)
                        DSHaptics.impact(.light)
                        onDismiss()
                    } label: {
                        HStack {
                            Text(model)
                                .dsFont(.intentTitle)
                                .foregroundStyle(DS.Color.inkPrimary)
                            Spacer()
                            if model == currentModel {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(DS.Color.accent)
                            }
                        }
                        .padding(.horizontal, DS.Space.sm)
                        .frame(minHeight: 38)
                        .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Button("查看全部模型与服务商…") {
                    activeDrilldown = nil
                    onSelect(.model)
                }
                .dsFont(.captionSemibold)
                .foregroundStyle(DS.Color.accent)
                .frame(minHeight: 36)

            case .permission:
                Text("切换当前 Bot 审批与沙盒档位")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.inkTertiary)
                let modes: [(String, String, String)] = [
                    ("ask", "标准审批", "写入与执行均需逐次确认"),
                    ("autoReview", "沙盒免打扰", "安全读/沙盒自动放行，终端仍逐条审批"),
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
                Button("打开完整模式与审批设置…") {
                    activeDrilldown = nil
                    onSelect(.settings)
                }
                .dsFont(.captionSemibold)
                .foregroundStyle(DS.Color.accent)
                .frame(minHeight: 36)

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
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .padding(.bottom, DS.Space.sm)
    }

    private func liveBadge(for action: ChatSessionAction) -> String? {
        switch action {
        case .plan: return planEnabled ? "已开" : nil
        case .model: return currentModel.isEmpty ? nil : ToolIntentPresenter.shortModelName(currentModel)
        case .settings: return permissionModeLabel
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
        case .model: return "仅当前话题"
        default: return nil
        }
    }
}
