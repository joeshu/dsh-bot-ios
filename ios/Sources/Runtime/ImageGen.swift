import Combine
import CryptoKit
import Foundation

enum ImageGenSettingsError: LocalizedError {
    case invalidEndpoint, invalidWorkflow, tooLarge, missingKey, blankModel, unavailable, invalidResponse, responseTooLarge, staleSession, notActive, invalidTimeout, staleWorkflow, staleProbe
    case http(Int), rejected(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "请输入有效的网址。云端服务必须使用 HTTPS，不能在网址内填写账号、密钥、查询或片段。"
        case .invalidWorkflow: return "请选择 ComfyUI 的 API 格式工作流 JSON，而不是编辑器画布文件。"
        case .tooLarge: return "插件设置超过 32 KB，请精简工作流或高级配置。"
        case .missingKey: return "未找到该服务所需的 API 密钥。"
        case .blankModel: return "请填写 OpenAI 兼容服务的模型名称。"
        case .unavailable: return "生图插件或本机工作台尚未就绪。请确认插件已启用。"
        case .invalidResponse: return "生图插件返回了无法识别的响应。"
        case .responseTooLarge: return "生图插件的响应超过 512 KB，已停止接收。"
        case .staleSession: return "DSH 引擎已切换，请重新操作。"
        case .notActive: return "尚不能确认保存的设置已在 DSH 中生效，未发送测试请求。"
        case .invalidTimeout: return "工作流超时请输入 1 到 3600 秒的整数，或留空使用默认值。"
        case .staleProbe: return "测试期间设置或运行环境发生变化，已丢弃旧结果。请重新测试。"
        case .staleWorkflow: return "同名工作流的内容已变化。请重新读取后，再确认替换或移除。"
        case .http(let status): return "生图插件返回 HTTP \(status)。"
        case .rejected(let reason):
            switch reason {
            case "missing-key": return "运行时未找到 API 密钥。"
            case "unauthorized": return "服务未接受当前凭据。"
            case "missing-workflow": return "未配置 ComfyUI 工作流。"
            case "endpoint-rejected": return "插件拒绝连接该服务地址。"
            default: return "插件未能验证此服务。请检查配置及网络后重试。"
            }
        }
    }
}

public enum ImageGenProvider: String, CaseIterable, Identifiable, Sendable {
    case google, openai, relay = "openai-compat", seedream, dashscope, xai, zhipu, comfyui
    case chatGPT = "chatgpt-sub", grok = "grok-sub", googleSubscription = "google-sub"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .google: return "Google Gemini"
        case .openai: return "OpenAI"
        case .relay: return "OpenAI 兼容"
        case .seedream: return "Seedream"
        case .dashscope: return "阿里云百炼 DashScope"
        case .xai: return "xAI Grok"
        case .zhipu: return "智谱 GLM"
        case .comfyui: return "ComfyUI"
        case .chatGPT: return "ChatGPT 订阅"
        case .grok: return "Grok 订阅"
        case .googleSubscription: return "Google 订阅"
        }
    }

    struct API {
        let ref: String
        let endpointField: String
        let modelField: String
        let exampleEndpoint: String
        let exampleModel: String
        let previousEndpointField: String?
    }

    var api: API? {
        switch self {
        case .google: return .init(ref: "GEMINI_API_KEY", endpointField: "googleEndpoint", modelField: "googleModel", exampleEndpoint: "https://generativelanguage.googleapis.com/v1beta/interactions", exampleModel: "gemini-3.1-flash-image", previousEndpointField: "googleBaseUrl")
        case .openai: return .init(ref: "OPENAI_API_KEY", endpointField: "openaiBaseURL", modelField: "openaiModel", exampleEndpoint: "https://api.openai.com/v1", exampleModel: "gpt-image-2.6-flare", previousEndpointField: "openaiBaseUrl")
        case .relay: return .init(ref: "DSH_IMAGE_GEN_OPENAI_COMPAT_KEY", endpointField: "openaiCompatBaseURL", modelField: "openaiCompatModel", exampleEndpoint: "https://example.com/v1", exampleModel: "模型名称", previousEndpointField: "openaiCompatBaseUrl")
        case .seedream: return .init(ref: "ARK_API_KEY", endpointField: "seedreamBaseURL", modelField: "seedreamModel", exampleEndpoint: "https://ark.cn-beijing.volces.com/api/v3", exampleModel: "doubao-seedream-5-0-pro-260628", previousEndpointField: nil)
        case .dashscope: return .init(ref: "DASHSCOPE_API_KEY", endpointField: "dashscopeEndpoint", modelField: "dashscopeModel", exampleEndpoint: "https://dashscope.aliyuncs.com/api/v1", exampleModel: "qwen-image-3.0", previousEndpointField: nil)
        case .xai: return .init(ref: "XAI_API_KEY", endpointField: "xaiBaseURL", modelField: "xaiModel", exampleEndpoint: "https://api.x.ai/v1", exampleModel: "grok-imagine-image-2.0", previousEndpointField: nil)
        case .zhipu: return .init(ref: "ZHIPUAI_API_KEY", endpointField: "zhipuBaseURL", modelField: "zhipuModel", exampleEndpoint: "https://open.bigmodel.cn/api/paas/v4", exampleModel: "glm-image", previousEndpointField: nil)
        default: return nil
        }
    }

    var authorization: (host: String, path: String, redirect: String)? {
        switch self {
        case .chatGPT: return ("auth.openai.com", "/oauth/authorize", "http://localhost:1455/auth/callback")
        case .grok: return ("auth.x.ai", "/oauth2/authorize", "http://127.0.0.1:56121/callback")
        case .googleSubscription: return ("accounts.google.com", "/o/oauth2/v2/auth", "http://localhost:51121/oauth-callback")
        default: return nil
        }
    }
}

