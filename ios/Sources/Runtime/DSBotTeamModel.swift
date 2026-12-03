import Foundation
import Combine

// Contract reference: the bundled ds-bot 0.3.8 route handlers (host/channel,
// host/mobile, host/groups, host/approvals, host/secrets and host/connectors).
enum TeamLoad<Value> {
    case idle
    case loading
    case ready(Value)
    case failed(String)
}

enum TeamAPIError: LocalizedError {
    case unavailable
    case invalidResponse
    case responseTooLarge
    case http(Int)
    case denied(String, String)
    case changed
    case mailAttachmentsRequireWorkbench

    var errorDescription: String? {
        switch self {
        case .unavailable: return "本机团队服务尚未就绪。请检查 DSH 引擎及 ds-bot 插件。"
        case .invalidResponse: return "团队服务返回了无法识别的响应。"
        case .responseTooLarge: return "本次响应超过原生界面可加载的大小。请到 DSH 工作台查看完整内容。"
        case .http(let status): return "团队服务请求失败（HTTP \(status)）。"
        case .denied(_, let message): return message
        case .changed: return "请求已发生变化，请刷新后重新核对。"
        case .mailAttachmentsRequireWorkbench: return "无法在原生审批中核对附件内容。请在 DSH 工作台核对附件并决定是否发送。"
        }
    }

    var isUnknownEndpoint: Bool {
        if case .denied("bot/not-found", let message) = self { return message.hasPrefix("Unknown endpoint ") }
        return false
    }
}

struct TeamEnvelope<Value: Decodable>: Decodable {
    struct Failure: Decodable { let code: String; let message: String }
    let ok: Bool
    let value: Value?
    let error: Failure?

    func result() throws -> Value {
        if ok, let value { return value }
        if !ok, let error { throw TeamAPIError.denied(error.code, error.message) }
        throw TeamAPIError.invalidResponse
    }
}

struct TeamRoom: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let sessionId: String?
    let preview: String?
    let members: [String]?
    let notice: String?
    let ownParts: [String]?
}

struct TeamBot: Decodable, Identifiable {
    let id: String
    let name: String
    let role: String?
    let preview: String?
    let sessionId: String?
}

struct TeamSnapshot: Decodable {
    struct Work: Decodable { let approvals: [TeamRequestRecord]? }
    struct Connectors: Decodable {
        struct Mail: Decodable {
            struct Account: Decodable { let id: String; let address: String }
            let accounts: [Account]?
        }
        let connectors: [TeamConnector]?
        let mail: Mail?
    }
    let rooms: [TeamRoom]
    let bots: [TeamBot]
    let secretRequests: [String: [TeamRequestRecord]]?
    let connectorRequests: [String: [TeamRequestRecord]]?
    let mailRequests: [String: [TeamRequestRecord]]?
    let work: Work?
    let connectors: Connectors?
    let readOnly: String?

    var pending: [TeamReview] {
        func records(_ group: [String: [TeamRequestRecord]]?, _ kind: TeamReview.Kind) -> [TeamReview] {
            (group ?? [:]).flatMap { owner, entries in
                entries.filter { $0.status == "pending" }.map { TeamReview(kind: kind, owner: owner, record: $0) }
            }
        }
        let tools = (work?.approvals ?? []).map {
            TeamReview(kind: .tool, owner: $0.botId ?? "", record: $0)
        }
        return (records(secretRequests, .secret) + records(connectorRequests, .connector) + records(mailRequests, .mail) + tools)
            .sorted { lhs, rhs in
                let a = lhs.record.askedAt ?? lhs.record.at ?? 0
                let b = rhs.record.askedAt ?? rhs.record.at ?? 0
                return a == b ? lhs.id < rhs.id : a > b
            }
    }
}

struct TeamRequestRecord: Decodable, Equatable {
    struct Detail: Decodable, Equatable { let text: String?; let code: String? }
    let id: String
    let botId: String?
    let roomId: String?
    let sessionId: String?
    let status: String?
    let kind: String?
    let name: String?
    let purpose: String?
    let connectorId: String?
    let account: String?
    let to: String?
    let cc: String?
    let bcc: String?
    let subject: String?
    let body: String?
    let attachments: [String]?
    let error: String?
    let tool: String?
    let reason: String?
    let detail: Detail?
    let answerable: Bool?
    let askedAt: Double?
    let at: Double?

