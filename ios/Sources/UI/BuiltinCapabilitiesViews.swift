import SwiftUI

public struct SubagentSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var host: LocalAgentHost
    @State private var maxDepth: Int
    @State private var maxActive: Int
    @State private var modelSelection: Bool
    @State private var status = ""
    @State private var isSaving = false

    @MainActor
    public init(host: LocalAgentHost) {
        self.host = host
        _maxDepth = State(initialValue: host.subagentMaxDepth)
        _maxActive = State(initialValue: host.subagentMaxActive)
        _modelSelection = State(initialValue: host.subagentModelSelection)
    }

    public var body: some View {
        Form {
            Section {
                DSSettingsToggleRow(
                    title: "启用子智能体工具",
                    subtitle: "允许主 Agent 在复杂任务中拆分并行子智能体协同执行。",
                    isOn: $host.subagentEnabled
                )
            } header: {
                settingsSectionHeader("基础开关")
            }

            Section {
                Stepper("最大递归深度：\(maxDepth)", value: $maxDepth, in: 0...3)
                    .dsFont(.intentTitle)
                    .foregroundStyle(DS.Color.inkPrimary)
                    .frame(minHeight: DS.Space.minTap)
                    .onChange(of: maxDepth) { _ in DSHaptics.impact(.soft) }
                Stepper("并行数量上限：\(maxActive)", value: $maxActive, in: 1...8)
                    .dsFont(.intentTitle)
                    .foregroundStyle(DS.Color.inkPrimary)
                    .frame(minHeight: DS.Space.minTap)
                    .onChange(of: maxActive) { _ in DSHaptics.impact(.soft) }
            } header: {
                settingsSectionHeader("运行限制")
            } footer: {
                Text("深度 0 禁用子智能体，1 只允许主 Agent 创建。达到数量上限时不再启动新的子智能体，主 Agent 不计入。")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkTertiary)
            }

            Section {
                DSSettingsToggleRow(
                    title: "允许 Agent 为子智能体选择模型",
                    subtitle: "关闭时子智能体使用默认模型或继承父 Agent 的模型。",
                    isOn: $modelSelection
                )
            } header: {
                settingsSectionHeader("模型选择")
            }

            if !status.isEmpty {
                Section {
                    HStack(spacing: DS.Space.sm) {
                        Text(status)
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                            .accessibilityAddTraits(.updatesFrequently)
                        Spacer(minLength: DS.Space.xs)
                        Button {
                            DSHaptics.impact(.soft)
                            status = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(DS.Color.inkTertiary)
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.92))
                        .accessibilityLabel("清除操作状态提示")
                    }
                } header: {
                    settingsSectionHeader("操作状态")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DS.Color.surfaceGrouped)
        .navigationTitle("子智能体 (Subagent)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isSaving ? "保存中…" : "保存") {
                    Task {
                        isSaving = true
                        defer { isSaving = false }
                        host.subagentMaxDepth = maxDepth
                        host.subagentMaxActive = maxActive
                        host.subagentModelSelection = modelSelection
                        if maxDepth == 0 { host.subagentEnabled = false }
                        status = await host.applyLiveRuntimeConfig()
                        DSHaptics.notify(.success)
                    }
                }
                .disabled(isSaving)
            }
        }
    }
}

public struct WebSearchSettingsView: View {
    @ObservedObject var host: LocalAgentHost
    @State private var searchCount: Int
    @State private var sendOriginalQuestion: Bool
    @State private var status = ""
    @State private var isSaving = false

    @MainActor
    public init(host: LocalAgentHost) {
        self.host = host
        _searchCount = State(initialValue: host.webSearchCount)
        _sendOriginalQuestion = State(initialValue: host.webSearchSendOriginalQuestion)
    }

    public var body: some View {
        Form {
            Section {
                DSSettingsToggleRow(
                    title: "启用 DeepSeek 网页搜索",
                    subtitle: "按查询逐次审批后执行联网检索。",
                    isOn: $host.webSearchEnabled
                )
                .disabled(!host.usesOfficialModels)
                LabeledContent("网页抓取", value: "每次访问需批准")
                    .dsFont(.intentTitle)
                    .frame(minHeight: DS.Space.minTap)
                if !host.usesOfficialModels {
                    DSSettingsEmptyCard(
                        icon: "lock.shield",
                        title: "需要 DeepSeek 官方 API 地址",
                        subtitle: "当前使用自定义端点，DeepSeek 网页搜索需切换回官方地址（api.deepseek.com）后开启。",
                        tint: DS.Color.statusWarning
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                }
            } header: {
                settingsSectionHeader("网页搜索提供方")
            }

            Section {
                Stepper("单次返回条数：\(searchCount)", value: $searchCount, in: 1...20)
                    .dsFont(.intentTitle)
                    .foregroundStyle(DS.Color.inkPrimary)
                    .frame(minHeight: DS.Space.minTap)
                    .onChange(of: searchCount) { _ in DSHaptics.impact(.soft) }
                DSSettingsToggleRow(
                    title: "发送原始问题上下文",
                    subtitle: "默认关闭。开启后原始问题会压缩空白并截取前 128 字符，审批卡片将展示实际发送内容。",
                    isOn: $sendOriginalQuestion
                )
            } header: {
                settingsSectionHeader("搜索参数与隐私")
            }

            if !status.isEmpty {
                Section {
                    HStack(spacing: DS.Space.sm) {
                        Text(status)
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                            .accessibilityAddTraits(.updatesFrequently)
                        Spacer(minLength: DS.Space.xs)
                        Button {
                            DSHaptics.impact(.soft)
                            status = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(DS.Color.inkTertiary)
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.92))
                        .accessibilityLabel("清除操作状态提示")
                    }
                } header: {
                    settingsSectionHeader("操作状态")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DS.Color.surfaceGrouped)
        .navigationTitle("网页搜索与抓取")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isSaving ? "保存中…" : "保存") {
                    Task {
                        isSaving = true
                        defer { isSaving = false }
                        host.webSearchCount = searchCount
                        host.webSearchSendOriginalQuestion = sendOriginalQuestion
                        status = await host.applyLiveRuntimeConfig()
                        DSHaptics.notify(.success)
                    }
                }
                .disabled(isSaving)
            }
        }
    }
}

