import XCTest
@testable import DSBotStandalone

final class StreamingPresentationTests: XCTestCase {
    func testUnfinishedCodeUsesMonospacedTailWithoutLosingLeadingWhitespace() {
        let source = "````swift\n  let 文本 = \"✅\"\n  ```"
        XCTAssertEqual(
            StreamingMarkdownPresentation.classify(source),
            .code(.init(language: "swift", body: "  let 文本 = \"✅\"\n  ```"))
        )
        XCTAssertEqual(StreamingMarkdownPresentation.classify("~~~\n"), .code(.init(language: "", body: "")))
        XCTAssertEqual(StreamingMarkdownPresentation.classify("```inline```"), .inline("```inline```"))
    }

    func testLongUnfinishedTextIsNotTruncated() {
        let text = String(repeating: "长段落🙂 ", count: 1000)
        XCTAssertEqual(StreamingMarkdownPresentation.classify(text), .plain(text))
    }

    func testLiveCodeCopyUsesTheCompleteSourceBeyondPreviewLimits() {
        let body = (1...1200).map { "  let 值\($0) = \"🙂 e\u{301}\"\t" }.joined(separator: "\n") + "\n"
        let source = "````swift\n" + body
        guard case .code(let preview) = StreamingMarkdownPresentation.classify(source) else {
            XCTFail("Expected an open code fence"); return
        }
        XCTAssertTrue(preview.hasOmittedPrefix)
        XCTAssertLessThan(preview.body.utf8.count, body.utf8.count)
        XCTAssertEqual(StreamingMarkdownPresentation.fullCodeBody(in: source), body)
        XCTAssertEqual(StreamingMarkdownPresentation.fullCodeBody(in: source + "````\nAfter code"), body)
    }

    func testFullCodeCopyPreservesWhitespaceAndOnlyStripsAValidClosingFence() {
        let body = "  leading 🙂\r\n\tindented\r\n```\r\n````suffix\r\n~~~~\r\n    ````\r\n  \r\n"
        XCTAssertEqual(StreamingMarkdownPresentation.fullCodeBody(in: "````swift\r\n" + body), body)
        XCTAssertEqual(StreamingMarkdownPresentation.fullCodeBody(in: "````swift\r\n" + body + "   `````\t\r\n"), body)
        XCTAssertEqual(StreamingMarkdownPresentation.fullCodeBody(in: "~~~\r\n  x\r\n~~~"), "  x\r\n")
        XCTAssertEqual(StreamingMarkdownPresentation.fullCodeBody(in: "```swift"), "")
        XCTAssertEqual(StreamingMarkdownPresentation.fullCodeBody(in: "~~~\n"), "")
        XCTAssertNil(StreamingMarkdownPresentation.fullCodeBody(in: "```inline```"))
        XCTAssertNil(StreamingMarkdownPresentation.fullCodeBody(in: "ordinary text\n```swift\ncode"))
    }

    func testBoundedCodeLineNumbersAreExactOrExplicitlyUnknown() {
        let smallBody = (1...100).map { "line \($0)" }.joined(separator: "\n")
        guard case .code(let small) = StreamingMarkdownPresentation.classify("```\n" + smallBody) else {
            XCTFail("Expected a bounded code preview"); return
        }
        XCTAssertTrue(small.hasOmittedPrefix)
        XCTAssertTrue(small.hasExactLineNumbers)
        XCTAssertEqual(small.startLine, 65)

        let largeBody = String(repeating: String(repeating: "字", count: 100) + "\n", count: 1000)
        guard case .code(let large) = StreamingMarkdownPresentation.classify("```\n" + largeBody) else {
            XCTFail("Expected a bounded giant code preview"); return
        }
        XCTAssertTrue(large.hasOmittedPrefix)
        XCTAssertFalse(large.hasExactLineNumbers, "Never label the suffix using a guessed start line")
        XCTAssertLessThanOrEqual(large.body.split(separator: "\n", omittingEmptySubsequences: false).count, 36)
    }

    @MainActor
    func testSplitCRLFAndFenceStayStableWithoutChangingCopyText() {
        let state = StreamingTurnState()
        state.begin(sessionId: "fixture")
        let deltas = ["标题\r", "\n\r", "\n`", "``swift\r", "\n  print(42)\r", "\n```\r", "\n"]
        for delta in deltas { state.appendContent(delta) }
        XCTAssertEqual(state.content, deltas.joined())
        XCTAssertEqual(state.stableBlocks, ["标题", "```swift\n  print(42)\n```"])
        guard case .text(let raw, let blocks, let tail, false)? = state.segments.last?.kind else {
            XCTFail("Expected one active text segment"); return
        }
        XCTAssertEqual(raw, deltas.joined())
        XCTAssertEqual(blocks, state.stableBlocks)
        XCTAssertTrue(tail.isEmpty)
    }