    struct MailAttachment: Decodable, Equatable {
        let name: String?
        let size: Int?
    }
    let attachmentDetails: [MailAttachment]?

    var hasMailAttachments: Bool {
        attachments?.isEmpty == false || attachmentDetails?.isEmpty == false
    }
}

struct TeamConnector: Decodable, Identifiable, Equatable {
    struct Auth: Decodable, Equatable { let kind: String }
    struct Pending: Decodable, Equatable {
        let url: String?
        let verificationUri: String?
        let userCode: String?
    }
    let id: String
    let name: String
    let auth: Auth
    let state: String?
    let error: String?
    let pending: Pending?
}

struct TeamReview: Identifiable, Equatable {
    enum Kind: String { case secret, connector, mail, tool }
    let kind: Kind
    let owner: String
    let record: TeamRequestRecord
    var id: String { "\(kind.rawValue):\(record.id)" }
}

struct TeamRoomItem: Decodable, Identifiable, Equatable {
    let id: String
    let kind: String
    let event: String?
    let name: String?
    let text: String?
    let time: Double?
    let code: String?
    let images: Int?
    let live: Bool?

    // A deterministic cache budget, not a process-memory estimate. Measure
    // retained text in UTF-8, plus a fixed allowance for row/collection metadata.
    var retentionBytes: Int {
        let fields: [String?] = [id, kind, event, name, text, code]
        return fields.reduce(256) { total, field in
            let (next, overflow) = total.addingReportingOverflow(field?.utf8.count ?? 0)
            return overflow ? Int.max : next
        }
    }

    func namespaced(_ namespace: String, name fallback: String? = nil) -> Self {
        .init(id: "\(namespace):\(id)", kind: kind, event: event, name: name ?? fallback,
              text: text, time: time, code: code, images: images, live: live)
    }
}

struct TeamRoomPage: Decodable {
    struct Cursor: Codable, Hashable { let part: Int; let beforeSeq: Int? }
    let roomId: String
    let items: [TeamRoomItem]
    let cursor: Cursor?
    let running: Bool
    let speaking: String?

    // room-chat's continuation points into this part when beforeSeq is present;
    // otherwise it points to the preceding part. No cursor means part zero.
    func part(for request: Cursor?) -> Int {
        if let request { return request.part }
        guard let cursor else { return 0 }
        return cursor.beforeSeq == nil && cursor.part < Int.max ? cursor.part + 1 : cursor.part
    }
}

/// A room keeps a chain of contiguous windows. A poll that skips over a page
/// leaves an explicit gap rather than erasing already-loaded pages or assuming
/// that the windows are adjacent. Row identity is independent of its window.
struct TeamRoomHistory {
    struct Gap: Identifiable, Equatable {
        let id: UUID
        let cursor: TeamRoomPage.Cursor
    }

    enum Entry: Identifiable {
        case load(Gap)
        case message(TeamRoomItem)

        var id: String {
            switch self {
            case .load(let gap): return "gap:\(gap.id)"
            case .message(let row): return "message:\(row.id)"
            }
        }

        var messageId: String? {
            if case .message = self { return id }
            return nil
        }
    }

    private struct Window {
        let id: UUID
        var rows: [TeamRoomItem]
        var before: TeamRoomPage.Cursor?
    }

    private var windows: [Window] = []
    private(set) var latest: TeamRoomPage?
    let entryLimit: Int
    let byteLimit: Int

    init(entryLimit: Int = 1_500, byteLimit: Int = 12 * 1_024 * 1_024) {
        self.entryLimit = max(1, entryLimit)
        self.byteLimit = max(1, byteLimit)
    }

    private var retainedCount: Int {
        windows.reduce(0) { $0 + $1.rows.count + ($1.before == nil ? 0 : 1) }
    }

    private var fitsRetentionBudget: Bool {
        guard retainedCount <= entryLimit else { return false }
        var remaining = byteLimit
        for window in windows {
            let metadata = window.before == nil ? 128 : 256
            guard metadata <= remaining else { return false }
            remaining -= metadata
            for row in window.rows {
                let bytes = row.retentionBytes
                guard bytes <= remaining else { return false }
                remaining -= bytes
            }
        }
        return true
    }

