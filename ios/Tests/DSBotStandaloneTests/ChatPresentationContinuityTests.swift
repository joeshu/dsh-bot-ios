import XCTest
@testable import DSBotStandalone

final class ChatPresentationContinuityTests: XCTestCase {
    @MainActor
    func testFrozenQuoteSurvivesStreamCompletionAndKeepsDraftOwnership() {
        let generation = UUID()
        let stream = StreamingTurnState()
        stream.begin(sessionId: "session", turnId: "turn")
        stream.appendContent("第一行\n第二行")
        let reader = ChatTextPresentation(sessionID: "session", composerGeneration: generation,
                                          kind: .quote, text: stream.content)
        stream.reset()
        XCTAssertTrue(reader.belongs(to: "session", generation: generation))
        XCTAssertFalse(reader.belongs(to: "other", generation: generation))
        XCTAssertFalse(reader.belongs(to: "session", generation: UUID()))
        XCTAssertEqual(reader.appendingQuote(to: "已有草稿"), "已有草稿\n\n> 第一行\n> 第二行\n")
        XCTAssertEqual(reader.appendingQuote(to: ""), "> 第一行\n> 第二行\n")
    }

    @MainActor
    func testRepeatedToolFocusInvalidatesBothLiveAndSettledCards() {
        let first = UUID()
        let second = UUID()
        let stream = StreamingTurnState()
        let liveFirst = StreamingTurnRow(botName: "Bot", liveStream: stream, focusedToolRowID: "tool-a", toolFocusRequest: first, onStreamGrowth: {})
        let liveSecond = StreamingTurnRow(botName: "Bot", liveStream: stream, focusedToolRowID: "tool-a", toolFocusRequest: second, onStreamGrowth: {})
        XCTAssertFalse(liveFirst == liveSecond)
        let settledFirst = DSHToolBurstCard(activities: [], onViewFull: { _ in }, focusedToolRowID: "tool-a", toolFocusRequest: first)
        let settledSecond = DSHToolBurstCard(activities: [], onViewFull: { _ in }, focusedToolRowID: "tool-a", toolFocusRequest: second)
        XCTAssertFalse(settledFirst == settledSecond)
    }

    @MainActor
    func testExactCommitTransfersChoiceAndRejectsPrefixMatches() {
        let state = ChatPresentationState()
        let stream = StreamingTurnState()
        stream.begin(sessionId: "s", turnId: "turn")
        stream.appendReasoning("分析🙂")
        stream.appendContent("reply")
        XCTAssertEqual(stream.segments.last?.presentationPersistence, .streaming)
        stream.sealLastSegmentIfNeeded()
        XCTAssertEqual(stream.segments.last?.presentationPersistence, .sealed)
        state.setExpanded(true, session: "s", item: stream.presentationID(for: stream.segments[0]))
        var message = ChatMessageItem(id: "saved", sessionId: "s", role: "assistant", content: "reply", reasoning: "分析🙂", sequence: 5)
        message.presentationOrder = [.init(kind: .thinking, length: "分析🙂".utf16.count), .init(kind: .text, length: 5)]
        XCTAssertEqual(message.presentationPersistence, .committed)
        state.adopt(stream: stream, message: message)
        XCTAssertEqual(state.expanded(session: "s", item: "saved:part:0"), true)
        XCTAssertNil(state.expanded(session: "other", item: "saved:part:0"))
        state.remove(session: "s")
        XCTAssertNil(state.expanded(session: "s", item: "saved:part:0"))
        stream.begin(sessionId: "s", turnId: "next")
        stream.appendReasoning("分析X")
        stream.appendContent("reply")
        state.setExpanded(true, session: "s", item: stream.presentationID(for: stream.segments[0]))
        state.adopt(stream: stream, message: message)
        XCTAssertNil(state.expanded(session: "s", item: "saved:part:0"))
    }

    @MainActor
    func testNewTurnsCannotReuseProvisionalIdentity() {
        let stream = StreamingTurnState()
        stream.begin(sessionId: "s", turnId: "first")
        stream.appendReasoning("x")
        let first = stream.presentationID(for: stream.segments[0])
        stream.begin(sessionId: "s", turnId: "second")
        stream.appendReasoning("x")
        XCTAssertNotEqual(first, stream.presentationID(for: stream.segments[0]))
    }

    @MainActor
    func testRawReasoningTransfersAnExplicitChoiceOnlyOnExactUniqueMatch() {
        let store = ChatPresentationState()
        let stream = StreamingTurnState()
        stream.begin(sessionId: "s", turnId: "turn")
        stream.appendReasoning("legacy thought")
        stream.sealLastSegmentIfNeeded()
        store.setExpanded(false, session: "s", item: stream.presentationID(for: stream.segments[0]))

        let saved = ChatMessageItem(id: "legacy", sessionId: "s", role: "assistant",
                                    content: "answer", reasoning: "legacy thought", sequence: 7)
        store.adopt(stream: stream, message: saved)
        XCTAssertEqual(store.expanded(session: "s", item: "legacy:thinking"), false)

        let unrelated = ChatMessageItem(id: "other", sessionId: "s", role: "assistant",
                                        content: "answer", reasoning: "legacy", sequence: 8)
        store.adopt(stream: stream, message: unrelated)
        XCTAssertNil(store.expanded(session: "s", item: "other:thinking"))
    }

    func testRecoveryAndCancellationAreIndependentFromSegmentPersistence() {
        let summary = ChatExecutionSummary(streaming: true, phase: .generating, tools: [], recovering: true)
        XCTAssertEqual(summary.turn, .running)
        XCTAssertEqual(summary.sync, .recovering)
        let cancelled = ChatExecutionSummary(streaming: true, phase: .cancelling, tools: [], approvals: 1)
        XCTAssertEqual(cancelled.turn, .cancelling)
        XCTAssertEqual(ChatToolExecutionState(phase: "unrecognized"), .unknown)
        XCTAssertEqual(ChatToolExecutionState(phase: "completed"), .succeeded)
    }

