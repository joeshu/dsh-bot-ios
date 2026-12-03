import Foundation
import XCTest
@testable import DSBotStandalone

final class TeamContractTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    func testTeamSnapshotOnlyExposesPendingRequestsAndSortsByRecency() throws {
        let snapshot = try decode(TeamSnapshot.self, """
        {
          "rooms":[{"id":"room-7","name":"团队","members":["worker"],"ownParts":["archived"]}],
          "bots":[{"id":"worker","name":"分析 Bot"}],
          "secretRequests":{"worker":[{"id":"key-request","name":"API_KEY","kind":"fill","status":"pending","askedAt":2}]},
          "connectorRequests":{"worker":[{"id":"connector-request","name":"GitHub","connectorId":"github","status":"pending","askedAt":1}]},
          "mailRequests":{"worker":[{"id":"mail-old","status":"canceled"},{"id":"mail-new","to":"user@example.com","bcc":"bcc@example.com","status":"pending","askedAt":3}]},
          "work":{"approvals":[{"id":"tool-request","botId":"worker","tool":"read","answerable":true,"at":4}]}
        }
        """)
        XCTAssertEqual(snapshot.rooms.first?.id, "room-7")
        XCTAssertEqual(snapshot.pending.map(\.id), ["tool:tool-request", "mail:mail-new", "secret:key-request", "connector:connector-request"])
        XCTAssertEqual(snapshot.pending[1].record.bcc, "bcc@example.com")
    }

    func testMailDecisionIsOneMessageNeverAStandingRule() throws {
        let entry = try decode(TeamRequestRecord.self, #"{"id":"m","to":"user@example.com","status":"pending"}"#)
        let review = TeamReview(kind: .mail, owner: "bot", record: entry)
        let allow = try TeamDecision.approve.command(for: review, connector: nil)
        XCTAssertEqual(allow.0, "mail-send-answer")
        XCTAssertEqual(allow.1, ["requestId": "m", "choice": "send"])
        XCTAssertEqual(try TeamDecision.decline.command(for: review, connector: nil).1,
                       ["requestId": "m", "choice": "cancel"])
    }

    func testSecretCreationCannotGrantToTheEntireTeam() throws {
        let entry = try decode(TeamRequestRecord.self, #"{"id":"s","kind":"fill","status":"pending"}"#)
        let review = TeamReview(kind: .secret, owner: "bot", record: entry)
        XCTAssertThrowsError(try TeamDecision.approve.command(for: review, connector: nil))
        XCTAssertThrowsError(try TeamDecision.credential(" ").command(for: review, connector: nil))
        let (route, payload) = try TeamDecision.credential("example").command(for: review, connector: nil)
        XCTAssertEqual(route, "secret-set")
        XCTAssertEqual(payload["scope"], "bot")
    }

    func testUnanswerableToolAndMismatchedConnectorAreRefusedLocally() throws {
        let task = try decode(TeamRequestRecord.self, #"{"id":"a","answerable":false}"#)
        let tool = TeamReview(kind: .tool, owner: "bot", record: task)
        XCTAssertThrowsError(try TeamDecision.approve.command(for: tool, connector: nil))
        XCTAssertThrowsError(try TeamDecision.decline.command(for: tool, connector: nil))
        let connector = try decode(TeamConnector.self, #"{"id":"other","name":"Other","auth":{"kind":"none"}}"#)
        let request = try decode(TeamRequestRecord.self, #"{"id":"c","connectorId":"github","status":"pending"}"#)
        let pending = TeamReview(kind: .connector, owner: "bot", record: request)
        XCTAssertThrowsError(try TeamDecision.approve.command(for: pending, connector: connector))
    }

    func testRoomDecodesCurrentAndLegacyResultsWithoutDiscardingEvents() throws {
        let current = try decode(TeamGroupRows.self, """
            {"rows":[{"kind":"user","text":"hello"},{"kind":"failed","name":"Bot","code":"network"}],"active":true,"speaking":["bot"]}
            """)
        XCTAssertTrue(current.active)
        XCTAssertEqual(current.speaking, ["bot"])
        XCTAssertEqual(current.items.map(\.kind), ["user", "event"])
        XCTAssertEqual(current.items[1].event, "failed")
        XCTAssertEqual(current.items[1].code, "network")
        let legacy = try decode(TeamGroupRows.self, #"{"replies":[{"who":"Earlier Bot","text":"previous"}]}"#)
        XCTAssertEqual(legacy.items.first?.name, "Earlier Bot")
        XCTAssertEqual(legacy.items.first?.text, "previous")
        let bare = try decode(TeamGroupRows.self, #"[{"who":"Earlier Bot","text":"previous"}]"#)
        XCTAssertEqual(bare.items.first?.text, "previous")
    }

    func testRoomRowsWithSameSequenceAreDistinctAcrossParts() throws {
        let page = try decode(TeamRoomPage.self, """
            {"roomId":"room-7","items":[{"id":"1","kind":"user","text":"hello"}],"running":false,"cursor":{"part":2,"beforeSeq":1}}
            """)
        let item = try XCTUnwrap(page.items.first)
        XCTAssertNotEqual(item.namespaced("2").id, item.namespaced("3").id)
        XCTAssertEqual(page.cursor?.beforeSeq, 1)
    }

    func testDeniedEnvelopeCannotDecodeAsSuccessfulEmptyState() throws {
        let error = try decode(TeamEnvelope<TeamSnapshot>.self, """
            {"ok":false,"error":{"code":"bot/refused","message":"not ready","details":{}}}
            """)
        XCTAssertThrowsError(try error.result()) { XCTAssertEqual($0.localizedDescription, "not ready") }
        let malformed = try decode(TeamEnvelope<TeamSnapshot>.self, #"{"ok":true}"#)
        XCTAssertThrowsError(try malformed.result())
    }

    func testMailWithAttachmentNamesOrDetailsCannotSendButCanDecline() throws {
        for source in [
            #"{"id":"attached","to":"reader@example.com","attachments":["draft.pdf"]}"#,
            #"{"id":"attached","to":"reader@example.com","attachments":[],"attachmentDetails":[{"name":"draft.pdf","size":14}]}"#,
        ] {
            let entry = try decode(TeamRequestRecord.self, source)
            let review = TeamReview(kind: .mail, owner: "bot", record: entry)
            XCTAssertTrue(entry.hasMailAttachments)
            XCTAssertThrowsError(try TeamDecision.approve.command(for: review, connector: nil)) { error in
                guard let api = error as? TeamAPIError, case .mailAttachmentsRequireWorkbench = api else {
                    return XCTFail("Expected attached mail to require the workbench, got \(error)")
                }
            }
            XCTAssertEqual(try TeamDecision.decline.command(for: review, connector: nil).1["choice"], "cancel")
        }
    }

    func testFreshMailRequestAddingAnAttachmentStopsAPreviouslyEligibleSend() throws {
        let displayed = try decode(TeamRequestRecord.self, #"{"id":"mail","to":"reader@example.com","attachments":[]}"#)
        let fresh = try decode(TeamRequestRecord.self, #"{"id":"mail","to":"reader@example.com","attachments":["added.pdf"]}"#)
        let draft = TeamReview(kind: .mail, owner: "bot", record: displayed)
        let updated = TeamReview(kind: .mail, owner: "bot", record: fresh)
        XCTAssertEqual(try TeamDecision.approve.checkedCommand(displayed: draft, fresh: draft, connector: nil).1["choice"], "send")
        XCTAssertThrowsError(try TeamDecision.approve.checkedCommand(displayed: draft, fresh: updated, connector: nil)) { error in
            guard let api = error as? TeamAPIError, case .mailAttachmentsRequireWorkbench = api else {
                return XCTFail("Expected the fresh attachment to stop the send")
            }
        }
    }

    func testRoomHistoryPreservesEarlierPagesAndUsesFreshLiveRowContents() throws {
        var history = TeamRoomHistory()
        history.acceptLatest(page(part: 1, rows: [row(1, "3"), row(1, "4", text: "draft", live: true)],
                                  cursor: .init(part: 1, beforeSeq: 3)))
        let gap = try XCTUnwrap(gaps(in: history).first)
        history.acceptOlder(page(part: 1, rows: [row(1, "1"), row(1, "2")], cursor: .init(part: 0, beforeSeq: nil)), at: gap)
        history.acceptLatest(page(part: 1, rows: [row(1, "4", text: "complete"), row(1, "5")],
                                  cursor: .init(part: 1, beforeSeq: 4)))
        XCTAssertEqual(items(in: history).map(\.id), ["part:1:1", "part:1:2", "part:1:3", "part:1:4", "part:1:5"])
        XCTAssertEqual(items(in: history)[3].text, "complete")
        XCTAssertEqual(gaps(in: history).map(\.cursor), [.init(part: 0, beforeSeq: nil)])
    }

    func testSamePartSkippedWindowDoesNotDropHistoryAndGapCanBeStitched() throws {
        var history = TeamRoomHistory()
        history.acceptLatest(page(part: 0, rows: [row(0, "1"), row(0, "2"), row(0, "transient", live: true)]))
        history.acceptLatest(page(part: 0, rows: [row(0, "4"), row(0, "5")],
                                  cursor: .init(part: 0, beforeSeq: 4)))
        XCTAssertEqual(items(in: history).map(\.id), ["part:0:1", "part:0:2", "part:0:4", "part:0:5"])
        let gap = try XCTUnwrap(gaps(in: history).first)
        history.acceptOlder(page(part: 0, rows: [row(0, "2", text: "refreshed"), row(0, "3")],
                                 cursor: .init(part: 0, beforeSeq: 2)), at: gap)
        XCTAssertEqual(items(in: history).map(\.id), ["part:0:1", "part:0:2", "part:0:3", "part:0:4", "part:0:5"])
        XCTAssertEqual(items(in: history)[1].text, "refreshed")
        XCTAssertTrue(gaps(in: history).isEmpty)
    }

    func testRoomPartRolloverKeepsOlderRowsWithIdenticalSequence() throws {
        var history = TeamRoomHistory()
        let olderPart = page(part: 0, rows: [row(0, "1"), row(0, "working", live: true)])
        let rollover = page(part: 1, rows: [row(1, "1")], cursor: .init(part: 0, beforeSeq: nil))
        XCTAssertEqual(rollover.part(for: nil), 1)
        XCTAssertEqual(rollover.part(for: .init(part: 0, beforeSeq: nil)), 0)
        history.acceptLatest(olderPart)
        history.acceptLatest(rollover)
        XCTAssertEqual(items(in: history).map(\.id), ["part:0:1", "part:1:1"])
        let gap = try XCTUnwrap(gaps(in: history).first)
        history.acceptOlder(page(part: 0, rows: [row(0, "1"), row(0, "done")]), at: gap)
        XCTAssertEqual(items(in: history).map(\.id), ["part:0:1", "part:0:done", "part:1:1"])
        XCTAssertTrue(gaps(in: history).isEmpty)
    }

    func testRoomAnchorStaysUnchangedOnAppendAndRestoresOnLeadingEdits() {
        XCTAssertNil(TeamRoomHistory.readingTarget(anchor: "b", before: ["a", "b"], after: ["a", "b", "c"]))
        XCTAssertEqual(TeamRoomHistory.readingTarget(anchor: "b", before: ["a", "b"], after: ["older", "a", "b"]), "b")
        XCTAssertEqual(TeamRoomHistory.readingTarget(anchor: "live", before: ["a", "live", "b"], after: ["a", "b"]), "b")
    }

    func testSingleBotAppendPreservesPreviouslyLoadedPart() throws {
        let first = try decode(TeamBotPage.self, """
        {"sessionId":"active-session","items":[{"seq":7,"kind":"bot","text":"First"}],"cursor":{"part":0}}
        """)
        let earlier = try decode(TeamBotPage.self, """
        {"sessionId":"active-session","items":[{"seq":7,"kind":"bot","text":"Earlier part"}],"cursor":null}
        """)
        let appended = try decode(TeamBotPage.self, """
        {"sessionId":"active-session","items":[{"seq":7,"kind":"bot","text":"First"},{"seq":8,"kind":"user","text":"New"}],"cursor":{"part":0}}
        """)
        var history = TeamRoomHistory()
        history.acceptLatest(first.timelinePage(botId: "writer"))
        let gap = try XCTUnwrap(gaps(in: history).first)
        history.acceptOlder(earlier.timelinePage(botId: "writer", requested: gap.cursor), at: gap)
        let before = history.entries.compactMap(\.messageId)
        let reading = try XCTUnwrap(before.first)
        history.acceptLatest(appended.timelinePage(botId: "writer"))
        let after = history.entries.compactMap(\.messageId)
        XCTAssertEqual(items(in: history).compactMap(\.text), ["Earlier part", "First", "New"])
        XCTAssertEqual(Array(after.prefix(2)), before)
        XCTAssertNil(TeamRoomHistory.readingTarget(anchor: reading, before: before, after: after))
        XCTAssertEqual(Set(after).count, 3, "Sequence 7 is reused in two distinct session parts")
        XCTAssertNotEqual(first.timelinePage(botId: "writer").items.first?.id,
                          first.timelinePage(botId: "another-bot").items.first?.id)
    }

    func testHistoryCapDoesNotEvictReadingOrAdvanceItsCursor() throws {
        var history = TeamRoomHistory(entryLimit: 3)
        XCTAssertTrue(history.acceptLatest(page(part: 0, rows: [row(0, "4"), row(0, "5")],
                                                cursor: .init(part: 0, beforeSeq: 4))))
        let cursor = try XCTUnwrap(gaps(in: history).first)
        let before = history.entries.map(\.id)
        XCTAssertFalse(history.acceptOlder(page(part: 0, rows: [row(0, "1"), row(0, "2"), row(0, "3")]), at: cursor))
        XCTAssertEqual(history.entries.map(\.id), before)
        XCTAssertFalse(history.acceptLatest(page(part: 0, rows: [row(0, "4"), row(0, "5"), row(0, "6"), row(0, "7")],
                                                 cursor: .init(part: 0, beforeSeq: 4))))
        XCTAssertEqual(history.entries.map(\.id), before)
        XCTAssertEqual(gaps(in: history).first, cursor)
        XCTAssertEqual(history.latest?.items.count, 2)
    }

    func testHistoryByteBudgetRejectsCumulativeGrowthWithoutChangingTheReadingAnchor() throws {
        let first = row(0, "4", text: String(repeating: "汉", count: 160))
        let next = row(0, "5", text: String(repeating: "字", count: 160))
        XCTAssertGreaterThan(first.retentionBytes, first.text?.count ?? 0)
        let budget = first.retentionBytes + next.retentionBytes
        var history = TeamRoomHistory(entryLimit: 1_500, byteLimit: budget)
        XCTAssertTrue(history.acceptLatest(page(part: 0, rows: [first], cursor: .init(part: 0, beforeSeq: 4))))
        let gap = try XCTUnwrap(gaps(in: history).first)
        let originalIDs = history.entries.map(\.id)
        let older = row(0, "3", text: String(repeating: "旧", count: 175))
        XCTAssertFalse(history.acceptOlder(page(part: 0, rows: [older]), at: gap))
        XCTAssertFalse(history.acceptLatest(page(part: 0, rows: [first, next], cursor: .init(part: 0, beforeSeq: 4))))
        XCTAssertEqual(history.entries.map(\.id), originalIDs)
        XCTAssertEqual(items(in: history), [first])
        XCTAssertEqual(gaps(in: history), [gap])
    }

    func testHistoryByteBudgetAllowsAnExactFitAndRejectsOversizedInitialPage() {
        let item = row(0, "4", text: "完整")
        var history = TeamRoomHistory(byteLimit: item.retentionBytes + 128)
        XCTAssertTrue(history.acceptLatest(page(part: 0, rows: [item])))
        var tooSmall = TeamRoomHistory(byteLimit: item.retentionBytes + 127)
        XCTAssertFalse(tooSmall.acceptLatest(page(part: 0, rows: [item])))
        XCTAssertTrue(tooSmall.entries.isEmpty)
        XCTAssertNil(tooSmall.latest)
    }

    func testPollBackoffIsBoundedAndManualSuccessRestoresFastCadence() {
        var cadence = TeamPollCadence()
        XCTAssertEqual(cadence.intervalNanoseconds(activeWork: true), 4_000_000_000)
        XCTAssertEqual(cadence.intervalNanoseconds(activeWork: false), 15_000_000_000)
        cadence.failed()
        XCTAssertEqual(cadence.intervalNanoseconds(activeWork: true), 15_000_000_000)
        cadence.failed()
        XCTAssertEqual(cadence.intervalNanoseconds(activeWork: false), 30_000_000_000)
        for _ in 0..<10 { cadence.failed() }
        XCTAssertEqual(cadence.intervalNanoseconds(activeWork: true), 120_000_000_000)
        cadence.succeeded()
        XCTAssertEqual(cadence.intervalNanoseconds(activeWork: true), 4_000_000_000)
    }

    func testMailReceiptOnlyReportsDeliveryWhenServerStateConfirms() {
        XCTAssertEqual(TeamApprovalReceipt.mail(status: nil), .mailDeliveryUnknown)
        XCTAssertEqual(TeamApprovalReceipt.mail(status: "pending"), .mailDeliveryUnknown)
        XCTAssertEqual(TeamApprovalReceipt.mail(status: "failed"), .mailFailed)
        XCTAssertEqual(TeamApprovalReceipt.mail(status: "sent"), .mailSent)
        XCTAssertFalse(TeamDecision.decline.checksConnectorConfiguration)
        XCTAssertTrue(TeamDecision.approve.checksConnectorConfiguration)
    }

    private func page(part: Int, rows: [TeamRoomItem], cursor: TeamRoomPage.Cursor? = nil) -> TeamRoomPage {
        .init(roomId: "room-7", items: rows, cursor: cursor ?? (part > 0 ? .init(part: part - 1, beforeSeq: nil) : nil),
              running: rows.contains { $0.live == true }, speaking: nil)
    }

    private func row(_ part: Int, _ id: String, text: String? = nil, live: Bool = false) -> TeamRoomItem {
        .init(id: "part:\(part):\(id)", kind: "bot", event: nil, name: "Bot", text: text,
              time: nil, code: nil, images: nil, live: live)
    }

    private func gaps(in history: TeamRoomHistory) -> [TeamRoomHistory.Gap] {
        history.entries.compactMap { if case .load(let gap) = $0 { return gap }; return nil }
    }

    private func items(in history: TeamRoomHistory) -> [TeamRoomItem] {
        history.entries.compactMap { if case .message(let row) = $0 { return row }; return nil }
    }

}