    var entries: [Entry] {
        windows.flatMap { window -> [Entry] in
            let gap: [Entry] = window.before.map { [.load(.init(id: window.id, cursor: $0))] } ?? []
            return gap + window.rows.map(Entry.message)
        }
    }

    @discardableResult
    mutating func acceptLatest(_ page: TeamRoomPage) -> Bool {
        var candidate = self
        candidate.mergeLatest(page)
        guard candidate.fitsRetentionBudget else { return false }
        self = candidate
        return true
    }

    @discardableResult
    mutating func acceptOlder(_ page: TeamRoomPage, at gap: Gap) -> Bool {
        var candidate = self
        candidate.mergeOlder(page, at: gap)
        guard candidate.fitsRetentionBudget else { return false }
        self = candidate
        return true
    }

    private mutating func mergeLatest(_ page: TeamRoomPage) {
        let previous = latest
        latest = page
        guard !windows.isEmpty else {
            windows = [.init(id: UUID(), rows: Self.unique(page.items), before: page.cursor)]
            return
        }
        // An item with a stable identity represents the same event even
        // when its live version was replaced by a settled copy.
        let freshIDs = Set(page.items.map(\.id))
        if let index = windows.firstIndex(where: { window in window.rows.contains { freshIDs.contains($0.id) } }),
           let boundary = windows[index].rows.firstIndex(where: { freshIDs.contains($0.id) }) {
            // The fresh window owns everything from its first overlap onward.
            // Keep the strictly older prefix and any earlier windows.
            let prior = windows[index]
            let replaced: Set<String>
            if let previous, previous.part(for: nil) == page.part(for: nil), previous.cursor == page.cursor {
                replaced = Set(previous.items.map(\.id))
            } else { replaced = [] }
            let prefix = prior.rows[..<boundary].filter { $0.live != true && !replaced.contains($0.id) }
            windows.replaceSubrange(index..<windows.count, with: [
                .init(id: prior.id, rows: Self.unique(prefix + page.items), before: prior.before)
            ])
            return
        }
        let last = windows.count - 1
        if previous?.part(for: nil) == page.part(for: nil),
           previous?.cursor == page.cursor,
           let previous {
            // Same coverage with no shared messages (for example a live-only
            // result was withdrawn). Keep paged history outside the old tip.
            let replaced = Set(previous.items.map(\.id))
            windows[last].rows.removeAll { replaced.contains($0.id) || $0.live == true }
            windows[last].rows = Self.unique(windows[last].rows + page.items)
        } else {
            windows[last].rows.removeAll { $0.live == true }
            if windows[last].rows.isEmpty && windows[last].before == nil { windows.removeLast() }
            windows.append(.init(id: UUID(), rows: Self.unique(page.items), before: page.cursor))
        }
    }

    private mutating func mergeOlder(_ page: TeamRoomPage, at gap: Gap) {
        guard let right = windows.firstIndex(where: { $0.id == gap.id && $0.before == gap.cursor }) else { return }
        let rows = page.items.filter { $0.live != true }
        let freshIDs = Set(rows.map(\.id))
        // Only follow backward cursors. An equal/forward cursor would trap the
        // reader in the same window; don't allow it to hide an existing segment.
        let next = page.cursor.flatMap { cursor in Self.isOlder(cursor, than: gap.cursor) ? cursor : nil }
        let overlap = windows[..<right].firstIndex { window in
            window.rows.contains { freshIDs.contains($0.id) }
        }
        if let overlap, let boundary = windows[overlap].rows.firstIndex(where: { freshIDs.contains($0.id) }) {
            let left = windows[overlap]
            let newer = windows[right]
            var combined = Array(left.rows[..<boundary]) + rows
            // Preserve already-read rows from intervening windows not returned
            // in this particular page (e.g. older room part boundaries).
            for window in windows[(overlap + 1)...right] { combined += window.rows }
            windows.replaceSubrange(overlap..<(right + 1), with: [
                .init(id: newer.id, rows: Self.unique(combined), before: left.before)
            ])
        } else {
            windows[right].rows = Self.unique(rows + windows[right].rows)
            windows[right].before = next
        }
    }

