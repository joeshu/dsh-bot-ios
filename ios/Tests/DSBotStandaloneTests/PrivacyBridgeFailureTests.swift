import XCTest
@testable import DSBotStandalone

@MainActor
final class PrivacyBridgeFailureTests: XCTestCase {
    func testUnavailableRuntimeCannotAppearAsEmptyPrivacyDashboard() async {
        let host = LocalAgentHost()
        do {
            _ = try await host.fetchPrivacyDashboard()
            XCTFail("A disconnected runtime must not replace saved permissions with defaults")
        } catch { assertChannelClosed(error) }
    }

    func testUnavailableRuntimeCannotConfirmPermissionChange() async {
        let host = LocalAgentHost()
        do {
            _ = try await host.setPrivacyPermission(key: "toolsEnabled", enabled: false)
            XCTFail("A permission write requires a runtime acknowledgement")
        } catch { assertChannelClosed(error) }
    }

    func testUnavailableRuntimeCannotExportFakeEmptyJSON() async {
        let host = LocalAgentHost()
        do {
            _ = try await host.exportAllPersonalDataJSON()
            XCTFail("Export must fail instead of showing an invented {} success")
        } catch { assertChannelClosed(error) }
    }

    func testUnavailableRuntimeCannotConfirmDestructiveClear() async {
        let host = LocalAgentHost()
        do {
            try await host.clearPrivacyData(scope: "all", confirmPhrase: "CONFIRM_CLEAR")
            XCTFail("Clear must fail before the UI proceeds to Keychain deletion")
        } catch { assertChannelClosed(error) }
    }

    private func assertChannelClosed(_ error: Error, file: StaticString = #filePath, line: UInt = #line) {
        guard let ipcError = error as? IPCFrameError, case .channelClosed = ipcError else {
            return XCTFail("Expected channelClosed, got \(error)", file: file, line: line)
        }
    }
}
