import SwiftUI

public struct LLMProviderRecord: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let protocolKind: String
    public let baseUrl: String
    public let keychainAccount: String
    public let models: [String]
    public let isDefault: Bool
}

private struct ProviderQuickTemplate: Identifiable {
    let id: String
    let label: String
    let name: String
    let protocolKind: String
    let baseUrl: String
    let sampleModels: [String]
}

private let kProviderTemplates: [ProviderQuickTemplate] = [
    ProviderQuickTemplate(
        id: "openai",
        label: "OpenAI",
        name: "OpenAI",
        protocolKind: "openai",
        baseUrl: "https://api.openai.com/v1",
        sampleModels: ["gpt-4o", "gpt-4o-mini", "o3-mini"]
    ),
    ProviderQuickTemplate(
        id: "anthropic",
        label: "Claude",
        name: "Anthropic Claude",
        protocolKind: "anthropic",
        baseUrl: "https://api.anthropic.com",
        sampleModels: ["claude-sonnet-4-20250514", "claude-3-7-sonnet-20250219"]
    ),
    ProviderQuickTemplate(
        id: "openrouter",
        label: "OpenRouter",
        name: "OpenRouter",
        protocolKind: "openai",
        baseUrl: "https://openrouter.ai/api/v1",
        sampleModels: ["anthropic/claude-sonnet-4", "openai/gpt-4o", "deepseek/deepseek-r1"]
    ),
    ProviderQuickTemplate(
        id: "deepseek",
        label: "DeepSeek",
        name: "DeepSeek 官方",
        protocolKind: "deepseek",
        baseUrl: "https://api.deepseek.com",
        sampleModels: ["deepseek-chat", "deepseek-reasoner"]
    ),
    ProviderQuickTemplate(
        id: "ollama",
        label: "本地 / 代理",
        name: "自定义 OpenAI 代理",
        protocolKind: "openai",
        baseUrl: "http://127.0.0.1:11434/v1",
        sampleModels: ["deepseek-v4-flash"]
    ),
]

private func protocolDisplayName(_ kind: String) -> String {
    switch kind.lowercased() {
    case "anthropic": return "Anthropic"
    case "deepseek": return "DeepSeek"
    default: return "OpenAI 兼容"
    }
}

private func modelCapabilityBadges(_ modelId: String) -> [String] {
    let lower = modelId.lowercased()
    var badges: [String] = []
    if lower.contains("thinking") || lower.contains("reasoner") || lower.contains("r1")
        || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.contains("o3-")
        || lower.hasPrefix("o4") || lower.contains("o4-")
        || lower.contains("deepseek-v4") || lower.contains("glm-5") {
        badges.append("思考")
    }
    if lower.contains("4o") || lower.contains("claude") || lower.contains("gemini") || lower.contains("vl") || lower.contains("vision") || lower.contains("gpt-5") {
        badges.append("视觉")
    }
    if lower.contains("flash") || lower.contains("mini") || lower.contains("haiku") {
        badges.append("快速")
    }
    if lower.contains("gemini") || lower.contains("gpt-4.1") {
        badges.append("1M")
    } else if lower.contains("claude") || lower.contains("o3") || lower.contains("o4") || lower.contains("gpt-5") {
        badges.append("200K")
    }
    return badges
}

/// Feature 3 (Redesigned): Unified Multi-Provider & Custom Model Manager.
/// Supports quick templates, inline API Key (Keychain-only, dual-synced with DSH credential.resolve),
/// 1-tap `/models` discovery, live latency probe, full editing, default switching, and safe deletion.
public struct ProviderSettingsView: View {
    @ObservedObject var host: LocalAgentHost
    @State private var providers: [LLMProviderRecord] = []
    @State private var keyConfiguredById: [String: Bool] = [:]
    @State private var probeStatusById: [String: String] = [:]
    @State private var probingIds: Set<String> = []
    @State private var editorTarget: EditorTarget?
    @State private var deleteTarget: LLMProviderRecord?
    @State private var statusBanner: String?
    @State private var mutatingProvider = false

    private let keychain = KeychainBridge()