    /// Only compensate for actual leading edits, never append-only live polls.
    /// If a live-only row disappears, use its nearest surviving neighbor.
    static func readingTarget(anchor: String, before: [String], after: [String]) -> String? {
        guard let old = before.firstIndex(of: anchor) else { return nil }
        if let new = after.firstIndex(of: anchor) {
            return before[..<old].elementsEqual(after[..<new]) ? nil : anchor
        }
        let surviving = Set(after)
        return before.dropFirst(old + 1).first(where: { surviving.contains($0) })
            ?? before.prefix(old).reversed().first(where: { surviving.contains($0) })
    }

    private static func isOlder(_ lhs: TeamRoomPage.Cursor, than rhs: TeamRoomPage.Cursor) -> Bool {
        if lhs.part != rhs.part { return lhs.part < rhs.part }
        guard let left = lhs.beforeSeq else { return false }
        return left < (rhs.beforeSeq ?? Int.max)
    }

    private static func unique(_ rows: [TeamRoomItem]) -> [TeamRoomItem] {
        // Keep each identity in its first chronological position while letting
        // the last (authoritative) copy supply its content.
        var order: [String] = []
        var items: [String: TeamRoomItem] = [:]
        for row in rows {
            if items.updateValue(row, forKey: row.id) == nil { order.append(row.id) }
        }
        return order.compactMap { items[$0] }
    }
}

// Older group replies embedded their rows; current history uses a server ledger.
struct TeamGroupRows: Decodable {
    struct Row: Decodable {
        let id: String?
        let kind: String?
        let name: String?
        let who: String?
        let text: String?
        let time: Double?
        let code: String?
    }
    let rows: [Row]
    let active: Bool
    let speaking: [String]

    private enum CodingKeys: String, CodingKey { case rows, replies, active, speaking }
    init(from decoder: Decoder) throws {
        if let legacyReplies = try? decoder.singleValueContainer().decode([Row].self) {
            rows = legacyReplies
            active = false
            speaking = []
        } else {
            let object = try decoder.container(keyedBy: CodingKeys.self)
            rows = try object.decodeIfPresent([Row].self, forKey: .rows) ?? object.decode([Row].self, forKey: .replies)
            active = try object.decodeIfPresent(Bool.self, forKey: .active) ?? false
            speaking = try object.decodeIfPresent([String].self, forKey: .speaking) ?? []
        }
    }

    var items: [TeamRoomItem] {
        let resolved: [TeamRoomItem] = rows.enumerated().map { offset, row in
            let kind = row.kind == "user" ? "user" : row.kind == nil || row.kind == "bot" ? "bot" : "event"
            return .init(id: row.id ?? "row:\(offset)", kind: kind,
                         event: kind == "event" ? row.kind : nil, name: row.name ?? row.who,
                         text: row.text, time: row.time, code: row.code, images: nil, live: nil)
        }
        return resolved
    }
}

enum TeamDecision {
    case approve, decline, credential(String)

    var checksConnectorConfiguration: Bool {
        if case .decline = self { return false }
        return true
    }

    func checkedCommand(displayed: TeamReview, fresh: TeamReview, connector: TeamConnector?) throws -> (String, [String: String]) {
        guard displayed.id == fresh.id, displayed.owner == fresh.owner else { throw TeamAPIError.changed }
        // Apply policy to the fresh server copy before comparing the displayed
        // values, so newly attached files receive the workbench-only outcome.
        let command = try command(for: fresh, connector: connector)
        guard displayed == fresh else { throw TeamAPIError.changed }
        return command
    }

    func command(for review: TeamReview, connector: TeamConnector?) throws -> (String, [String: String]) {
        let request = review.record
        let key = ["requestId": request.id]
        switch (review.kind, self) {
        case (.secret, .approve) where request.kind == "allow":
            return ("secret-allow", key)
        case (.secret, .credential(let value)) where request.kind == "fill" && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            return ("secret-set", ["requestId": request.id, "value": value, "scope": "bot"])
        case (.secret, .decline):
            return ("secret-cancel", key)
        case (.connector, .approve):
            guard let connector, request.connectorId == connector.id,
                  ["none", "oauth"].contains(connector.auth.kind) else { throw TeamAPIError.changed }
            // OAuth begins a sign-in; the user must complete it on the provider page.
            return ("connector-connect", ["id": connector.id])
        case (.connector, .credential(let value)):
            guard let connector, request.connectorId == connector.id,
                  ["key", "oauth"].contains(connector.auth.kind), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TeamAPIError.changed }
            return ("connector-connect", ["id": connector.id, connector.auth.kind == "key" ? "key" : "token": value])
        case (.connector, .decline):
            return ("connector-request-cancel", key)
        case (.mail, .approve):
            guard !request.hasMailAttachments else { throw TeamAPIError.mailAttachmentsRequireWorkbench }
            guard !(request.to ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TeamAPIError.changed }
            return ("mail-send-answer", ["requestId": request.id, "choice": "send"])
        case (.mail, .decline):
            return ("mail-send-answer", ["requestId": request.id, "choice": "cancel"])
        case (.tool, .approve) where request.answerable == true:
            return ("approval-answer", ["id": request.id, "choice": "allow"])
        case (.tool, .decline) where request.answerable == true:
            return ("approval-answer", ["id": request.id, "choice": "reject"])
        default:
            throw TeamAPIError.changed
        }
    }
}

