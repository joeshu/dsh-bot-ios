import Charts
import SwiftUI

public struct LedgerUsageBucket: Identifiable, Equatable, Sendable {
    public let bucket: String
    public let calls: Int
    public let inputTokens: Int
    public let cacheReadTokens: Int
    public let outputTokens: Int
    public let totalTokens: Int
    public let costUsd: Double
    public var id: String { bucket }
}

public struct LedgerBudgetSnapshot: Equatable, Sendable {
    public let status: String // "ok" | "warn" | "block"
    public let dailySpendUsd: Double
    public let monthlySpendUsd: Double
    public let dailyBudgetUsd: Double
    public let monthlyBudgetUsd: Double
    public let blockOnExceed: Bool
    public let message: String?
}

enum UsageBudgetInput {
    static func parse(_ text: String, decimalSeparator: String = Locale.current.decimalSeparator ?? ".") -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        let value = decimalSeparator == "." ? trimmed : trimmed.replacingOccurrences(of: decimalSeparator, with: ".")
        guard value.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
              value.filter({ $0 == "." }).count <= 1, let amount = Double(value), amount.isFinite, amount >= 0 else { return nil }
        return amount
    }
}

/// Feature 2: SQLite-backed Usage & Cost Dashboard with Swift Charts visualization,
/// input/output token breakdown, and daily/monthly budget alerts & optional interception.
public struct UsageDashboardView: View {
    @ObservedObject var host: LocalAgentHost
    @State private var dimension = "day"
    @State private var buckets: [LedgerUsageBucket] = []
    @State private var totalTokens = 0
    @State private var totalCostUsd = 0.0
    @State private var budgetStatus: LedgerBudgetSnapshot?
    @State private var dailyBudgetInput = ""
    @State private var monthlyBudgetInput = ""
    @State private var blockOnExceed = false
    @State private var statusBanner: String?
    @State private var statusIsError = false
    @State private var saving = false
    @State private var loading = false
    @State private var summaryAvailable = false
    @State private var loadedDimension: String?
    @State private var loadTicket = UUID()

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        List {
            Section("用量与预算") {
                NavigationLink { ConnectorsAndUsageView(host: host) } label: {
                    Label("详细用量与本机预算保护", systemImage: "slider.horizontal.3")
                }
            }
            if let budgetStatus, budgetStatus.status != "ok", let msg = budgetStatus.message {
                Section {
                    HStack(spacing: DS.Space.s8) {
                        Image(systemName: budgetStatus.status == "block" ? "hand.raised.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(budgetStatus.status == "block" ? DS.Color.statusDanger : DS.Color.statusWarning)
                        Text(msg)
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("总览与维度切换") {
                Picker("统计维度", selection: $dimension) {
                    Text("按天").tag("day")
                    Text("按月").tag("month")
                    Text("按会话").tag("session")
                    Text("按模型").tag("model")
                }
                .pickerStyle(.segmented)

                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("累计 Token")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(summaryAvailable ? "\(totalTokens)" : "未读取")
                            .font(.title3.monospacedDigit().bold())
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("累计预估花费")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(summaryAvailable ? (totalCostUsd <= 0 ? "$0.00" : CostDisplayState.exact(totalCostUsd).formattedLabel) : "未读取")
                            .font(.title3.monospacedDigit().bold())
                            .foregroundStyle(DS.Color.accent)
                    }
                }
                .padding(.vertical, 4)

                if !buckets.isEmpty {
                    Chart(buckets.prefix(10)) { item in
                        BarMark(
                            x: .value("维度", item.bucket),
                            y: .value("输入 Token", item.inputTokens)
                        )
                        .foregroundStyle(DS.Color.accent)
                        BarMark(
                            x: .value("维度", item.bucket),
                            y: .value("输出 Token", item.outputTokens)
                        )
                        .foregroundStyle(DS.Color.statusRunning)
                    }
                    .frame(height: 180)
                    .padding(.vertical, 6)
                } else {
                    Text(loading ? "正在读取用量…" : summaryAvailable ? "暂无 LLM 记账记录" : "未能读取用量，请下拉重试。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !buckets.isEmpty {
                Section("明细拆分（输入 / 缓存 / 输出 / 花费）") {
                    ForEach(buckets) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.bucket)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(item.costUsd <= 0 ? "$0.00" : CostDisplayState.exact(item.costUsd).formattedLabel)
                                    .font(DS.Font.monoFootnote)
                                    .foregroundStyle(DS.Color.accent)
                            }
                            Text("调用 \(item.calls) 次 · 输入 \(item.inputTokens)（缓存 \(item.cacheReadTokens)）· 输出 \(item.outputTokens)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("日预算与月预算治理") {
                HStack {
                    Text("日预算（USD）")
                    Spacer()
                    TextField("0 表示不限", text: $dailyBudgetInput)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                }
                HStack {
                    Text("月预算（USD）")
                    Spacer()
                    TextField("0 表示不限", text: $monthlyBudgetInput)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                }
                Toggle("超预算时强制拦截请求", isOn: $blockOnExceed)
                DSActionButton("保存预算策略", icon: "checkmark.shield.fill", variant: .prominent, isLoading: saving) {
                    guard !saving else { return }
                    guard let daily = UsageBudgetInput.parse(dailyBudgetInput), let monthly = UsageBudgetInput.parse(monthlyBudgetInput) else {
                        statusBanner = "请输入有效的非负金额；留空或 0 表示不限。"
                        statusIsError = true
                        return
                    }
                    let block = blockOnExceed
                    saving = true
                    Task {
                        defer { saving = false }
                        guard let receipt = await host.saveUsageBudget(dailyUsd: daily, monthlyUsd: monthly, blockOnExceed: block) else {
                            statusBanner = "未确认保存，请刷新核对后重试。"
                            statusIsError = true
                            return
                        }
                        budgetStatus = receipt
                        CostBudgetGovernor.shared.dailyBudgetUSD = receipt.dailyBudgetUsd
                        CostBudgetGovernor.shared.budgetAction = receipt.blockOnExceed ? .stop : .warn
                        statusBanner = "预算策略已保存"
                        statusIsError = false
                        DSHaptics.notify(.success)
                    }
                }.disabled(budgetStatus == nil)
                if budgetStatus == nil {
                    Text("尚未读取预算策略，请先刷新核对。").font(.footnote).foregroundStyle(.secondary)
                }
                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption)
                        .foregroundStyle(statusIsError ? DS.Color.statusDanger : DS.Color.statusRunning)
                }
            }
        }
        .navigationTitle("用量与预算")
        .task(id: dimension) { await reload(dimension) }
        .refreshable { await reload(dimension) }
    }

    private func reload(_ requestedDimension: String) async {
        let ticket = UUID()
        loadTicket = ticket
        loading = true
        if loadedDimension != requestedDimension { summaryAvailable = false; buckets = [] }
        defer { if loadTicket == ticket { loading = false } }
        let summary = await host.fetchUsageLedgerSummary(dimension: requestedDimension)
        guard !Task.isCancelled, loadTicket == ticket, dimension == requestedDimension else { return }
        guard summary.available else {
            statusBanner = summaryAvailable ? "刷新失败，当前保留上次读取的用量。" : "尚未读取到用量回执，请重试。"
            statusIsError = true
            return
        }
        summaryAvailable = true
        loadedDimension = requestedDimension
        if statusIsError { statusBanner = nil; statusIsError = false }
        buckets = summary.buckets
        totalTokens = summary.totalTokens
        totalCostUsd = summary.totalCostUsd
        budgetStatus = summary.budget
        if let b = summary.budget {
            dailyBudgetInput = b.dailyBudgetUsd > 0 ? String(format: "%.2f", b.dailyBudgetUsd) : ""
            monthlyBudgetInput = b.monthlyBudgetUsd > 0 ? String(format: "%.2f", b.monthlyBudgetUsd) : ""
            blockOnExceed = b.blockOnExceed
        }
    }
}
