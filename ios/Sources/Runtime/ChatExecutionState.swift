import Foundation

/// Presentation of independent executions; unknown receipts remain unknown.
enum ChatToolExecutionState: String, Equatable {
    case preparing, awaitingApproval, running, succeeded, failed, cancelled, unknown
    init(phase: String) {
        switch phase {
        case "preparing": self = .preparing
        case "awaitingApproval", "awaiting-approval": self = .awaitingApproval
        case "started": self = .running
        case "completed": self = .succeeded
        case "failed": self = .failed
        case "cancelled": self = .cancelled
        default: self = .unknown
        }
    }
    var icon: String {
        switch self {
        case .preparing: return "ellipsis.circle"
        case .awaitingApproval: return "hand.raised"
        case .running: return "clock"
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle"
        case .cancelled: return "stop.circle"
        case .unknown: return "questionmark.circle"
        }
    }
}

enum ChatTurnExecutionState: Equatable {
    case idle, queued, connecting, running, awaitingInput, awaitingApproval, cancelling
    case completed, cancelled, failed, interrupted
}

/// A segment can be sealed before its durable receipt. Sync is independent of execution.
enum ChatSegmentPersistenceState: Equatable { case streaming, sealed, committed }
enum ChatRecordSyncState: Equatable { case current, recovering, historyPending }

struct ChatExecutionSummary: Equatable {
    let turn: ChatTurnExecutionState
    let sync: ChatRecordSyncState
    let runningTools: Int
    let unknownTools: Int

    init(streaming: Bool, phase: StreamTurnPhase?, tools: [DSHToolActivity], approvals: Int = 0,
         questions: Int = 0, queued: Bool = false, recovering: Bool = false,
         historyPending: Bool = false, cancelled: Bool = false, interrupted: Bool = false,
         failed: Bool = false, hasReply: Bool = false) {
        runningTools = tools.filter { ChatToolExecutionState(phase: $0.phase) == .running }.count
        unknownTools = tools.filter { ChatToolExecutionState(phase: $0.phase) == .unknown }.count
        sync = recovering ? .recovering : historyPending ? .historyPending : .current
        if phase == .cancelling && streaming { turn = .cancelling }
        else if approvals > 0 { turn = .awaitingApproval }
        else if questions > 0 { turn = .awaitingInput }
        else if streaming { turn = phase == .connecting ? .connecting : .running }
        else if interrupted { turn = .interrupted }
        else if failed { turn = .failed }
        else if cancelled { turn = .cancelled }
        else if queued { turn = .queued }
        else if hasReply { turn = .completed }
        else { turn = .idle }
    }
}

extension ChatMessageItem {
    var presentationPersistence: ChatSegmentPersistenceState {
        sequence == nil ? .sealed : .committed
    }
}

extension StreamingSegment {
    var presentationPersistence: ChatSegmentPersistenceState {
        switch kind {
        case .thinking(_, let complete, _), .text(_, _, _, let complete):
            return complete ? .sealed : .streaming
        case .toolGroup: return .sealed
        }
    }
}
