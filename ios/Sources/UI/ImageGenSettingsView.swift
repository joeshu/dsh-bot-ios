import SafariServices
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public struct ImageGenSettingsView: View {
    @ObservedObject private var store = ImageGenStore.shared
    @ObservedObject private var host = LocalAgentHost.shared
    @State private var busy = false
    @State private var message = ""
    @State private var task: Task<Void, Never>?
    @State private var studioProbe: (count: Int, stamp: ImageGenProbeStamp)?

    public init() {}

    public var body: some View {
        Form {
            Section {
                Picker("默认服务", selection: Binding(get: { store.defaultProvider }, set: { provider in
                    perform { try await store.update { $0["provider"] = provider.rawValue } }
                })) {
                    ForEach(ImageGenProvider.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!store.loaded || busy || store.waitingForRestart)

                switch store.application {
                case .active:
                    Label("运行配置与保存的设置一致", systemImage: "checkmark.circle")
                case .pending:
                    Text("设置已保存，尚未确认生效。")
                    Button("重启 DSH 引擎以应用设置") { perform { try await store.restart() } }
                        .disabled(busy)
                case .notApplied:
                    Text("运行配置未与本次保存匹配，设置可能已回滚。")
                    Button("核对并保留当前运行配置") { perform { try await store.acceptCurrentApplication() } }
                        .disabled(busy)
                case .unchecked:
                    Text("尚未确认运行配置。")
                }

                if let migration = store.migrationMessage { Text(migration).font(.footnote) }
                if store.canRetryMigration {
                    Button("迁移尚未应用的旧版设置") { perform { try await store.migrateLegacy() } }
                        .disabled(busy)
                }
                Button("重新读取设置与运行状态") { perform { try await store.load(); return "已重新读取设置与运行状态。" } }
                    .disabled(busy)
                if busy { ProgressView() }
                if !message.isEmpty { Text(message).font(.footnote) }
            } header: {
                Text("默认服务")
            } footer: {
                Text("保存设置不会发起生图，也不代表服务可用。保存的插件配置需重启引擎后才生效。")
            }

            providerSection("API 服务", providers: ImageGenProvider.allCases.filter { $0.api != nil })
            providerSection("本地或局域网服务", providers: [.comfyui])
            providerSection("订阅登录", providers: ImageGenProvider.allCases.filter { $0.authorization != nil })

            Section {
                Button("检查工作台配置") {
                    studioProbe = nil
                    perform {
                        let result = try await store.studio()
                        try Task.checkCancellation()
                        guard store.isCurrentProbe(result.stamp) else { throw ImageGenSettingsError.staleProbe }
                        studioProbe = result
                        return ""
                    }
                }.disabled(busy || !store.canProbe)
                if let result = studioProbe, store.isCurrentProbe(result.stamp) {
                    Text("工作台报告 \(result.count) 项已配置。此结果不代表连接或生图已验证。")
                }
            } footer: {
                Text("检查工作台可能向多家已配置的服务查询模型，不会发起生图。仅在选择上面的按钮时检查。")
            }
        }
        .navigationTitle("智能体生图")
        .task(id: host.runtimeGeneration) {
            do { try await store.load(prepareLegacyMigration: true) }
            catch is CancellationError {}
            catch { message = displayedImageGenError(error) }
        }
        .onDisappear { task?.cancel(); task = nil; busy = false }
    }

    private func providerSection(_ title: String, providers: [ImageGenProvider]) -> some View {
        Section(title) {
            ForEach(providers) { provider in
                NavigationLink(provider.title) { ImageGenProviderSettings(provider: provider) }
            }
        }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> String) {
        guard !busy else { return }
        busy = true
        message = ""
        task = Task {
            defer { if !Task.isCancelled { busy = false } }
            do {
                let result = try await work()
                if !Task.isCancelled { message = result }
            } catch is CancellationError {}
            catch { if !Task.isCancelled { message = displayedImageGenError(error) } }
        }
    }
}

@MainActor
private struct ImageGenProviderSettings: View {
    let provider: ImageGenProvider
    @ObservedObject private var store = ImageGenStore.shared
    @ObservedObject private var host = LocalAgentHost.shared
    @State private var endpoint = ""
    @State private var model = ""
    @State private var nativeGoogle = false
    @State private var timeoutSeconds = ""
    @State private var key = ""
    @State private var keyState: ImageGenStore.KeyState?
    @State private var busy = false
    @State private var message = ""
    @State private var modelProbe: (ids: [String], stamp: ImageGenProbeStamp)?
    @State private var verified: ImageGenProbeStamp?
    @State private var initialDraftLoaded = false
    @State private var task: Task<Void, Never>?
    @State private var safari: ImageGenSafariPage?
    @State private var confirmKeyRemoval = false
    @State private var workflowChange: ImageGenConfigContract.WorkflowChange?
    @State private var confirmWorkflowChange = false

    var body: some View {
        Form {
            if provider.api != nil || provider == .comfyui { settings }
            if provider.api != nil { keys }
            if provider == .comfyui { workflows }
            if provider.authorization != nil { subscription }

            Section {
                Button("测试连接") {
                    perform {
                        let stamp = try await store.test(provider)
                        try Task.checkCancellation()
                        guard store.isCurrentProbe(stamp) else { throw ImageGenSettingsError.staleProbe }
                        verified = stamp
                        return ""
                    }
                }.disabled(probesDisabled)
                if provider.api != nil {
                    Button("查询可用模型") {
                        modelProbe = nil
                        perform {
                            let result = try await store.models(provider)
                            try Task.checkCancellation()
                            guard store.isCurrentProbe(result.stamp) else { throw ImageGenSettingsError.staleProbe }
                            modelProbe = result
                            return ""
                        }
                    }.disabled(probesDisabled)
                    if let result = modelProbe, store.isCurrentProbe(result.stamp), endpoint == persistedEndpoint {
                        if result.ids.isEmpty {
                            Text("未返回可选模型。可以手动填写模型名称。")
                        } else {
                            Picker("选用查询结果", selection: $model) {
                                if !result.ids.contains(model) { Text("自行填写").tag(model) }
                                ForEach(result.ids, id: \.self) { Text($0).tag($0) }
                            }.disabled(busy)
                        }
                    }
                }
                if let verified, store.isCurrentProbe(verified), !hasUnsavedEdits {
                    Label("连接测试通过，未测试生图", systemImage: "checkmark.circle")
                }
                if busy { ProgressView() }
                if !message.isEmpty { Text(message).font(.footnote) }
            } header: {
                Text("验证")
            } footer: {
                if store.waitingForRestart {
                    Text("有配置尚未生效，请回上一级重启 DSH 引擎，再验证。")
                } else if !store.canProbe {
                    Text("还不能确认插件正在使用保存的配置。请回到上一级核对，再验证。")
                } else if hasUnsavedEdits {
                    Text("请先保存编辑内容，再验证。")
                } else {
                    Text("测试连接或查询模型只会在你点击后发生。")
                }
            }
        }
        .navigationTitle(provider.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: host.runtimeGeneration) {
            verified = nil
            modelProbe = nil
            let keepDraft = initialDraftLoaded && hasUnsavedEdits
            let draftAtStart = [endpoint, model, String(nativeGoogle), timeoutSeconds]
            do {
                try await store.load()
                try Task.checkCancellation()
                if (!keepDraft || !initialDraftLoaded),
                   draftAtStart == [endpoint, model, String(nativeGoogle), timeoutSeconds] { populateDraft() }
                initialDraftLoaded = true
                if provider.api != nil {
                    let state = await store.keyState(for: provider)
                    try Task.checkCancellation()
                    keyState = state
                }
            } catch is CancellationError {}
            catch { message = displayedImageGenError(error) }
        }
        .onChange(of: hasUnsavedEdits) { if $0 { verified = nil } }
        .onChange(of: endpoint) { _ in modelProbe = nil }
        .onDisappear { task?.cancel(); task = nil; busy = false; verified = nil; modelProbe = nil; key = "" }
        .sheet(item: $safari, onDismiss: finishSignIn) { page in
            ImageGenSafari(url: page.url).ignoresSafeArea()
        }
        .confirmationDialog("移除本机保存的 API 密钥？", isPresented: $confirmKeyRemoval, titleVisibility: .visible) {
            Button("移除密钥", role: .destructive) {
                perform {
                    let result = try await store.writeKey(nil, for: provider)
                    if !Task.isCancelled { keyState = await store.keyState(for: provider) }
                    return result
                }
            }
        }
    }

    private var persistedEndpoint: String {
        guard let api = provider.api else { return store.string("comfyuiBaseURL") }
        // Legacy misspellings were persisted by the old RPC. Don't imply the
        // current plugin uses them; the next explicit save writes the canonical key.
        return store.string(api.endpointField)
    }

    private var legacyEndpoint: String {
        guard let previous = provider.api?.previousEndpointField, persistedEndpoint.isEmpty else { return "" }
        return store.string(previous)
    }

    private var persistedModel: String { provider.api.map { store.string($0.modelField) } ?? "" }
    private var persistedTimeout: String { (store.saved["comfyuiTimeoutMs"] as? Int).map { String($0 / 1_000) } ?? "" }

    private var hasUnsavedEdits: Bool {
        (provider.api != nil || provider == .comfyui) && (
            endpoint != persistedEndpoint || model != persistedModel ||
            (provider == .google && nativeGoogle != store.googleNative) ||
            (provider == .comfyui && timeoutSeconds != persistedTimeout)
        )
    }

    private var probesDisabled: Bool {
        busy || !store.canProbe || hasUnsavedEdits
    }

    private var settings: some View {
        Section {
            TextField(provider.api?.exampleEndpoint ?? "http://127.0.0.1:8188", text: $endpoint)
                .accessibilityLabel("服务地址").textContentType(.URL).keyboardType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if let api = provider.api {
                TextField(api.exampleModel, text: $model)
                    .accessibilityLabel("模型名称")
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            if provider == .google {
                Toggle("使用 Google generateContent 接口", isOn: $nativeGoogle)
            }
            if provider == .comfyui {
                TextField("默认 300 秒", text: $timeoutSeconds)
                    .accessibilityLabel("工作流超时（秒）")
                    .keyboardType(.numberPad)
            }
            Button("保存服务配置") {
                perform {
                    let result = try await store.saveProvider(provider, model: model, endpoint: endpoint, useNativeGoogle: nativeGoogle,
                        comfyTimeout: provider == .comfyui && timeoutSeconds != persistedTimeout ? timeoutSeconds : nil)
                    if !Task.isCancelled { populateDraft() }
                    return result
                }
            }.disabled(!hasUnsavedEdits)
        } header: {
            Text("服务地址与模型")
        } footer: {
            if !legacyEndpoint.isEmpty {
                Text("检测到旧版保存的地址。请核对后保存，才能让当前插件使用该地址。")
            } else if provider == .relay {
                Text("这里配置默认兼容线路；高级线路配置保留在插件设置中。只给你信任的服务填写密钥。")
            } else {
                Text("留空使用插件默认值。探测与生图由插件处理。")
            }
        }
        .disabled(busy || !store.loaded || store.waitingForRestart)
    }

    private var keys: some View {
        Section {
            switch keyState {
            case .some(.saved): Text("已保存到本机钥匙串")
            case .some(.absent): Text("未保存本机密钥")
            case .some(.unreadable): Text("暂时无法读取钥匙串")
            case .none: Text("正在读取钥匙串状态")
            }
            SecureField("填写新的 API 密钥", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("保存密钥") {
                let value = key
                key = ""
                perform {
                    let result = try await store.writeKey(value, for: provider)
                    if !Task.isCancelled { keyState = await store.keyState(for: provider) }
                    return result
                }
            }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if keyState != .some(.absent) {
                Button("移除本机密钥", role: .destructive) { confirmKeyRemoval = true }
            }
        } header: {
            Text("API 密钥")
        } footer: {
            Text("保存不等于验证；密钥不写入插件配置，也不会显示原值。")
        }
        .disabled(busy)
    }

    private var workflows: some View {
        Section {
            if store.workflows.isEmpty {
                Text("尚未导入工作流").foregroundStyle(.secondary)
            } else {
                Picker("默认工作流", selection: Binding(get: { store.activeWorkflow }, set: { name in
                    perform { try await store.setWorkflow(.select(name)) }
                })) {
                    ForEach(store.workflows) { Text($0.name).tag($0.name) }
                }
                Menu("移除工作流") {
                    ForEach(store.workflows) { workflow in
                        Button(workflow.name, role: .destructive) {
                            workflowChange = .remove(workflow)
                            confirmWorkflowChange = true
                        }
                    }
                }
            }
            Button("导入 API 格式工作流…") {
                NativeDocumentPicker.present(contentTypes: [.json], allowsMultipleSelection: false) { urls in
                    guard let url = urls.first else { return }
                    perform {
                        let workflow = try await ImageGenWorkflow.imported(from: url)
                        try Task.checkCancellation()
                        if let existing = store.workflows.first(where: { $0.name == workflow.name }) {
                            workflowChange = .importWorkflow(workflow, replacing: existing)
                            confirmWorkflowChange = true
                            return ""
                        }
                        return try await store.setWorkflow(.importWorkflow(workflow, replacing: nil))
                    }
                }
            }
        } header: {
            Text("ComfyUI 工作流")
        } footer: {
            Text("仅导入你信任的 API 格式 JSON。导入不会执行工作流。同名替换或移除需确认，插件设置总容量上限为 32 KB。")
        }
        .disabled(busy || !store.loaded || store.waitingForRestart)
        .confirmationDialog("确认工作流变更", isPresented: $confirmWorkflowChange, titleVisibility: .visible,
                            presenting: workflowChange) { change in
            switch change {
            case .importWorkflow(let next, _):
                Button("替换「\(next.name)」", role: .destructive) { perform { try await store.setWorkflow(change) } }
            case .remove(let target):
                Button("移除「\(target.name)」", role: .destructive) { perform { try await store.setWorkflow(change) } }
            case .select: EmptyView()
            }
        } message: { change in
            switch change {
            case .importWorkflow: Text("只替换同名工作流的内容，不会改变当前默认项。")
            case .remove: Text("如果移除的是当前默认项，插件会使用下一项可用工作流。")
            case .select: EmptyView()
            }
        }
    }

    private var subscription: some View {
        Section {
            switch store.subscriptionStates[provider] {
            case .some(.loggedIn): Text("插件报告已登录")
            case .some(.loggedOut): Text("插件报告未登录")
            case .none: Text("未检查登录状态")
            }
            Button("打开授权页面") {
                perform {
                    let url = try await store.signIn(provider)
                    try Task.checkCancellation()
                    safari = ImageGenSafariPage(url: url)
                    return "请在授权页面完成登录。"
                }
            }
            Button("刷新登录状态") {
                perform { try await store.refreshSubscriptions(); return "登录状态已刷新。" }
            }
            if store.subscriptionStates[provider] == .loggedIn {
                Button("退出此订阅登录", role: .destructive) {
                    perform { try await store.signOut(provider); return "已退出此订阅登录。" }
                }
            }
        } header: {
            Text("订阅账户")
        } footer: {
            Text("授权由服务商页面与生图插件处理。授权完成后回到这里核对状态。")
        }
        .disabled(busy)
    }

    private func populateDraft() {
        endpoint = persistedEndpoint.isEmpty ? legacyEndpoint : persistedEndpoint
        model = persistedModel
        nativeGoogle = store.googleNative
        timeoutSeconds = persistedTimeout
    }

    private func finishSignIn() {
        perform {
            try await store.refreshSubscriptions()
            return store.subscriptionStates[provider] == .loggedIn ? "授权已完成。" : "插件尚未确认登录；完成授权后可刷新状态。"
        }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> String) {
        guard !busy else { return }
        busy = true
        verified = nil
        message = ""
        task = Task {
            defer { if !Task.isCancelled { busy = false } }
            do {
                let result = try await work()
                if !Task.isCancelled { message = result }
            } catch is CancellationError {}
            catch { if !Task.isCancelled { message = displayedImageGenError(error) } }
        }
    }
}

private struct ImageGenSafariPage: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ImageGenSafari: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private func displayedImageGenError(_ error: Error) -> String {
    if let known = error as? ImageGenSettingsError { return known.localizedDescription }
    if error is KeychainBridgeError { return "无法更新本机钥匙串，请解锁设备后重试。" }
    return "操作未完成。请检查 DSH 引擎、插件和网络状态后重试。"
}
