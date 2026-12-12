import XCTest
@testable import DSBotStandalone

final class NativePythonTrustTests: XCTestCase {
    func testRetiredWorkerReleasesOnlyItsPythonPackageLease() async throws {
        let runner = EmbeddedPythonRunner()
        let oldWorker = UUID()
        let newWorker = UUID()
        let oldLease = UUID()
        let newLease = UUID()
        try await runner.beginPackageUpdate(id: oldLease, workerID: oldWorker)
        await runner.retirePackageWorker(oldWorker)

        let acquired = expectation(description: "New worker obtains the freed package lease")
        let next = Task {
            try await runner.beginPackageUpdate(id: newLease, workerID: newWorker)
            acquired.fulfill()
        }
        await fulfillment(of: [acquired], timeout: 2)
        await runner.endPackageUpdate(id: oldLease)
        try await next.value
        await runner.endPackageUpdate(id: newLease)
        do {
            try await runner.beginPackageUpdate(id: UUID(), workerID: oldWorker)
            XCTFail("A delayed request from the retired worker must be rejected")
        } catch is CancellationError {}
    }

    func testCaughtInterruptCannotTurnTimeoutIntoSuccess() async throws {
        #if DSBOT_PYTHON_NATIVE_ENABLED
        let report = try await EmbeddedPythonRunner.shared.executeDetailed(
            code: "import time\nprint('started')\ntry:\n    time.sleep(1.4)\nexcept KeyboardInterrupt:\n    pass",
            sessionID: "timeout-receipt", turnID: UUID().uuidString, timeoutMilliseconds: 1000
        )
        XCTAssertNotEqual(report.exitCode, 0)
        XCTAssertTrue(report.output.contains("started"))
        XCTAssertTrue(report.error?.contains("timed out") == true)
        #else
        throw XCTSkip("Requires embedded CPython")
        #endif
    }

    func testNativePythonLimitsOutputWhileWriting() async throws {
        #if DSBOT_PYTHON_NATIVE_ENABLED
        let report = try await EmbeddedPythonRunner.shared.executeDetailed(
            code: "import sys\nfor _ in range(100000): sys.stdout.write('')\nprint('x' * 50000)",
            sessionID: "native-python-output-test",
            turnID: "native-python-output-test",
            timeoutMilliseconds: 10_000
        )
        XCTAssertEqual(report.exitCode, 0, report.error ?? "")
        XCTAssertLessThanOrEqual(report.output.count, 32_000)
        XCTAssertTrue(report.output.contains("输出已截断"))
        #else
        throw XCTSkip("Only the Route C simulator configuration links embedded Python")
        #endif
    }

    func testNativePythonBootLoadsBundledTrustWithoutNetwork() async throws {
        #if DSBOT_PYTHON_NATIVE_ENABLED
        XCTAssertTrue(EmbeddedPythonRunner.isAvailable, "Candidate simulator must link native Python")
        let script = """
        import os
        import ssl
        import urllib.request
        ca = os.environ.get('SSL_CERT_FILE', '')
        assert ca.endswith('/dsbot-cacert.pem') and os.path.isfile(ca), ca
        context = ssl.create_default_context()
        assert context.cert_store_stats().get('x509_ca', 0) > 100
        assert context.check_hostname and context.verify_mode == ssl.CERT_REQUIRED
        urllib.request.build_opener()
        print('native-trust-ok')
        """
        let report = try await EmbeddedPythonRunner.shared.executeDetailed(
            code: script,
            sessionID: "native-python-trust-test",
            turnID: "native-python-trust-test",
            timeoutMilliseconds: 10_000
        )
        XCTAssertEqual(report.exitCode, 0, report.error ?? "")
        XCTAssertTrue(report.output.contains("native-trust-ok"), report.error ?? "")
        #else
        throw XCTSkip("Only the Route C simulator configuration links embedded Python")
        #endif
    }
}