public struct SmartRecommendationsSettingsView: View {
    @ObservedObject var host: LocalAgentHost
    @State private var status = ""

    public var body: some View {
        Form {
            Section {
                HStack(spacing: DS.Space.s12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .fill(DS.Color.statusThinking.opacity(0.14))
                            .frame(width: 44, height: 44)
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .font(.title3)
                            .foregroundStyle(DS.Color.statusThinking)
                    }
                    VStack(alignment: .leading, spacing: DS.Space.s4) {
                        Text("上下文操作推荐卡片")
                            .dsFont(.intentTitle)
                            .foregroundStyle(DS.Color.inkPrimary)
                        Text("v\(host.appVersion)")
                            .dsFont(.metaMono)
                            .foregroundStyle(DS.Color.inkSecondary)
                            .padding(.horizontal, DS.Space.xs)
                            .padding(.vertical, 2)
                            .background(DS.Color.surface, in: Capsule())
                    }
                    Spacer()
                    DSStatusBadge(
                        host.smartActionCardsEnabled ? "已开启" : "已停用",
                        color: host.smartActionCardsEnabled ? DS.Color.statusSuccess : DS.Color.inkTertiary
                    )
                }
                .accessibilityElement(children: .combine)

                DSSettingsToggleRow(
                    title: "启用上下文操作推荐卡片",
                    subtitle: "在助手回答下方自动展示上下文操作卡片：长回复一键压缩或存为记忆、代码片段一键存为工作区文件、以及旁白追问快捷入口。",
                    isOn: $host.smartActionCardsEnabled
                )
                .onChange(of: host.smartActionCardsEnabled) { enabled in
                    status = enabled ? "已开启上下文操作推荐卡片。" : "已停用上下文操作推荐卡片。"
                }
            } header: {
                settingsSectionHeader("概览与开关")
            }

            if !status.isEmpty {
                Section {
                    Text(status)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .accessibilityAddTraits(.updatesFrequently)
                } header: {
                    settingsSectionHeader("操作状态")
                }
            }

            Section {
                componentRow(title: "操作卡片显示", detail: "在回答末尾展示可执行操作卡片", active: host.smartActionCardsEnabled)
                componentRow(title: "记忆与压缩建议", detail: "长对话自动提示存入 Bot 记忆或 /compact 压缩上下文", active: host.smartActionCardsEnabled)
                componentRow(title: "工作区与沙盒联动", detail: "检测到代码片段时一键导出到工作区文件", active: host.smartActionCardsEnabled)
            } header: {
                settingsSectionHeader("包含的组件", subtitle: "共 3 个 · \(host.smartActionCardsEnabled ? 3 : 0) 已开启")
            }

            Section {
                LabeledContent("包名", value: "@dsbot/ios-smart-action-cards")
                LabeledContent("代码来源", value: "内置")
                LabeledContent("当前版本", value: host.appVersion)
            } header: {
                settingsSectionHeader("高级")
            }
        }
        .scrollContentBackground(.hidden)
        .background(DS.Color.surfaceGrouped)
        .navigationTitle("上下文操作推荐卡片")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func componentRow(title: String, detail: String, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s4) {
            Text(title)
                .dsFont(.intentTitle)
                .foregroundStyle(DS.Color.inkPrimary)
            Text(detail)
                .dsFont(.captionRegular)
                .foregroundStyle(DS.Color.inkSecondary)
            HStack(spacing: DS.Space.xs) {
                Circle()
                    .fill(active ? DS.Color.statusSuccess : DS.Color.inkTertiary)
                    .frame(width: 7, height: 7)
                Text(active ? "已开启" : "已停用")
                    .dsFont(.captionRegular)
                    .foregroundStyle(active ? DS.Color.statusSuccess : DS.Color.inkTertiary)
            }
        }
        .frame(minHeight: DS.Space.minTap, alignment: .leading)
        .padding(.vertical, DS.Space.xxs)
        .accessibilityElement(children: .combine)
    }
}
