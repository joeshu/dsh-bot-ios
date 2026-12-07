import Charts
import SwiftUI

public struct EngineHealthRecord: Identifiable, Equatable, Sendable {
    public let engine: String
    public let status: String
    public let uptimeSeconds: Int
    public let restartCount: Int
    public var id: String { engine }
}

public struct MemorySamplePoint: Identifiable, Equatable, Sendable {
    public let id: Int
    public let footprintMB: Double
    public let availableMB: Double
    public let tier: String
}

public struct ToolLatencyStat: Identifiable, Equatable, Sendable {
    public let toolName: String
    public let calls: Int
    public let avgDurationMs: Int
    public let maxDurationMs: Int
    public let failureRate: Double
    public var id: String { toolName }
}

public struct DiagnosticErrorItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let source: String
    public let message: String
    public let detail: String
}

public struct ToolIntentDiagnosticSummary: Equatable, Sendable {
    public let total: Int
    public let supplied: Int
    public let missing: Int
    public let generic: Int
    public let invalid: Int
    public let averageParseMs: Double
    public let maxParseMs: Double
    public let parentLinks: Int
    public let unresolvedParentLinks: Int

    public static func decode(_ value: Any?) -> Self? {
        guard let raw = value as? [String: Any] else { return nil }
        func integer(_ value: Any?) -> Int? {
            guard let number = value as? NSNumber else { return nil }
            let numeric = number.doubleValue
            guard numeric.isFinite, numeric >= 0, numeric < Double(Int.max),
                  numeric.rounded(.towardZero) == numeric else { return nil }
            return Int(numeric)
        }
        func count(_ key: String) -> Int { integer(raw[key]) ?? 0 }
        func milliseconds(_ key: String) -> Double {
            guard let number = raw[key] as? NSNumber, number.doubleValue.isFinite else { return 0 }
            return max(0, number.doubleValue)
        }
        guard let total = integer(raw["total"]) else { return nil }
        return Self(total: total, supplied: count("supplied"), missing: count("missing"),
                    generic: count("generic"), invalid: count("invalid"),
                    averageParseMs: milliseconds("averageParseMs"), maxParseMs: milliseconds("maxParseMs"),
                    parentLinks: count("parentLinks"), unresolvedParentLinks: count("unresolvedParentLinks"))
    }
}

/// Batch 3 — Feature 2: Diagnostics Dashboard
/// Displays tri-engine health, live memory curve (Swift Charts + v4 MemoryGovernor),
/// tool latency/failure ranking, expandable error logs, and secret-free support bundle export.
public struct DiagnosticsDashboardView: View {
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var memoryGovernor = MemoryGovernor.shared
    @State private var toolIntent: ToolIntentDiagnosticSummary?
    @State private var engines: [EngineHealthRecord] = []
    @State private var memorySeries: [MemorySamplePoint] = []
    @State private var toolRanking: [ToolLatencyStat] = []
    @State private var errors: [DiagnosticErrorItem] = []
    @State private var expandedErrorIDs: Set<String> = []
    @State private var exportedBundle: (filename: String, content: String)?
    @State private var statusBanner: String?
    @State private var statusIsError = false
    @State private var isLoading = false

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        List {
            Section("三引擎健康（状态 / 运行时长 / 重启次数）") {
                if engines.isEmpty {
                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在采集三引擎健康指标…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if host.state != .ready {
                        Text("本机运行环境尚未就绪，待连接后下拉刷新查看三引擎状态。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("暂无引擎遥测记录，下拉可重新采集。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(engines) { eng in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(eng.engine.uppercased()).font(.subheadline.weight(.semibold))
                                Text("运行 \(eng.uptimeSeconds)s · 重启 \(eng.restartCount) 次")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            DSStatusBadge(
                                eng.status,
                                color: eng.status == "running" ? DS.Color.statusRunning : DS.Color.accent
                            )
                        }
                    }
                }
            }

            Section("内存占用曲线与 Jetsam 风险（v4 仲裁器实测）") {
                HStack {
                    Text(String(format: "当前占用 %.0f MB · 可用 %.0f MB", memoryGovernor.snapshot.physFootprintMB, memoryGovernor.snapshot.availableMB))
                        .font(DS.Font.monoFootnote)
                    Spacer()
                    DSStatusBadge(memoryGovernor.tier.displayName, color: memoryGovernor.tier == .critical ? DS.Color.statusDanger : DS.Color.statusRunning)
                }

                if !memorySeries.isEmpty {
                    Chart(memorySeries) { pt in
                        LineMark(
                            x: .value("采样", pt.id),
                            y: .value("占用 MB", pt.footprintMB)
                        )
                        .foregroundStyle(DS.Color.accent)
                    }
                    .frame(height: 160)
                    .padding(.vertical, 4)
                } else {
                    Text("点击下方「采样当前内存」记录实时趋势").font(.caption).foregroundStyle(.secondary)
                }

                DSActionButton("采样当前内存点", icon: "waveform.path.ecg", variant: .chip) {
                    Task {
                        let snap = memoryGovernor.refreshSnapshot()
                        await host.recordDiagnosticsMemorySample(
                            footprintMB: snap.physFootprintMB,
                            availableMB: snap.availableMB,
                            tier: snap.tier.rawValue
                        )
                        await reload()
                    }
                }
            }

            Section("工具调用耗时排行与失败率") {
                if toolRanking.isEmpty {
                    Text("暂无工具性能样本").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(toolRanking) { stat in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stat.toolName).font(.subheadline.weight(.semibold))
                                Text("调用 \(stat.calls) 次 · 峰值 \(stat.maxDurationMs) ms · 失败率 \(Int(stat.failureRate * 100))%")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(stat.avgDurationMs) ms")
                                .font(DS.Font.monoFootnote)
                                .foregroundStyle(DS.Color.accent)
                        }
                    }
                }
            }