struct ImageGenPluginRequest {
    static let namespace = "dsh-image-gen"
    static let responseByteLimit = 512 * 1024

    static func readResponse(session: URLSession, request: URLRequest,
                             reader: (URLSession, URLRequest, Int) async throws -> (Data, HTTPURLResponse) =
                                DSBoundedLoopbackResponse.read(session:request:maxBytes:)) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        do {
            let (data, response) = try await reader(session, request, responseByteLimit)
            try Task.checkCancellation()
            guard data.count <= responseByteLimit else { throw ImageGenSettingsError.responseTooLarge }
            return (data, response)
        } catch DSBoundedLoopbackResponse.Failure.tooLarge(_) {
            throw ImageGenSettingsError.responseTooLarge
        } catch DSBoundedLoopbackResponse.Failure.invalidResponse, DSBoundedLoopbackResponse.Failure.invalidLimit {
            throw ImageGenSettingsError.invalidResponse
        }
    }

    enum Route: String {
        case test, subscriptionStatus = "subscription-status", subscriptionLogin = "subscription-login", studio
    }

    static func construct(origin: URL, port: Int, route: Route, cookies: String?, body: [String: String]) throws -> URLRequest {
        guard (1...65535).contains(port), origin.scheme == "http", origin.host == "127.0.0.1", origin.port == port,
              origin.user == nil, origin.password == nil, origin.query == nil, origin.fragment == nil,
              origin.path.isEmpty || origin.path == "/",
              let base = URL(string: "http://127.0.0.1:\(port)"),
              let url = URL(string: "/plugins/\(namespace)/\(route.rawValue)", relativeTo: base)?.absoluteURL else {
            throw ImageGenSettingsError.unavailable
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue(base.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookies { request.setValue(cookies, forHTTPHeaderField: "Cookie") }
        request.httpMethod = route == .studio ? "GET" : "POST"
        if route != .studio {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return request
    }

    static func modelOptions(_ ids: [String]) -> [String] {
        var options: [String] = []
        var seen = Set<String>()
        for id in ids {
            // Model IDs are opaque; preserve their spelling and internal
            // spacing, but don't present blank/control-only picker choices.
            let cleaned = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, cleaned.utf8.count <= 300,
                  !cleaned.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  seen.insert(cleaned).inserted else { continue }
            options.append(cleaned)
            if options.count == 200 { break }
        }
        return options
    }

    static func authorizationURL(_ raw: String, for provider: ImageGenProvider) -> URL? {
        guard let target = provider.authorization, let parts = URLComponents(string: raw),
              parts.scheme == "https", parts.host == target.host, parts.path == target.path,
              parts.port == nil, parts.user == nil, parts.password == nil, parts.fragment == nil,
              parts.queryItems?.filter({ $0.name == "redirect_uri" }).map(\.value) == [target.redirect]
        else { return nil }
        return parts.url
    }
}

private final class ImageGenNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct ImageGenWorkflow: Identifiable, Equatable {
    let name: String
    let json: String
    let rowFingerprint: String?
    var id: String { name }

    init(name: String, json: String, rowFingerprint: String? = nil) {
        self.name = name
        self.json = json
        self.rowFingerprint = rowFingerprint
    }

    static let byteLimit = 32 * 1024

    static func imported(from url: URL) async throws -> ImageGenWorkflow {
        let task = Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            try Task.checkCancellation()
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: byteLimit + 1) ?? Data()
            try Task.checkCancellation()
            guard data.count <= byteLimit else { throw ImageGenSettingsError.tooLarge }
            guard let nodes = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]], !nodes.isEmpty,
                  nodes.values.allSatisfy({ $0["class_type"] is String && $0["inputs"] is [String: Any] })
            else { throw ImageGenSettingsError.invalidWorkflow }
            let compact = try JSONSerialization.data(withJSONObject: nodes, options: [.sortedKeys, .withoutEscapingSlashes])
            let name = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 128, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { throw ImageGenSettingsError.invalidWorkflow }
            return ImageGenWorkflow(name: name, json: String(decoding: compact, as: UTF8.self))
        }
        return try await withTaskCancellationHandler(operation: {
            let result = try await task.value
            try Task.checkCancellation()
            return result
        }, onCancel: { task.cancel() })
    }
}

