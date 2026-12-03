import XCTest
@testable import DSBotStandalone

final class ChatStreamLedgerTests: XCTestCase {
    func testMissingBatchDoesNotJoinNoncontiguousTextAndCheckpointHealsIt() {
        var ledger = ChatStreamLedger()
        XCTAssertEqual(ledger.receive(version: 1, index: 1), .apply)
        XCTAssertEqual(ledger.receive(version: 1, index: 1), .duplicate)
        XCTAssertEqual(ledger.receive(version: 1, index: 3), .hold)
        XCTAssertEqual(ledger.receive(version: 1, index: 4), .hold)
        XCTAssertFalse(ledger.canCommit(version: 1, through: 3))
        XCTAssertTrue(ledger.canCommit(version: 1, through: 4))
        XCTAssertEqual(ledger.receive(version: 1, index: 5), .apply)
        XCTAssertTrue(ledger.shouldReconcile(version: 1, through: 5))
    }

    func testPresentationDoesNotAdvanceDiskCheckpointUntilReceipt() {
        var cursor = ChatDurabilityCursor()
        cursor.record(sequence: 5, content: 120, reasoning: 60)
        cursor.record(sequence: 8, content: 200, reasoning: 100)
        XCTAssertEqual(cursor.content, 0)
        XCTAssertTrue(cursor.acknowledge(through: 6))
        XCTAssertEqual(cursor.content, 120)
        XCTAssertEqual(cursor.reasoning, 60)
        XCTAssertFalse(cursor.acknowledge(through: 5))
        XCTAssertTrue(cursor.acknowledge(through: 8))
        XCTAssertEqual(cursor.content, 200)
    }

    func testRecoveryTailClipsAtUTF8BoundariesAndIsBoundedAcrossSmallChunks() {
        var tail = ChatRecoveryTail(capacity: 12)
        for _ in 0..<10_000 { tail.append("汉🌱") }
        XCTAssertEqual(tail.snapshot(maxBytes: 0), "")
        XCTAssertEqual(tail.snapshot(maxBytes: 5), "🌱")
        XCTAssertLessThanOrEqual(tail.snapshot(maxBytes: 100).utf8.count, 12)
        XCTAssertFalse(tail.snapshot(maxBytes: 100).contains("�"))
    }
}
