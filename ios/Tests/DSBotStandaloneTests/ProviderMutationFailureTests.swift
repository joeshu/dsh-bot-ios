import XCTest
@testable import DSBotStandalone

final class ProviderMutationFailureTests: XCTestCase {
    @MainActor
    func testDeletingActiveProviderDoesNotReimportItsEndpoint() async throws {
        let host = LocalAgentHost.shared
        if host.state == .idle { await host.boot() }
        let deadline = Date().addingTimeInterval(60)
        while host.state == .starting && Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard host.state == .ready else {
            throw IPCFrameError.channelClosed
        }
        let originalEndpoint = host.apiBaseURL
        let originalModels = host.models
        let originalBots = host.bots
        let originalProviders = await host.listLLMProviders()
        let originalDefault = try XCTUnwrap(originalProviders.first(where: \.isDefault) ?? originalProviders.first)
        let id = "delete-regression-" + UUID().uuidString.lowercased()
        let endpoint = "https://" + id + ".example/v1"
        var failure: Error?
        do {
            try await host.upsertLLMProvider(id: id, name: "Deletion regression", protocolKind: "openai",
                baseUrl: endpoint, models: ["regression-model"], isDefault: true)
            try await host.deleteLLMProvider(id: id)
            // Refresh twice: reconciliation used to recreate the deleted endpoint
            // as custom-<host>, even though deletion of the original ID succeeded.
            _ = await host.listLLMProviders()
            let afterRefresh = await host.listLLMProviders()
            XCTAssertFalse(afterRefresh.contains { $0.id == id || $0.baseUrl == endpoint })
            XCTAssertNotEqual(host.apiBaseURL, endpoint)
            XCTAssertFalse(ProviderProfileStore.shared.profiles.contains { $0.apiBaseURL == endpoint })
        } catch { failure = error }
        // Restore the shared simulator host even when the assertion setup fails.
        try? await host.deleteLLMProvider(id: id)
        try await host.upsertLLMProvider(id: originalDefault.id, name: originalDefault.name,
            protocolKind: originalDefault.protocolKind, baseUrl: originalDefault.baseUrl,
            models: originalDefault.models, isDefault: true)
        host.apiBaseURL = originalEndpoint
        host.models = originalModels
        host.bots = originalBots
        if let failure { throw failure }
    }

    @MainActor
    func testUnavailableRuntimeDoesNotApplyUnacknowledgedDefaultProvider() async {
        let host = LocalAgentHost()
        let originalEndpoint = host.apiBaseURL
        let originalModels = host.models
        let originalBots = host.bots
        let profiles = ProviderProfileStore.shared.profiles
        do {
            try await host.upsertLLMProvider(
                id: "failed-provider", name: "未确认的服务", protocolKind: "openai",
                baseUrl: "https://unacknowledged.example/v1", models: ["unacknowledged-model"], isDefault: true
            )
            XCTFail("A provider save must fail when the runtime cannot persist it")
        } catch {
            XCTAssertEqual(host.apiBaseURL, originalEndpoint)
            XCTAssertEqual(host.models, originalModels)
            XCTAssertEqual(host.bots.map(\.model), originalBots.map(\.model))
            XCTAssertEqual(ProviderProfileStore.shared.profiles, profiles)
        }
    }

    @MainActor
    func testUnavailableRuntimeDoesNotRemoveSessionBinding() async {
        let host = LocalAgentHost()
        let route = LocalAgentHost.SessionBoundModelRoute(
            providerId: "failed-provider", model: "model", baseUrl: "https://example.test", models: ["model"]
        )
        host.sessionBoundRoutes["provider-delete-test"] = route
        do {
            try await host.deleteLLMProvider(id: "failed-provider")
            XCTFail("A provider deletion must fail when the runtime cannot acknowledge it")
        } catch {
            XCTAssertEqual(host.sessionBoundRoutes["provider-delete-test"], route)
        }
    }
}