            Section("工具用途覆盖与解析性能") {
                if let stat = toolIntent, stat.total > 0 {
                    LabeledContent("调用样本", value: "\(stat.total)")
                    LabeledContent("已提供具体声明", value: "\(stat.supplied)")
                    LabeledContent("用途缺失", value: "\(stat.missing)（\(Int(Double(stat.missing) / Double(stat.total) * 100))%）")
                    LabeledContent("空泛说明", value: "\(stat.generic)（\(Int(Double(stat.generic) / Double(stat.total) * 100))%）")
                    LabeledContent("参数解析失败", value: "\(stat.invalid)")
                    LabeledContent("解析平均 / 峰值", value: String(format: "%.3f / %.3f ms", stat.averageParseMs, stat.maxParseMs))
                    LabeledContent("父任务未关联", value: "\(stat.unresolvedParentLinks) / \(stat.parentLinks)")
                    Text("覆盖统计不代表语义正确率；进程重启后重新计数。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("暂无工具用途样本").font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("最近错误日志（点击展开详情）") {
                if errors.isEmpty {
                    Text("暂无异常错误记录").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(errors) { err in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("[\(err.source)] \(err.message)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(DS.Color.statusDanger)
                                Spacer()
                                Image(systemName: expandedErrorIDs.contains(err.id) ? "chevron.up" : "chevron.down")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if expandedErrorIDs.contains(err.id), !err.detail.isEmpty {
                                Text(err.detail)
                                    .font(DS.Font.monoFootnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if expandedErrorIDs.contains(err.id) { expandedErrorIDs.remove(err.id) }
                            else { expandedErrorIDs.insert(err.id) }
                        }
                    }
                }
            }

            Section("支持诊断包导出（已脱敏，不含密钥）") {
                DSActionButton("导出脱敏诊断包", icon: "doc.zipper", variant: .prominent) {
                    Task {
                        exportedBundle = await host.exportDiagnosticsSupportBundle()
                        statusIsError = exportedBundle == nil
                        statusBanner = exportedBundle == nil ? "无法生成支持诊断包。" : "已生成本机运行诊断，可先预览再分享。"
                        DSHaptics.notify(exportedBundle == nil ? .error : .success)
                    }
                }
                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption)
                        .foregroundStyle(statusIsError ? DS.Color.statusDanger : DS.Color.statusRunning)
                }
            }
        }
        .navigationTitle("诊断仪表盘")
        .refreshable { await reload() }
        .sheet(isPresented: Binding(
            get: { exportedBundle != nil },
            set: { if !$0 { exportedBundle = nil } }
        )) {
            NavigationStack {
                ScrollView {
                    Text(exportedBundle?.content ?? "")
                        .font(DS.Font.monoFootnote)
                        .textSelection(.enabled)
                        .padding()
                }
                .navigationTitle(exportedBundle?.filename ?? "诊断包")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if let exportedBundle {
                            ShareLink(item: exportedBundle.content) { Label("分享", systemImage: "square.and.arrow.up") }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) { Button("完成") { exportedBundle = nil } }
                }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        let snap = await host.fetchDiagnosticsSnapshot()
        engines = snap.engines
        memorySeries = snap.memorySeries
        toolRanking = snap.toolRanking
        errors = snap.errors
        toolIntent = snap.toolIntent
    }
}
