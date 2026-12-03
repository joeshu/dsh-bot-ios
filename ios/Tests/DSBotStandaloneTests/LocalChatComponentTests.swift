import Foundation
import XCTest
@testable import DSBotStandalone

/// Functional coverage for the chat/file preview, local size sampling, and composer/host data contracts.
final class LocalChatComponentTests: XCTestCase {
    func testShortOutputRetainsOriginalBytesIncludingEmptyAndCRLFRows() {
        for text in ["", "  é\r\n\r\n💬\n"] {
            let cut = OutputCut(text)
            XCTAssertEqual(Array(cut.full.utf8), Array(text.utf8))
            XCTAssertEqual(Array(cut.folded.utf8), Array(text.utf8))
            XCTAssertEqual(cut.originalByteCount, text.utf8.count)
            XCTAssertEqual(cut.lines, text.isEmpty ? 1 : 4)
            XCTAssertFalse(cut.clipped)
            XCTAssertFalse(cut.folds)
            XCTAssertEqual(cut.fullFirstLine, 1)
            XCTAssertEqual(cut.foldedFirstLine, 1)
        }
    }

    func testCollapsedOutputShowsLastRowsWithOriginalLineOffsets() {
        let lines = (1...30).map { "row \($0)" }
        let original = lines.joined(separator: "\r\n")
        let cut = OutputCut(original)
        XCTAssertEqual(cut.lines, 30)
        XCTAssertEqual(cut.folded, lines.suffix(16).joined(separator: "\r\n"))
        XCTAssertEqual(cut.foldedFirstLine, 15)
        XCTAssertEqual(cut.full, original)
        XCTAssertTrue(cut.folds)
        XCTAssertFalse(cut.clipped)
    }

    func testOversizedSingleLineKeepsValidUTF8SuffixAndTrueSourceSize() {
        let original = String(repeating: "甲🙏", count: 10_000) + "!"
        let cut = OutputCut(original)
        XCTAssertTrue(cut.clipped)
        XCTAssertTrue(cut.folds)
        XCTAssertEqual(cut.originalByteCount, 70_001)
        XCTAssertEqual(cut.lines, 1)
        XCTAssertLessThanOrEqual(cut.full.utf8.count, OutputCut.expandedByteLimit)
        XCTAssertLessThanOrEqual(cut.folded.utf8.count, OutputCut.collapsedByteLimit)
        XCTAssertGreaterThan(cut.full.utf8.count, cut.folded.utf8.count)
        XCTAssertTrue(original.utf8.suffix(cut.full.utf8.count).elementsEqual(cut.full.utf8))
        XCTAssertTrue(original.utf8.suffix(cut.folded.utf8.count).elementsEqual(cut.folded.utf8))
        XCTAssertEqual(cut.fullFirstLine, 1)
    }

    func testClippedMultiLineOutputPrefersWholeRows() {
        let source = "heading\n" + String(repeating: "x", count: 51_000) + "\nlast\n"
        let cut = OutputCut(source)
        XCTAssertTrue(cut.clipped)
        XCTAssertFalse(cut.folds)
        XCTAssertEqual(cut.full, "last\n")
        XCTAssertEqual(cut.folded, "last\n")
        XCTAssertEqual(cut.lines, 4)
        XCTAssertEqual(cut.fullFirstLine, 3)
        XCTAssertEqual(cut.foldedFirstLine, 3)
        XCTAssertEqual(cut.originalByteCount, source.utf8.count)
    }

    func testByteClippingOmitsPartialGraphemeClustersInBothPreviews() {
        for pattern in ["🇨🇳", "e\u{301}", "👩‍👩‍👧‍👦"] {
            let source = String(repeating: pattern, count: 20_000) + "!"
            let cut = OutputCut(source)
            XCTAssertTrue(cut.clipped)
            for (text, limit) in [(cut.full, OutputCut.expandedByteLimit),
                                  (cut.folded, OutputCut.collapsedByteLimit)] {
                let fullClusters = (limit - 1) / pattern.utf8.count
                XCTAssertTrue(text.utf8.elementsEqual((String(repeating: pattern, count: fullClusters) + "!").utf8))
            }
        }
    }

    func testQueueSnapshotSeparatesPreviewFromDispatchAndRecovery() {
        let rawText = "  请 核对\r\n\n 附件  "
        let dispatchText = "文件：files/a.txt\n\n" + rawText
        let row = QueueRow(
            text: dispatchText, rawInputText: rawText, model: "selected-model",
            imagePaths: ["z.png"], attachmentPaths: ["a.txt", "z.png"],
            attachments: ["a.txt", "z.png"], isPrivate: true
        )
        XCTAssertEqual(row.preview, "请 核对 附件")
        XCTAssertEqual(row.text, dispatchText)
        XCTAssertEqual(row.rawInputText, rawText)
        XCTAssertEqual(row.model, "selected-model")
        XCTAssertEqual(row.imagePaths, ["z.png"])
        XCTAssertEqual(row.attachmentPaths, ["a.txt", "z.png"])
        XCTAssertEqual(row.attachments, ["a.txt", "z.png"])
        XCTAssertTrue(row.isPrivate)
        XCTAssertFalse(row.canSteer)
        XCTAssertNotEqual(row.id, QueueRow(text: dispatchText, rawInputText: rawText, model: "selected-model").id)
    }

