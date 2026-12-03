import Foundation
import XCTest
@testable import DSBotStandalone

final class ChatTrajectoryProjectionTests: XCTestCase {
    private func tool(_ id: String, call: Int, result: Int) -> DSHToolActivity {
        DSHToolActivity(id: id, callId: id, sessionId: "session", turnId: "turn",
                        toolName: "read", phase: "completed", arguments: "", result: "",
                        timestamp: Date(timeIntervalSince1970: Double(result)), sequence: result, callSequence: call)
    }

    func testEarlierCallStaysFirstWhenItsResultArrivesLater() {
        let steps = ChatTrajectoryProjection.steps([tool("a", call: 1, result: 9), tool("b", call: 2, result: 4)],
                                                   numbers: [:])
        XCTAssertEqual(steps.map(\.id), ["a", "b"])
        XCTAssertEqual(steps.map(\.number), [1, 2])
    }

    func testSharedNumberingAndUnmatchedRecordsDoNotCreateConflictingLabels() {
        let steps = ChatTrajectoryProjection.steps([
            tool("last", call: 1, result: 6), tool("legacy", call: 2, result: 5),
            tool("group1", call: 3, result: 7), tool("group2", call: 4, result: 8),
        ], numbers: ["group1": 2, "group2": 2, "last": 5])
        XCTAssertEqual(steps.map(\.id), ["group1", "legacy", "group2", "last"])
        XCTAssertEqual(steps.map(\.number), [2, nil, 2, 5])
    }
}
