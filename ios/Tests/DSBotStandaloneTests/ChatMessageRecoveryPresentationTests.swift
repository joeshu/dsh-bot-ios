import XCTest
@testable import DSBotStandalone

final class ChatMessageRecoveryPresentationTests: XCTestCase {
    func testRetryThatFailsAgainStillOffersContinuation() {
        let state = ChatMessageRecoveryPresentation(
            isAssistant: true, isTail: true, isStreaming: false,
            incomplete: true, reasoningOnly: false, retried: true, recoveryInDock: false)
        XCTAssertTrue(state.showsIncomplete)
        XCTAssertTrue(state.offersContinuation)
        XCTAssertTrue(state.showsRetryReceipt)
    }

    func testActiveRetryOrDockOwnsRecoveryWithoutDuplicateMessageAction() {
        for streaming in [false, true] {
            for dock in [false, true] where streaming || dock {
                let state = ChatMessageRecoveryPresentation(
                    isAssistant: true, isTail: true, isStreaming: streaming,
                    incomplete: true, reasoningOnly: true, retried: false, recoveryInDock: dock)
                XCTAssertFalse(state.showsIncomplete)
                XCTAssertFalse(state.offersContinuation)
            }
        }
    }

    func testHistoricalRetryRemainsReceiptAfterContinuation() {
        let state = ChatMessageRecoveryPresentation(
            isAssistant: true, isTail: false, isStreaming: false,
            incomplete: true, reasoningOnly: false, retried: true, recoveryInDock: false)
        XCTAssertFalse(state.showsIncomplete)
        XCTAssertFalse(state.offersContinuation)
        XCTAssertTrue(state.showsRetryReceipt)
    }

    func testReasoningOnlyTailCanContinueButUserAndCompleteReplyCannot() {
        let reasoning = ChatMessageRecoveryPresentation(
            isAssistant: true, isTail: true, isStreaming: false,
            incomplete: false, reasoningOnly: true, retried: false, recoveryInDock: false)
        XCTAssertTrue(reasoning.offersContinuation)
        for assistant in [false, true] {
            let settled = ChatMessageRecoveryPresentation(
                isAssistant: assistant, isTail: true, isStreaming: false,
                incomplete: false, reasoningOnly: false, retried: false, recoveryInDock: false)
            XCTAssertFalse(settled.offersContinuation)
            XCTAssertFalse(settled.showsIncomplete)
        }
    }
}
