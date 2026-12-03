import Foundation
import ImageIO
import UniformTypeIdentifiers
import PencilKit
import UIKit
import WebKit
import XCTest
@testable import DSBotStandalone

final class LocalFilePresentationTests: XCTestCase {
    func testMarkupIsOptInAndOrdinaryFormatsHaveNativeRoutes() {
        XCTAssertEqual(DSBotFileRenderer.candidates(for: "index.HTML"), [.text, .webPreview])
        XCTAssertEqual(DSBotFileRenderer.candidates(for: "drawing.svg"), [.text, .webPreview])
        XCTAssertEqual(DSBotFileRenderer.candidates(for: "readme.md"), [.markdown, .text])
        XCTAssertEqual(DSBotFileRenderer.candidates(for: "report.pdf"), [.pdf])
        XCTAssertEqual(DSBotFileRenderer.candidates(for: "slides.pptx"), [.quickLook])
        XCTAssertTrue(DSBotFileRenderer.isPicture("photo.PNG"))
        XCTAssertFalse(DSBotFileRenderer.isPicture("drawing.svg"))
        XCTAssertTrue(DSCodeLanguage.detect(fileExtension: "txt").defaultWrap)
        XCTAssertFalse(DSCodeLanguage.detect(fileExtension: "swift").defaultWrap)
    }

    func testWindowKeepsBlankRowsAndCapsRowsAndBytes() {
        let original = "let first = 1\r\n\r\n" +
            String(repeating: "ü", count: 3_000) + "\n" +
            String(repeating: "tail\n", count: DSFilePreviewWindow.lineLimit)
        let window = DSFilePreviewWindow(original)
        XCTAssertTrue(window.wasClipped)
        XCTAssertEqual(window.lines.count, DSFilePreviewWindow.lineLimit)
        XCTAssertEqual(window.lines[0], "let first = 1")
        XCTAssertEqual(window.lines[1], "")
        XCTAssertEqual(window.lines[2].utf8.count, DSFilePreviewWindow.lineByteLimit + "…".utf8.count)

        let rendered = window.renderedLine(0, language: .detect(fileExtension: "swift"), query: "FIRST")
        XCTAssertEqual(String(rendered.characters), "let first = 1")
        XCTAssertGreaterThan(rendered.runs.count, 2)
    }

    func testSearchFindsMatchesPastTheOpeningWindowAndPastLongLineCutoff() {
        let longRow = String(repeating: "x", count: 10_000) + "NEEDLE"
        let source = String(repeating: "other\n", count: DSFilePreviewWindow.lineLimit) + longRow
        let matches = DSFilePreviewWindow(searching: source, for: "needle")
        XCTAssertEqual(matches.matchLineNumbers, [DSFilePreviewWindow.lineLimit + 1])
        XCTAssertEqual(matches.lines.count, 1)
        XCTAssertTrue(matches.lines[0].hasSuffix("NEEDLE"))
    }

    func testSearchCountsAllLoadedMatchesWithoutRetainingAllResults() {
        let count = DSFilePreviewWindow.matchLimit + 73
        let source = String(repeating: "needle needle\r\n", count: count)
        let result = DSFilePreviewWindow(searching: source, for: "Needle")
        XCTAssertEqual(result.matchCount, count, "Count lines, not occurrences or retained rows")
        XCTAssertEqual(result.lines.count, DSFilePreviewWindow.matchLimit)
        XCTAssertEqual(result.matchLineNumbers?.last, DSFilePreviewWindow.matchLimit)
    }

