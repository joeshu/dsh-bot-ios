import Foundation
import XCTest
@testable import DSBotStandalone

final class ChatPresentationProjectionTests: XCTestCase {
    private func activity(_ id: String, session: String = "current", turn: String) -> DSHToolActivity {
        .init(id: id, callId: id, sessionId: session, turnId: turn, toolName: "read",
              phase: "completed", arguments: "{}", result: "", timestamp: .distantPast,
              sequence: nil, callSequence: nil)
    }

    private func input(messages: [ChatMessageItem] = [], tools: [DSHToolActivity], active: String? = "live",
                       audits: [DSHApprovalAudit] = [], showsApprovals: Bool = true) -> ChatTranscriptProjection.Input {
        .init(sessionID: "current", messages: messages, activities: tools, approvals: audits,
              activeTurnID: active, showsApprovals: showsApprovals)
    }

    private func toolIDs(in rows: [ChatTranscriptRow]) -> [String] {
        rows.flatMap { row in
            switch row {
            case .tool(let activity): return [activity.id]
            case .toolBurst(let activities): return activities.map(\.id)
            case .worklog(let group): return group.activities.map(\.id)
            default: return []
            }
        }
    }

    func testFrequentLiveAndOtherSessionUpdatesDoNotRebuildSettledRows() {
        let ui = ChatTranscriptProjection()
        let rows = (0..<300).map { index in
            ChatMessageItem(id: "durable-\(index)", sessionId: "current", role: "user",
                            content: "Record \(index)", sequence: index)
        }
        let prior = activity("prior", turn: "settled")
        var remote = activity("unrelated", session: "another", turn: "remote")
        var current = activity("active", turn: "live")
        let start = ui.snapshot(for: input(messages: rows, tools: [prior, remote, current]), cache: true)
        XCTAssertEqual(start.turnCount, 300)
        XCTAssertEqual(start.rows.count, 301)
        for delta in 0..<250 {
            current.result = "Live \(delta)"
            remote.result = "Unrelated \(delta)"
            let next = ui.snapshot(for: input(messages: rows, tools: [prior, remote, current]), cache: true)
            XCTAssertEqual(next.liveActivities.map(\.result), ["Live \(delta)"])
            XCTAssertEqual(next.rows.count, 301)
        }
        XCTAssertEqual(ui.settledBuildCount, 1)
        let ended = ui.snapshot(for: input(messages: rows, tools: [prior, remote, current], active: nil), cache: true)
        XCTAssertTrue(ended.liveActivities.isEmpty)
        XCTAssertEqual(ended.rows.count, 302, "Separate turns retain separate tool rows after streaming ends")
        XCTAssertEqual(ended.rows.filter { if case .tool = $0 { return true }; return false }.count, 2)
        XCTAssertEqual(Set(toolIDs(in: ended.rows)), Set(["prior", "active"]))
        XCTAssertEqual(ui.settledBuildCount, 2)
    }

    func testUnknownReceiptRemainsNavigableAndIsNotASuccess() {
        var pending = activity("a", turn: "same")
        pending.phase = "unknown"
        pending.callSequence = 1
        var ok = activity("b", turn: "same")
        ok.callSequence = 2
        let navigation = ChatTranscriptProjection.ToolNavigation([ok, pending])
        XCTAssertEqual(navigation.needsReviewCount, 1)
        XCTAssertEqual(navigation.nextFailure[1], 0)
        XCTAssertEqual(navigation.failureCount, 0)
    }

    func testTwoSequentialReadsKeepIndividualRows() {
        let tools = [activity("first", turn: "same"), activity("second", turn: "same")]
        let snapshot = ChatTranscriptProjection().snapshot(for: input(tools: tools, active: nil), cache: true)
        XCTAssertEqual(snapshot.rows.count, 2)
        XCTAssertEqual(toolIDs(in: snapshot.rows), ["first", "second"])
    }