struct TeamPollCadence {
    private(set) var failures = 0

    mutating func succeeded() { failures = 0 }
    mutating func failed() { failures = min(failures + 1, 4) }

    func intervalNanoseconds(activeWork: Bool) -> UInt64 {
        let seconds: UInt64
        if failures == 0 { seconds = activeWork ? 4 : 15 }
        else { seconds = UInt64(15 << (failures - 1)) }
        return seconds * 1_000_000_000
    }
}

enum TeamApprovalReceipt: Equatable {
    case recorded
    case connectorStarted
    case mailSent
    case mailFailed
    case mailDeliveryUnknown

    var message: String {
        switch self {
        case .recorded: return "已提交处理结果。"
        case .connectorStarted: return "已提交连接请求。请查看连接状态，按提示完成授权。"
        case .mailSent: return "邮件已发送。"
        case .mailFailed: return "邮件未发送成功。"
        case .mailDeliveryUnknown: return "已提交。邮件发送结果尚未确认，请核对后再试。"
        }
    }

    static func mail(status: String?) -> Self {
        switch status {
        case "sent": return .mailSent
        case "failed": return .mailFailed
        default: return .mailDeliveryUnknown
        }
    }
}

enum TeamApprovalFailure: LocalizedError {
    case notSubmitted(String)
    case outcomeUnknown

    var errorDescription: String? {
        switch self {
        case .notSubmitted(let reason): return "没有提交这次操作。\n\(reason)"
        case .outcomeUnknown: return "未能确认操作结果。请回到列表刷新核对，不要重复提交。"
        }
    }
}

struct TeamBotPage: Decodable {
    private struct Entry: Decodable {
        let id: String?
        let seq: Int?
        let kind: String
        let text: String?
        let time: Double?
        let images: Int?
    }
    let sessionId: String
    let items: [TeamRoomItem]
    let cursor: TeamRoomPage.Cursor?

    // chat returns the tip sessionId even for an earlier-part request.
    // The stable Bot id and the effective cursor part therefore identify
    // rows; using sessionId would rename old rows on every part rollover.
    func timelinePage(botId: String, requested: TeamRoomPage.Cursor? = nil,
                      botName: String? = nil) -> TeamRoomPage {
        let page = TeamRoomPage(roomId: botId, items: items, cursor: cursor, running: false, speaking: nil)
        let part = page.part(for: requested)
        let namespace = "bot:\(botId.utf8.count):\(botId):part:\(part)"
        return .init(roomId: botId,
                     items: page.items.map { $0.namespaced(namespace, name: botName) },
                     cursor: page.cursor, running: false, speaking: nil)
    }

    private enum CodingKeys: String, CodingKey { case sessionId, items, cursor }
    init(from decoder: Decoder) throws {
        let page = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = try page.decode(String.self, forKey: .sessionId)
        cursor = try page.decodeIfPresent(TeamRoomPage.Cursor.self, forKey: .cursor)
        var occurrences: [String: Int] = [:]
        items = try page.decode([Entry].self, forKey: .items).map { entry in
            let base = entry.id ?? entry.seq.map { "seq:\($0):\(entry.kind)" } ?? "entry:\(entry.kind):\(entry.time ?? 0)"
            let index = occurrences[base, default: 0]
            occurrences[base] = index + 1
            return .init(id: "\(base):\(index)",
                  kind: entry.kind == "user" || entry.kind == "bot" ? entry.kind : "event",
                  event: entry.kind == "divider" ? "会话分段" : nil,
                  name: nil, text: entry.text, time: entry.time, code: nil, images: entry.images, live: nil)
        }
    }
}

