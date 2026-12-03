import Foundation
import XCTest
@testable import DSBotStandalone

final class BackupFileInputTests: XCTestCase {
    func testAcceptsActualByteStreamExactlyAtLimit() throws {
        try withTemporaryData(Data(repeating: 0x41, count: BackupFileInput.maxBytes)) { file in
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            XCTAssertEqual(try BackupFileInput.boundedBytes(from: handle).count, BackupFileInput.maxBytes)
        }
    }

    func testRejectsOneByteOverActualLimitWithoutLoadingRemainder() throws {
        try withTemporaryData(Data(repeating: 0x41, count: BackupFileInput.maxBytes + 8192)) { file in
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            XCTAssertThrowsError(try BackupFileInput.boundedBytes(from: handle)) { error in
                guard let fileError = error as? BackupFileInput.Error, case .tooLarge = fileError else {
                    return XCTFail("Expected the file-size limit, got \(type(of: error))")
                }
            }
            XCTAssertEqual(try handle.offset(), UInt64(BackupFileInput.maxBytes + 1))
        }
    }

    func testScopedReadPreservesUTF8Text() throws {
        let text = #"{"title":"中文备份","text":"🙂"}"#
        try withTemporaryData(Data(text.utf8)) { file in
            XCTAssertEqual(try BackupFileInput.read(from: file), text)
        }
    }

    func testScopedReadRejectsOpaqueNonUTF8Bytes() throws {
        try withTemporaryData(Data([0xff, 0xfe, 0xc0])) { file in
            XCTAssertThrowsError(try BackupFileInput.read(from: file)) { error in
                guard let fileError = error as? BackupFileInput.Error, case .invalidEncoding = fileError else {
                    return XCTFail("Expected invalid UTF-8, got \(type(of: error))")
                }
            }
        }
    }

    private func withTemporaryData(_ bytes: Data, _ check: (URL) throws -> Void) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try bytes.write(to: file)
        try check(file)
    }
}
