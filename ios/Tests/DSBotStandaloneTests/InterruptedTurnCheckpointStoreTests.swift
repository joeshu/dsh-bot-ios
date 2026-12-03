import XCTest
@testable import DSBotStandalone

final class InterruptedTurnCheckpointStoreTests: XCTestCase {
    func testReadsOnlyValidRecordsAndDoesNotConsumeRecoveryOnOpen() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("legacy.json")
        let active = root.appendingPathComponent("partial.json")
        let first = StreamingDraftRecord(sessionId: "main", content: "", reasoning: "", updatedAt: .distantPast)
        let later = StreamingDraftRecord(sessionId: "main", content: "Visible fragment", reasoning: "", updatedAt: .now)
        try InterruptedTurnCheckpointStore.write(first, to: legacy)
        try InterruptedTurnCheckpointStore.write(later, to: active)
        try Data("invalid".utf8).write(to: root.appendingPathComponent("bad.json"))

        let results = InterruptedTurnCheckpointStore.read(in: root, legacyURL: legacy)
        XCTAssertEqual(results.map { $0.1.content }, [first.content, later.content])
        XCTAssertFalse(results.contains { $0.0.pathExtension != "json" || $0.0.lastPathComponent == "bad.json" })
        XCTAssertTrue(FileManager.default.fileExists(atPath: active.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path))
    }
}