    func testProcessFilterKeepsOriginalStepNumbers() {
        var message = ChatMessageItem(id: "a", sessionId: "s", role: "assistant", content: "reply", reasoning: "think", sequence: 2)
        message.presentationOrder = [.init(kind: .thinking, length: 5), .init(kind: .text, length: 5)]
        let user = ChatMessageItem(id: "u", sessionId: "s", role: "user", content: "question", sequence: 1)
        let snapshot = ChatTranscriptProjection().snapshot(for: .init(sessionID: "s", messages: [user, message], activities: [],
            approvals: [], activeTurnID: nil, showsApprovals: true), cache: false)
        let entries = ChatProcessEntry.entries(in: snapshot)
        XCTAssertEqual(entries.map(\.kind), [.thinking, .reply])
        XCTAssertEqual(entries.map(\.number), [1, 2])
        XCTAssertEqual(entries.filter { $0.kind == .reply }.first?.number, 2)
        XCTAssertTrue(entries.allSatisfy(\.isCurrent))
    }
    func testCapabilityCategoriesDoNotGrantExecutionPermissions() {
        XCTAssertEqual(CapabilityCategory.category(for: "python_job_start"), .tasks)
        XCTAssertEqual(CapabilityCategory.category(for: "web_search"), .web)
        XCTAssertEqual(CapabilityCategory.category(for: "workspace_read"), .files)
        XCTAssertEqual(CapabilityCategory.category(for: "remote_mcp_call"), .other)
        let declared = SessionToolItem(toolID: "example-id", name: "example", description: "",
                                       deferred: true, source: "session-dynamic", removable: true)
        XCTAssertTrue(declared.deferred)
    }

    @MainActor
    func testTwoThoughtToolReplyCyclesKeepIndependentChoicesAfterCommit() {
        let store = ChatPresentationState()
        let stream = StreamingTurnState()
        stream.begin(sessionId: "s", turnId: "turn")
        stream.appendReasoning("A")
        stream.recordToolCall(callId: "a")
        stream.appendContent("one")
        stream.appendReasoning("B")
        stream.recordToolCall(callId: "b")
        stream.appendContent("two")
        stream.sealLastSegmentIfNeeded()
        let thoughts = stream.segments.filter { if case .thinking = $0.kind { return true }; return false }
        store.setExpanded(true, session: "s", item: stream.presentationID(for: thoughts[0]))
        store.setExpanded(false, session: "s", item: stream.presentationID(for: thoughts[1]))
        var saved = ChatMessageItem(id: "persisted", sessionId: "s", role: "assistant", content: "onetwo", reasoning: "AB", sequence: 9)
        saved.presentationOrder = [.init(kind: .thinking, length: 1), .init(kind: .text, length: 3),
                                  .init(kind: .thinking, length: 1), .init(kind: .text, length: 3)]
        store.adopt(stream: stream, message: saved)
        XCTAssertEqual(store.expanded(session: "s", item: "persisted:part:0"), true)
        XCTAssertEqual(store.expanded(session: "s", item: "persisted:part:2"), false)
    }

    @MainActor
    func testChoiceRetentionIsBoundedAndSessionScoped() {
        let store = ChatPresentationState()
        for index in 0..<40 { store.setExpanded(true, session: "session-\(index)", item: "thought") }
        XCTAssertNil(store.expanded(session: "session-0", item: "thought"))
        XCTAssertEqual(store.expanded(session: "session-39", item: "thought"), true)
        store.remove(session: "session-39")
        XCTAssertNil(store.expanded(session: "session-39", item: "thought"))
        XCTAssertEqual(store.expanded(session: "session-38", item: "thought"), true)
    }

    @MainActor
    func testReasoningDurationSurvivesPresentationStateRecreationWithoutStoringText() {
        let state = ChatPresentationState()
        let session = "duration-\(UUID().uuidString)"
        let item = "thought-\(UUID().uuidString)"
        state.rememberDuration(37, session: session, item: item)
        state.remove(session: session)
        let reopenedState = ChatPresentationState()
        XCTAssertEqual(reopenedState.duration(session: session, item: item), 37)
        reopenedState.remove(session: session)
    }

    @MainActor
    func testWorkbenchRecentsAreBoundedDeduplicatedAndRestorable() {
        let suite = "workbench-recents-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkbenchRecentDestinations(defaults: defaults)
        for item in WorkbenchDestination.allCases { store.record(item) }
        XCTAssertEqual(store.items.count, 6)
        store.record(.files)
        store.record(.files)
        XCTAssertEqual(store.items.first, .files)
        XCTAssertEqual(Set(store.items).count, store.items.count)
        XCTAssertEqual(WorkbenchRecentDestinations(defaults: defaults).items, store.items)
        store.clear()
        XCTAssertTrue(WorkbenchRecentDestinations(defaults: defaults).items.isEmpty)
    }

    func testBudgetInputsDoNotTurnInvalidValuesIntoUnlimitedBudgets() {
        XCTAssertEqual(UsageBudgetInput.parse(""), 0)
        XCTAssertEqual(UsageBudgetInput.parse("12.50", decimalSeparator: "."), 12.5)
        XCTAssertEqual(UsageBudgetInput.parse("12,50", decimalSeparator: ","), 12.5)
        for invalid in ["-1", "NaN", "inf", "1abc", "1.2.3"] { XCTAssertNil(UsageBudgetInput.parse(invalid)) }
    }

}
