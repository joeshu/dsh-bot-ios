/// Selects checkpoint tools from the target message's user turn. A partial or
/// ambiguous history must not turn an older success into a current checkpoint.
enum ChatContinuationCheckpoint {
    enum Entry {
        case message(id: String, isUser: Bool)
        case tool(id: String, turnID: String)
    }

    static func toolIDs(for messageID: String, in entries: [Entry]) -> Set<String> {
        guard let target = entries.firstIndex(where: {
            if case .message(let id, _) = $0 { return id == messageID }
            return false
        }), let boundary = entries[...target].lastIndex(where: {
            if case .message(_, let isUser) = $0 { return isUser }
            return false
        }), case .message(let userID, _) = entries[boundary] else { return [] }

        let end = entries[(boundary + 1)...].firstIndex(where: {
            if case .message(_, let isUser) = $0 { return isUser }
            return false
        }) ?? entries.endIndex
        let tools: [(id: String, turnID: String)] = entries[(boundary + 1)..<end].compactMap {
            if case .tool(let id, let turnID) = $0, !turnID.isEmpty { return (id, turnID) }
            return nil
        }
        // Native submissions use their turn ID as the user message ID. A lone
        // different ID can still be a delayed receipt from an older turn, so
        // legacy history without this relation supplies no claimed checkpoints.
        let exact = tools.filter { $0.turnID == userID }
        return Set(exact.map(\.id))
    }
}