    private struct EditorTarget: Identifiable {
        let id = UUID()
        let existing: LLMProviderRecord?
    }

    public init(host: LocalAgentHost) {
        self.host = host
    }

    private var defaultProvider: LLMProviderRecord? {
        providers.first(where: \.isDefault) ?? providers.first
    }

    private var currentGlobalDefaultModel: String {
        host.bots.first(where: \.isMain)?.model ?? host.bots.first?.model ?? ""
    }

    public var body: some View {
        List {
            if let def = defaultProvider {
                let defHasKey = keyConfiguredById[def.id] == true
                Section("当前默认模型服务（一次配置 · 全会话通用）") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: defHasKey ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(defHasKey ? DS.Color.statusRunning : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(def.name)
                                    .font(.subheadline.weight(.semibold))
                                Text(currentGlobalDefaultModel.isEmpty ? def.baseUrl : "默认模型：\(currentGlobalDefaultModel)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button(defHasKey ? "编辑凭据" : "去配密钥") {
                                editorTarget = EditorTarget(existing: def)
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderedProminent)
                            .tint(defHasKey ? DS.Color.statusRunning : .orange)
                            .controlSize(.small)
                        }
                        Text("API Key 统一存于 iOS Keychain 并自动同步到所有会话、模型选择器与自检引擎，无需在多处重复填写。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            } else {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "lock.shield.fill")
                            .font(.subheadline)
                            .foregroundStyle(DS.Color.statusRunning)
                            .padding(.top, 1)
                        Text("所有厂商 API Key 均写入 iOS Keychain 并自动同步至会话路由，支持自动拉取 /models、连通性测速与按会话独立切模型。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let statusBanner {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: statusBanner.hasPrefix("未完成") ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(statusBanner.hasPrefix("未完成") ? Color.orange : DS.Color.statusRunning)
                        Text(SecretRedactor.redactCommonTokens(statusBanner))
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Spacer()
                        Button {
                            self.statusBanner = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section("全部厂商与模型（\(providers.count) · 点击模型可设为全局默认）") {
                ForEach(providers) { provider in
                    providerCard(provider)
                }
            }
        }
        .disabled(mutatingProvider || !probingIds.isEmpty)
        .navigationTitle("模型服务、厂商与凭据")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                DSActionButton("新增厂商", icon: "plus", variant: .glass) {
                    editorTarget = EditorTarget(existing: nil)
                }
            }
        }
        .sheet(item: $editorTarget) { target in
            ProviderEditorSheet(
                host: host,
                existing: target.existing,
                hasSavedKey: target.existing.map { keyConfiguredById[$0.id] == true } ?? false
            ) { savedMessage in
                statusBanner = savedMessage
                Task { await reloadProviders() }
            }
        }
        .alert("删除厂商 \(deleteTarget?.name ?? "")？", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) {
                guard let target = deleteTarget else { return }
                deleteTarget = nil
                performProviderMutation {
                    try await host.deleteLLMProvider(id: target.id)
                    _ = try keychain.deleteSecret(account: target.keychainAccount)
                    statusBanner = "已删除厂商 \(target.name)"
                    await reloadProviders()
                }
            }
        } message: {
            Text("将移除该厂商配置与对应 Keychain 密钥，已绑定的会话将回退到默认厂商。")
        }
        .task {
            await reloadProviders()
        }
    }

    @ViewBuilder
    private func providerCard(_ provider: LLMProviderRecord) -> some View {
        let hasKey = keyConfiguredById[provider.id] == true
        let isProbing = probingIds.contains(provider.id)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(provider.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(protocolDisplayName(provider.protocolKind))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                if provider.isDefault {
                    DSStatusBadge("默认", color: DS.Color.statusRunning, icon: "star.fill")
                }
                Spacer()
                HStack(spacing: 3) {
                    Image(systemName: hasKey ? "key.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text(hasKey ? "已配密钥" : "未配密钥")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(hasKey ? DS.Color.statusRunning : .orange)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background((hasKey ? DS.Color.statusRunning : Color.orange).opacity(0.12), in: Capsule())
            }

            Text(provider.baseUrl)
                .font(DS.Font.monoFootnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            // Interactive model chips: tap any model to make this provider + model the global default
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(provider.models, id: \.self) { m in
                        let isCurrentGlobal = provider.isDefault && currentGlobalDefaultModel == m
                        Button {
                            performProviderMutation {
                                try await host.upsertLLMProvider(
                                    id: provider.id,
                                    name: provider.name,
                                    protocolKind: provider.protocolKind,
                                    baseUrl: provider.baseUrl,
                                    models: provider.models,
                                    isDefault: true
                                )
                                host.applyModelToAllBots(m)
                                statusBanner = "已切换全局默认：\(provider.name) · \(m)"
                                DSHaptics.notify(.success)
                                await reloadProviders()
                            }
                        } label: {
                            HStack(spacing: 3) {
                                if isCurrentGlobal {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(DS.Color.statusRunning)
                                }
                                Text(m)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(isCurrentGlobal ? DS.Color.statusRunning : Color.primary)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(isCurrentGlobal ? DS.Color.statusRunning.opacity(0.14) : Color.secondary.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let probe = probeStatusById[provider.id] {
                Text(probe)
                    .font(.caption2)
                    .foregroundStyle(probe.hasPrefix("✓") ? DS.Color.statusRunning : .orange)
            }

            // Compact action bar
            HStack(spacing: 8) {
                Button {
                    editorTarget = EditorTarget(existing: provider)
                } label: {
                    Label("编辑与密钥", systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(DS.Color.accent.opacity(0.12), in: Capsule())
                        .foregroundStyle(DS.Color.accent)
                }
                .buttonStyle(.plain)

                Button {
                    Task { await testProvider(provider) }
                } label: {
                    HStack(spacing: 4) {
                        if isProbing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "bolt.horizontal.circle")
                        }
                        Text(isProbing ? "测速中" : "测速/拉取")
                    }
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .disabled(isProbing)

                if !provider.isDefault {
                    Button {
                        performProviderMutation {
                            try await host.upsertLLMProvider(
                                id: provider.id,
                                name: provider.name,
                                protocolKind: provider.protocolKind,
                                baseUrl: provider.baseUrl,
                                models: provider.models,
                                isDefault: true
                            )
                            statusBanner = "已将 \(provider.name) 设为默认厂商并同步全部会话"
                            DSHaptics.notify(.success)
                            await reloadProviders()
                        }
                    } label: {
                        Label("设为默认", systemImage: "star")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if provider.id != "deepseek" {
                    Button {
                        deleteTarget = provider
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red.opacity(0.85))
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除厂商 \(provider.name)")
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func performProviderMutation(_ work: @escaping @MainActor () async throws -> Void) {
        guard !mutatingProvider, probingIds.isEmpty else { return }
        mutatingProvider = true
        Task { @MainActor in
            defer { mutatingProvider = false }
            do { try await work() }
            catch {
                statusBanner = "未完成操作。请检查 DSH 引擎和钥匙串状态后重试。"
                DSHaptics.notify(.error)
                await reloadProviders()
            }
        }
    }

    private func reloadProviders() async {
        let list = await host.listLLMProviders()
        providers = list
        var map: [String: Bool] = [:]
        for p in list {
            map[p.id] = await host.hasProviderAPIKey(p)
        }
        keyConfiguredById = map
    }

    private func testProvider(_ provider: LLMProviderRecord) async {
        guard probingIds.isEmpty, !mutatingProvider else { return }
        probingIds.insert(provider.id)
        defer { probingIds.remove(provider.id) }
        let res = await host.fetchRemoteProviderModels(
            baseUrl: provider.baseUrl,
            keychainAccount: provider.keychainAccount,
            protocolKind: provider.protocolKind
        )
        if let err = res.error {
            probeStatusById[provider.id] = "✗ \(err)（\(res.latencyMs) ms）"
            DSHaptics.notify(.error)
        } else {
            let refreshed = await host.listLLMProviders()
            let current = refreshed.first(where: { $0.id == provider.id })
            guard current == provider else {
                probeStatusById[provider.id] = "厂商配置已变更，本次探测结果未写入，请重新测速。"
                await reloadProviders()
                return
            }
            // Merge only if the provider still matches the request snapshot.
            var merged = provider.models
            var addedCount = 0
            for m in res.models where !merged.contains(m) {
                merged.append(m)
                addedCount += 1
            }
            if addedCount > 0 {
                do {
                    try await host.upsertLLMProvider(
                        id: provider.id,
                        name: provider.name,
                        protocolKind: provider.protocolKind,
                        baseUrl: provider.baseUrl,
                        models: merged,
                        isDefault: provider.isDefault
                    )
                } catch {
                    probeStatusById[provider.id] = "✗ 模型已查询，但配置未能保存，请检查引擎状态后重试。"
                    DSHaptics.notify(.error)
                    return
                }
                await reloadProviders()
                probeStatusById[provider.id] = "✓ HTTP \(res.statusCode) · \(res.latencyMs) ms · 已自动同步新增 \(addedCount) 个模型（共 \(merged.count) 个）"
            } else {
                probeStatusById[provider.id] = "✓ HTTP \(res.statusCode) · \(res.latencyMs) ms · 远端共 \(res.models.count) 个模型（已是最新）"
            }
            DSHaptics.notify(.success)
        }
    }
}

/// Unified Add / Edit Provider Sheet with Quick Templates, inline API Key,
/// 1-tap `/models` discovery, and interactive model chips.
private struct ProviderEditorSheet: View {
    @ObservedObject var host: LocalAgentHost
    let existing: LLMProviderRecord?
    let hasSavedKey: Bool
    let onSaved: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String = ""
    @State private var providerId: String = ""
    @State private var protocolKind: String = "openai"
    @State private var baseUrl: String = ""
    @State private var apiKeyInput: String = ""
    @State private var isDefault: Bool = false
    @State private var models: [String] = []
    @State private var newModelInput: String = ""
    @State private var discoveredModels: [String] = []
    @State private var isFetchingModels = false
    @State private var isSaving = false
    @State private var fetchFeedback: String?
    @State private var validationError: String?

    var isEditing: Bool { existing != nil }

    private var endpointChanged: Bool {
        guard let existing else { return false }
        return (try? ModelProvider(existing.baseUrl).baseURL) != (try? ModelProvider(baseUrl).baseURL)
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isEditing {
                    Section("快速模板（一键填充）") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(kProviderTemplates) { tpl in
                                    Button {
                                        DSHaptics.impact(.light)
                                        displayName = tpl.name
                                        providerId = tpl.id == "ollama" ? "custom-\(Int(Date().timeIntervalSince1970) % 10000)" : tpl.id
                                        protocolKind = tpl.protocolKind
                                        baseUrl = tpl.baseUrl
                                        models = tpl.sampleModels
                                        validationError = nil
                                    } label: {
                                        Text(tpl.label)
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(DS.Color.accent.opacity(0.12), in: Capsule())
                                            .foregroundStyle(DS.Color.accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section("厂商基本信息") {
                    TextField("显示名称（如 DeepSeek 代理 / OpenAI）", text: $displayName)
                        .onChange(of: displayName) { next in
                            if !isEditing && providerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                providerId = slugifyProviderId(next)
                            }
                        }
                    Picker("协议类型", selection: $protocolKind) {
                        Text("OpenAI 兼容").tag("openai")
                        Text("Anthropic Claude").tag("anthropic")
                        Text("DeepSeek").tag("deepseek")
                    }
                    TextField("Base URL（如 https://api.openai.com/v1）", text: $baseUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField(
                        hasSavedKey ? "API Key（已保存，留空保持不变）" : "API Key（加密写入系统 Keychain）",
                        text: $apiKeyInput
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    Toggle("设为默认厂商", isOn: $isDefault)
                }

                Section {
                    HStack(spacing: 8) {
                        TextField("添加模型 ID（支持逗号批量）", text: $newModelInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { appendManualModels() }
                        Button("添加") {
                            appendManualModels()
                        }
                        .disabled(newModelInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Button {
                        Task { await fetchRemoteModels() }
                    } label: {
                        HStack(spacing: 6) {
                            if isFetchingModels {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            }
                            Text(isFetchingModels ? "正在拉取 /models…" : "自动拉取远端模型列表 (/models)")
                        }
                        .foregroundStyle(DS.Color.accent)
                    }
                    .disabled(isFetchingModels || baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let fetchFeedback {
                        Text(fetchFeedback)
                            .font(.caption2)
                            .foregroundStyle(fetchFeedback.hasPrefix("✓") ? DS.Color.statusRunning : .orange)
                    }

                    if !discoveredModels.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("点选远端发现的模型加入列表：")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(discoveredModels.prefix(40), id: \.self) { m in
                                        let selected = models.contains(m)
                                        Button {
                                            if selected {
                                                models.removeAll { $0 == m }
                                            } else {
                                                models.append(m)
                                            }
                                        } label: {
                                            HStack(spacing: 3) {
                                                Image(systemName: selected ? "checkmark" : "plus")
                                                    .font(.system(size: 9, weight: .bold))
                                                Text(m)
                                                    .font(.caption2.monospaced())
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(selected ? DS.Color.statusRunning.opacity(0.18) : Color.secondary.opacity(0.10), in: Capsule())
                                            .foregroundStyle(selected ? DS.Color.statusRunning : .primary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    if !models.isEmpty {
                        ForEach(models, id: \.self) { m in
                            HStack {
                                Text(m)
                                    .font(.subheadline.monospaced())
                                Spacer()
                                ForEach(modelCapabilityBadges(m), id: \.self) { b in
                                    Text(b)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.10), in: Capsule())
                                }
                                Button {
                                    models.removeAll { $0 == m }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.red.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        Text("至少添加 1 个模型，或点击上方「自动拉取远端模型列表」")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("模型列表（\(models.count)）")
                }

                if let validationError {
                    Section {
                        Text(validationError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .disabled(isSaving)
            .navigationTitle(isEditing ? "编辑厂商" : "新增模型厂商")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") { saveProvider() }
                        .disabled(isSaving || isFetchingModels)
                }
            }
            .interactiveDismissDisabled(isSaving)
            .onAppear {
                if let p = existing {
                    displayName = p.name
                    providerId = p.id
                    protocolKind = p.protocolKind
                    baseUrl = p.baseUrl
                    isDefault = p.isDefault
                    models = p.models
                }
            }
        }
    }

    private func slugifyProviderId(_ raw: String) -> String {
        let lower = raw.lowercased()
        let cleaned = lower.unicodeScalars.map { s -> Character in
            let v = s.value
            if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) || s == "-" || s == "_" {
                return Character(s)
            }
            return "-"
        }
        let collapsed = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        if !collapsed.isEmpty, let first = collapsed.first, first.isLetter || first.isNumber {
            return String(collapsed.prefix(32))
        }
        return "custom-\(Int(Date().timeIntervalSince1970) % 100000)"
    }

    private func appendManualModels() {
        let items = newModelInput
            .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for item in items where !models.contains(item) {
            models.append(item)
        }
        newModelInput = ""
    }

    private func fetchRemoteModels() async {
        guard !isFetchingModels, !isSaving else { return }
        let requestedBase = baseUrl
        let requestedProtocol = protocolKind
        let requestedKey = apiKeyInput
        isFetchingModels = true
        fetchFeedback = nil
        defer { isFetchingModels = false }
        let res = await host.fetchRemoteProviderModels(
            baseUrl: baseUrl,
            apiKey: apiKeyInput.isEmpty ? nil : apiKeyInput,
            // Editing an endpoint must not send the old endpoint's saved key
            // to the newly typed host during model discovery.
            keychainAccount: endpointChanged ? nil : existing?.keychainAccount,
            protocolKind: protocolKind
        )
        guard requestedBase == baseUrl, requestedProtocol == protocolKind, requestedKey == apiKeyInput else {
            fetchFeedback = "服务地址或凭据已变更，请重新拉取模型。"
            return
        }
        if let err = res.error {
            fetchFeedback = "✗ 拉取失败：\(err)（\(res.latencyMs) ms）"
            DSHaptics.notify(.error)
        } else if res.models.isEmpty {
            fetchFeedback = "✓ 端点连通（\(res.latencyMs) ms），但未返回模型数组，请手动添加。"
        } else {
            discoveredModels = res.models
            if models.isEmpty {
                models = Array(res.models.prefix(8))
            }
            fetchFeedback = "✓ 拉取成功（\(res.latencyMs) ms），发现 \(res.models.count) 个模型"
            DSHaptics.notify(.success)
        }
    }

    private func saveProvider() {
        guard !isSaving, !isFetchingModels else { return }
        appendManualModels()
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedName.isEmpty else {
            validationError = "请输入厂商显示名称"
            return
        }
        guard !trimmedURL.isEmpty, (try? ModelProvider(trimmedURL)) != nil else {
            validationError = "请输入有效的 HTTP 或 HTTPS 服务地址，不含用户名或密码"
            return
        }
        guard !models.isEmpty else {
            validationError = "请至少添加一个模型（或点击自动拉取 /models）"
            return
        }
        let finalId = existing?.id ?? {
            let candidate = providerId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return candidate.isEmpty ? slugifyProviderId(trimmedName) : slugifyProviderId(candidate)
        }()
        let finalKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpointChanged || !hasSavedKey || !finalKey.isEmpty else {
            validationError = "服务地址已变更，请重新填写 API Key，确认新地址可以接收此凭据。"
            return
        }

        let savedProtocol = protocolKind
        let savedModels = models
        let savedDefault = isDefault
        isSaving = true
        validationError = nil
        Task { @MainActor in
            defer { isSaving = false }
            var configurationSaved = false
            do {
                let record = LLMProviderRecord(
                    id: finalId, name: trimmedName, protocolKind: savedProtocol,
                    baseUrl: trimmedURL,
                    keychainAccount: existing?.keychainAccount ?? "provider.api_key.\(finalId)",
                    models: savedModels, isDefault: savedDefault
                )
                try await host.upsertLLMProvider(
                    id: finalId, name: trimmedName, protocolKind: savedProtocol,
                    baseUrl: trimmedURL, models: savedModels, isDefault: savedDefault
                )
                configurationSaved = true
                // Do not replace a working credential before the runtime has
                // acknowledged the provider edit. Keep the draft on key failure.
                if !finalKey.isEmpty {
                    try host.saveProviderAPIKey(provider: record, apiKey: finalKey)
                }
                apiKeyInput = ""
                DSHaptics.notify(.success)
                onSaved("已保存厂商 \(trimmedName)（\(savedModels.count) 个模型\(finalKey.isEmpty ? "" : " · 密钥已同步")）")
                dismiss()
            } catch {
                validationError = configurationSaved
                    ? "厂商配置已保存，但密钥未完整同步。请检查钥匙串后重试，编辑内容已保留。"
                    : "未完成保存。请检查 DSH 引擎后重试，编辑内容已保留。"
                DSHaptics.notify(.error)
            }
        }
    }
}

/// Feature 3 (Redesigned): Unified Per-Session Model Picker grouped by provider.
/// Includes search, pinned favorite models, ready-first sorting, inline key/provider setup,
/// capability tags, and 1-tap jump to Manage Providers.
public struct ModelPickerSheet: View {
    @ObservedObject var host: LocalAgentHost
    let sessionId: String
    let initialModel: String
    let onSelected: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var loadingProviders = true
    @State private var providers: [LLMProviderRecord] = []
    @State private var keyConfiguredById: [String: Bool] = [:]
    @State private var modelBindFailed = false
    @State private var bindingModel = false
    @State private var currentModel = ""
    @State private var currentProviderId = ""
    @State private var searchQuery = ""
    @State private var showManageProviders = false
    @State private var quickEditProvider: QuickEditTarget?

    private struct QuickEditTarget: Identifiable {
        let id = UUID()
        let existing: LLMProviderRecord?
    }

    public init(
        host: LocalAgentHost,
        sessionId: String,
        initialModel: String = "",
        onSelected: @escaping (String, String) -> Void
    ) {
        self.host = host
        self.sessionId = sessionId
        self.initialModel = initialModel
        self.onSelected = onSelected
    }

    private var sortedProviders: [LLMProviderRecord] {
        providers.sorted { lhs, rhs in
            let lKey = keyConfiguredById[lhs.id] == true
            let rKey = keyConfiguredById[rhs.id] == true
            if lKey != rKey { return lKey }
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private struct FavoriteEntry: Identifiable {
        let id: String
        let provider: LLMProviderRecord
        let model: String
    }

    private var favoriteEntries: [FavoriteEntry] {
        guard searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let favs = host.favoriteModels
        guard !favs.isEmpty else { return [] }
        var out: [FavoriteEntry] = []
        var seen = Set<String>()
        for fav in favs {
            for p in sortedProviders where p.models.contains(fav) {
                let key = "\(p.id)::\(fav)"
                if seen.insert(key).inserted {
                    out.append(FavoriteEntry(id: key, provider: p, model: fav))
                }
                break
            }
        }
        return out
    }

    private var filteredProviders: [(provider: LLMProviderRecord, models: [String])] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sortedProviders.compactMap { provider in
            if q.isEmpty {
                return (provider, provider.models)
            }
            if provider.name.lowercased().contains(q) || provider.baseUrl.lowercased().contains(q) {
                return (provider, provider.models)
            }
            let matched = provider.models.filter { $0.lowercased().contains(q) }
            return matched.isEmpty ? nil : (provider, matched)
        }
    }

    private func selectModel(_ model: String, on provider: LLMProviderRecord) {
        guard !bindingModel else { return }
        modelBindFailed = false
        bindingModel = true
        DSHaptics.impact(.light)
        Task {
            defer { bindingModel = false }
            guard await host.bindSessionModel(
                sessionId: sessionId, providerId: provider.id, model: model, models: provider.models
            ) else {
                modelBindFailed = true
                return
            }
            onSelected(provider.id, model)
            dismiss()
        }
    }

    @ViewBuilder
    private func modelOptionRow(model: String, provider: LLMProviderRecord, showProviderBadge: Bool = false) -> some View {
        let isSelected = currentProviderId == provider.id && currentModel == model
        let isFav = host.isFavoriteModel(model)
        HStack(spacing: 8) {
            Button {
                selectModel(model, on: provider)
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(model)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if showProviderBadge && providers.count > 1 {
                                Text(provider.name)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.10), in: Capsule())
                            }
                        }
                        let badges = modelCapabilityBadges(model)
                        if !badges.isEmpty {
                            HStack(spacing: 4) {
                                ForEach(badges, id: \.self) { badge in
                                    Text(badge)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.10), in: Capsule())
                                }
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(DS.Color.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                host.toggleFavoriteModel(model)
                DSHaptics.impact(.light)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(isFav ? Color.orange : Color.secondary.opacity(0.55))
                    .padding(5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFav ? "取消常用模型" : "设为常用模型")
        }
        .contextMenu {
            Button {
                host.toggleFavoriteModel(model)
            } label: {
                Label(isFav ? "取消常用收藏" : "加入顶部常用模型", systemImage: isFav ? "star.slash" : "star")
            }
        }
    }

    private func compactProviderHost(_ rawURL: String) -> String {
        if let url = URL(string: rawURL), let host = url.host, !host.isEmpty {
            if let port = url.port {
                return "\(host):\(port)"
            }
            return host
        }
        return rawURL
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "cpu")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(DS.Color.accent)
                            .frame(width: 28, height: 28)
                            .background(DS.Color.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(currentModel.isEmpty ? (initialModel.isEmpty ? "未选择模型" : initialModel) : currentModel)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("切换后于下次发送生效，进行中回合保持原模型")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        if bindingModel {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if modelBindFailed {
                    Text("未确认模型切换，请检查服务商配置后重试。")
                        .font(.caption)
                        .foregroundStyle(DS.Color.statusDanger)
                }
                if !favoriteEntries.isEmpty {
                    Section("常用模型（一键切换）") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(favoriteEntries) { entry in
                                    let isSelected = currentProviderId == entry.provider.id && currentModel == entry.model
                                    Button {
                                        selectModel(entry.model, on: entry.provider)
                                    } label: {
                                        HStack(spacing: 5) {
                                            if isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(DS.Color.onAccent)
                                            } else {
                                                Image(systemName: "star.fill")
                                                    .font(.system(size: 9))
                                                    .foregroundStyle(.orange)
                                            }
                                            Text(entry.model)
                                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(isSelected ? DS.Color.onAccent : .primary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .background(
                                            isSelected ? DS.Color.accent : DS.Color.surfaceElevated,
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(isSelected ? Color.clear : DS.Color.hairline, lineWidth: DS.Border.hairline)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                    }
                }

                if loadingProviders && providers.isEmpty {
                    Section { ProgressView("正在读取模型厂商…") }
                } else if filteredProviders.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(searchQuery.isEmpty ? "暂无已配置模型厂商" : "未找到匹配「\(searchQuery)」的模型")
                                .font(.subheadline.weight(.medium))
                            Button("新增厂商并配置密钥") {
                                quickEditProvider = QuickEditTarget(existing: nil)
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.vertical, 6)
                    }
                } else {
                    ForEach(filteredProviders, id: \.provider.id) { group in
                        let provider = group.provider
                        let hasKey = keyConfiguredById[provider.id] == true
                        Section {
                            ForEach(group.models, id: \.self) { model in
                                modelOptionRow(model: model, provider: provider)
                            }
                        } header: {
                            HStack(spacing: 6) {
                                Text(provider.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if provider.isDefault {
                                    Text("默认")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(DS.Color.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(DS.Color.accent.opacity(0.10), in: Capsule())
                                }
                                Text("· \(protocolDisplayName(provider.protocolKind))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if hasKey {
                                    Label("已配置", systemImage: "checkmark.shield.fill")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(DS.Color.statusSuccess)
                                } else {
                                    Button("去配密钥") {
                                        quickEditProvider = QuickEditTarget(existing: provider)
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                                }
                            }
                            .textCase(nil)
                        } footer: {
                            Text(compactProviderHost(provider.baseUrl))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .disabled(bindingModel)
            .searchable(text: $searchQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索模型或厂商")
            .navigationTitle("选择会话模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(bindingModel)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        quickEditProvider = QuickEditTarget(existing: nil)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新增模型厂商")

                    Button("管理") {
                        showManageProviders = true
                    }
                    .font(.subheadline.weight(.medium))
                }
            }
            .sheet(item: $quickEditProvider, onDismiss: {
                Task { await reloadState() }
            }) { target in
                ProviderEditorSheet(
                    host: host,
                    existing: target.existing,
                    hasSavedKey: target.existing.map { keyConfiguredById[$0.id] == true } ?? false
                ) { _ in
                    Task { await reloadState() }
                }
            }
            .sheet(isPresented: $showManageProviders, onDismiss: {
                Task { await reloadState() }
            }) {
                NavigationStack {
                    ProviderSettingsView(host: host)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("完成") { showManageProviders = false }
                            }
                        }
                }
            }
            .task {
                await reloadState()
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(bindingModel)
    }

    private func reloadState() async {
        loadingProviders = true
        defer { loadingProviders = false }
        let list = await host.listLLMProviders()
        guard !Task.isCancelled else { return }
        providers = list
        var map: [String: Bool] = [:]
        for p in list {
            map[p.id] = await host.hasProviderAPIKey(p)
        }
        keyConfiguredById = map
        if let cached = host.sessionBoundRoutes[sessionId] {
            currentProviderId = cached.providerId
            currentModel = cached.model
        } else if let route = await host.resolveSessionModelRoute(sessionId: sessionId, requireExplicit: true) {
            currentProviderId = route.providerId
            currentModel = route.model
        } else {
            currentModel = initialModel
            currentProviderId = ""
        }
    }
}
