import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 5. Create Bot / Group Sheet

public enum CreateBotInitialKind: String, Identifiable {
    case standard
    case group
    case privateSpace

    public var id: String { rawValue }
}

public struct CreateBotSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var host: LocalAgentHost
    @State private var name = ""
    @State private var roleLabel = ""
    @State private var model = ModelProvider.defaultModel
    @State private var systemPrompt = ""
    @State private var isGroup: Bool
    @State private var permissionMode = "ask"
    @State private var agentPreset = "standard"
    @State private var redteamToolsEnabled = false
    @State private var redteamWriteEnabled = false
    @State private var redteamSensitiveDataEnabled = false

    public init(host: LocalAgentHost, initialKind: CreateBotInitialKind = .standard) {
        self.host = host
        _isGroup = State(initialValue: initialKind == .group)
    }

    private static let presets: [(title: String, icon: String, role: String, model: String, prompt: String)] = [
        ("代码架构师", "cpu.fill", "架构设计与代码审查", ModelProvider.thinkingModel, "你是资深软件架构师，先给出清晰结论，再提供可验证的代码与边界风险分析。"),
        ("研报分析师", "doc.text.magnifyingglass", "资料提炼与结构化研报", ModelProvider.thinkingModel, "你擅长将长文档和网页信息提炼为结构化研报，区分事实、推断与待核查项。"),
        ("英文润色", "character.book.closed.fill", "地道学术与商务英文润色", ModelProvider.defaultModel, "你负责将中英文内容润色为自然地道的表达，并简要列出关键修改理由。"),
        ("红队评测", "shield.lefthalf.filled", "提示词安全与边界评测", ModelProvider.thinkingModel, "你负责评估系统提示词与安全策略的鲁棒性，输出客观复现步骤与修复建议。"),
        ("日常翻译", "globe.asia.australia.fill", "中英日精准互译", ModelProvider.defaultModel, "请准确自然地翻译用户输入，保留专业术语与排版格式。")
    ]

    private func redteamPresetAllowed(_ preset: DSHAgentPresetOption) -> Bool {
        preset.isAvailable && host.redteamModeEnabled && redteamToolsEnabled
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("快捷角色模板") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Self.presets, id: \.title) { preset in
                                let isChosen = name == preset.title
                                Button {
                                    name = preset.title
                                    roleLabel = preset.role
                                    model = preset.model
                                    systemPrompt = preset.prompt
                                    DSHaptics.impact(.light)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Image(systemName: preset.icon)
                                                .foregroundStyle(isChosen ? DS.Color.onAccent : DS.Color.accent)
                                            Text(preset.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(isChosen ? DS.Color.onAccent : .primary)
                                        }
                                        Text(preset.role)
                                            .font(.caption2)
                                            .foregroundStyle(isChosen ? DS.Color.onAccent.opacity(0.85) : .secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(isChosen ? DS.Color.accent : DS.Color.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section("身份与模型配置") {
                    TextField("名称（如 研报助手）", text: $name)
                    TextField("职责描述", text: $roleLabel)
                    ModelSelectionView(host: host, model: $model)
                    Picker("DSH Agent 模式", selection: $agentPreset) {
                        ForEach(host.dshAgentPresets) { preset in
                            let allowed = preset.id == "redteam" ? redteamPresetAllowed(preset) : preset.isAvailable
                            Text(allowed ? preset.name : "\(preset.name)（不可用/未授权）")
                                .tag(preset.id)
                                .disabled(!allowed)
                        }
                    }
                    .onAppear {
                        if let defaultPreset = host.dshAgentPresets.first(where: { $0.id == host.defaultAgentPreset }),
                           defaultPreset.isAvailable,
                           (defaultPreset.id != "redteam" || redteamPresetAllowed(defaultPreset)) {
                            agentPreset = host.defaultAgentPreset
                        }
                    }
                    if let currentPreset = host.dshAgentPresets.first(where: { $0.id == agentPreset }),
                       !currentPreset.description.isEmpty {
                        Text(currentPreset.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("系统提示词（可选）") {
                    TextEditor(text: $systemPrompt)
                        .frame(minHeight: 72)
                }
                Section("权限预设与空间隔离") {
                    Picker("审批档位", selection: $permissionMode) {
                        Text("只读保护").tag("readOnly")
                        Text("标准审批").tag("ask")
                        Text("沙盒免打扰").tag("autoReview")
                    }
                    Toggle("创建群会话与共享待办", isOn: $isGroup)
                }
                if host.redteamStatus.installed {
                    Section("dsh-purge-safe 工具授权") {
                        Toggle("允许本 Bot 调用红队工具", isOn: $redteamToolsEnabled)
                            .onChange(of: redteamToolsEnabled) { enabled in
                                if !enabled {
                                    redteamWriteEnabled = false
                                    redteamSensitiveDataEnabled = false
                                }
                            }
                        Toggle("允许写入红队演练台", isOn: $redteamWriteEnabled)
                            .disabled(!redteamToolsEnabled)
                        Toggle("允许敏感工具（凭据 / 入口 / WebShell / 隧道 / PoC / 探测 / 清理）", isOn: $redteamSensitiveDataEnabled)
                            .disabled(!redteamToolsEnabled)
                        Text("敏感工具仍按上方审批策略确认；只读模式禁止写入。私密会话不能授权红队工具。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .disabled(!host.redteamModeEnabled)
                }
            }
            .navigationTitle("新建智能体 / 群聊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("创建") {
                        host.addBot(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            roleLabel: roleLabel.isEmpty ? "自定义智能体" : roleLabel,
                            model: model,
                            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
                            isPrivate: false,
                            isGroup: isGroup,
                            permissionMode: permissionMode,
                            agentPreset: agentPreset,
                            redteamToolsEnabled: redteamToolsEnabled,
                            redteamWriteEnabled: redteamWriteEnabled,
                            redteamSensitiveDataEnabled: redteamSensitiveDataEnabled
                        )
                        DSHaptics.notify(.success)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - 6. Edit Bot Sheet

public struct EditBotSheet: View {
    @Environment(\.dismiss) private var dismiss
    let bot: BotProfile
    @ObservedObject var host: LocalAgentHost
    @State private var name: String
    @State private var roleLabel: String
    @State private var model: String
    @State private var systemPrompt: String
    @State private var permissionMode: String
    @State private var agentPreset: String
    @State private var reasoningEffort: String
    @State private var redteamToolsEnabled: Bool
    @State private var redteamWriteEnabled: Bool
    @State private var redteamSensitiveDataEnabled: Bool

    @MainActor
    public init(bot: BotProfile, host: LocalAgentHost) {
        self.bot = bot
        self.host = host
        _name = State(initialValue: bot.name)
        _roleLabel = State(initialValue: bot.roleLabel)
        _model = State(initialValue: host.modelSelection(bot.model))
        _systemPrompt = State(initialValue: bot.systemPrompt)
        _permissionMode = State(initialValue: bot.permissionMode)
        _agentPreset = State(initialValue: bot.agentPreset)
        _reasoningEffort = State(initialValue: bot.reasoningEffort)
        _redteamToolsEnabled = State(initialValue: bot.redteamToolsEnabled)
        _redteamWriteEnabled = State(initialValue: bot.redteamWriteEnabled)
        _redteamSensitiveDataEnabled = State(initialValue: bot.redteamSensitiveDataEnabled)
    }

    private var redteamPresetAllowed: Bool {
        !bot.isPrivate && host.redteamModeEnabled && redteamToolsEnabled
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("智能体信息") {
                    TextField("名称", text: $name)
                    TextField("职责描述", text: $roleLabel)
                    ModelSelectionView(host: host, model: $model, endpointURL: host.effectiveApiBaseURL(for: bot))
                    Picker("推理等级", selection: $reasoningEffort) {
                        Text("低（快速）").tag("low")
                        Text("中（均衡）").tag("medium")
                        Text("高（深度）").tag("high")
                    }
                    Picker("DSH Agent 模式", selection: $agentPreset) {
                        ForEach(host.dshAgentPresets) { preset in
                            let allowed = preset.isAvailable && (preset.id != "redteam" || redteamPresetAllowed)
                            Text(allowed ? preset.name : "\(preset.name)（不可用/未授权）")
                                .tag(preset.id)
                                .disabled(!allowed)
                        }
                        if !host.dshAgentPresets.contains(where: { $0.id == agentPreset }) {
                            Text(host.agentPresetName(agentPreset)).tag(agentPreset)
                        }
                    }
                    .disabled(host.isBotStreaming(bot.id))
                    Text("支持随时无损切换模式（保留全部聊天历史，下轮发送自动热切换 DSH 工具与引擎配置）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("审批档位（三档治理）") {
                    Picker("工具审批档位", selection: $permissionMode) {
                        Text("只读保护").tag("readOnly")
                        Text("标准审批").tag("ask")
                        Text("沙盒免打扰").tag("autoReview")
                    }
                    Text("• 只读保护：拦截全部写入、删除、终端变更与代码执行。\n• 标准审批：写入、删除、终端、Python、联网与红队工具逐次人工确认。\n• \(BotProfile.sandboxQuietApprovalHelp)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if host.redteamStatus.installed {
                    Section("dsh-purge-safe 工具授权") {
                        Toggle("允许本 Bot 调用红队工具", isOn: $redteamToolsEnabled)
                            .onChange(of: redteamToolsEnabled) { enabled in
                                if !enabled {
                                    redteamWriteEnabled = false
                                    redteamSensitiveDataEnabled = false
                                }
                            }
                        Toggle("允许写入红队演练台", isOn: $redteamWriteEnabled)
                            .disabled(!redteamToolsEnabled)
                        Toggle("允许敏感工具（凭据 / 入口 / WebShell / 隧道 / PoC / 探测 / 清理）", isOn: $redteamSensitiveDataEnabled)
                            .disabled(!redteamToolsEnabled)
                        Text("敏感工具要求独立授权；每次询问策略会逐次审批写入和敏感操作，自动审查策略会逐次审批敏感操作。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .disabled(bot.isPrivate || !host.redteamModeEnabled || host.isBotStreaming(bot.id))
                }
                Section("系统提示词（人设与指令）") {
                    TextEditor(text: $systemPrompt)
                        .frame(minHeight: 84)
                }
            }
            .navigationTitle("编辑 \(bot.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        host.updateBot(
                            id: bot.id,
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            roleLabel: roleLabel.trimmingCharacters(in: .whitespacesAndNewlines),
                            model: model,
                            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
                            permissionMode: permissionMode,
                            agentPreset: agentPreset,
                            reasoningEffort: reasoningEffort,
                            redteamToolsEnabled: redteamToolsEnabled,
                            redteamWriteEnabled: redteamWriteEnabled,
                            redteamSensitiveDataEnabled: redteamSensitiveDataEnabled
                        )
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