    func testWebDocumentHasLeadingPolicyAndSVGIsAnImage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let html = directory.appendingPathComponent("test.html")
        let svg = directory.appendingPathComponent("test.svg")
        let oversized = directory.appendingPathComponent("oversized.html")
        let link = directory.appendingPathComponent("link.html")
        let source = #"<base href="https://example.invalid"><script>void 0</script>"#
        try source.write(to: html, atomically: true, encoding: .utf8)
        try #"<svg xmlns="http://www.w3.org/2000/svg"></svg>"#.write(to: svg, atomically: true, encoding: .utf8)
        try Data(repeating: 0x41, count: DSLocalWebDocument.limit + 1).write(to: oversized)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: html)

        let document = try XCTUnwrap(DSLocalWebDocument.document(from: html))
        XCTAssertTrue(document.contains("script-src 'none'"))
        XCTAssertTrue(document.contains("base-uri 'none'"))
        XCTAssertLessThan(try XCTUnwrap(document.range(of: "Content-Security-Policy")).lowerBound,
                          try XCTUnwrap(document.range(of: "<base href")).lowerBound)
        let encoded = try XCTUnwrap(DSLocalWebDocument.document(from: svg))
        XCTAssertTrue(encoded.contains("data:image/svg+xml;base64,"))
        XCTAssertFalse(encoded.contains("<svg"))
        XCTAssertNil(DSLocalWebDocument.document(from: oversized))
        XCTAssertNil(DSLocalWebDocument.document(from: link))
        XCTAssertNil(DSLocalWebDocument.document(from: URL(string: "https://example.invalid/test.html")!))
    }

    @MainActor
    func testOfflineNavigationGateAllowsExactlyOneSyntheticMainFrameLoad() {
        let gate = DSOfflineWebNavigationGate { _ in XCTFail("No navigation started") }
        let blank = URL(string: "about:blank")
        XCTAssertFalse(gate.permitInitialNavigation(isMainFrame: false, type: .other, url: blank))
        XCTAssertFalse(gate.permitInitialNavigation(isMainFrame: true, type: .linkActivated, url: blank))
        XCTAssertFalse(gate.permitInitialNavigation(isMainFrame: true, type: .other, url: URL(string: "about:srcdoc")))
        XCTAssertTrue(gate.permitInitialNavigation(isMainFrame: true, type: .other, url: blank))
        XCTAssertFalse(gate.permitInitialNavigation(isMainFrame: true, type: .other, url: blank))
    }

    @MainActor
    func testOfflineWebKitLoadsLocalMarkupWithoutRunningInlineJavaScriptAndTearsDown() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".html")
        defer { try? FileManager.default.removeItem(at: url) }
        try "<title>Local preview</title><script>document.title = 'Executed'</script><p>offline</p>"
            .write(to: url, atomically: true, encoding: .utf8)
        let document = try XCTUnwrap(DSLocalWebDocument.document(from: url))
        let compiled: WKContentRuleList? = await withCheckedContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: DSLocalWebDocument.ruleIdentifier + ".test",
                encodedContentRuleList: DSLocalWebDocument.networkBlockRules
            ) { rules, _ in continuation.resume(returning: rules) }
        }
        let rules = try XCTUnwrap(compiled)
        let completed = expectation(description: "In-memory WebKit navigation finishes")
        var liveEvents: [Bool] = []
        let gate = DSOfflineWebNavigationGate { succeeded in
            liveEvents.append(succeeded)
            if liveEvents.count == 1 { completed.fulfill() }
        }
        let view = gate.makeView(document: document, rules: rules)
        await fulfillment(of: [completed], timeout: 10)
        XCTAssertEqual(liveEvents, [true])
        // didFinish and WebKit's title publication are separate callbacks.
        // Wait only for a non-empty title so an executed script still fails.
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while view.title?.isEmpty != false && clock.now < deadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(view.title, "Local preview")

        gate.webViewWebContentProcessDidTerminate(view)
        XCTAssertEqual(liveEvents, [true, false])
        gate.stop(view)
        XCTAssertNil(view.navigationDelegate)
        gate.webViewWebContentProcessDidTerminate(view)
        XCTAssertEqual(liveEvents, [true, false], "Teardown ignores late callbacks")
    }

    func testPreviewLoadMakesClippingAndInvalidUTF8Distinct() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("source.txt")
        try "A😀B".write(to: url, atomically: true, encoding: .utf8)

        let full = try DSPreviewSource.read(url, byteLimit: 6)
        XCTAssertTrue(full.isComplete)
        XCTAssertEqual(full.text, "A😀B")

        let preview = try DSPreviewSource.read(url, byteLimit: 4)
        XCTAssertFalse(preview.isComplete)
        XCTAssertEqual(preview.byteCount, 6)
        XCTAssertEqual(preview.text, "A")
        XCTAssertEqual(DSPreviewUTF8.prefix("😀A".utf8, limit: 3), "")
        XCTAssertEqual(DSPreviewUTF8.suffix("😀A".utf8, limit: 3), "A")

        try Data([0x41, 0xFF]).write(to: url)
        XCTAssertThrowsError(try DSPreviewSource.read(url)) {
            guard let error = $0 as? DSPreviewLoadError, case .textEncoding = error else { return XCTFail("Unexpected error: \($0)") }
        }
        XCTAssertThrowsError(try DSPreviewSource.read(directory))
    }

    @MainActor
    func testFileImageThumbnailAndEmptyMarkupExportStayBoundedAndOriented() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2_600, height: 1_300), format: format).image { ctx in
            ctx.cgContext.setFillColor(UIColor.blue.cgColor)
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 2_600, height: 1_300))
        }
        let raw = try XCTUnwrap(image.cgImage)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, raw, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let thumbnail = try DSPreviewImage.read(url)
        XCTAssertEqual(MarkupGeometry.orientedPixelSize(thumbnail), CGSize(width: 1_024, height: 2_048))
        XCTAssertTrue(DSPreviewImage.fitsRasterBudget(try XCTUnwrap(thumbnail.cgImage)))

        let rotated = UIImage(cgImage: raw, scale: 1, orientation: .right)
        let output = try MarkupGeometry.composite(rotated, drawing: PKDrawing(), canvasBounds: .zero)
        XCTAssertEqual(MarkupGeometry.orientedPixelSize(output), CGSize(width: 1_024, height: 2_048))
        XCTAssertEqual(output.imageOrientation, .up)
    }

    @MainActor
    func testStageFitPreservesExtremeAspectAndDoesNotClaimReadinessAtZeroSize() {
        let stage = MarkupGeometry.stageSize(for: CGSize(width: 1, height: 2_048))
        XCTAssertEqual(stage.height, 768)
        XCTAssertEqual(stage.width, 0.375)
        XCTAssertNil(MarkupGeometry.fittedScale(stage: stage, viewport: .zero))
        XCTAssertEqual(MarkupGeometry.fittedScale(stage: stage, viewport: CGSize(width: 320, height: 384)), 0.5)
    }

    @MainActor
    func testCompositingUsesOriginalOrientedPixelsNotCanvasSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 64), format: format).image { ctx in
            ctx.cgContext.setFillColor(UIColor.white.cgColor)
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 120, height: 64))
        }
        let rotated = UIImage(cgImage: try XCTUnwrap(image.cgImage), scale: image.scale, orientation: .left)
        XCTAssertEqual(MarkupGeometry.orientedPixelSize(rotated), CGSize(width: 128, height: 240))

        let points = [CGPoint(x: 10, y: 10), CGPoint(x: 15, y: 25)].enumerated().map { index, location in
            PKStrokePoint(location: location, timeOffset: TimeInterval(index) * 0.2,
                          size: CGSize(width: 8, height: 8), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let stroke = PKStroke(ink: PKInk(.pen, color: .red), path: path, transform: .identity, mask: nil)
        let result = try MarkupGeometry.composite(rotated, drawing: PKDrawing(strokes: [stroke]),
                                              canvasBounds: CGRect(x: 0, y: 0, width: 32, height: 60))
        XCTAssertEqual(result.cgImage?.width, 128)
        XCTAssertEqual(result.cgImage?.height, 240)
        XCTAssertEqual(result.imageOrientation, .up)
    }
}