    func testQueueUsesAllAttachmentCarriersAndDoesNotRevealInternalPathsInPreview() {
        let sent = "MARKER /internal/temp"
        let path = QueueRow(text: sent, rawInputText: "", model: "m", attachmentPaths: ["a.txt"])
        let name = QueueRow(text: sent, rawInputText: " \n ", model: "m", attachments: ["a.txt"])
        let image = QueueRow(text: sent, rawInputText: "", model: "m", imagePaths: ["a.png"])
        for row in [path, name, image] {
            XCTAssertFalse(row.canSteer)
            XCTAssertEqual(row.preview, "附件消息")
            XCTAssertEqual(row.text, sent)
        }
        let text = String(repeating: "字", count: 1_000)
        let plain = QueueRow(text: text, rawInputText: text, model: "m")
        XCTAssertTrue(plain.canSteer)
        XCTAssertEqual(plain.preview, String(repeating: "字", count: 80) + "…")
        XCTAssertEqual(plain.rawInputText, text)
    }

    func testQueuePreviewRetainsGraphemesAndRecoveryMergesExactDrafts() {
        let clusters = String(repeating: "👩‍💻", count: 90)
        let row = QueueRow(text: "generated metadata", rawInputText: " \r\n" + clusters, model: "m")
        XCTAssertEqual(row.preview, String(repeating: "👩‍💻", count: 80) + "…")
        XCTAssertEqual(row.restoringComposerText(" \t"), " \r\n" + clusters + "\n \t")
        XCTAssertEqual(row.restoringComposerText("\r\nnext"), " \r\n" + clusters + "\r\nnext")
        let attachmentOnly = QueueRow(text: "generated metadata", rawInputText: "", model: "m", attachments: ["a"])
        XCTAssertEqual(attachmentOnly.restoringComposerText(" \t"), " \t")
    }

    func testQueueDispatchSerializesPerSessionAndClearDoesNotResurrectRows() {
        var ledger = QueueDispatchLedger()
        XCTAssertFalse(ledger.finish(session: "first"))
        XCTAssertTrue(ledger.begin(session: "first"))
        XCTAssertTrue(ledger.isBusy(session: "first"))
        XCTAssertFalse(ledger.begin(session: "first"))
        XCTAssertTrue(ledger.begin(session: "second"))
        ledger.clear(session: "first")
        ledger.clear(session: "first")
        XCTAssertTrue(ledger.isBusy(session: "first"))
        XCTAssertFalse(ledger.begin(session: "first"))
        XCTAssertFalse(ledger.finish(session: "first"))
        XCTAssertFalse(ledger.isBusy(session: "first"))
        XCTAssertTrue(ledger.isBusy(session: "second"))
        XCTAssertTrue(ledger.finish(session: "second"))
        ledger.clear(session: "first")
        XCTAssertTrue(ledger.begin(session: "first"))
        XCTAssertTrue(ledger.finish(session: "first"))
    }

    func testLayoutGuardOnlyReportsOncePerOscillationAndResetsAfterQuietInterval() {
        var guardState = LayoutLoopGuard()
        let a = CGSize(width: 100, height: 25)
        let b = CGSize(width: 120, height: 25)
        for round in [0.0, 1.0] {
            var hits = [Int]()
            for index in 0..<12 {
                if guardState.record(index.isMultiple(of: 2) ? a : b, at: round + Double(index) * 0.01) {
                    hits.append(index)
                }
            }
            XCTAssertEqual(hits, [8])
        }
    }

    func testLayoutGuardIgnoresStableSizeAndContinuousResizesAndRejectsInvalidInput() {
        var guardState = LayoutLoopGuard()
        for index in 0..<100 {
            let at = Double(index) * 0.001
            XCTAssertFalse(guardState.record(CGSize(width: 100 + CGFloat(index % 2) * 0.1, height: 25), at: at))
        }
        for index in 0..<100 {
            let size = CGSize(width: 100 + CGFloat(index), height: 25)
            XCTAssertFalse(guardState.record(size, at: 1 + Double(index) * 0.001))
        }
        XCTAssertFalse(guardState.record(CGSize(width: CGFloat.nan, height: 25), at: 1.2))
        XCTAssertFalse(guardState.record(CGSize(width: 100, height: 25), at: .infinity))
    }

    func testLayoutGuardDoesNotCollectSlowOrDriftingAlternation() {
        var guardState = LayoutLoopGuard()
        for index in 0..<30 {
            XCTAssertFalse(guardState.record(
                CGSize(width: index.isMultiple(of: 2) ? 100 : 120, height: 25), at: Double(index) * 0.05
            ))
        }
        guardState.reset()
        for index in 0..<50 {
            let distance = index.isMultiple(of: 2) ? 100.0 : 120.0
            let size = CGSize(width: distance + Double(index / 2) * 0.4, height: 25)
            XCTAssertFalse(guardState.record(size, at: Double(index) * 0.01))
        }
    }
}