    func testLiveToolReceiptsFollowSteeringMessageSequence() {
        let original = ChatMessageItem(id: "live", sessionId: "current", role: "user", content: "开始", sequence: 10)
        let steer = ChatMessageItem(id: "steer", sessionId: "current", role: "user", content: "插话", sequence: 20)
        var before = activity("before", turn: "live")
        before.callSequence = 15
        var after = activity("after", turn: "live")
        after.callSequence = 21
        let snapshot = ChatTranscriptProjection().snapshot(
            for: input(messages: [original, steer], tools: [before, after]), cache: false)
        XCTAssertEqual(snapshot.toolReceiptsByUserMessage["live"]?.map(\.id), ["before"])
        XCTAssertEqual(snapshot.toolReceiptsByUserMessage["steer"]?.map(\.id), ["after"])
        let settled = ChatTranscriptProjection().snapshot(
            for: input(messages: [original, steer], tools: [before, after], active: nil), cache: false)
        XCTAssertEqual(settled.toolReceiptsByUserMessage["live"]?.map(\.id), ["before"])
        XCTAssertEqual(settled.toolReceiptsByUserMessage["steer"]?.map(\.id), ["after"])
    }

    @MainActor
    func testToolSummaryOrdersCallsAndRequiresEvidenceOfLaterExecution() {
        var failed = activity("failed", turn: "live")
        failed.phase = "failed"
        failed.callSequence = 15
        failed.sequence = 18
        var earlier = activity("earlier", turn: "live")
        earlier.callSequence = 12
        earlier.sequence = 20
        var concurrent = activity("concurrent", turn: "live")
        concurrent.callSequence = 16
        concurrent.sequence = 22
        var later = activity("later", turn: "live")
        later.callSequence = 21
        later.sequence = 23
        let shuffled = [later, concurrent, failed, earlier]
        XCTAssertEqual(ChatTurnToolSummary.orderedReceipts(shuffled).map(\.id), ["earlier", "failed", "concurrent", "later"])
        XCTAssertEqual(ChatTurnToolSummary.laterSuccessfulCall(in: shuffled)?.id, "later")
        XCTAssertNil(ChatTurnToolSummary.laterSuccessfulCall(in: [concurrent, failed, earlier]))
        failed.sequence = nil
        XCTAssertNil(ChatTurnToolSummary.laterSuccessfulCall(in: [later, failed]))
        failed.sequence = 18
        later.callSequence = nil
        XCTAssertNil(ChatTurnToolSummary.laterSuccessfulCall(in: [later, failed]))
    }

    @MainActor
    func testToolSummaryUnknownOrderUsesDeterministicTimestampAndID() {
        var a = activity("a", turn: "live")
        var b = activity("b", turn: "live")
        a.timestamp = Date(timeIntervalSince1970: 1)
        b.timestamp = a.timestamp
        XCTAssertEqual(ChatTurnToolSummary.orderedReceipts([b, a]).map(\.id), ["a", "b"])
    }

    func testTemporaryUserTurnRetainsLiveToolsBeforeItsSequenceIsKnown() {
        let previous = ChatMessageItem(id: "previous", sessionId: "current", role: "user", content: "旧消息", sequence: 10)
        let temporary = ChatMessageItem(id: "live", sessionId: "current", role: "user", content: "新消息")
        var current = activity("current", turn: "live")
        current.callSequence = 21
        let snapshot = ChatTranscriptProjection().snapshot(
            for: input(messages: [previous, temporary], tools: [current]), cache: false)
        XCTAssertNil(snapshot.toolReceiptsByUserMessage["previous"])
        XCTAssertEqual(snapshot.toolReceiptsByUserMessage["live"]?.map(\.id), ["current"])
    }

    func testHiddenApprovalStillAvailableInTrajectoryAndPrivateSnapshotIsNotRetained() {
        let ui = ChatTranscriptProjection()
        var receipt = DSHApprovalAudit(id: "approval", sessionId: "current", toolName: "read",
                                       outcome: "allowed-once", timestamp: .distantPast, sequence: nil)
        let hidden = ui.snapshot(for: input(tools: [], audits: [receipt], showsApprovals: false), cache: true)
        XCTAssertTrue(hidden.rows.isEmpty)
        XCTAssertEqual(hidden.sessionAudits.count, 1)
        receipt.outcome = "rejected"
        _ = ui.snapshot(for: input(tools: [], audits: [receipt], showsApprovals: false), cache: true)
        XCTAssertEqual(ui.settledBuildCount, 1)
        let visible = ui.snapshot(for: input(tools: [], audits: [receipt]), cache: false)
        XCTAssertEqual(visible.rows.count, 1)
        _ = ui.snapshot(for: input(tools: [], audits: [receipt]), cache: false)
        XCTAssertEqual(ui.settledBuildCount, 3)
    }

