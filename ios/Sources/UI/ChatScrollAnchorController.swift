import SwiftUI
import UniformTypeIdentifiers
#if DEBUG
import os
#endif
#if canImport(PhotosUI)
import PhotosUI
#endif
#if canImport(UIKit)
import UIKit
#endif

/// A-3: Extracted ChatView scroll anchor restoration, tail-scroll throttling, and outline heading navigation.
struct ChatBottomDistance: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let distance = nextValue() { value = distance }
    }
}

struct ChatVisibleMessage: PreferenceKey {
    static var defaultValue: ChatReadingAnchor? { nil }
    static func reduce(value: inout ChatReadingAnchor?, nextValue: () -> ChatReadingAnchor?) {
        value = ChatReadingAnchor.first(value, nextValue())
    }
}

#if DEBUG
@MainActor
final class ChatViewportDiagnostics: ObservableObject {
    private static let logger = Logger(subsystem: "io.dsbot", category: "chat-layout")
    var detector = LayoutLoopGuard()
    var session: String?

    func sample(_ size: CGSize, session id: String) {
        if session != id {
            detector.reset()
            session = id
        }
        if detector.record(size, at: ProcessInfo.processInfo.systemUptime) {
            // Keep the signal local; don't print a session ID, text, or geometry.
            Self.logger.debug("Chat viewport alternated rapidly")
        }
    }
}
#endif

@MainActor
final class ChatPublicReadingPositions {
    static let shared = ChatPublicReadingPositions()
    var ids: [String: String] = [:]
    var recent: [String] = []
    var tops: [String: CGFloat] = [:]

    func anchor(for session: String) -> String? { ids[session] }

    func top(for session: String, anchor: String) -> CGFloat? {
        ids[session] == anchor ? tops[session] : nil
    }

    func remember(_ anchor: String?, for session: String, top: CGFloat? = nil) {
        tops[session] = anchor == nil ? nil : top
        recent.removeAll { $0 == session }
        ids[session] = anchor
        if anchor != nil { recent.append(session) }
        if recent.count > 32 {
            let old = recent.removeFirst()
            ids.removeValue(forKey: old)
            tops.removeValue(forKey: old)
        }
    }
}

extension ChatView {
    func locateTimelineRow(_ target: String, partID: String? = nil, using proxy: ScrollViewProxy) {
        if partID?.hasPrefix("tool-") == true { toolFocusRequest = UUID() }
        offsetRestoration = nil
        pendingTailScroll?.cancel()
        pendingTailScroll = nil
        pendingFollowResume?.cancel()
        pendingReaderMessageID = nil
        pendingSearchMessageID = nil
        followsLiveOutput = false
        let session = activeSessionId
        proxy.scrollTo(target, anchor: .center)
        guard let partID, partID != target else { return }
        Task { @MainActor in
            await Task.yield()
            guard activeSessionId == session, !isLocked, !followsLiveOutput,
                  selectedTimelineStepID == partID else { return }
            let anchor = partID.hasPrefix("tool-") ? "burst-item-" + String(partID.dropFirst(5)) : partID
            proxy.scrollTo(anchor, anchor: .center)
        }
    }

