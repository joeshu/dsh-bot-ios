import XCTest
@testable import DSBotStandalone

final class ChatContinuationCheckpointTests: XCTestCase {
    private func receipt(_ id: String, transportTurn: String, checkpointTurn: Int?) -> DSHToolActivity {
        DSHToolActivity(id: id, callId: id, sessionId: "bot", turnId: transportTurn,
                        toolName: "read", phase: "completed", arguments: "", result: "",
                        timestamp: Date(), sequence: 80, callSequence: 72, checkpointTurn: checkpointTurn)
    }

    func testLiveAndHistoryReceiptsShareTheDurableCheckpoint() throws {
        let message = try JSONDecoder().decode(ChatMessageItem.self, from: Data("""
        {"id":"generated-by-dsh","sessionId":"bot","role":"user","content":"Continue","reasoning":"",
         "timestamp":0,"sequence":65,"checkpointTurn":63}
        """.utf8))
        let receipts = [
            receipt("late-old", transportTurn: "dsh-history-1", checkpointTurn: 14),
            receipt("live", transportTurn: "native-turn-uuid", checkpointTurn: 63),
            receipt("history", transportTurn: "dsh-history-2", checkpointTurn: 63),
            receipt("unscoped", transportTurn: "generated-by-dsh", checkpointTurn: nil),
            receipt("later", transportTurn: "dsh-history-3", checkpointTurn: 90),
        ]
        XCTAssertEqual(ChatContinuationCheckpoint.toolIDs(for: message.checkpointTurn, in: receipts), ["live", "history"])
    }

    func testHistoryWithoutTurnAssociationDoesNotBorrowReceipts() {
        let receipts = [receipt("unscoped", transportTurn: "history", checkpointTurn: nil),
                        receipt("other", transportTurn: "native-turn", checkpointTurn: 7)]
        XCTAssertTrue(ChatContinuationCheckpoint.toolIDs(for: nil, in: receipts).isEmpty)
        XCTAssertTrue(ChatContinuationCheckpoint.toolIDs(for: 1, in: receipts).isEmpty)
    }

    func testTextOnlyRetryReceiptRecognizesTheActualErrorEnvelope() {
        let blocked = DSHToolActivity(id: "blocked", callId: "c1", sessionId: "bot", turnId: "turn",
            toolName: "python_exec", phase: "failed", arguments: "{}",
            result: "Error: 故障恢复只生成文字：本次工具未执行以防重复副作用。", timestamp: Date())
        let realFailure = DSHToolActivity(id: "failed", callId: "c2", sessionId: "bot", turnId: "turn",
            toolName: "python_exec", phase: "failed", arguments: "{}",
            result: "Error: Python process exited with status 1", timestamp: Date())
        let nonFailure = DSHToolActivity(id: "completed", callId: "c3", sessionId: "bot", turnId: "turn",
            toolName: "python_exec", phase: "completed", arguments: "{}",
            result: "故障恢复只生成文字（历史说明）", timestamp: Date())
        XCTAssertTrue(blocked.wasBlockedByTextOnlyRetry)
        XCTAssertEqual(blocked.phaseLabel, "未执行 · 文字重试")
        XCTAssertFalse(realFailure.wasBlockedByTextOnlyRetry)
        XCTAssertFalse(nonFailure.wasBlockedByTextOnlyRetry)
    }
}