    func testFirstVisibleReaderAnchorIgnoresOutOfViewportAndBreaksTiesDeterministically() {
        let height: CGFloat = 600
        XCTAssertNil(ChatReadingAnchor.visible("above", frame: CGRect(x: 0, y: -50, width: 200, height: 50), height: height))
        XCTAssertNil(ChatReadingAnchor.visible("below", frame: CGRect(x: 0, y: 600, width: 200, height: 50), height: height))
        let upper = ChatReadingAnchor.visible("b", frame: CGRect(x: 0, y: -4, width: 200, height: 50), height: height)
        let same = ChatReadingAnchor.visible("a", frame: CGRect(x: 0, y: -4, width: 200, height: 20), height: height)
        let lower = ChatReadingAnchor.visible("new", frame: CGRect(x: 0, y: 400, width: 200, height: 50), height: height)
        XCTAssertEqual(ChatReadingAnchor.first(ChatReadingAnchor.first(upper, lower), same)?.id, "a")
    }

    func testOutlineUsesRenderedHeadingsWithStableDistinctIDsAndIgnoresCode() {
        let text = [
            "intro", "## 同标题", "~~~~ swift", "## not a heading", "~~~", "### still code", "~~~~",
            "## 同标题", "#### 带结尾标记 ####", "````", "```", "# not a heading", "````",
        ].joined(separator: "\r\n")
        let headings = MarkdownOutlineParser.extractHeadings(from: text)
        XCTAssertEqual(headings.map(\.title), ["同标题", "同标题", "带结尾标记"])
        XCTAssertEqual(headings.map(\.level), [2, 2, 4])
        XCTAssertEqual(Set(headings.map(\.id)).count, headings.count)
        let first = headings[0].segmentID
        XCTAssertNotEqual(DSMarkdownHeadingAnchor(messageID: "reply-one", segmentID: first),
                          DSMarkdownHeadingAnchor(messageID: "reply-two", segmentID: first))
    }
    func testParallelResultsKeepCallOrderAndCanonicalApprovalAttachment() {
        let ui = ChatTranscriptProjection()
        var a = activity("a", turn: "live")
        var b = activity("b", turn: "live")
        a.sequence = 5; a.callSequence = 5; a.phase = "started"
        b.sequence = 6; b.callSequence = 6; b.phase = "started"
        let before = ui.snapshot(for: input(tools: [a, b], active: nil), cache: true)
        b.sequence = 7; b.phase = "completed"
        a.sequence = 8; a.phase = "completed"
        var approval = DSHApprovalAudit(id: "receipt", sessionId: "current", toolName: "read",
                                       outcome: "allowed-once", timestamp: .distantPast, sequence: 9)
        approval.toolActivityId = "b"
        let receipts = ui.snapshot(for: input(tools: [b, a], active: nil), cache: true)
        XCTAssertEqual(receipts.rows.map(\.id), before.rows.map(\.id))
        XCTAssertEqual(ui.settledBuildCount, 1)
        let after = ui.snapshot(for: input(tools: [b, a], active: nil, audits: [approval]), cache: true)
        XCTAssertEqual(before.rows.map(\.id), ["tool-a"], "Adjacent tool calls are grouped into one stable row")
        XCTAssertEqual(toolIDs(in: before.rows), ["a", "b"], "The grouped row must preserve call order")
        XCTAssertEqual(after.rows.map(\.id), before.rows.map(\.id))
        XCTAssertEqual(after.linkedAuditsByToolID["b"]?.map(\.id), ["receipt"])
        XCTAssertNil(after.linkedAuditsByToolID["a"])
    }

    func testAssistantOrderUsesRecordedUTF16SpansAndRejectsBrokenSurrogates() {
        var row = ChatMessageItem(id: "a", sessionId: "current", role: "assistant",
                                  content: "芽🌱尾", reasoning: "想")
        row.presentationOrder = [.init(kind: .text, length: 3), .init(kind: .thinking, length: 1),
                                 .init(kind: .text, length: 1)]
        XCTAssertEqual(row.assistantSlices()?.map(\.value), ["芽🌱", "想", "尾"])
        row.presentationOrder = [.init(kind: .text, length: 2), .init(kind: .thinking, length: 1),
                                 .init(kind: .text, length: 2)]
        XCTAssertNil(row.assistantSlices())
    }

