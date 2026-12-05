import Foundation
import XCTest
@testable import DSBotStandalone

final class WorkspacePageAuditTests: XCTestCase {
    func testWorkspaceTypePickerCombinesCategoriesWithCaseInsensitiveExtensions() {
        let code = URL(fileURLWithPath: "/workspace/files/main.SWIFT")
        let document = URL(fileURLWithPath: "/workspace/files/notes.md")
        let pdf = URL(fileURLWithPath: "/workspace/files/manual.PDF")
        XCTAssertTrue(WorkspaceFileCategory.matches("code", url: code, isDirectory: false))
        XCTAssertFalse(WorkspaceFileCategory.matches("doc", url: code, isDirectory: false))
        XCTAssertTrue(WorkspaceFileCategory.matches("doc", url: document, isDirectory: false))
        XCTAssertFalse(WorkspaceFileCategory.matches("media", url: document, isDirectory: false))
        XCTAssertTrue(WorkspaceFileCategory.matches("media", url: pdf, isDirectory: false))
        XCTAssertFalse(WorkspaceFileCategory.matches("code", url: pdf, isDirectory: false))
        for filter in ["code", "doc", "media", "all"] {
            XCTAssertTrue(WorkspaceFileCategory.matches(filter, url: URL(fileURLWithPath: "/workspace/files/subdirectory"), isDirectory: true))
        }
        XCTAssertTrue(WorkspaceFileCategory.matches("all", url: URL(fileURLWithPath: "/workspace/files/unknown.bin"), isDirectory: false))
    }

    @MainActor
    func testDisconnectedKnowledgeMutationsReportFailureInsteadOfSuccess() async {
        let host = LocalAgentHost()
        do {
            try await host.ingestKnowledgeDoc(title: "Draft", kind: "text", content: "Retain this on failure")
            XCTFail("Ingestion must throw when no runtime is connected")
        } catch {}
        do {
            try await host.updateLongTermMemory(id: "memory", content: "Draft")
            XCTFail("Editing must throw when no runtime is connected")
        } catch {}
        do {
            try await host.forgetLongTermMemory(id: "memory")
            XCTFail("Forgetting must throw when no runtime is connected")
        } catch {}
        do {
            try await host.deleteKnowledgeDoc(docId: "document")
            XCTFail("Deleting must throw when no runtime is connected")
        } catch {}
    }
}
