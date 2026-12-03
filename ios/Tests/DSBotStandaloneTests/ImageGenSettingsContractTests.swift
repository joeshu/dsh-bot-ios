import Foundation
import XCTest
@testable import DSBotStandalone

final class ImageGenSettingsContractTests: XCTestCase {
    func testLegacyMigrationMergesOnlyMissingNativeFieldsAndKeepsOriginalBytes() throws {
        let storeName = "imagegen-migration-test." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: storeName))
        defer { preferences.removePersistentDomain(forName: storeName) }
        let legacy = Data("""
        {
          "defaultProvider": "seedream",
          "googleNative": true,
          "configs": {
            "google": {"baseURL":"https://legacy.example/v1","model":"legacy-model"},
            "openai-compat": {"baseURL":"https://relay.example/v1","model":"image-test","apiKey":"do-not-copy"},
            "xai": {"baseURL":"http://unsafe.example/v1","model":"old-xai"},
            "comfyui": {"baseURL":"http://192.168.1.20:8188","model":"unused"}
          },
          "comfyuiWorkflows":[{"id":"obsolete-mirror-id","name":"Style","json":"{}","presetPrompt":"portrait"}],
          "comfyuiActiveWorkflow":"Style",
          "comfyuiTimeoutSeconds":123,
          "apiKey":"must-not-copy"
        }
        """.utf8)
        preferences.set(legacy, forKey: ImageGenConfigContract.mirrorKey)
        let saved: [String: Any] = [
            "provider": "openai", "googleNative": false, "googleModel": "saved-model",
            "googleBaseUrl": "https://old-plugin.example/v1", "advancedFlag": 19,
        ]
        let source = try XCTUnwrap(preferences.data(forKey: ImageGenConfigContract.mirrorKey))
        let migrated = try ImageGenConfigContract.migrate(source, into: saved)
        XCTAssertEqual(migrated["provider"] as? String, "openai")
        XCTAssertEqual(migrated["googleNative"] as? Bool, false)
        XCTAssertEqual(migrated["googleModel"] as? String, "saved-model")
        XCTAssertEqual(migrated["googleEndpoint"] as? String, "https://old-plugin.example/v1")
        XCTAssertEqual(migrated["openaiCompatBaseURL"] as? String, "https://relay.example/v1")
        XCTAssertEqual(migrated["openaiCompatModel"] as? String, "image-test")
        XCTAssertNil(migrated["xaiBaseURL"], "Never reactivate a plaintext legacy cloud URL")
        XCTAssertEqual(migrated["comfyuiBaseURL"] as? String, "http://192.168.1.20:8188")
        XCTAssertEqual(migrated["comfyuiTimeoutMs"] as? Int, 123_000)
        XCTAssertEqual(migrated["comfyuiActiveWorkflow"] as? String, "Style")
        XCTAssertEqual(migrated["advancedFlag"] as? Int, 19)
        XCTAssertEqual(ImageGenConfigContract.workflowRows(migrated).first?["presetPrompt"] as? String, "portrait")
        XCTAssertNil(ImageGenConfigContract.workflowRows(migrated).first?["id"])
        XCTAssertNil(migrated["apiKey"])
        XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: migrated), as: UTF8.self).contains("do-not-copy"))
        XCTAssertEqual(preferences.data(forKey: ImageGenConfigContract.mirrorKey), source)
        XCTAssertTrue(ImageGenConfigContract.exactNativeConfigurationMatches(migrated,
            try ImageGenConfigContract.migrate(source, into: migrated)))
    }

    func testLegacyMigrationDoesNotRefillExplicitlyEmptyWorkflowConfiguration() throws {
        let data = Data(#"{"comfyuiWorkflows":[{"name":"old","json":"{}"}],"comfyuiTimeoutSeconds":999999999}"#.utf8)
        let saved: [String: Any] = ["comfyuiWorkflows": [[String: Any]](), "comfyuiTimeoutMs": 90_000]
        let migrated = try ImageGenConfigContract.migrate(data, into: saved)
        XCTAssertTrue(ImageGenConfigContract.workflowRows(migrated).isEmpty)
        XCTAssertEqual(migrated["comfyuiTimeoutMs"] as? Int, 90_000)
    }

    func testCanonicalizedWorkflowStoresJSONOnceAndPreservesEditingPreset() throws {
        let largePrompt = String(repeating: "a", count: 20_000)
        let largeWorkflow = #"{"node":"\#(largePrompt)"}"#
        var config: [String: Any] = [
            "comfyuiWorkflows": [["name": "Chosen", "json": largeWorkflow, "presetPrompt": "studio"]],
            "comfyuiActiveWorkflow": "Chosen",
            "comfyuiWorkflowName": "Chosen", "comfyuiWorkflowJson": largeWorkflow,
        ]
        XCTAssertGreaterThan(try JSONSerialization.data(withJSONObject: config).count, ImageGenWorkflow.byteLimit)
        ImageGenConfigContract.canonicalizeWorkflows(&config)
        XCTAssertLessThan(try JSONSerialization.data(withJSONObject: config).count, ImageGenWorkflow.byteLimit)
        XCTAssertNil(config["comfyuiWorkflowJson"])
        XCTAssertNil(config["comfyuiWorkflowName"])
        XCTAssertEqual(config["comfyuiActiveWorkflow"] as? String, "Chosen")
        XCTAssertEqual(ImageGenConfigContract.workflowRows(config).first?["json"] as? String, largeWorkflow)
        XCTAssertEqual(ImageGenConfigContract.workflowRows(config).first?["presetPrompt"] as? String, "studio")
    }

    func testSingleLegacyPluginWorkflowConvertsWithoutDiscardingContent() {
        var legacy: [String: Any] = ["comfyuiWorkflowJson": "{}"]
        ImageGenConfigContract.canonicalizeWorkflows(&legacy)
        XCTAssertEqual(ImageGenConfigContract.workflowRows(legacy).first?["name"] as? String, "API workflow")
        XCTAssertEqual(ImageGenConfigContract.workflowRows(legacy).first?["json"] as? String, "{}")
        XCTAssertEqual(legacy["comfyuiActiveWorkflow"] as? String, "API workflow")
        XCTAssertNil(legacy["comfyuiWorkflowJson"])
    }

    func testApplicationReceiptSurvivesRelaunchAndDetectsRollback() throws {
        let prior: [String: Any] = ["provider": "google", "googleNative": false, "openaiBaseURL": "https://before.example/v1"]
        let requested: [String: Any] = ["provider": "google", "googleNative": true]
        let intended = ImageGenConfigContract.receipt(before: prior, after: requested, migration: true)
        let encoded = try JSONEncoder().encode(intended)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("before.example"))
        let restored = try JSONDecoder().decode(ImageGenConfigContract.Receipt.self, from: encoded)
        XCTAssertTrue(restored.migration)
        XCTAssertEqual(ImageGenConfigContract.check(runtimeState: "active", restartRequired: true,
            runtimeConfig: prior, saved: requested, receipt: restored), .pending)
        XCTAssertEqual(ImageGenConfigContract.check(runtimeState: "unavailable", restartRequired: false,
            runtimeConfig: nil, saved: requested, receipt: restored), .unchecked)
        // The persisted file can roll back too; checking only saved == live would
        // announce a successful application of values that no longer exist.
        XCTAssertEqual(ImageGenConfigContract.check(runtimeState: "active", restartRequired: false,
            runtimeConfig: prior, saved: prior, receipt: restored), .notApplied)
        XCTAssertEqual(ImageGenConfigContract.check(runtimeState: "active", restartRequired: false,
            runtimeConfig: ["googleNative": true], saved: requested, receipt: restored), .active)
    }

    func testApplicationProvesCurrentConfigEvenWithoutReceipt() {
        XCTAssertEqual(ImageGenConfigContract.check(runtimeState: "active", restartRequired: false,
            runtimeConfig: ["provider": "google"], saved: [:], receipt: nil), .active)
        XCTAssertEqual(ImageGenConfigContract.check(runtimeState: "active", restartRequired: false,
            runtimeConfig: ["provider": "google", "comfyuiTimeoutMs": 91_000],
            saved: ["comfyuiTimeoutMs": 92_000], receipt: nil), .notApplied)
    }

    func testProbeEvidenceIsBoundToWorkerAndConfigurationRevision() {
        let original = ImageGenProbeStamp(generation: UUID(), revision: 4)
        XCTAssertTrue(original.matches(original, canProbe: true))
        XCTAssertFalse(original.matches(original, canProbe: false))
        XCTAssertFalse(original.matches(ImageGenProbeStamp(generation: UUID(), revision: 4), canProbe: true))
        XCTAssertFalse(original.matches(ImageGenProbeStamp(generation: original.generation, revision: 5), canProbe: true))
    }

    func testWorkflowReplacementRequiresSameReviewedRowAndKeepsActiveSelection() throws {
        var saved: [String: Any] = [
            "comfyuiWorkflows": [
                ["name": "  Existing  ", "json": "old", "presetPrompt": "bright"],
                ["name": "Selected", "json": "other"],
            ],
            "comfyuiActiveWorkflow": "Selected",
        ]
        let original = try XCTUnwrap(ImageGenConfigContract.visibleWorkflows(saved).first)
        XCTAssertEqual(original.name, "Existing")
        let fresh = ImageGenWorkflow(name: "Existing", json: "new")
        XCTAssertThrowsError(try ImageGenConfigContract.updateWorkflows(&saved, .importWorkflow(fresh, replacing: nil)))
        XCTAssertEqual(ImageGenConfigContract.visibleWorkflows(saved).first?.json, "old")
        try ImageGenConfigContract.updateWorkflows(&saved, .importWorkflow(fresh, replacing: original))
        XCTAssertEqual(saved["comfyuiActiveWorkflow"] as? String, "Selected")
        XCTAssertEqual(ImageGenConfigContract.workflowRows(saved).first?["presetPrompt"] as? String, "bright")
        XCTAssertEqual(ImageGenConfigContract.visibleWorkflows(saved).first?.json, "new")
        XCTAssertThrowsError(try ImageGenConfigContract.updateWorkflows(&saved, .remove(original)))
    }

    func testImportDoesNotTurnStaleSelectionIntoNewDefault() throws {
        var saved: [String: Any] = [
            "comfyuiWorkflows": [["name": "Fallback", "json": "first"]],
            "comfyuiActiveWorkflow": "Missing",
        ]
        let new = ImageGenWorkflow(name: "Missing", json: "second")
        try ImageGenConfigContract.updateWorkflows(&saved, .importWorkflow(new, replacing: nil))
        XCTAssertEqual(saved["comfyuiActiveWorkflow"] as? String, "Fallback")
        XCTAssertEqual(ImageGenConfigContract.visibleWorkflows(saved).map(\.name), ["Fallback", "Missing"])
    }

    func testWorkflowRemovalRejectsConcurrentPresetEditAndDoesNotHideDuplicate() throws {
        var saved: [String: Any] = [
            "comfyuiWorkflows": [
                ["name": "Same", "json": "first", "presetPrompt": "before"],
                ["name": "Same ", "json": "second"],
                ["name": "Last", "json": "third"],
            ],
            "comfyuiActiveWorkflow": "Same",
        ]
        let old = try XCTUnwrap(ImageGenConfigContract.visibleWorkflows(saved).first)
        XCTAssertEqual(ImageGenConfigContract.visibleWorkflows(saved).map(\.name), ["Same", "Last"])
        var rows = ImageGenConfigContract.workflowRows(saved)
        rows[0]["presetPrompt"] = "changed between review and action"
        saved["comfyuiWorkflows"] = rows
        XCTAssertThrowsError(try ImageGenConfigContract.updateWorkflows(&saved, .remove(old)))
        let current = try XCTUnwrap(ImageGenConfigContract.visibleWorkflows(saved).first)
        try ImageGenConfigContract.updateWorkflows(&saved, .remove(current))
        XCTAssertEqual(ImageGenConfigContract.visibleWorkflows(saved).first?.json, "second")
        let second = try XCTUnwrap(ImageGenConfigContract.visibleWorkflows(saved).first)
        try ImageGenConfigContract.updateWorkflows(&saved, .remove(second))
        XCTAssertEqual(saved["comfyuiActiveWorkflow"] as? String, "Last")
    }

    func testImagePluginReaderPassesExactBudgetAndPreservesNonSuccessStatus() async throws {
        let origin = try XCTUnwrap(URL(string: "http://127.0.0.1:42001/"))
        let request = try ImageGenPluginRequest.construct(origin: origin, port: 42001, route: .studio, cookies: nil, body: [:])
        let (data, response) = try await ImageGenPluginRequest.readResponse(session: .shared, request: request) { _, passed, budget in
            XCTAssertEqual(budget, 524_288)
            XCTAssertEqual(passed, request)
            let url = try XCTUnwrap(passed.url)
            let unauthorized = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil))
            return (Data(), unauthorized)
        }
        XCTAssertTrue(data.isEmpty)
        XCTAssertEqual(response.statusCode, 401)
    }

    func testImagePluginReaderLocalizesOversizeAndPreservesCancellation() async throws {
        let request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:42001/plugins/dsh-image-gen/studio")))
        do {
            _ = try await ImageGenPluginRequest.readResponse(session: .shared, request: request) { _, _, budget in
                throw DSBoundedLoopbackResponse.Failure.tooLarge(limit: budget)
            }
            XCTFail("Oversize response was not rejected")
        } catch ImageGenSettingsError.responseTooLarge {
            XCTAssertTrue(ImageGenSettingsError.responseTooLarge.localizedDescription.contains("512"))
        }
        do {
            _ = try await ImageGenPluginRequest.readResponse(session: .shared, request: request) { _, _, _ in
                throw CancellationError()
            }
            XCTFail("Cancellation was not propagated")
        } catch is CancellationError {}
    }

    func testModelPickerOptionsDropMalformedLabelsAndKeepProviderOrder() {
        let options = ImageGenPluginRequest.modelOptions([
            "  model-z  ", "model-a", "   ", "model-z", "model\nspoof", "model with spaces",
            String(repeating: "图", count: 101),
        ] + (1...240).map { "fixture-\($0)" })
        XCTAssertEqual(Array(options.prefix(3)), ["model-z", "model-a", "model with spaces"])
        XCTAssertEqual(options.count, 200)
        XCTAssertEqual(options.last, "fixture-197")
    }

    func testModelLookupUsesTestRouteAndNeverAddsProviderKey() throws {
        let origin = try XCTUnwrap(URL(string: "http://127.0.0.1:42001/"))
        let request = try ImageGenPluginRequest.construct(origin: origin, port: 42001, route: .test,
            cookies: "sid=example", body: ["provider": "openai-compat", "action": "models", "channel": "default"])
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:42001/plugins/dsh-image-gen/test")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "http://127.0.0.1:42001")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "sid=example")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body, ["provider": "openai-compat", "action": "models", "channel": "default"])
    }

    func testLoopbackCookieCannotBeSentToOtherOrigins() throws {
        for raw in [
            "http://localhost:42001/", "http://127.0.0.2:42001/",
            "http://127.0.0.1:42002/", "https://127.0.0.1:42001/",
            "http://127.0.0.1:42001/foo", "http://user@127.0.0.1:42001/",
            "http://127.0.0.1:42001/?token=x", "http://127.0.0.1:42001/#x"
        ] {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertThrowsError(try ImageGenPluginRequest.construct(origin: url, port: 42001, route: .test, cookies: "sid=x", body: [:]), raw)
        }
    }

    func testStudioIsReadOnlyAndSubscriptionStatusDoesNotUseGet() throws {
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:42001"))
        let studio = try ImageGenPluginRequest.construct(origin: base, port: 42001, route: .studio, cookies: nil, body: [:])
        let status = try ImageGenPluginRequest.construct(origin: base, port: 42001, route: .subscriptionStatus, cookies: nil, body: [:])
        XCTAssertEqual(studio.httpMethod, "GET")
        XCTAssertEqual(studio.url?.path, "/plugins/dsh-image-gen/studio")
        XCTAssertNil(studio.httpBody)
        XCTAssertEqual(status.httpMethod, "POST")
        XCTAssertEqual(status.url?.path, "/plugins/dsh-image-gen/subscription-status")
    }

    func testSubscriptionURLsAreBoundToVendorAndCallback() {
        let chatGPT = "https://auth.openai.com/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fauth%2Fcallback"
        let grok = "https://auth.x.ai/oauth2/authorize?redirect_uri=http%3A%2F%2F127.0.0.1%3A56121%2Fcallback"
        let google = "https://accounts.google.com/o/oauth2/v2/auth?redirect_uri=http%3A%2F%2Flocalhost%3A51121%2Foauth-callback"
        XCTAssertNotNil(ImageGenPluginRequest.authorizationURL(chatGPT, for: .chatGPT))
        XCTAssertNotNil(ImageGenPluginRequest.authorizationURL(grok, for: .grok))
        XCTAssertNotNil(ImageGenPluginRequest.authorizationURL(google, for: .googleSubscription))
        XCTAssertNil(ImageGenPluginRequest.authorizationURL(chatGPT, for: .googleSubscription))
        XCTAssertNil(ImageGenPluginRequest.authorizationURL(chatGPT, for: .openai))
        XCTAssertNil(ImageGenPluginRequest.authorizationURL(chatGPT.replacingOccurrences(of: "1455", with: "1456"), for: .chatGPT))
        XCTAssertNil(ImageGenPluginRequest.authorizationURL(grok.replacingOccurrences(of: "auth.x.ai", with: "auth.x.ai.example.com"), for: .grok))
        XCTAssertNil(ImageGenPluginRequest.authorizationURL(google + "&redirect_uri=https://example.org/", for: .googleSubscription))
    }

    func testCloudAndComfyEndpointRulesDoNotAffectLoopbackPluginOrigin() {
        XCTAssertTrue(ImageGenStore.validEndpoint("https://api.openai.com/v1", allowsHTTP: false))
        XCTAssertFalse(ImageGenStore.validEndpoint("http://api.openai.com/v1", allowsHTTP: false))
        XCTAssertFalse(ImageGenStore.validEndpoint("https://api.example.org/v1?key=value", allowsHTTP: false))
        XCTAssertFalse(ImageGenStore.validEndpoint("https://user:pass@api.example.org/v1", allowsHTTP: false))
        XCTAssertFalse(ImageGenStore.validEndpoint("file:///tmp/example", allowsHTTP: true))
        XCTAssertTrue(ImageGenStore.validEndpoint("http://127.0.0.1:8188", allowsHTTP: true))
        XCTAssertTrue(ImageGenStore.validEndpoint("http://192.168.1.20:8188", allowsHTTP: true))
    }

    func testNativeWorkflowImportRejectsEditorExport() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let api = directory.appendingPathComponent("My Flow.json")
        try Data(#"{"4":{"class_type":"KSampler","inputs":{}}}"#.utf8).write(to: api)
        let chosen = try await ImageGenWorkflow.imported(from: api)
        XCTAssertEqual(chosen.name, "My Flow")
        let editor = directory.appendingPathComponent("canvas.json")
        try Data(#"{"nodes":[{}],"links":[]}"#.utf8).write(to: editor)
        do { _ = try await ImageGenWorkflow.imported(from: editor); XCTFail("Accepted an editor export") }
        catch ImageGenSettingsError.invalidWorkflow {}
        catch { XCTFail("Unexpected error: \(error)") }
    }
}