/// Only the settings edited by the native page participate in application checks.
/// Persist receipts as digests, never as a second copy of endpoints or workflow JSON.
enum ImageGenConfigContract {
    static let mirrorKey = "dsbot.imagegen.plugin.mirror.v1"
    static let migrationKey = "dsbot.imagegen.plugin.mirror.migrated.v2"
    static let receiptKey = "dsbot.imagegen.plugin.application-receipt.v1"

    private static let workflowKeys = ["comfyuiWorkflows", "comfyuiActiveWorkflow", "comfyuiWorkflowJson", "comfyuiWorkflowName"]
    private static let fields = Set(["provider", "googleNative", "comfyuiBaseURL", "comfyuiTimeoutMs", "comfyuiWorkflows",
        "comfyuiActiveWorkflow"] + ImageGenProvider.allCases.compactMap(\.api).flatMap { [$0.endpointField, $0.modelField] })

    enum Application: Equatable { case unchecked, active, pending, notApplied }
    struct Receipt: Codable, Equatable {
        let fields: [String: String]
        let migration: Bool
    }

    private struct LegacyMirror: Decodable {
        struct Provider: Decodable {
            let baseURL: String?
            let model: String?
        }
        struct Workflow: Decodable {
            let name: String
            let json: String
            let presetPrompt: String?
        }
        let defaultProvider: String?
        let configs: [String: Provider]?
        let googleNative: Bool?
        let comfyuiWorkflows: [Workflow]?
        let comfyuiActiveWorkflow: String?
        let comfyuiTimeoutSeconds: Int?
    }

    static func migrate(_ data: Data, into saved: [String: Any]) throws -> [String: Any] {
        let legacy = try JSONDecoder().decode(LegacyMirror.self, from: data)
        var output = saved
        if output["provider"] == nil, let provider = legacy.defaultProvider.flatMap(ImageGenProvider.init(rawValue:)) {
            output["provider"] = provider.rawValue
        }
        if output["googleNative"] == nil, let native = legacy.googleNative { output["googleNative"] = native }
        for provider in ImageGenProvider.allCases {
            let old = legacy.configs?[provider.rawValue]
            if let api = provider.api {
                if output[api.modelField] == nil, let model = nonblank(old?.model) { output[api.modelField] = model }
                if output[api.endpointField] == nil {
                    let fromPlugin = api.previousEndpointField.flatMap { saved[$0] as? String }
                    if let endpoint = nonblank(fromPlugin) ?? nonblank(old?.baseURL),
                       ImageGenStore.validEndpoint(endpoint, allowsHTTP: false) {
                        output[api.endpointField] = endpoint
                    }
                }
            } else if provider == .comfyui, output["comfyuiBaseURL"] == nil,
                      let endpoint = nonblank(old?.baseURL), ImageGenStore.validEndpoint(endpoint, allowsHTTP: true) {
                output["comfyuiBaseURL"] = endpoint
            }
        }
        if output["comfyuiTimeoutMs"] == nil, let seconds = legacy.comfyuiTimeoutSeconds {
            output["comfyuiTimeoutMs"] = min(3_600, max(1, seconds)) * 1_000
        }
        if !workflowKeys.contains(where: { saved[$0] != nil }), let legacyRows = legacy.comfyuiWorkflows, !legacyRows.isEmpty {
            var names = Set<String>()
            let rows: [[String: Any]] = legacyRows.compactMap { row in
                guard let name = nonblank(row.name), nonblank(row.json) != nil, names.insert(name).inserted else { return nil }
                var output: [String: Any] = ["name": name, "json": row.json]
                if let prompt = nonblank(row.presetPrompt) { output["presetPrompt"] = prompt }
                return output
            }
            if !rows.isEmpty {
                output["comfyuiWorkflows"] = rows
                if let active = nonblank(legacy.comfyuiActiveWorkflow) { output["comfyuiActiveWorkflow"] = active }
            }
        }
        canonicalizeWorkflows(&output)
        return output
    }

    static func workflowRows(_ config: [String: Any]) -> [[String: Any]] {
        if let rows = config["comfyuiWorkflows"] as? [[String: Any]] {
            let usable = rows.filter { nonblank($0["name"] as? String) != nil && nonblank($0["json"] as? String) != nil }
            if !usable.isEmpty { return usable }
        }
        if let json = config["comfyuiWorkflowJson"] as? String, nonblank(json) != nil {
            return [["name": nonblank(config["comfyuiWorkflowName"] as? String) ?? "API workflow", "json": json]]
        }
        return []
    }

    static func visibleWorkflows(_ config: [String: Any]) -> [ImageGenWorkflow] {
        var seen = Set<String>()
        return workflowRows(config).compactMap { row in
            guard let name = nonblank(row["name"] as? String), let json = row["json"] as? String,
                  seen.insert(name).inserted else { return nil }
            return ImageGenWorkflow(name: name, json: json, rowFingerprint: workflowRowFingerprint(row))
        }
    }

