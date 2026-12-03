// DS-Bot queued submission data, designed from the host and chat composer contracts.
import Foundation

/// In-memory, per-session serialization for queue dispatch. The host owns and mutates
/// this value on its actor; it must call finish after each successful begin.
struct QueueDispatchLedger {
    private enum State: Equatable {
        case retryable
        case cleared
    }

    private var active: [String: State] = [:]

    func isBusy(session: String) -> Bool {
        active[session] != nil
    }

    mutating func begin(session: String) -> Bool {
        guard active[session] == nil else { return false }
        active[session] = .retryable
        return true
    }

    mutating func clear(session: String) {
        // A clear discards unsent content, but doesn't cancel an existing dispatch.
        guard active[session] != nil else { return }
        active[session] = .cleared
    }

    mutating func finish(session: String) -> Bool {
        // Do not hold locks once a dispatch resolves, even if the queue was cleared.
        active.removeValue(forKey: session) == .retryable
    }
}

/// A snapshot of one submission, retained in memory by the host that owns its session.
/// Rendered summaries are derived separately and are never used for dispatch or recovery.
public struct QueueRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let rawInputText: String
    public let model: String
    public let imagePaths: [String]
    public let attachmentPaths: [String]
    public let attachments: [String]
    public let isPrivate: Bool
    public let preview: String

    public init(
        text: String, rawInputText: String, model: String,
        imagePaths: [String] = [], attachmentPaths: [String] = [],
        attachments: [String] = [], isPrivate: Bool = false
    ) {
        id = UUID().uuidString
        self.text = text
        self.rawInputText = rawInputText
        self.model = model
        self.imagePaths = imagePaths
        self.attachmentPaths = attachmentPaths
        self.attachments = attachments
        self.isPrivate = isPrivate
        let summary = Self.summarize(rawInputText)
        if !summary.isEmpty {
            preview = summary
        } else if !imagePaths.isEmpty || !attachmentPaths.isEmpty || !attachments.isEmpty {
            preview = "附件消息"
        } else {
            preview = Self.summarize(text)
        }
    }

    /// Mid-turn steering sends text only, so an attached payload must wait for a normal turn.
    public var canSteer: Bool {
        imagePaths.isEmpty && attachmentPaths.isEmpty && attachments.isEmpty
    }

    /// Merges a withdrawn draft without trimming either string or restoring prompt metadata.
    public func restoringComposerText(_ currentDraft: String) -> String {
        guard !rawInputText.isEmpty else { return currentDraft }
        guard !currentDraft.isEmpty else { return rawInputText }
        let breakBytes: Set<UInt8> = [0x0A, 0x0D]
        let alreadySeparated = rawInputText.utf8.last.map(breakBytes.contains) == true
            || currentDraft.utf8.first.map(breakBytes.contains) == true
        return rawInputText + (alreadySeparated ? "" : "\n") + currentDraft
    }

    private static func summarize(_ source: String) -> String {
        var result = ""
        var pendingSpace = false
        var visibleCharacters = 0
        var examinedBytes = 0
        for character in source {
            let bytes = String(character).utf8.count
            let isWhitespace = character.unicodeScalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains)
            guard bytes <= 2_048 - examinedBytes else {
                return result.isEmpty && isWhitespace ? "" : result + "…"
            }
            examinedBytes += bytes
            if isWhitespace {
                pendingSpace = !result.isEmpty
                continue
            }
            guard visibleCharacters < 80 else { return result + "…" }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            result.append(character)
            visibleCharacters += 1
        }
        return result
    }
}
