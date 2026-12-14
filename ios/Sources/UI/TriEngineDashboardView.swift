import SwiftUI

/// System Console Section: DSH (Node 24 V8) / iSH (ARM64 PTY) / Python (CPython 3.15) status rings,
/// 4-zone Jetsam memory pressure bar, and transparent L0/L1/L2 risk governance summary.
public struct TriEngineDashboardSection: View {
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var memoryGovernor = MemoryGovernor.shared
    @ObservedObject private var arbiter = TriEngineMemoryArbiter.shared
    @State private var isEvicting = false
    @State private var lastEvictNote: String?
    @State private var v8UsedHeapMB: Double?
    @State private var v8HeapLimitMB: Double?
    @State private var activeAgentFibers: Int = 0
    @State private var ptyActiveCount: Int = 0
    @State private var ptyMaxCount: Int = MemoryGovernor.recommendedTriEngineBudget().ishMaxSessions

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        Section {
            VStack(alignment: .leading, spacing: DS.Space.s16) {
                // 3-Engine status rings
                HStack(spacing: DS.Space.s12) {
                    engineRing(
                        title: "DSH",
                        subtitle: v8UsedHeapMB != nil ? "V8 \(Int(v8UsedHeapMB ?? 0))MB" : "Node 24",
                        ratio: dshHeapRatio(),
                        color: DS.Color.statusRunning
                    )
                    engineRing(
                        title: "iSH",
                        subtitle: "PTY \(ptyActiveCount)/\(ptyMaxCount)",
                        ratio: ishUtilizationRatio(),
                        color: DS.Color.accent
                    )
                    engineRing(
                        title: "Python",
                        subtitle: EmbeddedPythonRunner.isAvailable ? "CPython 3.15" : "未链接",
                        ratio: pythonUtilizationRatio(),
                        color: DS.Color.statusWarning
                    )
                }

                // 4-Zone Jetsam Memory Pressure bar
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Jetsam 内存压力")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(memoryGovernor.tier.displayName)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(tierColor(memoryGovernor.tier))
                    }
                    jetsamSegmentedBar(tier: memoryGovernor.tier)
                    Text(String(
                        format: "占用 %.0f MB · 可用余量 %.0f MB · 活跃租约 %d 项 · Fiber %d",
                        memoryGovernor.snapshot.physFootprintMB,
                        memoryGovernor.snapshot.availableMB,
                        arbiter.activeLeases.count,
                        activeAgentFibers
                    ))
                    .font(DS.Font.monoFootnote)
                    .foregroundStyle(.secondary)
                }

                // L0 / L1 / L2 Risk Governance Matrix
                VStack(alignment: .leading, spacing: DS.Space.s8) {
                    riskPolicyRow(tier: .l0ReadOnly, title: "只读与幂等查询", summary: "自动放行并记录轨迹")
                    riskPolicyRow(tier: .l1ScopedMutation, title: "工作区内受限变更", summary: "单次或 30 分钟会话租约")
                    riskPolicyRow(tier: .l2HighRiskSupplyChain, title: "供应链安装与越界操作", summary: "强制半屏审批（锁死）")
                }

