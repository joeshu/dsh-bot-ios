import Foundation
import Combine
import XCTest
@testable import DSBotStandalone

final class StreamingEngineV2Tests: XCTestCase {
    @MainActor
    func testLongListBlockquoteAndSetextHeadingStayCoherentInSegmentParser() {
        let state = StreamingTurnState()
        state.begin(sessionId: "s-fsm", turnId: "t-fsm")

        for idx in 1...12 {
            state.appendContent("- List item \(idx)\n")
        }
        // Before blank line, list should remain one cohesive tail block rather than splitting at line 6.
        XCTAssertTrue(state.stableBlocks.isEmpty)

        state.appendContent("\n")
        XCTAssertEqual(state.stableBlocks.count, 1)
        XCTAssertTrue(state.stableBlocks[0].contains("- List item 1"))
        XCTAssertTrue(state.stableBlocks[0].contains("- List item 12"))

        for idx in 1...8 {
            state.appendContent("> Quote line \(idx)\n")
        }
        XCTAssertEqual(state.stableBlocks.count, 1)
        state.appendContent("\n")
        XCTAssertEqual(state.stableBlocks.count, 2)
        XCTAssertTrue(state.stableBlocks[1].contains("> Quote line 8"))

        state.appendContent("Section Title\n")
        state.appendContent("-------------\n")
        XCTAssertEqual(state.stableBlocks.count, 3)
        XCTAssertEqual(state.stableBlocks[2], "Section Title\n-------------")

        state.appendContent("##### Level 5 Heading\n")
        XCTAssertEqual(state.stableBlocks.count, 4)
        XCTAssertEqual(state.stableBlocks[3], "##### Level 5 Heading")
    }

    @MainActor
    func testFencedSkillTagDoesNotTriggerControlMarkerFiltering() {
        let state = StreamingTurnState()
        state.begin(sessionId: "s-fence", turnId: "t-fence")
        state.appendContent("Here is an example:\n```xml\n<skill name=\"demo\">body</skill>\n```\nDone.\n")

        guard let segment = state.segments.last else {
            XCTFail("Expected text segment")
            return
        }
        XCTAssertFalse(segment.containsControlMarkers)
        let rendered = DSChatControlText.assistantDisplay(
            state.content,
            live: false,
            knownToContainControlMarkers: segment.containsControlMarkers
        )
        XCTAssertTrue(rendered.contains("<skill name=\"demo\">body</skill>"))

        let unfenced = StreamingTurnState()
        unfenced.begin(sessionId: "s-unfenced", turnId: "t-unfenced")
        unfenced.appendContent("<skill name=\"demo\">hidden</skill>\nVisible\n")
        XCTAssertEqual(unfenced.segments.last?.containsControlMarkers, true)
    }

    @MainActor
    func testBatchUpdateCoalescesObjectWillChangeAndSyncsLiveMetrics() {
        let state = StreamingTurnState()
        state.begin(sessionId: "s-batch", turnId: "t-batch")

        var parentEmissions = 0
        var metricsEmissions = 0
        let parentSub = state.objectWillChange.sink { _ in parentEmissions += 1 }
        let metricsSub = state.liveMetrics.objectWillChange.sink { _ in metricsEmissions += 1 }

        state.performBatchUpdate {
            state.appendReasoning("think ")
            state.appendContent("hello ")
            state.firstTokenMs = 120
            state.bytesPerSecond = 2048
            state.phase = .cancelling
        }

        withExtendedLifetime((parentSub, metricsSub)) {
            XCTAssertEqual(parentEmissions, 1)
            XCTAssertEqual(state.liveMetrics.firstTokenMs, 120)
            XCTAssertEqual(state.liveMetrics.bytesPerSecond, 2048)
            XCTAssertTrue(state.liveMetrics.isCancelling)

            let beforeDirectMetricTick = parentEmissions
            state.liveMetrics.bytesPerSecond = 4096
            XCTAssertEqual(parentEmissions, beforeDirectMetricTick)
            XCTAssertGreaterThanOrEqual(metricsEmissions, 1)
        }
    }

