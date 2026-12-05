import SwiftUI

public struct PrivacyInventoryItem: Identifiable, Equatable, Sendable {
    public let location: String
    public let contents: String
    public let encryptedAtRest: String
    public var id: String { location }
}

public struct PrivacyOutboundPreview: Identifiable, Equatable, Sendable {
    public let id: String
    public let sessionId: String
    public let providerId: String
    public let model: String
    public let redactedSummary: String
    public let tokenEstimate: Int
}

public struct PrivacyAuditItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let category: String
    public let action: String
    public let detail: String
}

/// Batch 3 — Feature 1: Security & Privacy Center
/// Shows data storage map, redacted outbound LLM previews, tool/file/network permission switches
/// with audit trail, full JSON export, and double-confirmed wipe (integrated with KeychainBridge).
public struct PrivacyCenterView: View {
    @ObservedObject var host: LocalAgentHost
    @State private var inventory: [PrivacyInventoryItem] = []
    @State private var previews: [PrivacyOutboundPreview] = []
    @State private var audits: [PrivacyAuditItem] = []
    @State private var isLoading = true
    @State private var toolsEnabled = true
    @State private var workspaceFileWrite = true
    @State private var networkOutbound = true
    @State private var icloudBackupSync = false
    @State private var exportedJSON: String?
    @State private var showWipeConfirm = false
    @State private var wipeScope = "all"
    @State private var statusBanner: String?
    @State private var operationError: String?
    @State private var operationInFlight = false
    @State private var permissionsLoaded = false