    private static func workflowRowFingerprint(_ row: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return nil }
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }

    private static func workflowRowMatches(_ row: [String: Any], expected: ImageGenWorkflow) -> Bool {
        guard let hash = expected.rowFingerprint else { return false }
        return nonblank(row["name"] as? String) == expected.name &&
            workflowRowFingerprint(row) == hash
    }

    enum WorkflowChange {
        case importWorkflow(ImageGenWorkflow, replacing: ImageGenWorkflow?)
        case remove(ImageGenWorkflow)
        case select(String)
    }

    static func updateWorkflows(_ config: inout [String: Any], _ change: WorkflowChange) throws {
        var rows = workflowRows(config)
        let existingNames = rows.compactMap { nonblank($0["name"] as? String) }
        let requested = nonblank(config["comfyuiActiveWorkflow"] as? String)
        var active = requested.flatMap { existingNames.contains($0) ? $0 : nil } ?? existingNames.first
        switch change {
        case .importWorkflow(let new, let expected):
            guard let name = nonblank(new.name) else { throw ImageGenSettingsError.invalidWorkflow }
            if let index = rows.firstIndex(where: { nonblank($0["name"] as? String) == name }) {
                guard let expected, workflowRowMatches(rows[index], expected: expected) else {
                    throw ImageGenSettingsError.staleWorkflow
                }
                rows[index]["json"] = new.json
            } else {
                guard expected == nil else { throw ImageGenSettingsError.staleWorkflow }
                rows.append(["name": name, "json": new.json])
                if active == nil { active = name }
            }
        case .remove(let target):
            guard let index = rows.firstIndex(where: { nonblank($0["name"] as? String) == target.name }),
                  workflowRowMatches(rows[index], expected: target) else {
                throw ImageGenSettingsError.staleWorkflow
            }
            // Only remove the row the user saw. If duplicate names exist, the
            // next row becomes visible and can be reviewed separately.
            rows.remove(at: index)
        case .select(let name):
            guard rows.contains(where: { nonblank($0["name"] as? String) == name }) else {
                throw ImageGenSettingsError.staleWorkflow
            }
            active = name
        }
        config["comfyuiWorkflows"] = rows
        config["comfyuiActiveWorkflow"] = active
        config.removeValue(forKey: "comfyuiWorkflowJson")
        config.removeValue(forKey: "comfyuiWorkflowName")
        canonicalizeWorkflows(&config)
    }

    static func canonicalizeWorkflows(_ config: inout [String: Any]) {
        guard workflowKeys.contains(where: { config[$0] != nil }) else { return }
        let rows = workflowRows(config)
        let desired = nonblank(config["comfyuiActiveWorkflow"] as? String)
        let active = rows.first { desired != nil && nonblank($0["name"] as? String) == desired } ?? rows.first
        config["comfyuiWorkflows"] = rows
        config["comfyuiActiveWorkflow"] = nonblank(active?["name"] as? String)
        config.removeValue(forKey: "comfyuiWorkflowJson")
        config.removeValue(forKey: "comfyuiWorkflowName")
    }

    static func receipt(before: [String: Any], after: [String: Any], migration: Bool) -> Receipt {
        let prior = activeFingerprints(before)
        let next = activeFingerprints(after)
        return Receipt(fields: next.filter { prior[$0.key] != $0.value }, migration: migration)
    }

    static func check(runtimeState: String, restartRequired: Bool, runtimeConfig: [String: Any]?,
                      saved: [String: Any], receipt: Receipt?) -> Application {
        // A generation change or a successful restart alone says nothing about which config loaded.
        if restartRequired || runtimeState == "pending" { return .pending }
        guard runtimeState == "active", let runtimeConfig else { return .unchecked }
        let live = activeFingerprints(runtimeConfig)
        if let receipt, !receipt.fields.allSatisfy({ live[$0.key] == $0.value }) { return .notApplied }
        return live == activeFingerprints(saved) ? .active : .notApplied
    }

    static func exactNativeConfigurationMatches(_ lhs: [String: Any], _ rhs: [String: Any]) -> Bool {
        // Include removal of old aliases and duplicate storage in write/no-op decisions.
        let extras = Set(workflowKeys + ImageGenProvider.allCases.compactMap { $0.api?.previousEndpointField })
        return fingerprints(lhs, keys: fields.union(extras)) == fingerprints(rhs, keys: fields.union(extras))
    }

    private static func activeFingerprints(_ config: [String: Any]) -> [String: String] {
        var comparable = config
        // The embedded loader always projects the built-in default provider.
        if comparable["provider"] as? String == "google" { comparable.removeValue(forKey: "provider") }
        if let workflows = comparable["comfyuiWorkflows"] as? [[String: Any]] {
            let supported = Set(["name", "json", "presetPrompt"])
            comparable["comfyuiWorkflows"] = workflows.map { $0.filter { supported.contains($0.key) } }
        }
        return fingerprints(comparable, keys: fields.union(["comfyuiWorkflowJson", "comfyuiWorkflowName"]))
    }

    private static func fingerprints(_ config: [String: Any], keys: Set<String>) -> [String: String] {
        Dictionary(uniqueKeysWithValues: keys.compactMap { key in
            guard let data = try? JSONSerialization.data(withJSONObject: [config[key] ?? NSNull()], options: [.sortedKeys]) else { return nil }
            let hash = Data(SHA256.hash(data: data)).base64EncodedString()
            return (key, hash)
        })
    }

    private static func nonblank(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

/// A successful probe is only evidence for the runtime and local configuration
/// revision that originated it, never for a later key or settings change.
struct ImageGenProbeStamp: Equatable {
    let generation: UUID
    let revision: Int

    func matches(_ current: ImageGenProbeStamp, canProbe: Bool) -> Bool {
        canProbe && self == current
    }
}

@MainActor
public final class ImageGenStore: ObservableObject {
    public static let shared = ImageGenStore()
    static let legacyRelayRef = "OPENAI_COMPAT_API_KEY"

    enum KeyState: Equatable { case absent, saved, unreadable }
    enum SubscriptionState: String, Equatable { case loggedIn = "logged-in", loggedOut = "logged-out" }

    @Published private(set) var saved: [String: Any] = [:]
    @Published private(set) var application: ImageGenConfigContract.Application = .unchecked
    @Published private(set) var migrationMessage: String?
    @Published private(set) var loaded = false
    @Published private(set) var subscriptionStates: [ImageGenProvider: SubscriptionState] = [:]
    @Published private(set) var probeRevision = 0

    public var defaultProvider: ImageGenProvider { ImageGenProvider(rawValue: string("provider")) ?? .google }
    public var googleNative: Bool { saved["googleNative"] as? Bool ?? false }

    private let host = LocalAgentHost.shared
    private let keychain = KeychainBridge()
    private let session: URLSession
    private var mutating = false
    private var observedGeneration: UUID?
    private var localRevision = 0
    private var loadSequence = 0
    private var lastPublishedLoad = 0
    private let defaults = UserDefaults.standard

    private var receipt: ImageGenConfigContract.Receipt? {
        get {
            guard let data = defaults.data(forKey: ImageGenConfigContract.receiptKey) else { return nil }
            return try? JSONDecoder().decode(ImageGenConfigContract.Receipt.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: ImageGenConfigContract.receiptKey)
            } else {
                defaults.removeObject(forKey: ImageGenConfigContract.receiptKey)
            }
        }
    }

    var waitingForRestart: Bool { application == .pending }
    var canProbe: Bool {
        loaded && !mutating && application == .active && observedGeneration == host.runtimeGeneration
    }
    var probeStamp: ImageGenProbeStamp { .init(generation: host.runtimeGeneration, revision: probeRevision) }
    func isCurrentProbe(_ expected: ImageGenProbeStamp) -> Bool { expected.matches(probeStamp, canProbe: canProbe) }
    var canRetryMigration: Bool {
        defaults.data(forKey: ImageGenConfigContract.mirrorKey) != nil &&
            !defaults.bool(forKey: ImageGenConfigContract.migrationKey) && (application == .active || application == .notApplied)
    }

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration, delegate: ImageGenNoRedirect(), delegateQueue: nil)
    }

    func string(_ field: String) -> String { saved[field] as? String ?? "" }

    func load(prepareLegacyMigration: Bool = false) async throws {
        guard !mutating else { return }
        let generation = host.runtimeGeneration
        let revision = localRevision
        loadSequence += 1
        let loadID = loadSequence
        let data: [String: Any]
        do { data = try await readConfig() }
        catch {
            if !Task.isCancelled, host.runtimeGeneration == generation, revision == localRevision,
               !mutating, loadID > lastPublishedLoad {
                lastPublishedLoad = loadID
                publishApplication(.unchecked)
            }
            throw error
        }
        let status = await readApplicationStatus()
        try Task.checkCancellation()
        guard host.runtimeGeneration == generation else { throw ImageGenSettingsError.staleSession }
        guard revision == localRevision, !mutating, loadID > lastPublishedLoad else { return }
        lastPublishedLoad = loadID
        if observedGeneration != generation {
            observedGeneration = generation
            subscriptionStates = [:]
        }
        publishSaved(data)
        loaded = true
        publishApplication(ImageGenConfigContract.check(runtimeState: status.state, restartRequired: status.restartRequired,
            runtimeConfig: status.config, saved: data, receipt: receipt))
        if application == .active, let prior = receipt {
            if prior.migration {
                defaults.set(true, forKey: ImageGenConfigContract.migrationKey)
                migrationMessage = "旧版设置已迁移并在 DSH 中生效。旧记录保留，未迁移密钥。"
            }
            receipt = nil
        }

        // Only the dedicated image settings page stages migration, once. An
        // interrupted or rolled-back migration can be retried by the user.
        if prepareLegacyMigration && application == .active && receipt == nil && canRetryMigration {
            do { _ = try await migrateLegacy() }
            catch is CancellationError { throw CancellationError() }
            catch {
                migrationMessage = error is ImageGenSettingsError
                    ? "旧版设置未迁移：\(error.localizedDescription) 原记录仍保留。"
                    : "旧版设置未迁移，原记录仍保留。"
            }
        }
    }

    private func readConfig() async throws -> [String: Any] {
        let json = try await host.loadPluginConfig(name: ImageGenPluginRequest.namespace)
        guard let result = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw ImageGenSettingsError.invalidResponse
        }
        return result
    }

    private func readApplicationStatus() async -> (state: String, restartRequired: Bool, config: [String: Any]?) {
        guard let rpc = host.rpc(),
              let status = try? await rpc.request("imagegen.configStatus", timeoutSeconds: 5)
        else { return ("unavailable", false, nil) }
        return (status["state"] as? String ?? "unavailable",
                status["restartRequired"] as? Bool ?? false, status["config"] as? [String: Any])
    }

    func migrateLegacy() async throws -> String {
        guard canRetryMigration, let mirror = defaults.data(forKey: ImageGenConfigContract.mirrorKey) else {
            return "没有需要迁移的旧版设置。"
        }
        let result = try await write(migration: true) { fields in
            fields = try ImageGenConfigContract.migrate(mirror, into: fields)
        }
        migrationMessage = result
        return result
    }

    func update(_ transform: (inout [String: Any]) throws -> Void) async throws -> String {
        try await write(migration: false, transform)
    }

    private func write(migration: Bool, _ transform: (inout [String: Any]) throws -> Void) async throws -> String {
        guard !mutating, application != .pending else { throw ImageGenSettingsError.unavailable }
        mutating = true
        localRevision += 1
        probeRevision += 1
        var ownsMutation = true
        defer {
            if ownsMutation {
                mutating = false
                localRevision += 1
            }
        }
        let generation = host.runtimeGeneration
        let old = try await readConfig()
        var next = old
        try Task.checkCancellation()
        try transform(&next)
        ImageGenConfigContract.canonicalizeWorkflows(&next)
        if ImageGenConfigContract.exactNativeConfigurationMatches(old, next) {
            if migration, application == .active {
                defaults.set(true, forKey: ImageGenConfigContract.migrationKey)
                return "现有插件设置已保留，无需迁移旧版记录。"
            }
            return "没有可保存的设置变更。"
        }
        let json = try JSONSerialization.data(withJSONObject: next, options: [.sortedKeys, .withoutEscapingSlashes])
        guard json.count <= ImageGenWorkflow.byteLimit else { throw ImageGenSettingsError.tooLarge }
        guard host.runtimeGeneration == generation else { throw ImageGenSettingsError.staleSession }

        // Persist the intent before the IPC; the engine can commit while the
        // app is being suspended, even if native never receives the reply.
        receipt = ImageGenConfigContract.receipt(before: old, after: next, migration: migration)
        publishApplication(.unchecked)
        _ = try await host.savePluginConfig(name: ImageGenPluginRequest.namespace, jsonText: String(decoding: json, as: UTF8.self))
        if host.runtimeGeneration != generation {
            // Never publish a staged snapshot from the old worker. Recheck the
            // new worker after allowing reads; the receipt still survives if
            // this view was dismissed or the recheck cannot finish.
            ownsMutation = false
            mutating = false
            localRevision += 1
            try await load()
            switch application {
            case .active: return "已核对 DSH 正在使用保存的生图设置。"
            case .pending: return "设置已保存，等待核对运行配置。"
            case .notApplied: return "当前 DSH 未使用这次设置，设置可能已回滚。"
            case .unchecked: return "设置已写入，但尚不能核实运行配置。"
            }
        }
        publishSaved(next)
        publishApplication(.pending)
        return migration ? "旧版设置已写入插件，等待重启验证。旧记录保留，未迁移密钥。" : "设置已保存，等待重启并核对运行配置。"
    }

    func restart() async throws -> String {
        _ = await host.restartRuntime()
        try await load()
        switch application {
        case .active: return "已核对 DSH 正在使用保存的生图设置。"
        case .pending: return "设置仍在等待应用。请确认 DSH 可以正常重启后重试。"
        case .notApplied: return "当前 DSH 未使用这次设置。它可能已回滚，或被其他设置替换。"
        case .unchecked: return "无法确认运行中的配置。确认插件已启用后，请重新检查。"
        }
    }

    func acceptCurrentApplication() async throws -> String {
        guard !mutating, application == .notApplied else { throw ImageGenSettingsError.unavailable }
        let generation = host.runtimeGeneration
        let revision = localRevision
        let data = try await readConfig()
        let status = await readApplicationStatus()
        try Task.checkCancellation()
        guard generation == host.runtimeGeneration, revision == localRevision, !mutating else { throw ImageGenSettingsError.staleSession }
        let current = ImageGenConfigContract.check(runtimeState: status.state, restartRequired: status.restartRequired,
            runtimeConfig: status.config, saved: data, receipt: nil)
        guard current == .active else { throw ImageGenSettingsError.notActive }
        // Discard a superseded receipt only after confirming the currently saved
        // settings match live. This does not delete the legacy migration source.
        receipt = nil
        publishSaved(data)
        publishApplication(.active)
        return "已核对并保留当前运行的生图设置。"
    }

    private func publishApplication(_ value: ImageGenConfigContract.Application) {
        if application != value { probeRevision += 1; application = value }
    }

    private func publishSaved(_ data: [String: Any]) {
        let before = try? JSONSerialization.data(withJSONObject: saved, options: [.sortedKeys])
        let after = try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
        if before == nil || before != after { probeRevision += 1 }
        saved = data
    }

    private func requireCurrentApplication() async throws -> ImageGenProbeStamp {
        guard canProbe else { throw ImageGenSettingsError.notActive }
        let expected = probeStamp
        try await load()
        guard isCurrentProbe(expected) else { throw ImageGenSettingsError.notActive }
        return expected
    }

    func saveProvider(_ provider: ImageGenProvider, model: String, endpoint: String, useNativeGoogle: Bool, comfyTimeout: String? = nil) async throws -> String {
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider == .relay && cleanModel.isEmpty { throw ImageGenSettingsError.blankModel }
        if provider == .relay || !cleanEndpoint.isEmpty {
            guard Self.validEndpoint(cleanEndpoint, allowsHTTP: provider == .comfyui) else { throw ImageGenSettingsError.invalidEndpoint }
        }
        var timeoutMilliseconds: Int?
        if let value = comfyTimeout?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            guard let seconds = Int(value), (1...3_600).contains(seconds) else { throw ImageGenSettingsError.invalidTimeout }
            timeoutMilliseconds = seconds * 1_000
        }
        return try await update { fields in
            if let api = provider.api {
                fields[api.endpointField] = cleanEndpoint.isEmpty ? nil : cleanEndpoint
                fields[api.modelField] = cleanModel.isEmpty ? nil : cleanModel
                if let old = api.previousEndpointField { fields.removeValue(forKey: old) }
                if provider == .google { fields["googleNative"] = useNativeGoogle }
            } else if provider == .comfyui {
                fields["comfyuiBaseURL"] = cleanEndpoint.isEmpty ? nil : cleanEndpoint
                if comfyTimeout != nil { fields["comfyuiTimeoutMs"] = timeoutMilliseconds }
            }
        }
    }

    nonisolated static func validEndpoint(_ value: String, allowsHTTP: Bool) -> Bool {
        let url = URLComponents(string: value)
        guard let url, let host = url.host, !host.isEmpty,
              url.scheme == "https" || (allowsHTTP && url.scheme == "http"),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.port.map({ (1...65535).contains($0) }) ?? true
        else { return false }
        return url.url != nil
    }

    func keyState(for provider: ImageGenProvider) async -> KeyState {
        guard let ref = provider.api?.ref else { return .absent }
        do {
            for name in provider == .relay ? [ref, Self.legacyRelayRef] : [ref] {
                let record = try await keychain.getSecret(account: "imagegen:\(name)", requireBiometrics: false)
                if let value = record["value"] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .saved }
            }
            return .absent
        } catch {
            return .unreadable
        }
    }

    func writeKey(_ value: String?, for provider: ImageGenProvider) async throws -> String {
        guard let ref = provider.api?.ref else { throw ImageGenSettingsError.unavailable }
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        probeRevision += 1
        if value != nil {
            guard !trimmed.isEmpty else { throw ImageGenSettingsError.missingKey }
            _ = try keychain.setSecret(account: "imagegen:\(ref)", value: trimmed)
        } else {
            if provider == .relay { _ = try keychain.deleteSecret(account: "imagegen:\(Self.legacyRelayRef)") }
            _ = try keychain.deleteSecret(account: "imagegen:\(ref)")
        }

        // Save only the exact reference name, never the secret, to notify the image tool context.
        // A failed notification does not undo a successful Keychain operation.
        let savedMessage = value == nil ? "本机密钥已移除。" : "密钥已保存到本机钥匙串，尚未验证。"
        guard let rpc = host.rpc() else { return savedMessage + " 运行时尚未同步，可在重启后检查。" }
        do {
            let response = try await rpc.request("imagegen.syncConfig", params: ["updatedCredentialRef": ref])
            return response["ok"] as? Bool == true ? savedMessage : savedMessage + " 运行时尚未同步，可在重启后检查。"
        } catch {
            return savedMessage + " 运行时尚未同步，可在重启后检查。"
        }
    }

    var workflows: [ImageGenWorkflow] { ImageGenConfigContract.visibleWorkflows(saved) }

    var activeWorkflow: String {
        let active = string("comfyuiActiveWorkflow").trimmingCharacters(in: .whitespacesAndNewlines)
        return workflows.first(where: { $0.name == active })?.name ?? workflows.first?.name ?? ""
    }

    func setWorkflow(_ change: ImageGenConfigContract.WorkflowChange) async throws -> String {
        try await update { fields in try ImageGenConfigContract.updateWorkflows(&fields, change) }
    }

    func test(_ provider: ImageGenProvider) async throws -> ImageGenProbeStamp {
        let expected = try await requireCurrentApplication()
        _ = try await checkedRoute(.test, body: probeBody(provider), probe: expected)
        return expected
    }

    func models(_ provider: ImageGenProvider) async throws -> (ids: [String], stamp: ImageGenProbeStamp) {
        guard provider.api != nil else { throw ImageGenSettingsError.unavailable }
        let expected = try await requireCurrentApplication()
        var body = probeBody(provider)
        body["action"] = "models"
        let response = try await checkedRoute(.test, body: body, probe: expected)
        guard let ids = response["models"] as? [String] else { throw ImageGenSettingsError.invalidResponse }
        return (ImageGenPluginRequest.modelOptions(ids), expected)
    }

    private func probeBody(_ provider: ImageGenProvider) -> [String: String] {
        // These controls manage the default compat row, not arbitrary saved channels.
        provider == .relay ? ["provider": provider.rawValue, "channel": "default"] : ["provider": provider.rawValue]
    }

    func refreshSubscriptions() async throws {
        let response = try await checkedRoute(.subscriptionStatus)
        guard let statuses = response["statuses"] as? [String: [String: Any]] else { throw ImageGenSettingsError.invalidResponse }
        var next: [ImageGenProvider: SubscriptionState] = [:]
        for provider in ImageGenProvider.allCases where provider.authorization != nil {
            if let state = statuses[provider.rawValue]?["state"] as? String { next[provider] = SubscriptionState(rawValue: state) }
        }
        if subscriptionStates != next { probeRevision += 1 }
        subscriptionStates = next
    }

    func signIn(_ provider: ImageGenProvider) async throws -> URL {
        guard provider.authorization != nil else { throw ImageGenSettingsError.unavailable }
        let response = try await checkedRoute(.subscriptionLogin, body: ["provider": provider.rawValue])
        guard let raw = response["url"] as? String, let url = ImageGenPluginRequest.authorizationURL(raw, for: provider) else {
            throw ImageGenSettingsError.invalidResponse
        }
        probeRevision += 1
        subscriptionStates.removeValue(forKey: provider)
        return url
    }

    func signOut(_ provider: ImageGenProvider) async throws {
        guard provider.authorization != nil else { throw ImageGenSettingsError.unavailable }
        _ = try await checkedRoute(.subscriptionLogin, body: ["provider": provider.rawValue, "action": "logout"])
        probeRevision += 1
        subscriptionStates[provider] = .loggedOut
    }

    func studio() async throws -> (count: Int, stamp: ImageGenProbeStamp) {
        let expected = try await requireCurrentApplication()
        // The plugin may discover models across configured providers. Caller must initiate explicitly.
        let response = try await route(.studio, probe: expected)
        guard let providers = response["providers"] as? [[String: Any]] else { throw ImageGenSettingsError.invalidResponse }
        return (providers.filter { $0["configured"] as? Bool == true }.count, expected)
    }

    private func checkedRoute(_ path: ImageGenPluginRequest.Route, body: [String: String] = [:],
                              probe: ImageGenProbeStamp? = nil) async throws -> [String: Any] {
        let result = try await route(path, body: body, probe: probe)
        guard result["ok"] as? Bool == true else {
            throw ImageGenSettingsError.rejected(result["reason"] as? String ?? "")
        }
        return result
    }

    private func route(_ path: ImageGenPluginRequest.Route, body: [String: String] = [:],
                       probe: ImageGenProbeStamp? = nil) async throws -> [String: Any] {
        let loopback = try await host.resolveLoopbackWebSession()
        try Task.checkCancellation()
        guard host.runtimeGeneration == loopback.runtimeGeneration else { throw ImageGenSettingsError.staleSession }
        if let probe, !isCurrentProbe(probe) { throw ImageGenSettingsError.notActive }
        let request = try ImageGenPluginRequest.construct(origin: loopback.origin, port: loopback.port, route: path,
                                                          cookies: loopback.cookieHeader, body: body)
        let (data, response) = try await ImageGenPluginRequest.readResponse(session: session, request: request)
        try Task.checkCancellation()
        guard host.runtimeGeneration == loopback.runtimeGeneration else { throw ImageGenSettingsError.staleSession }
        if let probe, !isCurrentProbe(probe) { throw ImageGenSettingsError.staleProbe }
        if response.statusCode == 401 { host.invalidateLoopbackWebSession() }
        guard (200..<300).contains(response.statusCode) else { throw ImageGenSettingsError.http(response.statusCode) }
        if let probe {
            // The Web plugin or Plugin Manager can stage changes without a
            // native UI action. Recheck live/staged state before accepting a result.
            do { try await load() }
            catch is CancellationError { throw CancellationError() }
            catch { throw ImageGenSettingsError.staleProbe }
            guard isCurrentProbe(probe) else { throw ImageGenSettingsError.staleProbe }
        }
        guard let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ImageGenSettingsError.invalidResponse
        }
        return result
    }
}
