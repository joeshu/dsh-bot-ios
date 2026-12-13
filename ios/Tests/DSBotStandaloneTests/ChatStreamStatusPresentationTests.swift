import XCTest
@testable import DSBotStandalone

final class ChatStreamStatusPresentationTests: XCTestCase {
    func testFinalStepDoesNotFlashANewConnection() {
        XCTAssertNil(ChatStreamStatusPresentation.resolve(phase: .connecting, silentSeconds: 0,
            elapsedSeconds: 0, resumed: true, showsActivePhase: true))
        XCTAssertNil(ChatStreamStatusPresentation.resolve(phase: .connecting, silentSeconds: 2,
            elapsedSeconds: 2, resumed: true, showsActivePhase: true))
        XCTAssertEqual(ChatStreamStatusPresentation.resolve(phase: .connecting, silentSeconds: 3,
            elapsedSeconds: 3, resumed: true, showsActivePhase: true)?.title, "正在继续处理")
        XCTAssertNotNil(ChatStreamStatusPresentation.resolve(phase: .connecting, silentSeconds: 0,
            elapsedSeconds: 0, resumed: false, showsActivePhase: true))
    }

    func testThinkingDisclosureOwnsTheActiveStatusUntilProgressStalls() {
        XCTAssertNil(ChatStreamStatusPresentation.resolve(phase: .thinking, silentSeconds: 19,
            elapsedSeconds: 60, resumed: false, showsActivePhase: false))
        let stalled = ChatStreamStatusPresentation.resolve(phase: .thinking, silentSeconds: 20,
            elapsedSeconds: 60, resumed: false, showsActivePhase: false)
        XCTAssertEqual(stalled?.title, "仍在思考")
        XCTAssertEqual(stalled?.detail, "20 秒无新输出")
        XCTAssertEqual(stalled?.isDelayed, true)
    }

    func testToolApprovalAndStopDoNotProduceDuplicateStatusRows() {
        let phases: [StreamTurnPhase] = [.preparingTool("python", 12), .toolRunning("python"),
                                       .awaitingApproval("python"), .cancelling]
        for phase in phases {
            XCTAssertNil(ChatStreamStatusPresentation.resolve(phase: phase, silentSeconds: 90,
                elapsedSeconds: 90, resumed: false, showsActivePhase: false))
        }
    }

    func testMissingToolCardStillGetsAQuietPreparingOrRunningState() {
        let preparing = ChatStreamStatusPresentation.resolve(phase: .preparingTool("python", 10),
            silentSeconds: 60, elapsedSeconds: 60, resumed: false, showsActivePhase: true)
        XCTAssertEqual(preparing?.title, "正在准备工具")
        XCTAssertEqual(preparing?.isDelayed, false)
        let running = ChatStreamStatusPresentation.resolve(phase: .toolRunning("python"),
            silentSeconds: 60, elapsedSeconds: 60, resumed: false, showsActivePhase: true)
        XCTAssertEqual(running?.title, "正在执行工具")
        XCTAssertEqual(running?.isDelayed, false)
    }

    func testGeneratingUsesQuietElapsedTimeAndDelayedOutputIsNotAFailure() {
        let active = ChatStreamStatusPresentation.resolve(phase: .generating, silentSeconds: 0,
            elapsedSeconds: 3, resumed: false, showsActivePhase: true)
        XCTAssertEqual(active?.detail, "3 秒")
        XCTAssertEqual(active?.isDelayed, false)
        let waiting = ChatStreamStatusPresentation.resolve(phase: .generating, silentSeconds: 30,
            elapsedSeconds: 40, resumed: false, showsActivePhase: true)
        XCTAssertEqual(waiting?.title, "等待后续输出")
        XCTAssertEqual(waiting?.isDelayed, true)
    }
}