    @MainActor
    func testNormalizedStepAdoptionTransfersStep2ThinkingAndRejectsPrefix() {
        let presentation = ChatPresentationState()
        let stream = StreamingTurnState()
        stream.begin(sessionId: "s-adopt", turnId: "turn-step2")
        stream.appendReasoning("深度推理内容")
        stream.appendContent("正文回答")
        presentation.setExpanded(true, session: "s-adopt", item: stream.presentationID(for: stream.segments[0]))

        var msg2 = ChatMessageItem(
            id: "msg2",
            sessionId: "s-adopt",
            role: "assistant",
            content: "\n\n正文回答\n",
            reasoning: "深度推理内容\r\n",
            sequence: 12
        )
        msg2.presentationOrder = [
            .init(kind: .thinking, length: "深度推理内容\r\n".utf16.count),
            .init(kind: .text, length: "\n\n正文回答\n".utf16.count),
        ]
        presentation.adopt(stream: stream, message: msg2)
        XCTAssertEqual(presentation.expanded(session: "s-adopt", item: "msg2:part:0"), true)

        let streamPrefix = StreamingTurnState()
        streamPrefix.begin(sessionId: "s-adopt", turnId: "turn-prefix")
        streamPrefix.appendReasoning("深度推理")
        streamPrefix.appendContent("正文回答")
        presentation.setExpanded(true, session: "s-adopt", item: streamPrefix.presentationID(for: streamPrefix.segments[0]))

        var msg3 = ChatMessageItem(
            id: "msg3",
            sessionId: "s-adopt",
            role: "assistant",
            content: "正文回答",
            reasoning: "深度推理内容",
            sequence: 14
        )
        msg3.presentationOrder = [
            .init(kind: .thinking, length: "深度推理内容".utf16.count),
            .init(kind: .text, length: "正文回答".utf16.count),
        ]
        presentation.adopt(stream: streamPrefix, message: msg3)
        XCTAssertNil(presentation.expanded(session: "s-adopt", item: "msg3:part:0"))
    }

    func testLiveCodePreviewUses36LinesParityWithSettledFoldPrefix() {
        let lines = (1...45).map { "line \($0)" }.joined(separator: "\n")
        let source = "```python\n\(lines)"
        guard case .code(let tail) = StreamingMarkdownPresentation.classify(source) else {
            XCTFail("Expected .code tail classification")
            return
        }
        XCTAssertTrue(tail.hasOmittedPrefix)
        XCTAssertEqual(tail.language, "python")
        XCTAssertEqual(tail.body.components(separatedBy: "\n").count, 36)
    }

    func testTranscriptProjectionRoutesPostCapToolsToLiveTrack() {
        let projection = ChatTranscriptProjection()
        let earlyTool = DSHToolActivity(
            id: "tool-early",
            callId: "call-early",
            sessionId: "s1",
            turnId: "turn-1",
            toolName: "read",
            phase: "completed",
            arguments: "",
            result: "",
            timestamp: Date(timeIntervalSince1970: 10),
            sequence: 3,
            callSequence: 2
        )
        let postCapTool = DSHToolActivity(
            id: "tool-late",
            callId: "call-late",
            sessionId: "s1",
            turnId: "turn-1",
            toolName: "read",
            phase: "started",
            arguments: "",
            result: "",
            timestamp: Date(timeIntervalSince1970: 20),
            sequence: 9,
            callSequence: 8
        )

        let snapshot = projection.snapshot(
            for: .init(
                sessionID: "s1",
                messages: [],
                activities: [earlyTool, postCapTool],
                approvals: [],
                activeTurnID: nil,
                showsApprovals: true,
                activeTurnAllID: "turn-1",
                cappedAfterSequence: 5
            ),
            cache: false
        )

        XCTAssertEqual(snapshot.liveActivities.map(\.id), ["tool-late"])
        XCTAssertEqual(snapshot.rows.count, 1)
        XCTAssertEqual(snapshot.rows.first?.id, "tool-tool-early")
    }
}
