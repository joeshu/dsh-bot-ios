import SwiftUI

/// Candidate reusable skill distilled by v4 `SkillDistiller`.
public struct DistilledSkillCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let signature: String
    public let occurrences: Int
    public let sourceSessionCount: Int
}

/// Workspace & Skills extension section for verified Offline Packs (`OfflinePackStore`)
/// and trajectory-distilled skills (`SkillDistiller`).
public struct OfflinePacksAndSkillsSection: View {
    @ObservedObject var host: LocalAgentHost
    let onSaved: () -> Void
    @State private var distilledCandidates: [DistilledSkillCandidate] = []
    @State private var isDistilling = false
    @State private var savingCandidateID: String?
    @State private var statusNote: String?

    public init(host: LocalAgentHost, onSaved: @escaping () -> Void = {}) {
        self.host = host
        self.onSaved = onSaved
    }

    public var body: some View {
        Group {
            Section {
                ForEach(host.offlinePackStore.availablePacks) { pack in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: DS.Space.s8) {
                            Image(systemName: pack.verified ? "checkmark.shield.fill" : "shield.slash")
                                .foregroundStyle(pack.verified ? DS.Color.statusRunning : .secondary)
                            Text(pack.displayName)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(String(format: "%.1f MB", pack.estimatedSizeMB))
                                .font(DS.Font.monoFootnote)
                                .foregroundStyle(.secondary)
                        }
                        Text("包含：\(pack.includedTools.joined(separator: " · "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let sha = pack.expectedSHA256 {
                            Text("SHA-256: \(sha.prefix(16))… · 已钉死")
                                .font(.caption2.monospaced())
                                .foregroundStyle(DS.Color.statusRunning)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(pack.displayName)，包含 \(pack.includedTools.joined(separator: "、"))，\(pack.verified ? "已通过 SHA-256 验签" : "未验签")")
                }
            } header: {
                Text("分层离线工具包（Offline Packs）")
            }

            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("跨会话技能沉淀")
                            .font(.subheadline.weight(.semibold))
                        Text("扫描最近 100 个非私密会话，每个最多读取 2000 条事件；只展示至少在 2 个会话重复的成功工具链")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    DSActionButton(distilledCandidates.isEmpty ? "扫描轨迹" : "重新扫描", icon: "sparkles", variant: .glass, isLoading: isDistilling) {
                        guard !isDistilling, savingCandidateID == nil else { return }
                        isDistilling = true
                        Task {
                            defer { isDistilling = false }
                            do {
                                let result = try await host.distillSkills()
                                distilledCandidates = result.candidates
                                let summary = result.candidates.isEmpty ? "未发现重复工具链" : "发现 \(result.candidates.count) 条候选流程"
                                statusNote = result.skipped > 0 ? "\(summary)，\(result.skipped) 个会话未能读取" : summary
                            } catch {
                                statusNote = "扫描失败：\(error.localizedDescription)"
                            }
                        }
                    }
                }
                ForEach(distilledCandidates) { item in
                    VStack(alignment: .leading, spacing: DS.Space.s8) {
                        Text(item.signature)
                            .font(DS.Font.monoFootnote)
                        Text("\(item.sourceSessionCount) 个会话中出现 \(item.occurrences) 次 · 模板需补充具体步骤")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: DS.Space.s8) {
                            DSActionButton("保存为技能模板", icon: "plus.circle.fill", variant: .prominent, isLoading: savingCandidateID == item.id) {
                                guard savingCandidateID == nil, !isDistilling else { return }
                                savingCandidateID = item.id
                                Task {
                                    defer { savingCandidateID = nil }
                                    do {
                                        let path = try await host.saveDistilledSkill(item)
                                        distilledCandidates.removeAll { $0.id == item.id }
                                        onSaved()
                                        statusNote = "已保存模板：\(path)，请补充具体步骤。模型自动调用默认关闭。"
                                        DSHaptics.notify(.success)
                                    } catch {
                                        statusNote = "保存失败：\(error.localizedDescription)"
                                        DSHaptics.notify(.error)
                                    }
                                }
                            }
                            DSActionButton("忽略", variant: .ghost) {
                                distilledCandidates.removeAll { $0.id == item.id }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                if let statusNote {
                    Text(statusNote)
                        .font(.caption)
                        .foregroundStyle(DS.Color.statusRunning)
                }
            } header: {
                Text("轨迹技能沉淀（SkillDistiller）")
            }
        }
    }
}
