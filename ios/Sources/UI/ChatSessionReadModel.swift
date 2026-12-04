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

/// A-5: Session-scoped lightweight read model filtering `LocalAgentHost` updates to one `sessionId`.
@MainActor
final class ChatSessionReadModel: ObservableObject {
    @Published private(set) var sessionActivityCount: Int = 0

    private var cancellable: AnyCancellable?
    private var boundSessionId: String = ""
    // FR-05: Per-session memoized outline cache (non-@Published, zero extra redraws)
    private var cachedOutlineKey: (sessionId: String, messageId: String, byteCount: Int)?
    private var cachedOutlineHeadings: [MarkdownHeading] = []

    func bind(host: LocalAgentHost, sessionId: String) {
        guard boundSessionId != sessionId || cancellable == nil else { return }
        boundSessionId = sessionId
        cachedOutlineKey = nil
        cachedOutlineHeadings = []
        sync(from: host, sessionId: sessionId)
        // Retained 33ms debounce on sessionActivityCount to coalesce rapid tool bursts for the toolbar badge.
        cancellable = host.objectWillChange
            .debounce(for: .milliseconds(33), scheduler: RunLoop.main)
            .sink { [weak self, weak host] _ in
                guard let self, let host else { return }
                self.sync(from: host, sessionId: sessionId)
            }
    }

    func unbind() {
        cancellable?.cancel()
        cancellable = nil
        boundSessionId = ""
        cachedOutlineKey = nil
        cachedOutlineHeadings = []
    }

    func memoizedOutline(sessionId: String, message: ChatMessageItem, compute: () -> [MarkdownHeading]) -> [MarkdownHeading] {
        let key = (sessionId, message.id, message.content.utf8.count)
        if let cached = cachedOutlineKey, cached == key {
            return cachedOutlineHeadings
        }
        let headings = compute()
        cachedOutlineKey = key
        cachedOutlineHeadings = headings
        return headings
    }

    private func sync(from host: LocalAgentHost, sessionId: String) {
        let actCount = host.dshToolActivities.reduce(0) { $0 + ($1.sessionId == sessionId ? 1 : 0) }
        if sessionActivityCount != actCount { sessionActivityCount = actCount }
    }
}
