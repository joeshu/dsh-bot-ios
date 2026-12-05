import XCTest
@testable import DSBotStandalone

final class JobOutputBufferTests: XCTestCase {
    func testRepeatedPollingKeepsRecentUnicodeOutputWithinBudget() {
        var buffer = JobOutputBuffer()
        for poll in 0..<300 {
            buffer.append("\(poll): " + String(repeating: "计算👩‍💻", count: 200) + "\n", remoteLoss: false)
            XCTAssertLessThanOrEqual(buffer.text.utf8.count, OutputCut.expandedByteLimit)
            XCTAssertFalse(buffer.text.contains("\u{FFFD}"))
        }
        XCTAssertTrue(buffer.lossy)
        XCTAssertTrue(buffer.text.hasSuffix("299: " + String(repeating: "计算👩‍💻", count: 200) + "\n"))
        XCTAssertFalse(buffer.text.hasPrefix("0: "))
    }

    func testRemoteLossStaysVisibleAcrossLaterSuccessfulPolls() {
        var buffer = JobOutputBuffer()
        buffer.append("first\n", remoteLoss: true)
        buffer.append("second\n", remoteLoss: false)
        XCTAssertEqual(buffer.text, "first\nsecond\n")
        XCTAssertTrue(buffer.lossy)
    }

    func testShortOutputAndEmptyPollPreserveOriginalText() {
        var buffer = JobOutputBuffer()
        let text = "  e\u{301}\r\n\n结束🚀  "
        buffer.append(text, remoteLoss: false)
        buffer.append("", remoteLoss: false)
        XCTAssertEqual(Array(buffer.text.utf8), Array(text.utf8))
        XCTAssertFalse(buffer.lossy)
    }
}