    @ViewBuilder
    func jumpToLatestRow(proxy: ScrollViewProxy) -> some View {
        let isAwayFromBottom = bottomDistance.map { $0 >= 36 } ?? false
        if !followsLiveOutput && (isAwayFromBottom || newProgressWhileReading)
            && (!sessionMessages.isEmpty || host.isSessionStreaming(activeSessionId)) {
            Button {
                DSHaptics.impact(.soft)
                cancelHeadingScroll()
                activeSectionTitle = ""
                isLocatingStep = false
                selectedTimelineStepID = nil
                offsetRestoration = nil
                pendingSearchMessageID = nil
                pendingReaderMessageID = nil
                restoringReaderPosition = false
                pendingFollowResume?.cancel()
                pendingFollowResume = nil
                pendingTailScroll?.cancel()
                pendingTailScroll = nil
                followsLiveOutput = true
                // Removing the dock changes the viewport. Scroll after layout
                // and honor the explicit tap even during scroll deceleration.
                requestTailScroll(using: proxy, userInitiated: true)
            } label: {
                let streaming = host.isSessionStreaming(activeSessionId)
                HStack(spacing: DS.Space.xs) {
                    if streaming {
                        Circle()
                            .fill(DS.Color.statusRunning)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                    }
                    Label(newProgressWhileReading ? "有新进展 · 继续跟随"
                          : streaming ? "回到生成中" : "回到最新",
                          systemImage: "arrow.down")
                }
                .dsFont(.captionSemibold)
                .foregroundStyle(DS.Color.accent)
                .padding(.horizontal, DS.Space.s12)
                .frame(minHeight: DS.Space.minTap)
                .background(DS.Color.accentSoft, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Color.accent.opacity(0.12), lineWidth: DS.Border.hairline))
                .contentShape(Capsule())
            }
            .buttonStyle(DSPressableButtonStyle())
            .accessibilityHint("跳到底部并继续跟随新回复")
            .padding(.vertical, DS.Space.xs)
            .frame(maxWidth: .infinity)
            .background(DS.Color.canvas)
            .transition(.opacity)
        }
    }

    func requestTailScroll(using proxy: ScrollViewProxy, streaming: Bool = false, userInitiated: Bool = false) {
        guard followsLiveOutput, pendingSearchMessageID == nil, pendingReaderMessageID == nil else { return }
        if streaming, let distance = bottomDistance, distance <= 4 { return }
        // Coalesce messages, tool receipts, questions and streaming deltas within a frame.
        guard pendingTailScroll == nil else { return }
        let session = activeSessionId
        let elapsed = ProcessInfo.processInfo.systemUptime - lastTailScrollTime
        let delay = !streaming || elapsed >= 0.06 ? 0.016 : max(0.016, 0.06 - elapsed)
        pendingTailScroll = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            pendingTailScroll = nil
            guard activeSessionId == session, followsLiveOutput, !isLocked,
                  userInitiated || !scrollPosition.isUserInteracting,
                  pendingSearchMessageID == nil, pendingReaderMessageID == nil,
                  !restoringReaderPosition else { return }
            if streaming, let distance = bottomDistance, distance <= 4 { return }
            lastTailScrollTime = ProcessInfo.processInfo.systemUptime
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                proxy.scrollTo("chat_bottom", anchor: .bottom)
            }
        }
    }

    func updateChatViewport(_ size: CGSize, session: String) {
        guard session == activeSessionId else { return }
        if scrollViewportHeight != size.height { scrollViewportHeight = size.height }
        #if DEBUG
        if !liveBot.isPrivate { viewportDiagnostics.sample(size, session: session) }
        #endif
    }

    func scrollToBottomIfFollowing(proxy: ScrollViewProxy) {
        guard host.isSessionStreaming(activeSessionId),
              host.liveStream(for: activeSessionId).phase != .cancelling else { return }
        if followsLiveOutput { requestTailScroll(using: proxy, streaming: true) }
        else if !newProgressWhileReading { newProgressWhileReading = true }
    }

    func fallBackToLatest(using proxy: ScrollViewProxy) {
        pendingReaderMessageID = nil
        followsLiveOutput = true
        requestTailScroll(using: proxy)
    }

    func hasReaderAnchor(_ anchor: String) -> Bool {
        if anchor.hasPrefix("tool-") {
            return host.dshToolActivities.contains { $0.sessionId == activeSessionId && "tool-\($0.id)" == anchor }
        }
        let entry = readerParentMessage(for: anchor) ?? anchor
        return sessionMessages.contains { $0.id == entry }
    }

    func readerParentMessage(for anchor: String) -> String? {
        ChatParagraphReader.parentMessage(of: anchor) ?? sessionMessages.first {
            anchor == $0.id + ":thinking" || anchor.hasPrefix($0.id + ":part:")
        }?.id
    }

    @discardableResult
    func restoreReader(using proxy: ScrollViewProxy) -> Bool {
        guard pendingSearchMessageID == nil, let anchor = pendingReaderMessageID,
              hasReaderAnchor(anchor) else { return false }
        let session = activeSessionId
        pendingReaderMessageID = nil
        followsLiveOutput = false
        restoringReaderPosition = true
        Task { @MainActor in
            await Task.yield()
            guard activeSessionId == session, !isLocked else { return }
            defer { restoringReaderPosition = false }
            guard !followsLiveOutput else { return }
            await placeReaderAnchor(anchor, in: session, using: proxy)
        }
        return true
    }

    @MainActor
    func placeReaderAnchor(_ anchor: String, in session: String, using proxy: ScrollViewProxy) async {
        if let parent = readerParentMessage(for: anchor) {
            proxy.scrollTo(parent, anchor: .top)
            // Materialize the lazy parent before requesting a nested paragraph.
            try? await Task.sleep(nanoseconds: 45_000_000)
        }
        guard !Task.isCancelled, activeSessionId == session, !followsLiveOutput, !isLocked else { return }
        if !liveBot.isPrivate, let top = ChatPublicReadingPositions.shared.top(for: session, anchor: anchor) {
            offsetRestoration = (session, anchor, top)
        }
        proxy.scrollTo(anchor, anchor: .top)
    }

    @ViewBuilder

    func conversationReadingPill(proxy: ScrollViewProxy) -> some View {
        if let reply = latestOutlineReply {
            let headings = outlineItems(reply)
            if headings.count >= 2 {
                LongReplyReadingPill(
                    currentSection: activeSectionTitle.isEmpty ? "长回复目录" : activeSectionTitle,
                    headings: headings,
                    onJumpTop: {
                        cancelHeadingScroll()
                        followsLiveOutput = false
                        activeSectionTitle = ""
                        withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                            proxy.scrollTo(reply.id, anchor: .top)
                        }
                    },
                    onJumpHeading: { heading in jumpToHeading(heading, replyID: reply.id, using: proxy) }
                )
                .padding(.top, 8)
            }
        }
    }

    func outlineItems(_ reply: ChatMessageItem) -> [MarkdownHeading] {
        sessionReadModel.memoizedOutline(sessionId: activeSessionId, message: reply) {
            let slices = reply.assistantSlices()?.filter { $0.kind == .text }
                ?? [.init(id: reply.id, kind: .text, value: reply.content)]
            return Array(slices.flatMap { part in
                DSMarkdownText.outline(in: DSChatControlText.assistantDisplay(part.value), useSharedCache: !liveBot.isPrivate)
                    .map { heading in MarkdownHeading(segmentID: heading.segmentID, level: heading.level,
                                                       title: heading.title, namespace: part.id) }
            }.prefix(64))
        }
    }

    func cancelHeadingScroll() {
        guard pendingHeadingTarget != nil else { return }
        pendingHeadingScroll?.cancel()
        pendingHeadingScroll = nil
        pendingHeadingTarget = nil
        restoringReaderPosition = false
    }

    func jumpToHeading(_ heading: MarkdownHeading, replyID: String, using proxy: ScrollViewProxy) {
        cancelHeadingScroll()
        pendingTailScroll?.cancel()
        pendingTailScroll = nil
        pendingReaderMessageID = nil
        followsLiveOutput = false
        restoringReaderPosition = true
        activeSectionTitle = heading.title
        let target = DSMarkdownHeadingAnchor(messageID: heading.namespace ?? replyID, segmentID: heading.segmentID)
        pendingHeadingTarget = target
        let session = activeSessionId
        // Materialize the reply if necessary, then navigate only when SwiftUI
        // reports that its actual nested heading view has been rendered.
        if visibleReaderMessageID != replyID { proxy.scrollTo(replyID, anchor: .top) }
        pendingHeadingScroll = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, activeSessionId == session, pendingHeadingTarget == target else { return }
            // A replaced reply or inaccessible anchor leaves us safely at the
            // reply top rather than falsely highlighting an unvisited section.
            cancelHeadingScroll()
            activeSectionTitle = ""
        }
    }

    func finishHeadingJump(_ target: DSMarkdownHeadingAnchor, session: String, using proxy: ScrollViewProxy) {
        pendingHeadingScroll?.cancel()
        pendingHeadingScroll = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, activeSessionId == session, pendingHeadingTarget == target else { return }
            defer {
                pendingHeadingScroll = nil
                pendingHeadingTarget = nil
                restoringReaderPosition = false
            }
            guard !isLocked, !followsLiveOutput, latestOutlineReply.map({ target.messageID == $0.id || target.messageID.hasPrefix($0.id + ":part:") }) == true else {
                activeSectionTitle = ""
                return
            }
            withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    @discardableResult
    func scrollToSearchResult(using proxy: ScrollViewProxy) -> Bool {
        guard let messageID = pendingSearchMessageID,
              sessionMessages.contains(where: { $0.id == messageID }) else { return false }
        let session = activeSessionId
        pendingSearchMessageID = nil
        followsLiveOutput = false
        restoringReaderPosition = true
        Task { @MainActor in
            await Task.yield()
            guard activeSessionId == session, !isLocked else { return }
            defer { restoringReaderPosition = false }
            guard !followsLiveOutput else { return }
            withAnimation(reduceScrollMotion ? nil : DS.Motion.expand) {
                proxy.scrollTo(messageID, anchor: .center)
            }
        }
        return true
    }

}