    private let keychain = KeychainBridge()

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        List {
            Section {
                if isLoading && inventory.isEmpty {
                    DSSettingsEmptyCard(
                        icon: "lock.shield",
                        title: "正在加载隐私数据概览…",
                        subtitle: "正在读取本地存储地图、权限策略与脱敏审计记录。",
                        tint: DS.Color.statusRunning,
                        isLoading: true
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                } else if inventory.isEmpty {
                    DSSettingsEmptyCard(
                        icon: "externaldrive",
                        title: "暂无存储清单元数据",
                        subtitle: "引擎就绪后将自动展示本地 SQLite、Keychain 与工作区目录的加密边界。"
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(inventory) { item in
                        VStack(alignment: .leading, spacing: DS.Space.s4) {
                            HStack {
                                Text(item.location)
                                    .dsFont(.intentTitle)
                                    .foregroundStyle(DS.Color.inkPrimary)
                                Spacer()
                                DSStatusBadge(item.encryptedAtRest, color: DS.Color.statusRunning, icon: "lock.shield.fill")
                            }
                            Text(item.contents)
                                .dsFont(.captionRegular)
                                .foregroundStyle(DS.Color.inkSecondary)
                        }
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                        .padding(.vertical, DS.Space.xxs)
                        .accessibilityElement(children: .combine)
                    }
                }
            } header: {
                settingsSectionHeader("数据存储地图", subtitle: "本地优先 · 密钥不落明文")
            }

            Section {
                DSSettingsToggleRow(
                    title: "允许 Agent 调用已授权工具",
                    subtitle: "关闭后将拦截除纯对话外的全部工具调用。",
                    isOn: permissionBinding($toolsEnabled, key: "toolsEnabled", label: "工具调用权限")
                )

                DSSettingsToggleRow(
                    title: "允许写入沙盒工作区文件",
                    subtitle: "控制智能体是否可在 files/ 目录创建或修改文件。",
                    isOn: permissionBinding($workspaceFileWrite, key: "workspaceFileWrite", label: "工作区写入权限")
                )

                DSSettingsToggleRow(
                    title: "允许出站网络访问",
                    subtitle: "控制网页搜索与远程连接器的出站网络请求。",
                    isOn: permissionBinding($networkOutbound, key: "networkOutbound", label: "出站网络权限")
                )

                DSSettingsToggleRow(
                    title: "允许加密备份同步至 iCloud Drive",
                    subtitle: "仅同步端到端加密后的备份文件，不含明文口令。",
                    isOn: permissionBinding($icloudBackupSync, key: "icloudBackupSync", label: "iCloud 备份同步")
                )
            } header: {
                settingsSectionHeader("权限总开关与实时审计")
            }
            .disabled(isLoading || !permissionsLoaded || operationInFlight)

            Section {
                if previews.isEmpty {
                    DSSettingsEmptyCard(
                        icon: "eye.slash",
                        title: "暂无外发请求记录",
                        subtitle: "所有 API Key 与敏感凭证均由 SecretRedactor 自动脱敏。"
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(previews.prefix(10)) { p in
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            HStack {
                                Text("\(p.providerId) · \(p.model)")
                                    .dsFont(.metaMono)
                                    .foregroundStyle(DS.Color.inkPrimary)
                                Spacer()
                                Text("~\(p.tokenEstimate) tok")
                                    .dsFont(.metaMono)
                                    .foregroundStyle(DS.Color.inkTertiary)
                            }
                            Text(SecretRedactor.redactCommonTokens(p.redactedSummary))
                                .dsFont(.captionRegular)
                                .foregroundStyle(DS.Color.inkSecondary)
                                .lineLimit(2)
                        }
                        .frame(minHeight: DS.Space.minTap, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
            } header: {
                settingsSectionHeader("发往 LLM 的脱敏请求预览", subtitle: "最近 \(previews.count) 条")
            }

            Section {
                if audits.isEmpty {
                    DSSettingsEmptyCard(
                        icon: "list.bullet.clipboard",
                        title: "暂无审计记录",
                        subtitle: "修改上方权限开关或执行数据清理后，将自动记入本地审计日志。"
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(audits.prefix(12)) { a in
                        HStack {
                            Text("[\(a.category)] \(a.action)")
                                .dsFont(.metaMono)
                                .foregroundStyle(DS.Color.inkPrimary)
                            Spacer()
                            Text(a.detail)
                                .dsFont(.captionRegular)
                                .foregroundStyle(DS.Color.inkSecondary)
                        }
                        .frame(minHeight: DS.Space.minTap)
                        .accessibilityElement(children: .combine)
                    }
                }
            } header: {
                settingsSectionHeader("权限变更与安全审计记录", subtitle: "\(audits.count) 条")
            }

            Section {
                DSActionButton("导出全部个人数据（JSON · 不含密钥）", icon: "square.and.arrow.up", variant: .glass) {
                    guard !operationInFlight else { return }
                    operationInFlight = true
                    statusBanner = nil
                    Task {
                        defer { operationInFlight = false }
                        do {
                            exportedJSON = try await host.exportAllPersonalDataJSON()
                            statusBanner = "已生成脱敏个人数据导出 JSON。"
                            DSHaptics.notify(.success)
                        } catch { operationError = "导出失败：\(error.localizedDescription)" }
                    }
                }
                DSActionButton("清除隐私预览、审计与内置厂商密钥", icon: "trash.fill", variant: .dangerL2) {
                    wipeScope = "all"
                    showWipeConfirm = true
                }
                Text("此处清除隐私预览、审计、DeepSeek / OpenAI / Anthropic 内置密钥与备份口令。会话、记忆及自定义厂商凭据请到对应页面管理。")
                    .dsFont(.captionRegular)
                    .foregroundStyle(DS.Color.inkSecondary)
                if let statusBanner {
                    Text(statusBanner)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.statusRunning)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            } header: {
                settingsSectionHeader("个人数据导出与一键清除", subtitle: "危险操作需二次确认")
            }
            .disabled(operationInFlight)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DS.Color.surfaceGrouped)
        .navigationTitle("安全与隐私中心")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("确认清除隐私预览、审计、内置厂商密钥及备份口令？此操作不可撤销。", isPresented: $showWipeConfirm, titleVisibility: .visible) {
            Button("清除所列隐私记录与密钥", role: .destructive) {
                guard !operationInFlight else { return }
                operationInFlight = true
                statusBanner = nil
                Task {
                    defer { operationInFlight = false }
                    do {
                        try await host.clearPrivacyData(scope: wipeScope, confirmPhrase: "CONFIRM_CLEAR")
                        for acct in ["provider.api_key.deepseek", "provider.api_key.openai", "provider.api_key.anthropic", "backup.encryption.passphrase"] {
                            _ = try keychain.deleteSecret(account: acct)
                        }
                        await reload()
                        statusBanner = "已清除隐私预览、审计与所列 Keychain 密钥。"
                        DSHaptics.notify(.warning)
                    } catch {
                        operationError = "清除未完整完成，部分记录或密钥可能已经清除：\(error.localizedDescription)"
                    }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: Binding(
            get: { exportedJSON != nil },
            set: { if !$0 { exportedJSON = nil } }
        )) {
            NavigationStack {
                ScrollView {
                    Text(exportedJSON ?? "")
                        .font(DS.Font.monoFootnote)
                        .textSelection(.enabled)
                        .padding()
                }
                .navigationTitle("个人数据导出 (JSON)")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("完成") { exportedJSON = nil } }
                }
            }
        }
        .alert("操作未完成", isPresented: Binding(
            get: { operationError != nil },
            set: { if !$0 { operationError = nil } }
        )) {
            Button("知道了", role: .cancel) { operationError = nil }
        } message: { Text(operationError ?? "") }
        .refreshable {
            guard !operationInFlight else { return }
            await reload()
        }
        .task { await reload() }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let dash = try await host.fetchPrivacyDashboard()
            inventory = dash.inventory
            previews = dash.previews
            audits = dash.audits
            applyPermissions(dash.permissions)
            permissionsLoaded = true
        } catch {
            operationError = "读取隐私设置失败：\(error.localizedDescription)"
        }
    }

    private func applyPermissions(_ permissions: [String: Bool]) {
        toolsEnabled = permissions["toolsEnabled"] ?? toolsEnabled
        workspaceFileWrite = permissions["workspaceFileWrite"] ?? workspaceFileWrite
        networkOutbound = permissions["networkOutbound"] ?? networkOutbound
        icloudBackupSync = permissions["icloudBackupSync"] ?? icloudBackupSync
    }

    /// Readback updates never invoke these setters; only a user toggle sends a mutation.
    private func permissionBinding(_ value: Binding<Bool>, key: String, label: String) -> Binding<Bool> {
        Binding(get: { value.wrappedValue }, set: { enabled in
            guard !operationInFlight, !isLoading, permissionsLoaded,
                  value.wrappedValue != enabled else { return }
            operationInFlight = true
            statusBanner = nil
            Task {
                defer { operationInFlight = false }
                do {
                    let saved = try await host.setPrivacyPermission(key: key, enabled: enabled)
                    applyPermissions(saved)
                    statusBanner = "\(label)\(enabled ? "已开启" : "已停用")并记录审计。"
                    do { audits = try await host.fetchPrivacyDashboard().audits }
                    catch { operationError = "权限已保存，刷新审计失败：\(error.localizedDescription)" }
                } catch {
                    operationError = "保存\(label)失败，请刷新核对实际设置：\(error.localizedDescription)"
                }
            }
        })
    }
}
