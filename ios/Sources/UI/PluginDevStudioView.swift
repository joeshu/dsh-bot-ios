import SwiftUI

/// Batch 3 — Feature 3: Plugin Developer Studio
/// Scaffolds pure-JS DSH/Cordis 4.2 plugins from template, runs in-app smoke tests,
/// and validates/packages SHA-512 release manifests (marketplace submission hook reserved).
public struct PluginDevStudioView: View {
    @ObservedObject var host: LocalAgentHost
    @State private var pluginName = "my-ios-tool"
    @State private var pluginDesc = "自定义纯 JS DSH 工具插件"
    @State private var pluginVersion = "0.1.0"
    @State private var toolsCSV = "hello_tool, format_note"
    @State private var localDirPath = ""
    @State private var generatedPreview = ""
    @State private var smokeReport = ""
    @State private var packageReport = ""
    @State private var isWorking = false
    @State private var operationError: String?

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        List {
            Section("1. 从模板生成纯 JS 插件骨架") {
                TextField("插件包名（如 my-ios-tool）", text: $pluginName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("功能描述", text: $pluginDesc)
                TextField("版本号（SemVer）", text: $pluginVersion)
                    .textInputAutocapitalization(.never)
                TextField("工具名称列表（逗号分隔）", text: $toolsCSV)
                    .textInputAutocapitalization(.never)

                DSActionButton("生成插件模板", icon: "hammer.fill", variant: .prominent, isLoading: isWorking) {
                    perform {
                        let tools = toolsCSV.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                        let outDir = FileManager.default.temporaryDirectory
                            .appendingPathComponent("dsbot-plugin-dev-\(UUID().uuidString)", isDirectory: true).path
                        let res = try await host.scaffoldLocalPlugin(
                            name: pluginName,
                            description: pluginDesc,
                            version: pluginVersion,
                            tools: tools,
                            outputDir: outDir
                        )
                        localDirPath = outDir
                        generatedPreview = res
                        smokeReport = ""
                        packageReport = ""
                    }
                }
                if !generatedPreview.isEmpty {
                    Text(generatedPreview)
                        .font(DS.Font.monoFootnote)
                        .foregroundStyle(DS.Color.statusRunning)
                }
            }

            Section("2. App 内加载与冒烟测试") {
                TextField("本地插件目录路径", text: $localDirPath)
                    .font(DS.Font.monoFootnote)
                    .textInputAutocapitalization(.never)
                DSActionButton("运行插件冒烟测试", icon: "play.circle.fill", variant: .glass) {
                    perform {
                        smokeReport = try await host.smokeTestLocalPlugin(pluginDir: localDirPath)
                    }
                }
                .disabled(localDirPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !localDirPath.isEmpty {
                    DSActionButton("加载到本机插件管理器", icon: "puzzlepiece.extension.fill", variant: .chip) {
                        perform(notifySuccess: false) {
                            guard host.rpc() != nil else { throw IPCFrameError.channelClosed }
                            await host.installLocalPlugin(from: URL(fileURLWithPath: localDirPath))
                            smokeReport = host.pluginStatus ?? "安装流程已结束，请在插件管理器核对状态。"
                        }
                    }
                }
                if !smokeReport.isEmpty {
                    Text(smokeReport)
                        .font(DS.Font.monoFootnote)
                        .foregroundStyle(.primary)
                }
            }

            Section("3. 本地打包与市场发布校验（上架接口预留）") {
                DSActionButton("校验清单并生成 SHA-512 发布包", icon: "shippingbox.fill", variant: .glass) {
                    perform {
                        packageReport = try await host.packageLocalPluginRelease(pluginDir: localDirPath)
                    }
                }
                .disabled(localDirPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !packageReport.isEmpty {
                    Text(packageReport)
                        .font(DS.Font.monoFootnote)
                        .foregroundStyle(DS.Color.accent)
                }
                Text("说明：已完成本地纯 JS 校验、SemVer 检查与 SHA-512 摘要生成；远端市场上架接口（marketplaceEndpoint）预留待后续接通。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let operationError {
                Section("操作失败") {
                    Text(operationError).font(.caption).foregroundStyle(DS.Color.statusDanger)
                }
            }
        }
        .disabled(isWorking)
        .navigationTitle("插件开发工作室")
    }

    @MainActor
    private func perform(notifySuccess: Bool = true, _ operation: @escaping () async throws -> Void) {
        // Claim ownership synchronously, before creating a Task, so two taps in
        // the same run-loop cannot start concurrent writes into the same plugin.
        guard !isWorking else { return }
        isWorking = true
        operationError = nil
        Task {
            defer { isWorking = false }
            do {
                try await operation()
                if notifySuccess { DSHaptics.notify(.success) }
            } catch {
                operationError = SecretRedactor.redactCommonTokens(error.localizedDescription)
                DSHaptics.notify(.error)
            }
        }
    }
}
