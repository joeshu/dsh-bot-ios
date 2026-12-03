import SwiftUI

/// Read-only view of declarations registered for this exact session.
struct SessionToolItem: Identifiable, Equatable, Sendable {
    let name: String
    let description: String
    let deferred: Bool
    var id: String { name }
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
            DSGlassContainer(spacing: DSTheme3.s8) {
                ViewThatFits(in: .horizontal) {
                    chipRow
                    ScrollView(.horizontal, showsIndicators: false) {
                        chipRow
                    }
                }
            }
            .padding(.horizontal, DSTheme3.s16)
            .padding(.bottom, DSTheme3.s8)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var chipRow: some View {
        HStack(spacing: DSTheme3.s8) {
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
                    .frame(width: 28, height: 28)
            }
            .dsLiquidGlass(in: Circle())
            .accessibilityLabel("收起工具推荐")
        }
    }
}

/// This inventory is not a permission grant or the app's global capability catalog.
public struct SessionToolsDrawerView: View {
    let host: LocalAgentHost
    let sessionId: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var tools: [SessionToolItem]?
    @State private var isLoading = true
    @State private var failed = false
    @State private var refresh = 0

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

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    if tools != nil && filteredTools.isEmpty {
                        Text(tools?.isEmpty == true ? "本话题没有登记的动态工具。" : "没有匹配的工具。")
                            .foregroundStyle(.secondary)
                    }
                    if isLoading { ProgressView("正在读取当前话题登记…") }
                    if failed {
                        Text("未能读取登记，请确认引擎已就绪。").foregroundStyle(.secondary)
                        Button("重新读取") { refresh += 1 }
                    }
                } footer: {
                    Text("这里只显示当前话题的动态工具登记，不代表全部内置能力，也不代表已获审批。管理插件请前往「更多 → 工作区 → 插件管理」。")
                }
                ForEach(filteredTools) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent {
                            Text(item.deferred ? "按需加载" : "已声明")
                        } label: {
                            Text(item.name).font(.headline)
                        }
                        if !item.description.isEmpty {
                            Text(item.description).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .searchable(text: $query, prompt: "筛选已登记工具")
            .navigationTitle("会话工具状态")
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
        tools = nil
        do {
            guard let rpc = host.rpc() else { throw IPCFrameError.channelClosed }
            let response = try await rpc.request("session.tools.inventory", params: ["sessionId": sessionId], timeoutSeconds: 8)
            try Task.checkCancellation()
            guard response["sessionId"] as? String == sessionId,
                  let rows = response["tools"] as? [[String: Any]] else {
                throw ModelProviderError.invalidResponse
            }
            var seen = Set<String>()
            tools = rows.compactMap { row in
                guard let name = row["name"] as? String, !name.isEmpty, seen.insert(name).inserted else { return nil }
                return SessionToolItem(name: name, description: row["description"] as? String ?? "",
                                       deferred: row["deferred"] as? Bool ?? false)
            }
            isLoading = false
        } catch {
            if !Task.isCancelled {
                isLoading = false
                failed = true
            }
        }
    }
}
