import Combine
import SwiftUI

/// Ephemeral, bounded presentation choices. Never stores message text or grants.
/// Explicit step receipts bridge provisional IDs to durable IDs only after an exact match.
@MainActor
final class ChatPresentationState {
    static let shared = ChatPresentationState()
    struct Key: Hashable { let session: String; let item: String }
    private var expansion: [Key: Bool] = [:]
    private var durations: [Key: Int] = [:]
    private var recent: [String] = []
    /// Fires only for programmatic out-of-row expansion (e.g. locate parent tool),
    /// never on user taps, preventing O(N) re-renders across the entire transcript.
    let programmaticExpansion = PassthroughSubject<(Key, Bool), Never>()

    func expanded(session: String, item: String) -> Bool? {
        expansion[Key(session: session, item: item)]
    }
    func duration(session: String, item: String) -> Int? {
        durations[Key(session: session, item: item)]
    }
    func setExpanded(_ value: Bool, session: String, item: String, notify: Bool = false) {
        guard !session.isEmpty, !item.isEmpty else { return }
        touch(session)
        let key = Key(session: session, item: item)
        expansion[key] = value
        trim(session)
        if notify {
            programmaticExpansion.send((key, value))
        }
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
    private static func normalizedStepSlice(_ text: String) -> String {
        var trailingCR = false
        return StreamingMarkdownPresentation.normalizeNewlines(text, trailingCR: &trailingCR)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
    }

    func adopt(stream: StreamingTurnState, message: ChatMessageItem) {
        guard message.presentationPersistence == .committed,
              stream.sessionId == message.sessionId else { return }
        let segments = stream.segments.filter {
            if case .toolGroup = $0.kind { return false }; return true
        }
        guard let slices = message.assistantSlices() else {
            // Legacy/raw assistant rows have no slice manifest. Transfer only an
            // exact (or newline-normalized) unique reasoning match; never infer by position or prefix.
            let normalizedMessageReasoning = Self.normalizedStepSlice(message.reasoning)
            let matches = segments.filter { segment in
                guard case .thinking(let text, _, _) = segment.kind else { return false }
                guard !message.reasoning.isEmpty else { return false }
                return text == message.reasoning
                    || (!normalizedMessageReasoning.isEmpty
                        && Self.normalizedStepSlice(text) == normalizedMessageReasoning)
            }
            guard matches.count == 1, let segment = matches.first,
                  case .thinking(_, _, let duration) = segment.kind else { return }
            transfer(segment: segment, to: message.id + ":thinking", stream: stream,
                     session: message.sessionId, duration: duration)
            return
        }
        guard segments.count == slices.count else { return }
        // Never associate by proximity, prefixes, or an identical tool name.
        for (segment, slice) in zip(segments, slices) {
            switch (segment.kind, slice.kind) {
            case (.thinking(let text, _, _), .thinking)
                where text == slice.value
                    || (!slice.value.isEmpty
                        && Self.normalizedStepSlice(text) == Self.normalizedStepSlice(slice.value)):
                break
            case (.text(let text, _, _, _), .text)
                where text == slice.value
                    || (!slice.value.isEmpty
                        && Self.normalizedStepSlice(text) == Self.normalizedStepSlice(slice.value)):
                break
            default:
                return
            }
        }
        for (segment, slice) in zip(segments, slices) {
            let duration: Int?
            if case .thinking(_, _, let value) = segment.kind { duration = value } else { duration = nil }
            transfer(segment: segment, to: slice.id, stream: stream,
                     session: message.sessionId, duration: duration)
        }
        trim(message.sessionId)
    }

    private func transfer(segment: StreamingSegment, to item: String, stream: StreamingTurnState,
                          session: String, duration: Int?) {
        let from = Key(session: session, item: stream.presentationID(for: segment))
        let target = Key(session: session, item: item)
        if let value = expansion.removeValue(forKey: from) {
            touch(session)
            expansion[target] = value
        }
        if let duration { durations[target] = duration }
        trim(session)
    }
}

private struct ChatPresentationSessionKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    var chatPresentationSession: String {
        get { self[ChatPresentationSessionKey.self] }
        set { self[ChatPresentationSessionKey.self] = newValue }
    }
}