    @MainActor
    func testRapidDeltasRetainExactGiantOpenFenceAndSealOnce() {
        let state = StreamingTurnState()
        state.begin(sessionId: "rapid")
        let line = "  " + String(repeating: "let 值 = 42; ", count: 20)
        let repetitions = 400
        state.appendContent("~~~swift\n")
        for _ in 0..<repetitions {
            state.appendContent(line)
            state.appendContent("\n")
        }
        let source = "~~~swift\n" + String(repeating: line + "\n", count: repetitions)
        XCTAssertEqual(state.contentByteCount, source.utf8.count)
        XCTAssertTrue(state.content.utf8.elementsEqual(source.utf8))
        XCTAssertTrue(state.stableBlocks.isEmpty)
        XCTAssertTrue(state.liveTail.utf8.elementsEqual(source.dropLast().utf8))

        state.appendContent("~~~\n")
        XCTAssertEqual(state.stableBlocks, [source + "~~~"])
        XCTAssertEqual(state.liveTail, "")
        state.sealLastSegmentIfNeeded()
        state.sealLastSegmentIfNeeded()
        guard case .text(let raw, let blocks, let tail, true)? = state.segments.last?.kind else {
            XCTFail("Expected a sealed text segment"); return
        }
        XCTAssertEqual(blocks, [source + "~~~"])
        XCTAssertTrue(tail.isEmpty)
        XCTAssertEqual(raw, source + "~~~\n")
    }

    @MainActor
    func testSingleParserPreservesOrderedSegmentsAndDoesNotCarryFenceAcrossTools() {
        let state = StreamingTurnState()
        state.begin(sessionId: "interleaved")
        state.appendReasoning("e")
        state.appendReasoning("\u{301}")
        state.appendContent("  ```swift\r\n  a")
        state.recordToolCall(callId: "call-a")
        state.recordToolCall(callId: "call-b")
        state.appendReasoning("next")
        state.appendContent("\r\n## heading\r")
        state.appendContent("\n🙂")
        state.recordToolCall(callId: "call-a") // update, not a second chronological event
        XCTAssertEqual(state.segments.count, 5)
        XCTAssertEqual(state.segments[0].characterCount, "e\u{301}".count)
        guard case .thinking(_, true, _) = state.segments[0].kind,
              case .text(let earlier, _, _, true) = state.segments[1].kind,
              case .toolGroup(let ids) = state.segments[2].kind,
              case .thinking("next", true, _) = state.segments[3].kind,
              case .text(let later, let blocks, let tail, false) = state.segments[4].kind else {
            XCTFail("Unexpected chronological segments"); return
        }
        XCTAssertEqual(earlier, "  ```swift\r\n  a")
        XCTAssertEqual(ids, ["call-a", "call-b"])
        XCTAssertEqual(later, "\r\n## heading\r\n🙂")
        XCTAssertEqual(blocks, ["## heading"])
        XCTAssertEqual(tail, "🙂")
        XCTAssertEqual(state.reasoningByteCount, "e\u{301}next".utf8.count)
        XCTAssertTrue(state.content.utf8.elementsEqual((earlier + later).utf8))
        state.reset()
        XCTAssertEqual(state.contentByteCount, 0)
        XCTAssertEqual(state.reasoningByteCount, 0)
        XCTAssertEqual(state.bytesPerSecond, 0)
        XCTAssertTrue(state.segments.isEmpty)
    }
}

final class LongConversationPresentationTests: XCTestCase {
    @MainActor
    func testEscapedAndInlinePipesAreNotExtraTableColumns() {
        XCTAssertEqual(DSMarkdownText.splitTableRow(#"| 字段 | a\|b | `x|y` |"#), ["字段", "a|b", "`x|y`"])
        XCTAssertEqual(DSMarkdownText.splitTableRow("名称 || 数值 |"), ["名称", "", "数值"])
        XCTAssertEqual(DSMarkdownText.splitTableRow(#"| 结尾\|"#), ["结尾|"])
        XCTAssertTrue(DSMarkdownText.isTableSeparator("| :--- | ---: |"))
        XCTAssertFalse(DSMarkdownText.isTableSeparator("| x | --- |"))
    }

    @MainActor
    func testRepeatWarningIsBoundedAndNeverRemovesReasoning() {
        let state = StreamingTurnState()
        state.begin(sessionId: "s", turnId: "t")
        let repeated = String(repeating: String(repeating: "检查", count: 32) + "\n", count: 1024)
        state.appendReasoning(repeated)
        XCTAssertTrue(state.segments.last?.possibleRepetition == true)
        XCTAssertEqual(state.reasoning, repeated)
        state.recordToolCall(callId: "read")
        state.appendReasoning("下一阶段")
        XCTAssertFalse(state.segments.last?.possibleRepetition == true)
        XCTAssertEqual(state.reasoning, repeated + "下一阶段")
        XCTAssertFalse(StreamingTurnState.repetitiveReasoningTail(String(repeating: "长段文字", count: 6000)))
    }

    func testLongProseAndOpenFenceRemainDistinct() {
        let paragraph = String(repeating: "完整文本🙂", count: 12000)
        XCTAssertEqual(StreamingMarkdownPresentation.classify(paragraph), .plain(paragraph))
        guard case .code(let code) = StreamingMarkdownPresentation.classify("   ~~~swift\n" + paragraph)
        else { return XCTFail("Expected an indented code fence") }
        XCTAssertTrue(code.hasOmittedPrefix)
        XCTAssertEqual(code.language, "swift")
    }
}
