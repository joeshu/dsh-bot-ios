import Foundation

/// One chronological status, separate from token measurements and text layout.
struct ChatStreamStatusPresentation: Equatable {
    let title: String
    let detail: String?
    let isDelayed: Bool

    static func resolve(phase: StreamTurnPhase, silentSeconds: Int, elapsedSeconds: Int,
                        resumed: Bool, showsActivePhase: Bool, toolTitle: String? = nil) -> Self? {
        let silent = max(0, silentSeconds)
        let elapsed = max(0, elapsedSeconds)
        let delayed = silent >= 20
        let title: String
        switch phase {
        case .connecting:
            // A committed step can be followed immediately by chat.done. Avoid
            // briefly inserting a new connection card after the final answer.
            if resumed && elapsed < 1 && !delayed { return nil }
            title = delayed ? "连接耗时较长" : resumed ? "正在继续处理" : "正在连接"
        case .thinking:
            title = delayed ? "仍在思考" : "正在思考"
        case .generating:
            title = delayed ? "等待后续输出" : "正在回复"
        case .preparingTool:
            guard showsActivePhase else { return nil }
            title = toolTitle.map { "准备中 · \($0)" } ?? "正在准备工具"
        case .toolRunning:
            guard showsActivePhase else { return nil }
            title = toolTitle.map { "执行中 · \($0)" } ?? "正在执行工具"
        case .awaitingApproval, .cancelling:
            // Approval and stop controls already own these phases.
            return nil
        }
        guard showsActivePhase || delayed else { return nil }
        let canStall: Bool
        switch phase {
        case .connecting, .thinking, .generating: canStall = true
        default: canStall = false
        }
        let isDelayed = delayed && canStall
        let detail = isDelayed ? "\(silent) 秒无新输出" : elapsed > 0 ? "\(elapsed) 秒" : nil
        return Self(title: title, detail: detail, isDelayed: isDelayed)
    }
}
