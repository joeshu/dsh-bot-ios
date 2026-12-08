import XCTest
@testable import DSBotStandalone

final class ChatContinuationCheckpointTests: XCTestCase {
    private typealias Entry = ChatContinuationCheckpoint.Entry

    func testOnlyTheTargetsUserTurnBecomesACheckpoint() {
        let entries: [Entry] = [
            .message(id: "old", isUser: true),
            .tool(id: "old-success", turnID: "old"),
            .message(id: "old-answer", isUser: false),
            .message(id: "current", isUser: true),
            .tool(id: "current-read", turnID: "current"),
            .message(id: "interrupted", isUser: false),
            .tool(id: "current-failure", turnID: "current"),
            .message(id: "next", isUser: true),
            .tool(id: "next-success", turnID: "next")
        ]
        XCTAssertEqual(ChatContinuationCheckpoint.toolIDs(for: "interrupted", in: entries),
                       ["current-read", "current-failure"])
        XCTAssertEqual(ChatContinuationCheckpoint.toolIDs(for: "current", in: entries),
                       ["current-read", "current-failure"])
    }

    func testExactTurnIdentityRejectsLateReceiptsFromOlderTurns() {
        let entries: [Entry] = [
            .message(id: "current", isUser: true),
            .tool(id: "late-old-receipt", turnID: "old"),
            .tool(id: "current-success", turnID: "current"),
            .message(id: "answer", isUser: false)
        ]
        XCTAssertEqual(ChatContinuationCheckpoint.toolIDs(for: "answer", in: entries), ["current-success"])
    }

    func testLegacyMessageIDsWithoutProvenTurnIdentitySupplyNoCheckpoints() {
        let entries: [Entry] = [
            .message(id: "user-history-id", isUser: true),
            .tool(id: "read", turnID: "turn-history-id"),
            .message(id: "answer", isUser: false)
        ]
        XCTAssertTrue(ChatContinuationCheckpoint.toolIDs(for: "answer", in: entries).isEmpty)
        XCTAssertTrue(ChatContinuationCheckpoint.toolIDs(for: "answer", in:
            entries + [.tool(id: "ambiguous", turnID: "different-turn")]).isEmpty)
    }

    func testALoneLateReceiptIsNotMistakenForTheCurrentTurn() {
        let entries: [Entry] = [
            .message(id: "current", isUser: true),
            .tool(id: "old-success", turnID: "old"),
            .message(id: "interrupted", isUser: false)
        ]
        XCTAssertTrue(ChatContinuationCheckpoint.toolIDs(for: "interrupted", in: entries).isEmpty)
    }

    func testPartialOrMissingHistoryDoesNotBorrowCheckpoints() {
        XCTAssertTrue(ChatContinuationCheckpoint.toolIDs(for: "answer", in: [
            .tool(id: "unscoped", turnID: "old"), .message(id: "answer", isUser: false)
        ]).isEmpty)
        XCTAssertTrue(ChatContinuationCheckpoint.toolIDs(for: "missing", in: [
            .message(id: "current", isUser: true), .tool(id: "read", turnID: "current")
        ]).isEmpty)
        XCTAssertTrue(ChatContinuationCheckpoint.toolIDs(for: "answer", in: [
            .message(id: "user", isUser: true), .tool(id: "unknown", turnID: ""),
            .message(id: "answer", isUser: false)
        ]).isEmpty)
        XCTAssertTrue(ChatContinuationCheckpoint.toolIDs(for: "user", in: [.message(id: "user", isUser: true)]).isEmpty)
    }
}
