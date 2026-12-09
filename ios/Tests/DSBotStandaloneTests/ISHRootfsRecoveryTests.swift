import Foundation
import XCTest
@testable import DSBotStandalone

final class ISHRootfsRecoveryTests: XCTestCase {
    func testSchedulingRecoveryDoesNotChangeExistingRootfsOrBackups() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("AlpineRootfs")
        let backup = directory.appendingPathComponent("AlpineRootfs.backup-existing")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        try Data("existing data".utf8).write(to: root.appendingPathComponent("marker"))
        let store = ISHRootfsStore(supportDirectory: directory)

        try await store.scheduleRecovery()
        let status = await store.status()
        XCTAssertEqual(status.recoveryState, .awaitingAppRestart)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("marker"), encoding: .utf8), "existing data")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        try await store.confirmRecoveryMounted()
        let stillPending = await store.status()
        XCTAssertEqual(stillPending.recoveryState, .awaitingAppRestart)
    }

    func testFailedNextLaunchRetainsRequestAndExistingData() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("AlpineRootfs")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("existing data".utf8).write(to: root.appendingPathComponent("marker"))
        let request = directory.appendingPathComponent("rootfs-recovery-request.json")
        try Data(#"{"processIdentity":"an-earlier-process","strategy":"backupAndReplace","phase":"requested"}"#.utf8).write(to: request)
        // An empty test bundle forces resource validation to fail before replacement.
        let store = ISHRootfsStore(bundle: Bundle(for: Self.self), supportDirectory: directory)

        do {
            _ = try await store.installIfNeeded()
            XCTFail("Missing recovery resources must fail")
        } catch {}
        let status = await store.status()
        XCTAssertEqual(status.recoveryState, .awaitingStart)
        XCTAssertNotNil(status.recoveryError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: request.path))
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("marker"), encoding: .utf8), "existing data")
    }
}
