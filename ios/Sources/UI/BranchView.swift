import SwiftUI

public struct SessionBranchNode: Identifiable, Equatable, Sendable {
    public let sessionId: String
    public let title: String
    public let forkMessageId: String?
    public let children: [SessionBranchNode]
    public var id: String { sessionId }
}

public struct MessageVersionRecord: Identifiable, Equatable, Sendable {
    public let id: String
    public let versionIndex: Int
    public let content: String
    public let isActive: Bool
}

/// Organizer branches are an index, not the transcript used by the chat runtime.
public struct BranchView: View {
    @Environment(\.dismiss) private var dismiss
    let host: LocalAgentHost
    let rootSessionId: String
    let onSelectBranch: ((String) -> Void)?

    @State private var tree: SessionBranchNode?
    @State private var failed = false
    @State private var retry = 0

    public init(host: LocalAgentHost, rootSessionId: String, onSelectBranch: ((String) -> Void)? = nil) {
        self.host = host
        self.rootSessionId = rootSessionId
        self.onSelectBranch = onSelectBranch
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    if let tree {
                        if tree.sessionId == rootSessionId && tree.children.isEmpty {
                            Label("没有已记录的分支", systemImage: "arrow.triangle.branch")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(rows(tree)) { row in
                                HStack {
                                    Label(row.node.sessionId == rootSessionId ? "当前话题" : row.node.title,
                                          systemImage: row.depth == 0 ? "bubble.left" : "arrow.turn.down.right")
                                    Spacer()
                                    if let onSelectBranch, row.node.sessionId != rootSessionId {
                                        Button("进入") { onSelectBranch(row.node.sessionId) }
                                    }
                                }
                                .padding(.leading, CGFloat(min(row.depth, 5)) * 12)
                            }
                        }
                    } else if failed {
                        Text("未能读取分支记录。").foregroundStyle(.secondary)
                        Button("重新读取") { retry += 1 }
                    } else {
                        ProgressView("正在读取分支记录…")
                    }
                } footer: {
                    Text("分支记录是只读索引，不会切换或改写当前对话。长按用户消息可单独使用「复制到输入框」或「从这里重写」。")
                }
            }
            .navigationTitle("对话分支记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .task(id: retry) {
            failed = false
            let result = await host.fetchBranchTree(sessionId: rootSessionId)
            if !Task.isCancelled {
                tree = result
                failed = result == nil
            }
        }
    }

    private struct BranchRow: Identifiable {
        let node: SessionBranchNode
        let depth: Int
        var id: String { node.id }
    }

    private func rows(_ root: SessionBranchNode) -> [BranchRow] {
        var output: [BranchRow] = []
        var pending = [BranchRow(node: root, depth: 0)]
        var seen = Set<String>()
        while let row = pending.popLast(), output.count < 250 {
            guard seen.insert(row.id).inserted else { continue }
            output.append(row)
            pending.append(contentsOf: row.node.children.reversed().map { BranchRow(node: $0, depth: row.depth + 1) })
        }
        return output
    }
}
