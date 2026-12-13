import Foundation
import XCTest
@testable import DSBotStandalone

final class ChatTimelineOrderingTests: XCTestCase {
    func testNavigationUsesCallOrderAndWrapsOnlyRealFailures() {
        func receipt(_ sequence: Int, _ phase: String, _ result: String = "") -> DSHToolActivity {
            DSHToolActivity(id: String(sequence), callId: String(sequence), sessionId: "bot", turnId: "turn",
                            toolName: "read", phase: phase, arguments: "", result: result,
                            timestamp: Date(timeIntervalSince1970: Double(10 - sequence)), callSequence: sequence)
        }
        let blocked = receipt(2, "failed", "Error: 故障恢复只生成文字：本次工具未执行以防重复副作用。")
        let navigation = ChatTranscriptProjection.ToolNavigation([
            receipt(4, "completed"), blocked, receipt(3, "failed"), receipt(1, "failed")
        ])
        XCTAssertEqual(navigation.records.map(\.id), ["1", "2", "3", "4"])
        XCTAssertEqual(navigation.positions["tool-3"], 2)
        XCTAssertEqual(navigation.failureCount, 2)
        XCTAssertEqual(navigation.blocked, [1])
        XCTAssertEqual(navigation.nextFailure, [2, 2, 0, 0])
        XCTAssertEqual(ChatTranscriptProjection.ToolNavigation([blocked]).nextFailure, [nil])
        XCTAssertEqual(ChatTranscriptProjection.ToolNavigation([receipt(1, "failed")]).nextFailure, [0])
        XCTAssertTrue(ChatTranscriptProjection.ToolNavigation([]).nextFailure.isEmpty)
    }

    private func key(_ id: String, _ sequence: Int?, _ timestamp: TimeInterval) -> ChatTimelineOrdering.Key {
        .init(id: id, sequence: sequence, timestamp: Date(timeIntervalSince1970: timestamp))
    }

    private func order(_ rows: [ChatTimelineOrdering.Key]) -> [String] {
        ChatTimelineOrdering.ordered(rows) { $0 }.map(\.id)
    }

    func testMixedRowsHaveDeterministicOrderingWhenTheClockMovesBackward() {
        let first = key("persisted-first", 1, 30)
        let second = key("persisted-second", 2, 10)
        let pending = key("temporary", nil, 20)
        let expected = ["temporary", "persisted-first", "persisted-second"]
        XCTAssertEqual(order([first, second, pending]), expected)
        XCTAssertEqual(order([pending, first, second]), expected)
        XCTAssertEqual(order([second, pending, first]), expected)
    }

    func testTemporaryRowsAreInterleavedAndTiesAreStable() {
        let rows = [
            key("z-live", nil, 2), key("next", 9, 3), key("a-live", nil, 2),
            key("earliest", nil, 0), key("existing", 1, 1), key("equal", nil, 3),
        ]
        XCTAssertEqual(order(rows), ["earliest", "existing", "a-live", "z-live", "next", "equal"])
        XCTAssertEqual(order(Array(rows.reversed())), order(rows))
    }

    func testEqualDurableSequenceUsesTimestampAndIdentity() {
        XCTAssertEqual(order([key("b", 7, 3), key("a", 7, 3), key("early", 7, 2)]), ["early", "a", "b"])
        XCTAssertEqual(order([]), [])
    }
}
