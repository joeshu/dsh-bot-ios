import XCTest
@testable import DSBotStandalone

/// C-7: Unit tests covering DesignSystem 4.0 deep optimization invariants.
final class ChatDeepOptimizationTests: XCTestCase {
    func testOrderedRecentModelsDeduplicatesAndPreservesSelectionFirst() {
        let models = ChatSessionUIProjection.orderedRecentModels(
            selectedModel: "deepseek-chat",
            fallbacks: ["deepseek-chat", "deepseek-reasoner", "deepseek-chat", ""]
        )
        XCTAssertEqual(models, ["deepseek-chat", "deepseek-reasoner"])

        let custom = ChatSessionUIProjection.orderedRecentModels(
            selectedModel: "claude-sonnet-4",
            fallbacks: ["deepseek-chat", "deepseek-reasoner"]
        )
        XCTAssertEqual(custom, ["claude-sonnet-4", "deepseek-chat", "deepseek-reasoner"])
    }

    func testTopFloatingPillPriorityIsMutuallyExclusive() {
        XCTAssertEqual(
            ChatSessionUIProjection.activeTopPill(
                isLocatingStep: true, hasSteps: true,
                showsLiveTelemetry: true, isStreaming: true, hasOutline: true
            ),
            .locating
        )
        XCTAssertEqual(
            ChatSessionUIProjection.activeTopPill(
                isLocatingStep: false, hasSteps: true,
                showsLiveTelemetry: true, isStreaming: true, hasOutline: true
            ),
            .telemetry
        )
        XCTAssertEqual(
            ChatSessionUIProjection.activeTopPill(
                isLocatingStep: false, hasSteps: false,
                showsLiveTelemetry: false, isStreaming: false, hasOutline: true
            ),
            .outline
        )
        XCTAssertEqual(
            ChatSessionUIProjection.activeTopPill(
                isLocatingStep: false, hasSteps: false,
                showsLiveTelemetry: true, isStreaming: false, hasOutline: false
            ),
            .none
        )
    }

    func testToolIntentUTF8PrefixNeverSplitsMultiByteCharacters() {
        let cjk = String(repeating: "中文测试🚀", count: 100) // ~1,600 UTF-8 bytes
        let clipped = ToolIntentPresenter.utf8Prefix(cjk, maxBytes: 512)
        XCTAssertLessThanOrEqual(clipped.utf8.count, 512)
        XCTAssertGreaterThan(clipped.utf8.count, 500)
        // Re-encoding must remain valid UTF-8 with no replacement characters
        XCTAssertFalse(clipped.contains("\u{FFFD}"))
    }

    func testCompactDurationFormattingConsistency() {
        XCTAssertEqual(ToolIntentPresenter.formatCompactDuration(ms: 0), "0ms")
        XCTAssertEqual(ToolIntentPresenter.formatCompactDuration(ms: 125), "125ms")
        XCTAssertEqual(ToolIntentPresenter.formatCompactDuration(ms: 1_450), "1.4s")
        XCTAssertEqual(ToolIntentPresenter.formatCompactDuration(ms: 1_500), "1.5s")
    }
}
