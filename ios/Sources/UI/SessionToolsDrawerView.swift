import SwiftUI

/// Read-only view of declarations registered for this exact session.
struct SessionToolItem: Identifiable, Equatable, Sendable {
    let toolID: String
    let name: String
    let description: String
    let deferred: Bool
    let source: String
    let removable: Bool
    var id: String { toolID }
}

/// Progressive-disclosure Top-3 intent recommendation bar floating 8 pt above the Chat composer.
/// Automatically hides when no high-confidence match exists or the user is drafting a long message.
public struct IntentRecommendationBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chips: [CapabilityRecommendationChip]
    let installingIDs: Set<String>
    let onTapChip: (CapabilityRecommendationChip) -> Void
    let onDismiss: () -> Void

    public init(
        chips: [CapabilityRecommendationChip],
        installingIDs: Set<String>,
        onTapChip: @escaping (CapabilityRecommendationChip) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.chips = Array(chips.prefix(3))
        self.installingIDs = installingIDs
        self.onTapChip = onTapChip
        self.onDismiss = onDismiss
    }

    public var body: some View {
        if !chips.isEmpty {
            DSGlassContainer(spacing: DS.Space.s8) {
                ViewThatFits(in: .horizontal) {
                    chipRow
                    ScrollView(.horizontal, showsIndicators: false) {
                        chipRow
                    }
                }
            }
            .padding(.horizontal, DS.Space.s16)
            .padding(.bottom, DS.Space.s8)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var chipRow: some View {
        HStack(spacing: DS.Space.s8) {
            ForEach(chips) { chip in
                let isInstalling = installingIDs.contains(chip.id)
                DSActionButton(
                    "+ \(chip.toolName)",
                    icon: isInstalling ? nil : "sparkles",
                    variant: .chip,
                    isLoading: isInstalling
                ) {
                    onTapChip(chip)
                }
                .accessibilityLabel("推荐装载 \(chip.toolName)，\(chip.subtitle)")
            }
            Button {
                DSHaptics.impact(.soft)
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            .dsLiquidGlass(in: Circle())
            .accessibilityLabel("收起工具推荐")
        }
    }
}

/// Shows actual registrations and the signed package catalog scoped to this topic.
public struct SessionToolsDrawerView: View {
    let host: LocalAgentHost
    let sessionId: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var tools: [SessionToolItem]?
    @State private var isLoading = true
    @State private var failed = false
    @State private var refresh = 0
    @State private var busyIDs: Set<String> = []
    @State private var operationNote: String?
    @State private var operationSucceeded: Bool?

    public init(host: LocalAgentHost, sessionId: String) {
        self.host = host
        self.sessionId = sessionId
    }

    private var filteredTools: [SessionToolItem] {
        let items = tools ?? []
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? items : items.filter {
            $0.name.localizedStandardContains(term) || $0.description.localizedStandardContains(term)
        }
    }

    private var packages: [LocalAgentHost.ProvisionerPackage] {
        guard host.provisionerReadiness?.sessionId == sessionId else { return [] }
        let items = host.provisionerReadiness?.packages ?? []
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return items }
        return items.filter {
            $0.name.localizedStandardContains(term)
                || $0.description.localizedStandardContains(term)
                || $0.category.localizedStandardContains(term)
        }
    }

    private var provisionerScopeLoaded: Bool {
        host.state == .ready && host.provisionerReadiness?.sessionId == sessionId
    }

    private var provisionerReady: Bool {
        provisionerScopeLoaded && host.provisionerReadiness?.ready == true
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    if tools != nil && filteredTools.isEmpty {
                        Text(tools?.isEmpty == true ? "本话题没有登记的动态工具。" : "没有匹配的已登记工具。")
                            .foregroundStyle(.secondary)
                    }
                    if isLoading { ProgressView("正在读取当前话题登记…") }
                    if failed {
                        Text(tools == nil ? "未能读取登记，请确认引擎已就绪。" : "刷新失败，下面保留上次读取的登记。").foregroundStyle(.secondary)
                        Button("重新读取") { refresh += 1 }
                    }
                    if let operationNote {
                        Text(operationNote)
                            .font(.footnote)
                            .foregroundStyle(operationSucceeded == true ? DS.Color.statusRunning : DS.Color.statusDanger)
                    }
                } footer: {
                    Text("当前作用域：此话题。已登记工具不代表已获审批；装配包仅建立本话题引用，共享包不会因解除本话题引用而影响其他话题。")
                }
                ForEach(filteredTools) { item in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 7) {
                                Text(item.name).font(.headline)
                                Text(item.deferred ? "按需加载" : "已声明")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                            if !item.description.isEmpty {
                                Text(item.description).font(.footnote).foregroundStyle(.secondary)
                            }
                            Text(item.source).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 4)
                        if item.removable {
                            Menu {
                                Button(role: .destructive) {
                                    Task { await unmountTool(item) }
                                } label: {
                                    Label("从本话题解除", systemImage: "minus.circle")
                                }
                                .disabled(busyIDs.contains(item.id))
                            } label: {
                                if busyIDs.contains(item.id) {
                                    ProgressView().frame(width: 44, height: 44)
                                } else {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.title3).frame(width: 44, height: 44)
                                }
                            }
                            .accessibilityLabel("管理 \(item.name)")
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    if host.provisionerReadiness?.sessionId != sessionId && !isLoading {
                        Label("正在读取运行时签名目录…", systemImage: "arrow.triangle.2.circlepath")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if host.provisionerReadiness?.sessionId == sessionId && packages.isEmpty {
                        Text(query.isEmpty ? "签名目录暂未提供可装配包。" : "没有匹配的签名包。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(packages) { package in
                        packageRow(package)
                    }
                } header: {
                    HStack {
                        Text("签名 CLI 包")
                        Spacer()
                        Text("\(host.provisionerReadiness?.packageCount ?? 0)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                } footer: {
                    if !provisionerReady {
                        Text(host.provisionerReadiness?.reason ?? "运行时未就绪；目录仍只读显示。")
                    } else {
                        Text("安装和解除仅作用于当前话题，L2 包会在操作时请求明确审批。")
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索工具或签名包")
            .navigationTitle("当前话题工具")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { refresh += 1 } label: { Label("刷新登记", systemImage: "arrow.clockwise") }
                        .disabled(isLoading)
                }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task(id: refresh) { await loadInventory() }
    }

    @MainActor private func loadInventory() async {
        isLoading = true
        failed = false
        do {
            let loaded = try await SessionToolItem.load(host: host, sessionID: sessionId)
            guard !Task.isCancelled else { return }
            tools = loaded
        } catch {
            if !Task.isCancelled {
                failed = true
            }
        }
        guard !Task.isCancelled else { return }
        await host.refreshProvisionerReadiness(sessionId: sessionId)
        if !Task.isCancelled { isLoading = false }
    }

    @ViewBuilder private func packageRow(_ package: LocalAgentHost.ProvisionerPackage) -> some View {
        let risk = ToolRiskTier(rawValue: package.riskTier) ?? .l2HighRiskSupplyChain
        let mounted = host.provisionerReadiness?.provisionedPackageNames.contains(package.name) == true
        let pinned = package.installable && package.sha256Pinned && package.signerPinned
        HStack(spacing: 10) {
            Image(systemName: mounted ? "checkmark.circle.fill" : "shippingbox")
                .font(.title3)
                .foregroundStyle(mounted ? DS.Color.statusRunning : DS.Color.accent)
                .frame(width: 36, height: 36)
                .background(DS.Color.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(package.name).font(.subheadline.weight(.semibold))
                    Text(DS.Style.riskBadge(for: risk).prefix)
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(DS.Style.riskBadge(for: risk).color)
                }
                Text([package.version.isEmpty ? nil : "v\(package.version)",
                      package.description.isEmpty ? nil : package.description,
                      package.estimatedDiskMB > 0 ? String(format: "%.1f MB", package.estimatedDiskMB) : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                Text(mounted ? "已装配到当前话题" : (pinned ? "RSA 签名与 SHA-256 已钉定" : "签名校验不完整"))
                    .font(.caption2)
                    .foregroundStyle(mounted || pinned ? DS.Color.statusRunning : DS.Color.statusWarning)
            }
            Spacer(minLength: 4)
            Button {
                Task { await mutatePackage(package, mounted: mounted) }
            } label: {
                if busyIDs.contains(package.name) {
                    ProgressView().frame(minWidth: 52, minHeight: 44)
                } else {
                    Text(mounted ? "解除" : "装配")
                        .font(.caption.weight(.semibold))
                        .frame(minWidth: 52, minHeight: 44)
                }
            }
            .buttonStyle(.bordered)
            .tint(risk == .l2HighRiskSupplyChain && !mounted ? DS.Color.statusDanger : DS.Color.accent)
            .disabled(!provisionerScopeLoaded || (!mounted && (!provisionerReady || !pinned)) || busyIDs.contains(package.name))
        }
        .padding(.vertical, 4)
    }

    @MainActor private func mutatePackage(_ package: LocalAgentHost.ProvisionerPackage, mounted: Bool) async {
        guard busyIDs.insert(package.name).inserted else { return }
        let receipt = mounted
            ? await host.unmountSessionToolReceipt(sessionId: sessionId, name: package.name, kind: "package")
            : await host.provisionSessionToolReceipt(sessionId: sessionId, name: package.name)
        busyIDs.remove(package.name)
        operationNote = receipt.message
        operationSucceeded = receipt.succeeded
        await host.refreshProvisionerReadiness(sessionId: sessionId)
    }

    @MainActor private func unmountTool(_ item: SessionToolItem) async {
        guard item.removable, busyIDs.insert(item.id).inserted else { return }
        let receipt = await host.unmountSessionToolReceipt(sessionId: sessionId, name: item.toolID, kind: "tool")
        busyIDs.remove(item.id)
        operationNote = receipt.message
        operationSucceeded = receipt.succeeded
        if receipt.succeeded {
            do { tools = try await SessionToolItem.load(host: host, sessionID: sessionId) }
            catch { failed = true }
        }
    }
}
