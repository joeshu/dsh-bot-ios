import SwiftUI

/// Ephemeral, bounded presentation choices. Never stores message text or grants.
/// Explicit step receipts bridge provisional IDs to durable IDs only after an exact match.
@MainActor
final class ChatPresentationState: ObservableObject {
    static let shared = ChatPresentationState()
    struct Key: Hashable { let session: String; let item: String }
    @Published private var expansion: [Key: Bool] = [:]
    private var durations: [Key: Int] = [:]
    private var recent: [String] = []

    func expanded(session: String, item: String) -> Bool? {
        expansion[Key(session: session, item: item)]
    }
    func duration(session: String, item: String) -> Int? {
        durations[Key(session: session, item: item)]
    }
    func setExpanded(_ value: Bool, session: String, item: String) {
        guard !session.isEmpty, !item.isEmpty else { return }
        touch(session)
        expansion[Key(session: session, item: item)] = value
        trim(session)
    }
    func remove(session: String) {
        expansion = expansion.filter { $0.key.session != session }
        durations = durations.filter { $0.key.session != session }
        recent.removeAll { $0 == session }
    }
    private func touch(_ session: String) {
        recent.removeAll { $0 == session }
        recent.append(session)
        if recent.count > 32 { remove(session: recent[0]) }
    }
    private func trim(_ session: String) {
        let keys = expansion.keys.filter { $0.session == session }.sorted { $0.item < $1.item }
        if keys.count > 512 { for key in keys.prefix(keys.count - 512) { expansion.removeValue(forKey: key) } }
        let timed = durations.keys.filter { $0.session == session }.sorted { $0.item < $1.item }
        if timed.count > 512 { for key in timed.prefix(timed.count - 512) { durations.removeValue(forKey: key) } }
    }
    func adopt(stream: StreamingTurnState, message: ChatMessageItem) {
        guard message.presentationPersistence == .committed,
              stream.sessionId == message.sessionId, let slices = message.assistantSlices() else { return }
        let segments = stream.segments.filter {
            if case .toolGroup = $0.kind { return false }; return true
        }
        guard segments.count == slices.count else { return }
        // Never associate by proximity, prefixes, or an identical tool name.
        for (segment, slice) in zip(segments, slices) {
            switch (segment.kind, slice.kind) {
            case (.thinking(let text, _, _), .thinking) where text == slice.value: break
            case (.text(let text, _, _, _), .text) where text == slice.value: break
            default: return
            }
        }
        touch(message.sessionId)
        for (segment, slice) in zip(segments, slices) {
            let from = Key(session: message.sessionId, item: stream.presentationID(for: segment))
            let to = Key(session: message.sessionId, item: slice.id)
            if let value = expansion.removeValue(forKey: from) { expansion[to] = value }
            if case .thinking(_, _, let duration) = segment.kind, let duration { durations[to] = duration }
        }
        trim(message.sessionId)
    }
}

private struct ChatPresentationSessionKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    var chatPresentationSession: String {
        get { self[ChatPresentationSessionKey.self] }
        set { self[ChatPresentationSessionKey.self] = newValue }
    }
}