                HStack {
                    DSActionButton(
                        "立即休眠后台 Fiber",
                        icon: "bolt.shield.fill",
                        variant: .glass,
                        isLoading: isEvicting
                    ) {
                        Task {
                            isEvicting = true
                            let result = await host.triggerManualMemoryEvict()
                            isEvicting = false
                            lastEvictNote = result.summaryText
                            await refreshLiveTelemetry()
                            DSHaptics.notify(result.rpcSucceeded ? .success : .warning)
                        }
                    }
                    Spacer()
                }
                if let lastEvictNote {
                    Text(lastEvictNote)
                        .font(.caption)
                        .foregroundStyle(DS.Color.statusRunning)
                }
            }
            .padding(.vertical, 6)
            .task {
                await refreshLiveTelemetry()
            }
        } header: {
            Text("三引擎实时状态与内存仲裁")
        }
    }

    private func refreshLiveTelemetry() async {
        _ = MemoryGovernor.shared.refreshSnapshot()
#if DSBOT_ISH_RUNTIME_ENABLED
        let slots = await ISHLinuxPTYRuntime.shared.activeSessionTelemetry()
        ptyActiveCount = slots.active
        ptyMaxCount = slots.max
#endif
        if let rpc = host.rpc(),
           let health = try? await rpc.request("runtime.health", params: [:], timeoutSeconds: 5) {
            if let used = (health["v8UsedHeapMB"] as? Double) ?? (health["heapUsedMB"] as? Double) {
                v8UsedHeapMB = used
            }
            if let limit = (health["v8HeapLimitMB"] as? Double) ?? (health["heapLimitMB"] as? Double) {
                v8HeapLimitMB = limit
            } else if let limitInt = (health["v8HeapLimitMB"] as? Int) ?? (health["heapLimitMB"] as? Int) {
                v8HeapLimitMB = Double(limitInt)
            }
            if let fibers = (health["activeAgentFibers"] as? Int) ?? (health["activeAgents"] as? Int) {
                activeAgentFibers = fibers
            }
        }
    }

    private func dshHeapRatio() -> Double {
        if let used = v8UsedHeapMB, let limit = v8HeapLimitMB, limit > 0 {
            return min(1.0, max(0.01, used / limit))
        }
        return engineRatio(.nodeWorker, ceiling: Double(max(1, memoryGovernor.snapshot.nodeHeapLimitMB)))
    }

    private func ishUtilizationRatio() -> Double {
        let leaseRatio = engineRatio(.ishArm64, ceiling: 192)
        if leaseRatio > 0 { return leaseRatio }
        guard ptyMaxCount > 0, ptyActiveCount > 0 else { return 0.0 }
        return min(1.0, max(0.01, Double(ptyActiveCount) / Double(ptyMaxCount)))
    }

    private func pythonUtilizationRatio() -> Double {
        let nativeGranted = Double(arbiter.grantedMB(for: .nativePython))
        let wasmGranted = Double(arbiter.grantedMB(for: .pyodideWasm))
        let total = nativeGranted + wasmGranted
        guard total > 0 else { return 0.0 }
        return min(1.0, max(0.01, total / 192.0))
    }

    /// Computes live memory utilization ratios from active arbiter leases and real OS
    /// `MemoryGovernor` telemetry (never falls back to fabricated static percentages).
    private func engineRatio(_ kind: EngineKind, ceiling: Double) -> Double {
        let safeCeiling = max(1.0, ceiling)
        let granted = Double(arbiter.grantedMB(for: kind))
        if granted > 0 {
            return min(1.0, max(0.01, granted / safeCeiling))
        }
        switch kind {
        case .nodeWorker:
            guard host.state == .ready, memoryGovernor.snapshot.physFootprintMB > 0 else { return 0.0 }
            return min(1.0, max(0.01, memoryGovernor.snapshot.physFootprintMB / safeCeiling))
        case .ishArm64, .pyodideWasm, .nativePython, .jsSandboxWorker, .nodeSupervisor:
            return 0.0
        }
    }

    private func engineRing(title: String, subtitle: String, ratio: Double, color: Color) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.18), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(ratio * 100))%")
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
            .frame(width: 54, height: 54)
            Text(title)
                .font(.caption.weight(.semibold))
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(subtitle) 引擎使用率 \(Int(ratio * 100))%")
    }

    private func jetsamSegmentedBar(tier: MemoryPressureTier) -> some View {
        let zones: [(MemoryPressureTier, Color)] = [
            (.normal, DS.Color.statusRunning),
            (.warning, DS.Color.accent),
            (.urgent, DS.Color.statusWarning),
            (.critical, DS.Color.statusDanger),
        ]
        return HStack(spacing: 4) {
            ForEach(zones, id: \.0) { zone, color in
                let active = zoneIndex(zone) <= zoneIndex(tier)
                Capsule()
                    .fill(active ? color : Color.secondary.opacity(0.16))
                    .frame(height: 8)
            }
        }
    }

    private func riskPolicyRow(tier: ToolRiskTier, title: String, summary: String) -> some View {
        let badge = DS.Style.riskBadge(for: tier)
        return HStack(spacing: DS.Space.s8) {
            Image(systemName: badge.icon)
                .foregroundStyle(badge.color)
                .frame(width: 20)
            Text("\(badge.prefix) \(title)")
                .font(.caption.weight(.semibold))
            Spacer(minLength: 4)
            Text(summary)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func zoneIndex(_ tier: MemoryPressureTier) -> Int {
        switch tier {
        case .normal: return 0
        case .warning: return 1
        case .urgent: return 2
        case .critical: return 3
        }
    }

    private func tierColor(_ tier: MemoryPressureTier) -> Color {
        switch tier {
        case .normal: return DS.Color.statusRunning
        case .warning: return DS.Color.accent
        case .urgent: return DS.Color.statusWarning
        case .critical: return DS.Color.statusDanger
        }
    }
}

/// Non-intrusive global crisis banner shown ONLY when Jetsam enters Warning / Urgent / Critical.
public struct GlobalMemoryCrisisBanner: View {
    @ObservedObject var host: LocalAgentHost
    @ObservedObject private var memoryGovernor = MemoryGovernor.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dismissedTier: MemoryPressureTier?

    public init(host: LocalAgentHost) {
        self.host = host
    }

    public var body: some View {
        if memoryGovernor.tier != .normal && dismissedTier != memoryGovernor.tier {
            let isCritical = memoryGovernor.tier == .critical
            HStack(spacing: DS.Space.s8) {
                Image(systemName: isCritical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(isCritical ? DS.Color.statusDanger : DS.Color.statusWarning)
                Text(String(
                    format: "内存%@（余量 %.0f MB）· 已启动分级回收",
                    memoryGovernor.tier.displayName,
                    memoryGovernor.snapshot.availableMB
                ))
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                Spacer(minLength: 4)
                DSActionButton("清理", variant: .chip) {
                    Task { await host.triggerManualMemoryEvict() }
                }
                Button {
                    dismissedTier = memoryGovernor.tier
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel("关闭内存提示")
            }
            .padding(.horizontal, DS.Space.s12)
            .padding(.vertical, DS.Space.s8)
            .dsLiquidGlass(in: RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
            .padding(.horizontal, DS.Space.s16)
            .padding(.top, DS.Space.s8)
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
        }
    }
}
