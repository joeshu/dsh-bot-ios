import Combine
import SwiftUI

/// A-2 & A-5: Lightweight read-only UI projection helpers for a single chat session.
/// Isolates derived UI computations (ordered model choices, top-pill mutual exclusion,
/// composer height measurement) from `ChatView` without altering `LocalAgentHost` or Runtime state.
enum ChatSessionUIProjection {
    enum TopFloatingPill: Equatable {
        case none
        case locating
        case telemetry
        case outline
    }

    /// D-5: Enforces single-pill discipline under the navigation bar / Dynamic Island.
    /// Priority: Step Locating > Live Telemetry > Long-Reply Outline.
    static func activeTopPill(
        isLocatingStep: Bool,
        hasSteps: Bool,
        showsLiveTelemetry: Bool,
        isStreaming: Bool,
        hasOutline: Bool
    ) -> TopFloatingPill {
        if isLocatingStep && hasSteps { return .locating }
        if showsLiveTelemetry && isStreaming { return .telemetry }
        if hasOutline { return .outline }
        return .none
    }

    /// C-6: Builds a deduplicated, order-preserving quick-switch model list for Spotlight 2.0.
    static func orderedRecentModels(selectedModel: String, fallbacks: [String] = ["deepseek-chat", "deepseek-reasoner"]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for candidate in ([selectedModel] + fallbacks) {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}

/// D-2: Read-only upward height measurement for the floating composer capsule.
/// Used exclusively to position the top-level Spotlight 2.0 overlay above the composer
/// without mutating `ScrollView` geometry (strictly honoring `LayoutLoopGuard`).
struct ChatComposerHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 62
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next.isFinite && next > 0 {
            value = next
        }
    }
}

/// FR-11(b): Read-only upward height measurement for the bottom approval dock so Spotlight
/// positions itself above both the composer capsule and any visible approval/question dock.
struct ChatApprovalDockHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next.isFinite && next >= 0 {
            value = next
        }
    }
}

/// Cache heading extraction without subscribing to unrelated host updates.
@MainActor
final class ChatSessionReadModel: ObservableObject {
    private var cachedOutlineKey: (sessionId: String, messageId: String, content: String)?
    private var cachedOutlineHeadings: [MarkdownHeading] = []

    func clearOutline() {
        cachedOutlineKey = nil
        cachedOutlineHeadings = []
    }

    func memoizedOutline(sessionId: String, message: ChatMessageItem, compute: () -> [MarkdownHeading]) -> [MarkdownHeading] {
        let key = (sessionId, message.id, message.content)
        if let cached = cachedOutlineKey, cached == key {
            return cachedOutlineHeadings
        }
        let headings = compute()
        cachedOutlineKey = key
        cachedOutlineHeadings = headings
        return headings
    }
}
