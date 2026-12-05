import XCTest
import PDFKit
@testable import DSBotStandalone

final class OrganizerPageTests: XCTestCase {
    @MainActor
    func testPDFExportProducesReadablePDFInsteadOfHTMLSource() throws {
        let data = SessionOrganizerView.renderHTMLToPDF(html: "<html><body><h1>Export sample</h1><p>Conversation text</p></body></html>")
        XCTAssertTrue(data.starts(with: Data("%PDF-".utf8)))
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(document.pageCount, 0)
        XCTAssertTrue(document.string?.contains("Conversation text") == true)
    }

    @MainActor
    func testFolderMutationsFailWhenRuntimeIsUnavailable() async {
        let host = LocalAgentHost()
        do {
            try await host.createOrganizerFolder(name: "Keep this draft")
            XCTFail("Creating a folder without a runtime must fail")
        } catch { XCTAssertTrue(error is IPCFrameError) }
        do {
            try await host.deleteOrganizerFolder(id: "missing")
            XCTFail("Deleting a folder without a runtime must fail")
        } catch { XCTAssertTrue(error is IPCFrameError) }
        do {
            try await host.assignSession("missing", toFolder: "folder")
            XCTFail("Moving a session without a runtime must fail")
        } catch { XCTAssertTrue(error is IPCFrameError) }
    }

    @MainActor
    func testOrganizerReadFailuresAreNotReportedAsEmptyLists() async {
        let host = LocalAgentHost()
        do {
            _ = try await host.listOrganizerFolders()
            XCTFail("An unavailable runtime is not an empty folder list")
        } catch { XCTAssertTrue(error is IPCFrameError) }
        do {
            _ = try await host.listOrganizedSessions()
            XCTFail("An unavailable runtime is not an empty session list")
        } catch { XCTAssertTrue(error is IPCFrameError) }
    }

    @MainActor
    func testPluginDeveloperActionsFailWhenRuntimeIsUnavailable() async {
        let host = LocalAgentHost()
        do {
            _ = try await host.scaffoldLocalPlugin(name: "sample-tool", description: "", version: "0.1.0", tools: ["hello"], outputDir: "/tmp/unused-plugin-test")
            XCTFail("Scaffolding without a runtime must fail")
        } catch { XCTAssertTrue(error is IPCFrameError) }
        do {
            _ = try await host.smokeTestLocalPlugin(pluginDir: "/tmp/unused-plugin-test")
            XCTFail("Smoke testing without a runtime must fail")
        } catch { XCTAssertTrue(error is IPCFrameError) }
        do {
            _ = try await host.packageLocalPluginRelease(pluginDir: "/tmp/unused-plugin-test")
            XCTFail("Packaging without a runtime must fail")
        } catch { XCTAssertTrue(error is IPCFrameError) }
    }
}
