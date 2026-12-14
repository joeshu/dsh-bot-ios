import SwiftUI

struct ChatProcessEntry: Identifiable {
    enum Kind: String, CaseIterable { case thinking = "思考", tool = "工具", reply = "回复", approval = "审批" }
    let id: String
    let targetID: String
    let partID: String?
    let kind: Kind
    let title: String
    let preview: String
    let number: Int?
    let isCurrent: Bool

    static func entries(in snapshot: ChatTranscriptProjection.Snapshot) -> [Self] {
        var result: [Self] = []
        let currentTargets = Set(snapshot.steps.map(\.targetID))
        for row in snapshot.rows {
            switch row {
            case .message(let message) where message.role == "assistant":
                if let slices = message.assistantSlices() {
                    for slice in slices {
                        let thinking = slice.kind == .thinking
                        result.append(Self(id: slice.id, targetID: message.id, partID: slice.id,
                            kind: thinking ? .thinking : .reply, title: thinking ? "思考" : "回复",
                            preview: String(slice.value.prefix(180)), number: snapshot.stepNumbers[slice.id],
                            isCurrent: currentTargets.contains(message.id)))
                    }
                } else {
                    if !message.reasoning.isEmpty {
                        let id = message.id + ":thinking"
                        result.append(Self(id: id, targetID: message.id, partID: nil, kind: .thinking,
                            title: "思考", preview: String(message.reasoning.prefix(180)),
                            number: snapshot.stepNumbers[id], isCurrent: currentTargets.contains(message.id)))
                    }
                    if !message.content.isEmpty {
                        result.append(Self(id: message.id, targetID: message.id, partID: nil, kind: .reply,
                            title: message.incomplete == true ? "未完成的回复" : "回复",
                            preview: String(DSChatControlText.assistantDisplay(message.content).prefix(180)),
                            number: snapshot.stepNumbers[message.id], isCurrent: currentTargets.contains(message.id)))
                    }
                }
            case .tool(let activity):
                result.append(tool(activity, snapshot: snapshot))
            case .toolBurst(let activities):
                result.append(contentsOf: activities.map { tool($0, snapshot: snapshot, target: row.id) })
            case .worklog(let group):
                for inner in group.rows {
                    switch inner {
                    case .message(let msg) where msg.role == "assistant" && !msg.reasoning.isEmpty:
                        let id = msg.id + ":thinking"
                        result.append(Self(id: id, targetID: row.id, partID: id, kind: .thinking,
                            title: "思考", preview: String(msg.reasoning.prefix(180)),
                            number: snapshot.stepNumbers[id], isCurrent: currentTargets.contains(row.id)))
                    case .tool(let activity):
                        result.append(tool(activity, snapshot: snapshot, target: row.id))
                    case .toolBurst(let activities):
                        result.append(contentsOf: activities.map { tool($0, snapshot: snapshot, target: row.id) })
                    default:
                        break
                    }
                }
            case .approval(let audit):
                result.append(Self(id: row.id, targetID: audit.id, partID: nil, kind: .approval,
                    title: audit.outcomeLabel, preview: audit.toolName, number: nil, isCurrent: false))
            default: break
            }
        }
        return result
    }
    private static func tool(_ activity: DSHToolActivity, snapshot: ChatTranscriptProjection.Snapshot, target: String? = nil) -> Self {
        let intent = ToolIntentPresenter.present(activity)
        return Self(
            id: "tool-" + activity.id,
            targetID: target ?? "tool-" + activity.id,
            partID: target == nil ? nil : "tool-" + activity.id,
            kind: .tool,
            title: intent.title,
            preview: [intent.outcomeSummary, intent.errorSnippet ?? intent.operation].compactMap { $0 }.joined(separator: " · "),
            number: snapshot.toolStepNumbers[activity.id],
            isCurrent: snapshot.toolStepNumbers[activity.id] != nil
        )
    }
}

struct ChatProcessTimelineView: View {
    let snapshot: ChatTranscriptProjection.Snapshot
    let onLocate: (ChatProcessEntry) -> Void
    @State private var currentOnly = true
    @State private var kind: ChatProcessEntry.Kind?
    private var entries: [ChatProcessEntry] {
        ChatProcessEntry.entries(in: snapshot).filter { (!currentOnly || $0.isCurrent) && (kind == nil || $0.kind == kind) }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("过程范围", selection: $currentOnly) {
                    Text("本轮").tag(true)
                    Text("全部已加载").tag(false)
                }.pickerStyle(.segmented)
                Menu {
                    Button("全部类型") { kind = nil }
                    ForEach(ChatProcessEntry.Kind.allCases, id: \.self) { item in
                        Button(item.rawValue) { kind = item }
                    }
                } label: { Label(kind?.rawValue ?? "类型", systemImage: "line.3.horizontal.decrease") }
                .frame(minWidth: 44, minHeight: 44)
            }.padding(.horizontal)
            List {
                if entries.isEmpty {
                    Text("当前范围暂无已保存的过程记录。运行中的内容仍在会话原位置。")
                        .foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    Button { onLocate(entry) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Text(entry.number.map { String($0) } ?? "—")
                                .font(DS.Font.metaMono).foregroundStyle(.secondary)
                                .frame(minWidth: 24)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(entry.title).font(DS.Font.intentTitle).foregroundStyle(.primary)
                                Text(entry.preview).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.left").foregroundStyle(.secondary).accessibilityHidden(true)
                        }.frame(minHeight: 44)
                    }.buttonStyle(.plain)
                    .accessibilityHint("定位到会话原位置")
                }
            }.listStyle(.plain)
        }
    }
}
