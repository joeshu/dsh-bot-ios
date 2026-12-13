import XCTest
@testable import DSBotStandalone

final class ChatThinkingPresentationTests: XCTestCase {
    func testInlineCountsKeepUnitsAndDoNotRoundUp() {
        XCTAssertEqual(ChatThinkingPresentation.inlineCount(958), "958 字")
        XCTAssertEqual(ChatThinkingPresentation.inlineCount(1000), "1k 字")
        XCTAssertEqual(ChatThinkingPresentation.inlineCount(2399), "2.3k 字")
        XCTAssertEqual(ChatThinkingPresentation.inlineCount(9999), "9.9k 字")
        XCTAssertEqual(ChatThinkingPresentation.inlineCount(26000), "2.6 万字")
    }

    func testLongSingleThoughtKeepsOnlyBoundedLatestPreviewWithoutChangingSource() {
        let source = String(repeating: "持续检查流式会话的状态。", count: 5_000) + "最终检查点：继续正文。"
        XCTAssertGreaterThan(source.count, 50_000)
        let preview = ChatThinkingPresentation.preview(source, knownByteCount: source.utf8.count)
        XCTAssertTrue(preview.isTail)
        XCTAssertLessThanOrEqual(preview.text.utf8.count, ChatThinkingPresentation.previewByteLimit)
        XCTAssertTrue(preview.text.hasSuffix("最终检查点：继续正文。"))
        XCTAssertTrue(source.hasSuffix(preview.text))
        XCTAssertGreaterThan(source.count, 50_000, "Inline clipping must never replace the full source")
    }

    func testTailBoundaryPreservesChineseAndEmojiScalars() {
        for ending in ["思考", "🌱", "👨‍👩‍👧‍👦", "e\u{301}"] {
            let source = String(repeating: ending, count: 3_000) + "最近一步"
            let preview = ChatThinkingPresentation.preview(source)
            XCTAssertTrue(preview.isTail)
            XCTAssertFalse(preview.text.contains("�"))
            XCTAssertTrue(preview.text.hasSuffix("最近一步"))
            XCTAssertLessThanOrEqual(preview.text.utf8.count, ChatThinkingPresentation.previewByteLimit)
        }
    }

    func testShortAndBoundaryThoughtsStayWhole() {
        for source in ["", "接着验证缓存。", String(repeating: "a", count: 1_800)] {
            let preview = ChatThinkingPresentation.preview(source)
            XCTAssertEqual(preview.text, source)
            XCTAssertFalse(preview.isTail)
        }
        let source = String(repeating: "a", count: 1_801)
        XCTAssertEqual(ChatThinkingPresentation.preview(source).text.utf8.count, 1_800)
        XCTAssertTrue(ChatThinkingPresentation.preview(source).isTail)
    }

    func testCompactCountStaysQuietAcrossTokenUpdatesButExactCountIsAvailable() {
        XCTAssertEqual(ChatThinkingPresentation.compactCount(50_000), "5 万字")
        XCTAssertEqual(ChatThinkingPresentation.compactCount(56_001), "5.6 万字")
        XCTAssertEqual(ChatThinkingPresentation.compactCount(56_999), "5.6 万字")
        XCTAssertEqual(ChatThinkingPresentation.compactCount(60_000), "6 万字")
        XCTAssertEqual(ChatThinkingPresentation.compactCount(-5), ChatThinkingPresentation.exactCount(0))
        XCTAssertEqual(ChatThinkingPresentation.compactCount(9_999), ChatThinkingPresentation.exactCount(9_999))
        XCTAssertNotEqual(ChatThinkingPresentation.exactCount(56_001), ChatThinkingPresentation.exactCount(56_999))
    }
}
