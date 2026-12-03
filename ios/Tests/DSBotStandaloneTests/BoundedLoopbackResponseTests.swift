import Foundation
import XCTest
@testable import DSBotStandalone

final class BoundedLoopbackResponseTests: XCTestCase {
    private struct Bytes: AsyncSequence {
        let values: [UInt8]
        struct Iterator: AsyncIteratorProtocol {
            var remaining: ArraySlice<UInt8>
            mutating func next() async -> UInt8? { remaining.popFirst() }
        }
        func makeAsyncIterator() -> Iterator { Iterator(remaining: values[...]) }
    }

    func testAcceptsExactCapAndEmptyBody() async throws {
        let values = [UInt8](repeating: 0x41, count: 4097)
        let exact = try await DSBoundedLoopbackResponse.collect(Bytes(values: values), expectedLength: 4097, maxBytes: 4097)
        XCTAssertEqual(exact, Data(values))
        let empty = try await DSBoundedLoopbackResponse.collect(Bytes(values: []), expectedLength: 0, maxBytes: 4)
        XCTAssertTrue(empty.isEmpty)
    }

    func testClosesAtFirstExtraByteWithoutDependingOnHeader() async {
        for hint: Int64 in [-1, 1, 20] {
            do {
                _ = try await DSBoundedLoopbackResponse.collect(Bytes(values: [0, 1, 2]), expectedLength: hint, maxBytes: 2)
                XCTFail("Accepted oversized transfer with length hint \(hint)")
            } catch {
                XCTAssertEqual(error as? DSBoundedLoopbackResponse.Failure, .tooLarge(limit: 2))
            }
        }
    }

    func testRefusesNonLoopbackBeforeAnyTransfer() throws {
        func permits(_ value: String) throws -> Bool {
            DSBoundedLoopbackResponse.isLoopbackURL(try XCTUnwrap(URL(string: value)))
        }
        XCTAssertTrue(try permits("http://127.0.0.1:12345/api"))
        XCTAssertTrue(try permits("http://[::1]:12345/api"))
        XCTAssertFalse(try permits("http://127.0.0.2:12345/api"))
        XCTAssertFalse(try permits("http://127.0.0.1.example.invalid:12345/api"))
        XCTAssertFalse(try permits("http://user@localhost:12345/api"))
        XCTAssertFalse(try permits("http://localhost/api"))
    }
}