@MainActor
final class DSBotTeamModel: ObservableObject {
    @Published private(set) var state: TeamLoad<TeamSnapshot> = .idle
    @Published private(set) var busyReview: String?
    private let host: LocalAgentHost
    private var refreshTicket = UUID()
    private let transport: URLSession

    init(host: LocalAgentHost) {
        self.host = host
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 75
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        transport = URLSession(configuration: config, delegate: TeamNoRedirect(), delegateQueue: nil)
    }

    var runtimeGeneration: UUID { host.runtimeGeneration }

    func refresh() async {
        if case .ready = state {} else { state = .loading }
        let ticket = UUID()
        refreshTicket = ticket
        let generation = runtimeGeneration
        do {
            let snapshot = try await readSnapshot()
            guard refreshTicket == ticket, generation == runtimeGeneration else { return }
            state = .ready(snapshot)
        } catch is CancellationError {
            if refreshTicket == ticket, case .loading = state { state = .idle }
        } catch {
            guard !Task.isCancelled, refreshTicket == ticket, generation == runtimeGeneration else { return }
            state = .failed(error.localizedDescription)
        }
    }

    func invalidate() {
        refreshTicket = UUID()
        state = .idle
    }

    private func readSnapshot() async throws -> TeamSnapshot {
        let locale = Locale.preferredLanguages.first ?? "zh-Hans"
        return try await call("state", ["locale": locale, "avatars": "ref"])
    }

    func roomPage(_ roomId: String, cursor: TeamRoomPage.Cursor? = nil) async throws -> TeamRoomPage {
        var payload: [String: Any] = ["roomId": roomId]
        if let cursor {
            var position = ["part": cursor.part]
            position["beforeSeq"] = cursor.beforeSeq
            payload["cursor"] = position
        }
        do {
            let page: TeamRoomPage = try await call("room-chat", payload)
            guard page.roomId == roomId else { throw TeamAPIError.invalidResponse }
            let part = page.part(for: cursor)
            guard part >= 0 else { throw TeamAPIError.invalidResponse }
            let prefix = "part:\(part)"
            return .init(roomId: roomId, items: page.items.map { $0.namespaced(prefix) },
                         cursor: page.cursor, running: page.running, speaking: page.speaking)
        } catch let error as TeamAPIError where cursor == nil && error.isUnknownEndpoint {
            let rows = try await roomRows(roomId, from: 0)
            return .init(roomId: roomId, items: rows.items, cursor: nil, running: rows.active, speaking: rows.speaking.first)
        }
    }

    func roomRows(_ roomId: String, from: Int, to: Int? = nil, anchor: String? = nil) async throws -> TeamGroupRows {
        var payload: [String: Any] = ["roomId": roomId, "from": from]
        if let to { payload["to"] = to }
        if let anchor { payload["anchor"] = anchor }
        return try await call("group-rows", payload)
    }

    func botPage(_ botId: String, cursor: TeamRoomPage.Cursor? = nil, botName: String? = nil) async throws -> TeamRoomPage {
        var payload: [String: Any] = ["botId": botId]
        if let cursor {
            var position = ["part": cursor.part]
            position["beforeSeq"] = cursor.beforeSeq
            payload["cursor"] = position
        }
        let page: TeamBotPage = try await call("chat", payload)
        return page.timelinePage(botId: botId, requested: cursor, botName: botName)
    }

    func send(_ text: String, to roomId: String) async throws {
        let accepted: Bool = try await call("send", ["sessionId": roomId, "text": text], mutation: true)
        guard accepted else { throw TeamAPIError.invalidResponse }
    }

    func stop(roomId: String) async throws {
        let _: DiscardBody = try await call("stop-room-work", ["roomId": roomId], mutation: true)
    }

