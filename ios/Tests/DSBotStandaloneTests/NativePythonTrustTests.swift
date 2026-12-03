import XCTest
@testable import DSBotStandalone

final class NativePythonTrustTests: XCTestCase {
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