    func testLatestTurnInterleavesSixStepsAndRetainsOrdinalsOnLateResult() {
        func message(_ id: String, at sequence: Int, text: String, thought: String) -> ChatMessageItem {
            var row = ChatMessageItem(id: id, sessionId: "current", role: "assistant", content: text,
                                      reasoning: thought, sequence: sequence)
            row.presentationOrder = [.init(kind: .thinking, length: thought.utf16.count),
                                     .init(kind: .text, length: text.utf16.count)]
            return row
        }
        let user = ChatMessageItem(id: "question", sessionId: "current", role: "user", content: "Review", sequence: 10)
        let older = ChatMessageItem(id: "older", sessionId: "current", role: "assistant", content: "Old", sequence: 4)
        let thoughtA = ChatMessageItem(id: "think-a", sessionId: "current", role: "assistant",
                                       content: "", reasoning: "核对字段", sequence: 11)
        let first = message("middle", at: 13, text: "字段一致", thought: "核对默认值")
        // The provider emits the first reply, then a fresh thinking segment in the same recorded event.
        var middle = first
        middle.presentationOrder = [.init(kind: .text, length: middle.content.utf16.count),
                                    .init(kind: .thinking, length: middle.reasoning.utf16.count)]
        let last = ChatMessageItem(id: "answer", sessionId: "current", role: "assistant",
                                   content: "有两处差异", sequence: 15)
        var read = activity("read", turn: "g")
        read.callSequence = 12; read.sequence = 12; read.phase = "started"
        var check = activity("check", turn: "g")
        check.callSequence = 14; check.sequence = 14; check.phase = "started"
        let ui = ChatTranscriptProjection()
        let messages = [older, user, thoughtA, middle, last]
        let live = ui.snapshot(for: input(messages: messages, tools: [read, check], active: nil), cache: true)
        XCTAssertEqual(live.steps.map(\.id),
                       ["think-a:thinking", "tool-read", "middle:part:0", "middle:part:1", "tool-check", "answer"])
        XCTAssertEqual(live.steps.map(\.number), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(live.toolStepNumbers, ["read": 2, "check": 5])
        read.sequence = 30; read.result = "late"; read.phase = "completed"
        let ended = ui.snapshot(for: input(messages: messages, tools: [check, read], active: nil), cache: true)
        XCTAssertEqual(ended.rows.map(\.id), live.rows.map(\.id))
        XCTAssertEqual(ended.steps, live.steps)
        XCTAssertEqual(ui.settledBuildCount, 1)
    }

    func testSettledMultiStepThinkingAndToolPreambleFoldsIntoWorklog() {
        let user = ChatMessageItem(id: "u1", sessionId: "current", role: "user", content: "Inspect project", sequence: 1)
        let t1 = ChatMessageItem(id: "th1", sessionId: "current", role: "assistant", content: "", reasoning: "先检查文件", sequence: 2)
        var tool1 = activity("read1", turn: "u1"); tool1.callSequence = 3; tool1.sequence = 3
        let t2 = ChatMessageItem(id: "th2", sessionId: "current", role: "assistant", content: "", reasoning: "再运行测试", sequence: 4)
        var tool2 = activity("read2", turn: "u1"); tool2.callSequence = 5; tool2.sequence = 5
        let answer = ChatMessageItem(id: "a1", sessionId: "current", role: "assistant", content: "全部检查通过。", sequence: 6)

        let snapshot = ChatTranscriptProjection().snapshot(
            for: input(messages: [user, t1, t2, answer], tools: [tool1, tool2], active: nil),
            cache: false
        )
        XCTAssertEqual(snapshot.rows.count, 3, "Expected user, single worklog, and final answer")
        guard case .worklog(let group) = snapshot.rows[1] else {
            return XCTFail("Expected second row to be a folded .worklog")
        }
        XCTAssertEqual(group.thinkingCount, 2)
        XCTAssertEqual(group.toolCount, 2)
        XCTAssertFalse(group.hasUnresolvedFailure)
        XCTAssertEqual(snapshot.toolReceiptsByUserMessage["u1"]?.map(\.id), ["read1", "read2"])
        XCTAssertEqual(snapshot.steps.count, 5)
    }

    func testSettledWorklogFlagsUnresolvedFailureUntilLaterSuccess() {
        let user = ChatMessageItem(id: "u1", sessionId: "current", role: "user", content: "Run", sequence: 1)
        let t1 = ChatMessageItem(id: "th1", sessionId: "current", role: "assistant", content: "", reasoning: "尝试执行", sequence: 2)
        var failed = activity("f1", turn: "u1"); failed.phase = "failed"; failed.callSequence = 3; failed.sequence = 3
        failed.arguments = #"{"path":"a"}"#
        let answer = ChatMessageItem(id: "a1", sessionId: "current", role: "assistant", content: "执行失败。", sequence: 4)

        let unresolved = ChatTranscriptProjection().snapshot(
            for: input(messages: [user, t1, answer], tools: [failed], active: nil),
            cache: false
        )
        guard case .worklog(let failedGroup) = unresolved.rows[1] else {
            return XCTFail("Expected folded .worklog with unresolved failure")
        }
        XCTAssertTrue(failedGroup.hasUnresolvedFailure)
        XCTAssertEqual(failedGroup.failedCount, 1)

        var recovered = activity("ok2", turn: "u1"); recovered.phase = "completed"; recovered.callSequence = 4; recovered.sequence = 4
        recovered.arguments = #"{"path":"b"}"#
        XCTAssertTrue(ChatWorklogGroup.build(from: [.tool(failed), .tool(recovered)]).hasUnresolvedFailure)
        recovered.arguments = failed.arguments
        let answerLater = ChatMessageItem(id: "a2", sessionId: "current", role: "assistant", content: "已修复。", sequence: 5)
        let resolved = ChatTranscriptProjection().snapshot(
            for: input(messages: [user, t1, answerLater], tools: [failed, recovered], active: nil),
            cache: false
        )
        guard case .worklog(let okGroup) = resolved.rows[1] else {
            return XCTFail("Expected folded .worklog after recovery")
        }
        XCTAssertFalse(okGroup.hasUnresolvedFailure)
    }

    @MainActor
    func testStreamingWorklogSplitRespectsDefaultOffAndOptInThreshold() {
        var activities: [String: DSHToolActivity] = [:]
        var segments: [StreamingSegment] = []
        for idx in 1...4 {
            segments.append(StreamingSegment(id: "think-\(idx)", kind: .thinking(text: "step \(idx)", isComplete: true, durationSeconds: 1)))
            let act = activity("tool-\(idx)", turn: "live")
            activities[act.id] = act
            segments.append(StreamingSegment(id: "tg-\(idx)", kind: .toolGroup(callIds: [act.id])))
        }
        // Default off: never folds during streaming
        let disabled = StreamingTurnRow.splitStreamingWorklog(
            segments: segments, activitiesByID: activities, enabled: false
        )
        XCTAssertTrue(disabled.folded.isEmpty)
        XCTAssertEqual(disabled.live.count, 8)

        // Opt-in enabled: 8 completed process segments -> folds leading 5, keeps trailing 3 active frontier
        let enabled = StreamingTurnRow.splitStreamingWorklog(
            segments: segments, activitiesByID: activities, enabled: true
        )
        XCTAssertEqual(enabled.folded.count, 5)
        XCTAssertEqual(enabled.live.count, 3)
    }

    @MainActor
    func testEffectiveViewportHeightSubtractsBottomSafeAreaInset() {
        XCTAssertEqual(ChatView.effectiveViewportHeight(totalHeight: 844, bottomInset: 112), 732)
        XCTAssertEqual(ChatView.effectiveViewportHeight(totalHeight: 844, bottomInset: 0), 844)
        XCTAssertEqual(ChatView.effectiveViewportHeight(totalHeight: 100, bottomInset: 150), 1)
        XCTAssertEqual(ChatView.effectiveViewportHeight(totalHeight: .nan, bottomInset: 40), 0)
    }

    @MainActor
    func testQuickPaletteRecentActionsDeduplicatesAndCapsAtThree() {
        let suiteName = "dsbot.test.quickPalette.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { return XCTFail("Missing suite") }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        ChatSessionQuickPalette.recordRecentAction(.model, defaults: defaults)
        ChatSessionQuickPalette.recordRecentAction(.skills, defaults: defaults)
        ChatSessionQuickPalette.recordRecentAction(.compact, defaults: defaults)
        ChatSessionQuickPalette.recordRecentAction(.plan, defaults: defaults)
        ChatSessionQuickPalette.recordRecentAction(.skills, defaults: defaults)

        XCTAssertEqual(
            ChatSessionQuickPalette.loadRecentActions(defaults: defaults),
            [.skills, .plan, .compact]
        )
    }

    func testInterruptedTurnPreambleFoldsIntoWorklogWithDurationAndUnresolvedFailures() {
        let user1 = ChatMessageItem(id: "u1", sessionId: "current", role: "user", content: "Run script", sequence: 1)
        let t1 = ChatMessageItem(id: "th1", sessionId: "current", role: "assistant", content: "", reasoning: "先查目录", sequence: 2)
        var tool1 = activity("exec1", turn: "u1")
        tool1.callSequence = 3; tool1.sequence = 3; tool1.phase = "completed"; tool1.durationMs = 1200
        let t2 = ChatMessageItem(id: "th2", sessionId: "current", role: "assistant", content: "", reasoning: "再执行补丁", sequence: 4)
        var tool2 = activity("exec2", turn: "u1")
        tool2.callSequence = 5; tool2.sequence = 5; tool2.phase = "failed"; tool2.durationMs = 800

        // No final assistant answer (interrupted turn at EOF)
        let snapshot = ChatTranscriptProjection().snapshot(
            for: input(messages: [user1, t1, t2], tools: [tool1, tool2], active: nil),
            cache: false
        )
        XCTAssertEqual(snapshot.rows.count, 2, "Expected user row plus single folded worklog for interrupted turn")
        guard case .worklog(let group) = snapshot.rows[1] else {
            return XCTFail("Expected interrupted preamble to fold into .worklog")
        }
        XCTAssertEqual(group.totalDurationMs, 2000)
        XCTAssertTrue(group.hasUnresolvedFailure)
        XCTAssertEqual(group.unresolvedFailedActivities.map(\.id), ["exec2"])
        XCTAssertTrue(
            ChatTranscriptProjection.singleWorklogCoversTurn(
                userMessageID: "u1",
                receipts: [tool1, tool2],
                in: snapshot.rows
            )
        )
    }

    func testActiveStreamingTurnDoesNotPrematurelyFoldWorklogWhileStoppedIncompleteTurnDoes() {
        let user = ChatMessageItem(id: "u1", sessionId: "current", role: "user", content: "Optimize", sequence: 1)
        let t1 = ChatMessageItem(id: "th1", sessionId: "current", role: "assistant", content: "", reasoning: "思考1", sequence: 2)
        var tool1 = activity("exec1", turn: "u1")
        tool1.callSequence = 3; tool1.sequence = 3; tool1.phase = "completed"; tool1.durationMs = 40
        var stoppedThinking = ChatMessageItem(id: "th2", sessionId: "current", role: "assistant", content: "", reasoning: "停止前思考", sequence: 4)
        stoppedThinking.incomplete = true

        // While streaming (activeTurnID != nil), committed leading rows must NOT fold into a settled .worklog at EOF.
        let streamingSnapshot = ChatTranscriptProjection().snapshot(
            for: input(messages: [user, t1], tools: [tool1], active: "turn-live"),
            cache: false
        )
        XCTAssertFalse(
            streamingSnapshot.rows.contains { if case .worklog = $0 { return true }; return false },
            "Active streaming turn must not prematurely fold committed prefix into a settled .worklog"
        )

        // Once stopped (activeTurnID == nil), even with trailing incomplete reasoning-only message, it folds cleanly.
        let stoppedSnapshot = ChatTranscriptProjection().snapshot(
            for: input(messages: [user, t1, stoppedThinking], tools: [tool1], active: nil),
            cache: false
        )
        XCTAssertEqual(stoppedSnapshot.rows.count, 2)
        guard case .worklog(let group) = stoppedSnapshot.rows[1] else {
            return XCTFail("Expected stopped turn including incomplete thinking to fold into .worklog")
        }
        XCTAssertEqual(group.thinkingCount, 2)
        XCTAssertEqual(group.toolCount, 1)
    }

}