    /// Revalidates the exact displayed request before making a single mutation.
    /// Never retries a submitted mutation, even after an authentication failure.
    func decide(_ review: TeamReview, decision: TeamDecision, displayedConnector: TeamConnector?, generation: UUID) async throws -> TeamApprovalReceipt {
        guard busyReview == nil, generation == runtimeGeneration else {
            throw TeamApprovalFailure.notSubmitted(TeamAPIError.changed.localizedDescription)
        }
        busyReview = review.id
        defer { busyReview = nil }
        let command: (String, [String: String])
        do {
            let current = try await readSnapshot()
            guard generation == runtimeGeneration, current.readOnly == nil,
                  let freshReview = current.pending.first(where: { $0.id == review.id && $0.owner == review.owner })
            else { throw TeamAPIError.changed }
            let connector = current.connectors?.connectors?.first { $0.id == review.record.connectorId }
            if review.kind == .connector, decision.checksConnectorConfiguration {
                guard connector?.id == displayedConnector?.id,
                      connector?.name == displayedConnector?.name,
                      connector?.auth == displayedConnector?.auth,
                      connector?.state == displayedConnector?.state,
                      connector?.pending == displayedConnector?.pending else { throw TeamAPIError.changed }
            }
            // Authorization and attachment policy operate on the freshly read record.
            command = try decision.checkedCommand(displayed: review, fresh: freshReview, connector: connector)
            try Task.checkCancellation()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TeamApprovalFailure.notSubmitted(error.localizedDescription)
        }

        let (route, payload) = command
        do {
            let _: DiscardBody = try await call(route, payload, mutation: true, expectedGeneration: generation)
        } catch {
            // Once dispatch begins, the app cannot know that a network/decoding
            // failure prevented the backend action. Never retry this request.
            throw TeamApprovalFailure.outcomeUnknown
        }
        if route == "mail-send-answer" && payload["choice"] == "send" {
            // ds-bot returns true even when delivery fails; only state can confirm it.
            let updated = try? await readSnapshot()
            guard generation == runtimeGeneration else { return .mailDeliveryUnknown }
            let mail = updated?.mailRequests?[review.owner]?.first(where: { $0.id == review.record.id })
            return .mail(status: mail?.status)
        }
        return route == "connector-connect" ? .connectorStarted : .recorded
    }

    private struct DiscardBody: Decodable {
        init(from decoder: Decoder) throws {}
    }

    private static let maxLoopbackResponseBytes = 8 * 1_024 * 1_024

    private func call<T: Decodable>(_ endpoint: String, _ payload: [String: Any], mutation: Bool = false, expectedGeneration: UUID? = nil) async throws -> T {
        let generation = expectedGeneration ?? runtimeGeneration
        for forceRefresh in [false, true] {
            try Task.checkCancellation()
            let session = try await host.resolveLoopbackWebSession(forceRefresh: forceRefresh)
            guard session.authenticated else { throw TeamAPIError.unavailable }
            try Task.checkCancellation()
            guard session.runtimeGeneration == generation, generation == runtimeGeneration,
                  session.origin.scheme == "http",
                  ["localhost", "127.0.0.1", "::1", "[::1]"].contains(session.origin.host ?? "") else {
                throw TeamAPIError.changed
            }
            var request = URLRequest(url: session.origin.appendingPathComponent("api/bot"))
            request.httpMethod = "POST"
            request.timeoutInterval = mutation ? 65 : 35
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let cookie = session.cookieHeader { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
            request.httpBody = try JSONSerialization.data(withJSONObject: ["endpoint": endpoint, "payload": payload])
            // Read incrementally with an enforced ceiling before allocating a
            // full payload or passing any bytes to the JSON decoder.
            let result: (Data, HTTPURLResponse)
            do {
                result = try await DSBoundedLoopbackResponse.read(
                    session: transport, request: request, maxBytes: Self.maxLoopbackResponseBytes
                )
            } catch DSBoundedLoopbackResponse.Failure.tooLarge(_) {
                throw TeamAPIError.responseTooLarge
            } catch DSBoundedLoopbackResponse.Failure.invalidResponse {
                throw TeamAPIError.invalidResponse
            }
            let (data, response) = result
            try Task.checkCancellation()
            guard generation == runtimeGeneration else { throw TeamAPIError.changed }
            let status = response.statusCode
            if !mutation && !forceRefresh && (status == 401 || status == 403) { continue }
            guard (200..<300).contains(status) else { throw TeamAPIError.http(status) }
            return try JSONDecoder().decode(TeamEnvelope<T>.self, from: data).result()
        }
        throw TeamAPIError.unavailable
    }
}

private final class TeamNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
