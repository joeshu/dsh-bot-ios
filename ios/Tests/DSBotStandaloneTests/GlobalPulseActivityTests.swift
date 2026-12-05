import XCTest
@testable import DSBotStandalone

final class GlobalPulseActivityTests: XCTestCase {
    func testQuestionOnlySessionStillHasReturnTarget() {
        let activity = GlobalPulseActivity.select(
            approvalSessionIDs: [], questionSessionIDs: ["bot:question"],
            streamingSessionIDs: [], visibleSessionID: nil)
        XCTAssertEqual(activity, GlobalPulseActivity(sessionID: "bot:question", kind: .question))
        XCTAssertEqual(activity?.requiresDecision, true)
    }

    func testDecisionTakesPriorityOverUnrelatedStreamingSession() {
        let activity = GlobalPulseActivity.select(
            approvalSessionIDs: ["private:approval"], questionSessionIDs: ["other:question"],
            streamingSessionIDs: ["public:stream"], visibleSessionID: nil)
        XCTAssertEqual(activity, GlobalPulseActivity(sessionID: "private:approval", kind: .approval))
    }

    func testViewingOneChatDoesNotHideAnotherChatsPendingDecision() {
        let activity = GlobalPulseActivity.select(
            approvalSessionIDs: ["current", "other:approval"], questionSessionIDs: [],
            streamingSessionIDs: ["current"], visibleSessionID: "current")
        XCTAssertEqual(activity, GlobalPulseActivity(sessionID: "other:approval", kind: .approval))
    }

    func testVisibleSessionIsSuppressedAcrossEveryActivityKind() {
        XCTAssertNil(GlobalPulseActivity.select(
            approvalSessionIDs: ["current"], questionSessionIDs: ["current"],
            streamingSessionIDs: ["current"], visibleSessionID: "current"))
    }

    func testOtherQuestionPrecedesStreamingWhenVisibleApprovalIsAlreadyOpen() {
        let activity = GlobalPulseActivity.select(
            approvalSessionIDs: ["current"], questionSessionIDs: ["question"],
            streamingSessionIDs: ["stream"], visibleSessionID: "current")
        XCTAssertEqual(activity, GlobalPulseActivity(sessionID: "question", kind: .question))
    }

    func testStreamingActivityCanBeDismissedAndIdleHasNoTarget() {
        let activity = GlobalPulseActivity.select(
            approvalSessionIDs: [], questionSessionIDs: [],
            streamingSessionIDs: ["stream"], visibleSessionID: nil)
        XCTAssertEqual(activity?.sessionID, "stream")
        XCTAssertEqual(activity?.requiresDecision, false)
        XCTAssertNil(GlobalPulseActivity.select(
            approvalSessionIDs: [], questionSessionIDs: [], streamingSessionIDs: [], visibleSessionID: nil))
    }
}
