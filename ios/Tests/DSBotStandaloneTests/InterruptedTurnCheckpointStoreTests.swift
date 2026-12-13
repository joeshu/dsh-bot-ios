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

extension InterruptedTurnCheckpointStoreTests {
    func testTaskSurvivesWithoutUncommittedText() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let task = TaskCheckpoint(goal: "验证文件", sequence: 12, messageID: "goal", latestID: "steer", cause: .context)
        let record = StreamingDraftRecord(task: task, sessionId: "a", content: "", reasoning: "", updatedAt: .now)
        try InterruptedTurnCheckpointStore.write(record, to: root.appendingPathComponent("t.json"))
        let restored = InterruptedTurnCheckpointStore.read(in: root, legacyURL: root.appendingPathComponent("legacy.json"))
        let saved = try XCTUnwrap(restored.first?.1.task)
        XCTAssertTrue(saved.anchored)
        XCTAssertEqual(saved.payload["compact"] as? Bool, true)
        XCTAssertEqual(saved.latestID, "steer")
        XCTAssertEqual(saved.messageID, "goal")
        XCTAssertEqual(saved.goal, "验证文件")
        XCTAssertFalse(TaskCheckpoint(goal: "未提交").anchored)
    }

    func testRecoveryReasonsAreDistinct() {
        XCTAssertEqual(TaskInterruption.classify("Python execution timed out", status: "error"), .python)
        XCTAssertEqual(TaskInterruption.classify("IPC channel closed", status: "error"), .ipc)
        XCTAssertEqual(TaskInterruption.classify("maximum context length exceeded", status: "error"), .context)
        XCTAssertEqual(TaskInterruption.classify("network timeout", status: "error"), .network)
        XCTAssertEqual(TaskInterruption.classify("模型服务异常", status: "error"), .model)
        XCTAssertEqual(TaskInterruption.classify("系统内存紧张", status: "aborted"), .memory)
        XCTAssertEqual(TaskInterruption.classify(nil, status: "aborted"), .stopped)
        XCTAssertEqual(TaskInterruption.classify("输出预算不足", status: "incomplete"), .budget)
    }
}
