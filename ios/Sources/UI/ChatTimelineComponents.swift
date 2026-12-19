import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum ChatSurface {
    static func adaptive(_ light: Color, _ dark: Color) -> Color {
        #if canImport(UIKit)
        let daylight = UIColor(light)
        let night = UIColor(dark)
        return Color(uiColor: UIColor { traits in
            let useNight = traits.userInterfaceStyle == .dark && traits.accessibilityContrast != .high
            return (useNight ? night : daylight).resolvedColor(with: traits)
        })
        #else
        return light
        #endif
    }
    static let canvas = adaptive(DS.Color.canvas, .black)
    static let thought = adaptive(DS.Color.accent.opacity(0.14), Color(red: 0.105, green: 0.12, blue: 0.17))
    static let thoughtInk = adaptive(DS.Color.statusThinking, Color(red: 0.60, green: 0.71, blue: 0.94))
    static let tool = adaptive(DS.Color.surface, Color(white: 0.15))
    static let bubble = adaptive(DS.Color.accent.opacity(0.14), Color(white: 0.15))
    static let composer = adaptive(DS.Color.surfaceElevated, Color(red: 0.11, green: 0.114, blue: 0.13))
    static let inlineCodeBg = adaptive(DS.Color.surface, Color(white: 0.16))
    static let inlineCodeInk = adaptive(Color(red: 0.14, green: 0.25, blue: 0.45), Color(red: 0.72, green: 0.84, blue: 0.99))
}


/// DesignSystem 4.0: Zero left gutter in the main chat stream.
/// Preserves the signature and passes step number via environment for expanded detail badges
/// and trajectory inspection without stealing horizontal reading width.
private struct ChatStepNumberEnvironmentKey: EnvironmentKey {
    static let defaultValue: Int? = nil
}

extension EnvironmentValues {
    var chatStepNumber: Int? {
        get { self[ChatStepNumberEnvironmentKey.self] }
        set { self[ChatStepNumberEnvironmentKey.self] = newValue }
    }
}

struct ChatTimelineRail<Content: View>: View {
    let number: Int?
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.chatStepNumber, number)
    }
}

/// Thinking is a disclosure inside the transcript, with a bounded preview even
/// for a single 50–60k-character segment. Full text opens outside the reading flow.
struct ChatThinkingDisclosure: View, Equatable {
    @Environment(\.pauseChatFollow) private var pauseFollow
    static func == (lhs: Self, rhs: Self) -> Bool {
        let sameContent: Bool
        if lhs.contentRevision != nil || rhs.contentRevision != nil {
            sameContent = lhs.contentRevision == rhs.contentRevision
        } else {
            sameContent = lhs.content == rhs.content
        }
        return sameContent
            && lhs.contentCharacterCount == rhs.contentCharacterCount
            && lhs.isHistoryExcerpt == rhs.isHistoryExcerpt
            && lhs.possibleRepetition == rhs.possibleRepetition
            && lhs.presentationID == rhs.presentationID
            && lhs.isComplete == rhs.isComplete
            && lhs.durationSeconds == rhs.durationSeconds
            && lhs.startedAt == rhs.startedAt
            && lhs.isCurrentTurn == rhs.isCurrentTurn
    }

    let content: String
    var presentationID: String = ""
    var isComplete: Bool = true
    var durationSeconds: Int? = nil
    var startedAt: Date? = nil
    var isCurrentTurn: Bool = false
    var contentRevision: Int? = nil
    var contentByteCount: Int? = nil
    var contentCharacterCount: Int? = nil
    var possibleRepetition = false
    var isHistoryExcerpt = false
    var onOpenHistory: (() -> Void)? = nil
    var onOpenReader: ((ChatThinkingReaderSnapshot) -> Void)? = nil

    @Environment(\.chatPresentationSession) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicType
    @ObservedObject private var typography = DSTypographySettings.shared
    private var presentation: ChatPresentationState { ChatPresentationState.shared }
    @State private var localExpanded: Bool?
    @AppStorage("dsbot.timeline.readingMode") private var readingMode = "standard"
    @State private var reader: ChatThinkingReaderSnapshot?

    private var expanded: Bool {
        if let localExpanded { return localExpanded }
        if let explicit = presentation.expanded(session: session, item: presentationID) { return explicit }
        return readingMode == "detailed"
    }

    private var resolvedByteCount: Int { contentByteCount ?? content.utf8.count }
    private var resolvedCharacterCount: Int { contentCharacterCount ?? content.count }
    private var effectiveDuration: Int? {
        durationSeconds ?? presentation.duration(session: session, item: presentationID)
    }

    private func toggleExpanded() {
        pauseFollow()
        let next = !expanded
        localExpanded = next
        presentation.setExpanded(next, session: session, item: presentationID)
        DSHaptics.impact(.soft)
    }

    private func openReader() {
        if isHistoryExcerpt, let onOpenHistory {
            onOpenHistory()
            return
        }
        // Freeze the full text once on request; new deltas must not move a selection.
        let snapshot = ChatThinkingReaderSnapshot(content: content, isComplete: isComplete,
                                                   characterCount: content.count)
        if let onOpenReader { onOpenReader(snapshot) }
        else { reader = snapshot }
        DSHaptics.impact(.soft)
    }

    private var disclosureTitle: some View {
        Text(isComplete ? "深度思考" : "正在思考")
            .conversationFont(.reasoningTitle)
            .foregroundStyle(ChatSurface.thoughtInk)
    }

    private var disclosureChevron: some View {
        Image(systemName: expanded ? "chevron.up" : "chevron.down")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(DS.Color.inkTertiary)
            .accessibilityHidden(true)
    }

    private var thinkingMetadata: some View {
        HStack(spacing: 6) {
            if let sec = effectiveDuration, sec > 0, !isComplete || expanded {
                Text(ToolIntentPresenter.formatCompactDuration(ms: sec * 1_000))
            } else if !isComplete, let startedAt {
                ToolElapsedLabel(startedAt: startedAt)
            }
            if isHistoryExcerpt && contentCharacterCount == nil {
                Text("预览")
            } else if resolvedCharacterCount > 0 {
                Text((isComplete ? "" : "约 ") + ChatThinkingPresentation.inlineCount(resolvedCharacterCount))
            }
        }
        .conversationFont(.timing)
        .foregroundStyle(DS.Color.inkSecondary)
    }

    var body: some View {
        let cardHeight = CGFloat(typography.processCardHeight)
        let cardRadius = CGFloat(typography.processCardCornerRadius)
        let cardVPad = typography.processCardVerticalPadding
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Button(action: toggleExpanded) {
                HStack(spacing: 6) {
                    if !isComplete && !reduceMotion {
                        ProgressView().controlSize(.mini).tint(ChatSurface.thoughtInk)
                            .frame(width: 15, height: 15).accessibilityHidden(true)
                    } else {
                        Image(systemName: "lightbulb")
                            .conversationFont(.reasoningTitle)
                            .foregroundStyle(ChatSurface.thoughtInk)
                            .frame(width: 15, height: 15)
                            .accessibilityHidden(true)
                    }
                    if dynamicType >= .xxLarge {
                        VStack(alignment: .leading, spacing: 4) {
                            disclosureTitle
                            thinkingMetadata
                        }
                        if expanded {
                            Spacer(minLength: 4)
                        }
                    } else {
                        disclosureTitle
                            .lineLimit(1)
                            .layoutPriority(1)
                        if expanded {
                            Spacer(minLength: 4)
                        }
                        thinkingMetadata
                            .lineLimit(1)
                    }
                    disclosureChevron
                }
                .padding(.horizontal, 10)
                .padding(.vertical, expanded ? max(4, cardVPad) : cardVPad)
                .frame(minHeight: expanded ? max(32, cardHeight + 4) : cardHeight)
                .background(expanded ? Color.clear : ChatSurface.thought,
                            in: RoundedRectangle(cornerRadius: expanded ? DS.Radius.sm : cardRadius, style: .continuous))
                .overlay {
                    if !expanded && typography.processCardShowsBorder {
                        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                            .strokeBorder(ChatSurface.thoughtInk.opacity(0.22), lineWidth: DS.Border.hairline)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isComplete ? "思考已结束" : "正在思考")
            .accessibilityValue([expanded ? "已展开" : "已折叠",
                                 isHistoryExcerpt && contentCharacterCount == nil ? "预览" :
                                    (isComplete ? "" : "约 ") + ChatThinkingPresentation.exactCount(resolvedCharacterCount)]
                .joined(separator: "，"))
            .accessibilityHint(expanded ? "双击收起思考预览" : "双击展开思考预览，可查看完整内容")

            if possibleRepetition && !isComplete {
                Label("检测到多次重复的思考片段，可暂停跟随查看或停止生成。", systemImage: "exclamationmark.triangle")
                    .conversationFont(.diagnostic).foregroundStyle(DS.Color.statusWarning)
            }
            if expanded {
                let preview = ChatThinkingPresentation.preview(content, knownByteCount: resolvedByteCount)
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    if preview.isTail || !isComplete {
                        Text(isComplete ? "最近片段" : "最新思考")
                            .dsFont(.navMeta)
                            .foregroundStyle(DS.Color.inkTertiary)
                    }
                    Group {
                        if isComplete {
                            Text(preview.text)
                                .textSelection(.enabled)
                        } else {
                            Text(preview.text)
                        }
                    }
                    .conversationFont(.reasoningBody)
                    .lineSpacing(3)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineLimit(6)
                    .truncationMode(isHistoryExcerpt ? .tail : .head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(preview.isTail ? "最近思考片段：\(preview.text)" : preview.text)

                    Button(action: openReader) {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text.magnifyingglass")
                            Text("查看完整思考")
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .dsFont(.captionSemibold)
                        .foregroundStyle(DS.Color.accent)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(isComplete ? "打开可选字与复制的完整思考" : "打开当前思考的完整快照，生成会继续")
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 2)
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .frame(maxWidth: expanded ? .infinity : nil, alignment: .leading)
        .background(expanded ? ChatSurface.thought : Color.clear,
                    in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
        .onReceive(ChatPresentationState.shared.programmaticExpansion) { key, value in
            if key.session == session && key.item == presentationID { localExpanded = value }
        }
        .onChange(of: session) { _ in reader = nil }
        .onChange(of: presentationID) { _ in reader = nil }
        .sheet(item: $reader) { snapshot in
            ChatThinkingReaderSheet(snapshot: snapshot)
        }
        .contextMenu {
            Button(action: toggleExpanded) {
                Label(expanded ? "收起思考" : "展开思考", systemImage: expanded ? "chevron.up" : "chevron.down")
            }
            if !content.isEmpty {
                Button(action: openReader) {
                    Label("查看完整思考", systemImage: "doc.text.magnifyingglass")
                }
                #if canImport(UIKit)
                Button {
                    UIPasteboard.general.string = content
                    DSHaptics.notify(.success)
                } label: {
                    Label(isHistoryExcerpt ? "复制思考预览" : "复制思考全文", systemImage: "doc.on.doc")
                }
                #endif
            }
        }
    }
}

public struct ChatThinkingReaderSnapshot: Identifiable {
    public let id = UUID()
    let content: String
    let isComplete: Bool
    let characterCount: Int
}

struct ChatThinkingReaderSheet: View {
    let snapshot: ChatThinkingReaderSnapshot
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ChatThinkingPresentation.exactCount(snapshot.characterCount))
                    if !snapshot.isComplete {
                        Text("思考仍在继续，这里保留打开时的内容。")
                    }
                }
                .font(.caption)
                .foregroundStyle(DS.Color.inkSecondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                Divider()
                #if canImport(UIKit)
                ChatThinkingSelectableText(content: snapshot.content)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                #else
                ScrollView {
                    Text(snapshot.content)
                        .conversationFont(.reasoningBody)
                        .textSelection(.enabled)
                        .padding(16)
                }
                #endif
            }
            .background(DS.Color.canvas)
            .navigationTitle("完整思考")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        #if canImport(UIKit)
                        UIPasteboard.general.string = snapshot.content
                        #endif
                        copied = true
                        DSHaptics.notify(.success)
                    } label: {
                        Label(copied ? "已复制" : "复制全文", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            }
        }
    }
}

#if canImport(UIKit)
private struct ChatThinkingSelectableText: UIViewRepresentable {
    @ObservedObject private var typography = DSTypographySettings.shared
    let content: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.alwaysBounceVertical = true
        view.backgroundColor = .clear
        view.font = typography.reasoningReaderFont
        view.adjustsFontForContentSizeCategory = false
        view.textColor = .label
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 24, right: 12)
        view.text = content
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        let font = typography.reasoningReaderFont
        if uiView.font != font { uiView.font = font }
        if uiView.text != content { uiView.text = content }
    }
}
#endif

/// Shared compact receipt for both provisional and committed calls.
struct CompactToolReceiptLabel: View {
    let activities: [DSHToolActivity]
    var approval: String? = nil
    var running: DSHToolActivity? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @ObservedObject private var typography = DSTypographySettings.shared

    private var failedCount: Int {
        activities.filter { $0.phase == "failed" && !$0.wasBlockedByTextOnlyRetry }.count
    }

    private var notExecutedCount: Int {
        activities.filter(\.wasBlockedByTextOnlyRetry).count
    }

    private var statusTint: Color {
        if running != nil { return DS.Color.statusRunning }
        if failedCount > 0 { return DS.Color.statusDanger }
        if activities.contains(where: { $0.phase == "unknown" }) { return DS.Color.statusWarning }
        if notExecutedCount > 0 || activities.contains(where: { $0.phase == "cancelled" }) { return DS.Color.inkSecondary }
        return DS.Color.statusSuccess
    }

    var body: some View {
        let first = (running ?? activities.first).map { ToolIntentPresenter.present($0) }
        let title = running != nil || activities.count == 1 ? (first?.title ?? "工具") : ToolIntentPresenter.receiptTitle(activities)
        let duration = running == nil ? ToolIntentPresenter.receiptDuration(activities) : nil
        let hasFailure = running == nil && failedCount > 0
        let cardHeight = CGFloat(typography.processCardHeight)
        let cardRadius = CGFloat(typography.processCardCornerRadius)
        let cardVPad = typography.processCardVerticalPadding
        HStack(spacing: 6) {
            Group {
                if running != nil && !reduceMotion {
                    ProgressView().controlSize(.mini).tint(DS.Color.statusRunning)
                } else if hasFailure {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(DS.Color.statusDanger)
                } else {
                    Image(systemName: activities.count == 1 ? (first?.icon ?? "wrench") : "square.3.layers.3d")
                        .foregroundStyle(statusTint)
                }
            }
            .font(.system(size: 11.5, weight: .medium))
            .frame(width: 15, height: 15)
            .accessibilityHidden(true)
            Text(title)
                .conversationFont(.streamToolTitle)
                .foregroundStyle(DS.Color.inkPrimary)
                .lineLimit(type.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .truncationMode(.tail)
            if approval?.isEmpty == false {
                Image(systemName: "checkmark.shield").foregroundStyle(DS.Color.inkSecondary)
            }
            if running == nil, activities.contains(where: { $0.phase == "unknown" }) {
                Text("未确认").conversationFont(.timing).foregroundStyle(DS.Color.statusWarning).fixedSize()
            }
            if hasFailure, type < .xxLarge {
                Text(activities.count == 1 ? "失败" : "\(failedCount) 项失败")
                    .conversationFont(.timing)
                    .foregroundStyle(DS.Color.statusDanger)
                    .fixedSize()
            }
            if let running, type < .xxLarge {
                ToolElapsedLabel(startedAt: running.startedAt ?? running.timestamp)
                    .monospacedDigit().fixedSize()
            } else if let duration, type < .xxLarge {
                Text(duration).conversationFont(.timing).monospacedDigit()
                    .foregroundStyle(DS.Color.inkSecondary).fixedSize()
            }
            if hasFailure {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DS.Color.inkTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, cardVPad)
        .frame(minHeight: cardHeight)
        .background(ChatSurface.tool, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .overlay {
            if hasFailure || typography.processCardShowsBorder {
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .strokeBorder(
                        hasFailure ? DS.Color.statusDanger.opacity(0.28) : DS.Color.hairline.opacity(0.65),
                        lineWidth: DS.Border.hairline
                    )
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([running != nil ? "正在执行" : (hasFailure ? "执行失败" : "已完成"), duration, approval].compactMap { $0 }.joined(separator: "，"))
    }
}

/// DesignSystem 4.0 Intent-First Tool Card.
/// - Running: slim hairline-bordered live card with real-time timer & bounded output.
/// - Settled: quiet intent row with a 44 pt disclosure target; historical failures stay folded.
/// - Expanded: shows #step badge, inline bounded micro-diff for edits, bounded I/O preview, and compact actions.
struct ChatTimelineProcessTool: View {
    @Environment(\.pauseChatFollow) private var pauseFollow
    let activity: DSHToolActivity
    let approval: String?
    let sessionID: String
    let isCurrentTurn: Bool
    var autoExpandFailure: Bool = true
    let onOpen: () -> Void
    let onOpenFile: (() -> Void)?

    private var presentation: ChatPresentationState { ChatPresentationState.shared }
    @State private var localExpanded: Bool?
    @State private var showOutputTail = false
    @State private var showRawArguments = false
    @State private var showRawResult = false
    @State private var copiedPayloadSection: String?
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.chatStepNumber) private var stepNumber

    private var execState: ChatToolExecutionState {
        ChatToolExecutionState(phase: activity.phase)
    }

    private var isTextOnlyRetryRefusal: Bool { activity.wasBlockedByTextOnlyRetry }

    private var expanded: Bool {
        if let localExpanded {
            return localExpanded
        }
        if let explicit = presentation.expanded(session: sessionID, item: activity.id) {
            return explicit
        }
        return execState == .awaitingApproval || (isCurrentTurn && autoExpandFailure && execState == .failed)
    }

    private func toggleExpanded() {
        pauseFollow()
        let next = !expanded
        localExpanded = next
        presentation.setExpanded(next, session: sessionID, item: activity.id)
        DSHaptics.impact(.soft)
    }

    private var tint: Color {
        if isTextOnlyRetryRefusal { return DS.Color.statusWarning }
        switch execState {
        case .preparing: return DS.Color.inkSecondary
        case .awaitingApproval: return DS.Color.statusWarning
        case .running: return DS.Color.statusRunning
        case .succeeded: return DS.Color.statusSuccess
        case .failed: return DS.Color.statusDanger
        case .cancelled: return DS.Color.statusWarning
        case .unknown: return DS.Color.inkSecondary
        }
    }

    private var isCompactReceipt: Bool {
        !expanded && execState != .running && execState != .preparing && execState != .awaitingApproval
    }

    private var showsCardSurface: Bool {
        expanded || execState == .running || execState == .awaitingApproval || isCompactReceipt
    }

    var body: some View {
        let intent = ToolIntentPresenter.present(activity)
        Group {
            if !expanded && (execState == .succeeded || execState == .running || (execState == .failed && !isTextOnlyRetryRefusal)) {
                Button(action: toggleExpanded) {
                    CompactToolReceiptLabel(activities: [activity], approval: approval, running: execState == .running ? activity : nil)
                }.buttonStyle(.plain).accessibilityHint("展开工具详情")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    headerRow(intent: intent)

                    if let approval, !approval.isEmpty {
                        Label("审批：\(approval)", systemImage: "checkmark.shield")
                            .dsFont(.navMeta)
                            .foregroundStyle(DS.Color.inkTertiary)
                            .padding(.horizontal, showsCardSurface ? DS.Space.sm : 0)
                            .padding(.bottom, DS.Space.xs)
                    }

                    if expanded {
                        expandedBody(intent: intent)
                            .padding(.horizontal, DS.Space.sm)
                            .padding(.bottom, 6)
                            .transition(.opacity)
                    }
                }
                .background(
                    isCompactReceipt ? DS.Color.surface : (showsCardSurface ? DS.Color.surfaceElevated : Color.clear),
                    in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                )
                .overlay {
                    if showsCardSurface {
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .strokeBorder(
                                (execState == .running || (execState == .failed && !isTextOnlyRetryRefusal) || execState == .awaitingApproval)
                                    ? tint.opacity(0.45)
                                    : DS.Color.hairline,
                                lineWidth: DS.Border.hairline
                            )
                    }
                }
                .dsElevation(.flat)
            }
        }
        .onChange(of: showOutputTail) { _ in pauseFollow() }
        .onChange(of: showRawResult) { _ in pauseFollow() }
        .onReceive(ChatPresentationState.shared.programmaticExpansion) { key, value in
            if key.session == sessionID && key.item == activity.id {
                localExpanded = value
            }
        }
        .contextMenu {
            Button {
                toggleExpanded()
            } label: {
                Label(expanded ? "收起工具详情" : "展开工具详情", systemImage: expanded ? "chevron.up" : "chevron.down")
            }
            Button {
                DSHaptics.impact(.soft)
                onOpen()
            } label: {
                Label("查看完整记录", systemImage: "doc.text.magnifyingglass")
            }
            if let onOpenFile {
                Button {
                    DSHaptics.impact(.soft)
                    onOpenFile()
                } label: {
                    Label("打开相关文件", systemImage: "doc.text")
                }
            }
            #if canImport(UIKit)
            if !activity.result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    UIPasteboard.general.string = SecretRedactor.redactCommonTokens(activity.result)
                    DSHaptics.notify(.success)
                } label: {
                    Label("复制输出摘要", systemImage: "doc.on.doc")
                }
            }
            if !activity.arguments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    UIPasteboard.general.string = SecretRedactor.redactCommonTokens(activity.arguments)
                    DSHaptics.notify(.success)
                } label: {
                    Label("复制调用参数", systemImage: "curlybraces")
                }
            }
            #endif
        }
    }

    private func headerRow(intent: ToolIntentPresenter.IntentPresentation) -> some View {
        HStack(spacing: DS.Space.xs) {
            statusLeadingIcon(intent: intent)

            Button {
                toggleExpanded()
            } label: {
                Group {
                    if horizontalSizeClass == .compact && !dynamicType.isAccessibilitySize, execState != .succeeded {
                        VStack(alignment: .leading, spacing: 2) {
                            intentTextAndPill(intent: intent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            HStack(spacing: 4) {
                                trailingStatus(intent: intent)
                                Spacer(minLength: 0)
                            }
                        }
                    } else if !dynamicType.isAccessibilitySize {
                        HStack(alignment: .center, spacing: DS.Space.xs) {
                            intentTextAndPill(intent: intent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            trailingStatus(intent: intent)
                                .fixedSize(horizontal: true, vertical: false)
                                .layoutPriority(1)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            intentTextAndPill(intent: intent)
                            trailingStatus(intent: intent)
                        }
                    }
                }
                .frame(maxWidth: .infinity,
                       minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minHeight: 34)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(intent.title)
            .accessibilityValue([intent.outcomeSummary, approval, expanded ? "已展开" : "已收起"].compactMap { $0 }.joined(separator: "，"))
            .accessibilityHint(expanded ? "双击收起详情" : "双击展开详情")
            .accessibilityAction(named: "打开文件") {
                onOpenFile?()
            }
        }
        .padding(.horizontal, showsCardSurface ? DS.Space.sm : 0)
        .padding(.vertical, showsCardSurface ? 4 : 0)
    }

    @ViewBuilder
    private func statusLeadingIcon(intent: ToolIntentPresenter.IntentPresentation) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(execState == .succeeded ? DS.Color.surface : tint.opacity(0.12))
            if execState == .running && !reduceMotion {
                ProgressView()
                    .controlSize(.mini)
                    .tint(DS.Color.statusRunning)
            } else {
                Image(systemName: execState == .succeeded ? intent.icon : (isTextOnlyRetryRefusal ? "minus.circle" : execState.icon))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(execState == .succeeded ? DS.Color.statusSuccess : tint)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func intentTextAndPill(intent: ToolIntentPresenter.IntentPresentation) -> some View {
        Text(intent.title)
            .conversationFont(.streamToolTitle)
            .foregroundStyle(DS.Color.inkPrimary)
            .lineLimit(dynamicType.isAccessibilitySize || expanded ? nil : 2)
            .lineSpacing(1.5)
    }

    private func trailingStatus(intent: ToolIntentPresenter.IntentPresentation) -> some View {
        HStack(spacing: 4) {
            if expanded, execState == .succeeded,
               !dynamicType.isAccessibilitySize,
               intent.addedLines > 0 || intent.removedLines > 0 {
                HStack(spacing: 3) {
                    if intent.addedLines > 0 {
                        Text("+\(intent.addedLines)")
                            .conversationFont(.timing)
                            .foregroundStyle(DS.Color.statusSuccess)
                    }
                    if intent.removedLines > 0 {
                        Text("-\(intent.removedLines)")
                            .conversationFont(.timing)
                            .foregroundStyle(DS.Color.statusDanger)
                    }
                }
            }

            if execState == .running {
                ToolElapsedLabel(startedAt: activity.startedAt ?? activity.timestamp)
                    .conversationFont(.timing)
                    .foregroundStyle(DS.Color.statusRunning)
            } else if let outcome = settledOutcome(intent: intent) {
                Text(outcome)
                    .conversationFont(.timing).monospacedDigit()
                    .foregroundStyle(execState == .failed && !isTextOnlyRetryRefusal ? DS.Color.statusDanger : (isTextOnlyRetryRefusal ? DS.Color.statusWarning : DS.Color.inkTertiary))
                    .lineLimit(1)
            }

            if execState == .succeeded {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DS.Color.statusSuccess)
                    .accessibilityHidden(true)
            }

            if expanded, let stepNumber {
                Text("#\(stepNumber)")
                    .font(DS.Font.microBadge)
                    .foregroundStyle(DS.Color.inkTertiary)
            }

            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(DS.Color.inkTertiary)
                .accessibilityHidden(true)
        }
    }

    private func settledOutcome(intent: ToolIntentPresenter.IntentPresentation) -> String? {
        guard let outcome = intent.outcomeSummary else { return nil }
        guard !expanded else { return outcome }
        if isTextOnlyRetryRefusal { return "未执行" }
        if execState == .failed { return "失败" }
        if execState == .succeeded, (activity.durationMs ?? 0) >= 1_000 {
            return activity.formattedDuration
        }
        guard let duration = activity.formattedDuration else { return outcome }
        if outcome == duration { return nil }
        let suffix = " · " + duration
        return outcome.hasSuffix(suffix) ? String(outcome.dropLast(suffix.count)) : outcome
    }

    @ViewBuilder
    private func expandedBody(intent: ToolIntentPresenter.IntentPresentation) -> some View {
        let resultHead = Self.utf8Prefix(activity.result, maxBytes: 1_280)
        let trimmedResult = resultHead.trimmingCharacters(in: .whitespacesAndNewlines)
        let isInlineShortFailure = execState == .failed
            && !trimmedResult.contains("[exit ")
            && !trimmedResult.hasPrefix("Tool failed: IPC error")
            && !trimmedResult.contains("[Python Error (exit ")
            && !trimmedResult.isEmpty
            && activity.result.utf8.prefix(1_281).count <= 1_280
            && trimmedResult.count <= 320
            && trimmedResult.components(separatedBy: .newlines).count <= 4
        let isLongPayload = activity.result.utf8.count > 1_200 || activity.arguments.utf8.count > 1_200

        VStack(alignment: .leading, spacing: 6) {
            ToolIntentExplanation(activity: activity, precomputedIntent: intent)
            if isTextOnlyRetryRefusal {
                Label("安全文字重试不会调用工具，本次操作未执行。需要执行时，请发送新消息并明确确认。",
                      systemImage: "info.circle")
                    .conversationFont(.diagnostic)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DS.Space.xs)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Color.statusWarning.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
            } else if execState == .failed {
                let bannerText = SecretRedactor.redactCommonTokens(isInlineShortFailure ? trimmedResult : (intent.errorSnippet ?? intent.outcomeSummary ?? ""))
                if !bannerText.isEmpty {
                    let isCopied = copiedPayloadSection == "errorBanner"
                    HStack(alignment: .center, spacing: DS.Space.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.Color.statusDanger)
                        Text(bannerText)
                            .conversationFont(.diagnostic)
                            .foregroundStyle(DS.Color.inkPrimary)
                            .lineLimit(dynamicType.isAccessibilitySize ? nil : 4)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        if isInlineShortFailure {
                            Button {
                                #if canImport(UIKit)
                                UIPasteboard.general.string = SecretRedactor.redactCommonTokens(trimmedResult)
                                #endif
                                DSHaptics.impact(.light)
                                copiedPayloadSection = "errorBanner"
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                                    if copiedPayloadSection == "errorBanner" { copiedPayloadSection = nil }
                                }
                            } label: {
                                Label(isCopied ? "已复制" : "复制", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(isCopied ? DS.Color.statusSuccess : DS.Color.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, DS.Space.xs)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                            .strokeBorder(DS.Color.statusDanger.opacity(0.12), lineWidth: DS.Border.hairline)
                    )
                }
            }
            if let diff = ToolIntentPresenter.microDiff(for: activity) {
                microDiffView(diff)
            }
            if !activity.result.isEmpty && ChatOutputPreview.supports(activity.toolName) && !isInlineShortFailure {
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        showOutputTail.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Label("终端预览 · 最近输出", systemImage: "terminal")
                                .conversationFont(.metadata)
                                .foregroundStyle(DS.Color.accent)
                            Spacer(minLength: 0)
                            Image(systemName: showOutputTail ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(DS.Color.inkTertiary)
                        }
                        .frame(minHeight: 26)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if showOutputTail {
                        let tail = ChatOutputPreview.render(activity.result, complete: execState != .running, lineLimit: 6)
                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = tail
                            #endif
                            DSHaptics.impact(.light)
                        } label: {
                            Label("复制预览", systemImage: "doc.on.doc")
                                .conversationFont(.metadata)
                                .frame(minHeight: 32)
                        }.buttonStyle(.plain).foregroundStyle(DS.Color.accent)
                        ScrollView(.horizontal, showsIndicators: true) {
                            Text(verbatim: tail)
                                .conversationFont(.diagnostic)
                                .monospaced()
                                .foregroundStyle(Color.white)
                                .fixedSize(horizontal: true, vertical: true)
                                .textSelection(.enabled)
                                .padding(8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(red: 0.08, green: 0.10, blue: 0.14), in: RoundedRectangle(cornerRadius: DS.Radius.sm))
                    }
                }
            }
            if !activity.result.isEmpty && !isInlineShortFailure {
                if execState == .failed {
                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            showRawResult.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Label("错误详情", systemImage: "doc.text.magnifyingglass")
                                    .conversationFont(.metadata)
                                    .foregroundStyle(DS.Color.inkSecondary)
                                Spacer(minLength: 0)
                                Image(systemName: showRawResult ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(DS.Color.inkTertiary)
                            }
                            .frame(minHeight: 26)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if showRawResult {
                            payloadSection("原始结果", value: activity.result, limit: 1_200)
                        }
                    }
                } else if !ChatOutputPreview.supports(activity.toolName) {
                    payloadSection(execState == .running ? "已收到的输出" : "结果", value: activity.result, limit: 1_200)
                }
            } else if execState == .running {
                Label("等待工具结果…", systemImage: "ellipsis")
                    .conversationFont(.timing)
                    .foregroundStyle(DS.Color.inkTertiary)
            } else if execState == .unknown {
                Label("结果回执未知", systemImage: "questionmark.circle")
                    .conversationFont(.timing)
                    .foregroundStyle(DS.Color.inkTertiary)
            }
            if !activity.arguments.isEmpty && showRawArguments {
                payloadSection("原始参数", value: activity.arguments, limit: 1_200)
            }

            if !dynamicType.isAccessibilitySize {
                HStack(spacing: DS.Space.xs) {
                    expandedActionButtons(isLongPayload: isLongPayload)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 26)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    expandedActionButtons(isLongPayload: isLongPayload)
                }
            }
        }
    }

    @ViewBuilder
    private func expandedActionButtons(isLongPayload: Bool) -> some View {
        if !activity.arguments.isEmpty {
            Button {
                showRawArguments.toggle()
            } label: {
                HStack(spacing: DS.Space.xxs) {
                    Image(systemName: showRawArguments ? "chevron.up" : "curlybraces")
                        .font(.system(size: 10, weight: .semibold))
                    Text(showRawArguments ? "收起参数" : "参数 (\(activity.arguments.utf8.count) B)")
                        .dsFont(.metaMono)
                }
                .foregroundStyle(DS.Color.inkSecondary)
                .padding(.horizontal, DS.Space.xs)
                .padding(.vertical, 3.5)
                .background(DS.Color.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                .frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        if let onOpenFile {
            Button(action: onOpenFile) {
                HStack(spacing: DS.Space.xxs) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10, weight: .semibold))
                    Text("打开文件")
                        .conversationFont(.diagnostic)
                }
                .foregroundStyle(DS.Color.accent)
                .padding(.horizontal, DS.Space.xs)
                .padding(.vertical, 3.5)
                .background(DS.Color.accentSoft, in: Capsule())
                .frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        Button(action: onOpen) {
            HStack(spacing: DS.Space.xxs) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                Text(isLongPayload ? "分页记录" : "记录详情")
                    .conversationFont(.diagnostic)
            }
            .foregroundStyle(DS.Color.accent)
            .padding(.horizontal, DS.Space.xs)
            .padding(.vertical, 3.5)
            .background(DS.Color.accentSoft, in: Capsule())
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func microDiffView(_ diff: ToolIntentPresenter.MicroDiffPreview) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("变更预览")
                    .dsFont(.navMeta)
                    .foregroundStyle(DS.Color.inkSecondary)
                if diff.addedCount > 0 {
                    Text("+\(diff.addedCount)")
                        .font(DS.Font.microBadge)
                        .foregroundStyle(DS.Color.statusSuccess)
                }
                if diff.removedCount > 0 {
                    Text("-\(diff.removedCount)")
                        .font(DS.Font.microBadge)
                        .foregroundStyle(DS.Color.statusDanger)
                }
                Spacer()
            }
            VStack(alignment: .leading, spacing: 1) {
                ForEach(diff.lines) { line in
                    let prefix = line.kind == .added ? "+" : (line.kind == .removed ? "-" : " ")
                    let bg: Color = line.kind == .added
                        ? DS.Color.statusSuccess.opacity(0.11)
                        : (line.kind == .removed ? DS.Color.statusDanger.opacity(0.11) : .clear)
                    let fg: Color = line.kind == .added
                        ? DS.Color.statusSuccess
                        : (line.kind == .removed ? DS.Color.statusDanger : DS.Color.inkSecondary)
                    Text("\(prefix) \(line.text)")
                        .dsFont(.codeBlock)
                        .foregroundStyle(fg)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(bg)
                }
            }
            .padding(.vertical, 4)
            .background(DS.Color.codeSurface, in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                    .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
            )
        }
    }

    private static func utf8Prefix(_ text: String, maxBytes: Int) -> String {
        let utf8 = text.utf8
        guard utf8.count > maxBytes else { return text }
        var index = utf8.index(utf8.startIndex, offsetBy: maxBytes, limitedBy: utf8.endIndex) ?? utf8.endIndex
        while index > utf8.startIndex && (utf8[index] & 0b1100_0000) == 0b1000_0000 {
            index = utf8.index(before: index)
        }
        return String(decoding: utf8[..<index], as: UTF8.self)
    }

    private func payloadSection(_ title: String, value: String, limit: Int) -> some View {
        let rawHead = Self.utf8Prefix(value, maxBytes: limit * 4)
        let bounded = String(rawHead.prefix(limit + 1))
        let truncated = bounded.count > limit || rawHead.utf8.count < value.utf8.count
        let preview = SecretRedactor.redactCommonTokens(String(bounded.prefix(limit)))
        let isCopied = copiedPayloadSection == title
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: DS.Space.xs) {
                Text(title)
                    .dsFont(.navMeta)
                    .foregroundStyle(DS.Color.inkSecondary)
                Spacer(minLength: 0)
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = SecretRedactor.redactCommonTokens(value)
                    #endif
                    DSHaptics.impact(.light)
                    copiedPayloadSection = title
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        if copiedPayloadSection == title { copiedPayloadSection = nil }
                    }
                } label: {
                    Label(isCopied ? "已复制" : "复制", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(isCopied ? DS.Color.statusSuccess : DS.Color.accent)
                        .frame(minHeight: DS.Space.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(preview + (truncated ? "\n…预览已截断，完整内容见分页记录" : ""))
                .font(DS.Font.codeBlock)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(DS.Color.codeSurface, in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                )
        }
    }
}

extension ChatTimelineProcessTool: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.activity == rhs.activity
            && lhs.approval == rhs.approval
            && lhs.sessionID == rhs.sessionID
            && lhs.isCurrentTurn == rhs.isCurrentTurn
            && lhs.autoExpandFailure == rhs.autoExpandFailure
            && (lhs.onOpenFile == nil) == (rhs.onOpenFile == nil)
    }
}

/// Compact settled tool row for historical turns (zero heavy gray box, intent-first).
struct ChatTimelineCompactTool: View {
    let activity: DSHToolActivity
    let approval: String?
    let onOpen: () -> Void
    let onOpenFile: (() -> Void)?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicType

    private var execState: ChatToolExecutionState {
        ChatToolExecutionState(phase: activity.phase)
    }

    private var intent: ToolIntentPresenter.IntentPresentation {
        ToolIntentPresenter.present(activity)
    }

    private var tint: Color {
        if activity.wasBlockedByTextOnlyRetry { return DS.Color.statusWarning }
        switch execState {
        case .running, .preparing: return DS.Color.statusRunning
        case .succeeded: return DS.Color.statusSuccess
        case .failed: return DS.Color.statusDanger
        case .cancelled, .awaitingApproval: return DS.Color.statusWarning
        case .unknown: return DS.Color.inkSecondary
        }
    }

    var body: some View {
        Button(action: onOpen) {
            if execState == .succeeded {
                CompactToolReceiptLabel(activities: [activity], approval: approval)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    if horizontalSizeClass == .compact && !dynamicType.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 3) {
                            leadingContent.frame(maxWidth: .infinity, alignment: .leading)
                            HStack {
                                Spacer(minLength: 0)
                                trailingStatus
                            }
                        }
                    } else if !dynamicType.isAccessibilitySize {
                        HStack(alignment: .center, spacing: DS.Space.xs) {
                            leadingContent.frame(maxWidth: .infinity, alignment: .leading)
                            trailingStatus
                                .fixedSize(horizontal: true, vertical: false)
                                .layoutPriority(1)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            leadingContent
                            trailingStatus
                        }
                        .padding(.vertical, 4)
                    }
                    if execState == .failed, let reason = intent.errorSnippet {
                        Text(reason).conversationFont(.diagnostic)
                            .foregroundStyle(DS.Color.inkSecondary)
                            .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DS.Space.sm)
                .padding(.vertical, 6)
                .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(execState == .failed && !activity.wasBlockedByTextOnlyRetry ? DS.Color.statusDanger.opacity(0.22) : DS.Color.hairline,
                                      lineWidth: DS.Border.hairline)
                }
                .contentShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .frame(minHeight: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(intent.title)
        .accessibilityValue([intent.outcomeSummary, intent.errorSnippet, approval].compactMap { $0 }.joined(separator: "，"))
        .accessibilityHint("查看工具详情")
        .accessibilityAction(named: "打开文件") {
            onOpenFile?()
        }
        .contextMenu {
            Button(action: onOpen) { Label("查看工具详情", systemImage: "info.circle") }
            if let onOpenFile {
                Button(action: onOpenFile) { Label("打开工作区文件", systemImage: "doc") }
            }
        }
    }

    private var leadingContent: some View {
        HStack(spacing: DS.Space.xs) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(tint.opacity(0.12))
                Image(systemName: activity.wasBlockedByTextOnlyRetry ? "minus.circle" : execState.icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)

            Text(intent.title)
                .conversationFont(.streamToolTitle)
                .foregroundStyle(DS.Color.inkPrimary)
                .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
                .lineSpacing(1.5)
        }
    }

    private var trailingStatus: some View {
        HStack(spacing: 6) {
            if let outcome = intent.outcomeSummary {
                // A historical receipt needs its state, not another elapsed-time column.
                Text(outcome.components(separatedBy: " · ").first ?? outcome)
                    .conversationFont(.metadata)
                    .foregroundStyle(execState == .failed && !activity.wasBlockedByTextOnlyRetry ? DS.Color.statusDanger : (activity.wasBlockedByTextOnlyRetry ? DS.Color.statusWarning : DS.Color.inkTertiary))
                    .lineLimit(1)
            }
            if let approval, !approval.isEmpty {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DS.Color.inkTertiary)
                    .accessibilityHidden(true)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(DS.Color.inkTertiary)
                .accessibilityHidden(true)
        }
    }
}

extension ChatTimelineCompactTool: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.activity == rhs.activity
            && lhs.approval == rhs.approval
            && (lhs.onOpenFile == nil) == (rhs.onOpenFile == nil)
    }
}

/// P1: Parallel tool micro-cluster & PTC nested branch presentation.
struct ChatParallelToolClusterView: View, Equatable {
    @Environment(\.pauseChatFollow) private var pauseFollow
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.activities == rhs.activities
            && lhs.sessionID == rhs.sessionID
            && lhs.isCurrentTurn == rhs.isCurrentTurn
            && lhs.autoExpandFailure == rhs.autoExpandFailure
            && lhs.focusedToolRowID == rhs.focusedToolRowID
            && lhs.toolFocusRequest == rhs.toolFocusRequest
    }

    let activities: [DSHToolActivity]
    let sessionID: String
    let isCurrentTurn: Bool
    var autoExpandFailure: Bool = true
    let focusedToolRowID: String?
    var toolFocusRequest: UUID? = nil
    let onOpen: (DSHToolActivity) -> Void
    let onOpenFile: ((String) -> Void)?

    @State private var localExpanded: Bool?
    @State private var showAllCompleted = false
    @State private var dismissedFocusedToolRowID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicType

    private var statusCounts: (running: Int, completed: Int, failed: Int, notExecuted: Int) {
        var running = 0
        var completed = 0
        var failed = 0
        var notExecuted = 0
        for activity in activities {
            switch ChatToolExecutionState(phase: activity.phase) {
            case .preparing, .awaitingApproval, .running: running += 1
            case .succeeded: completed += 1
            case .failed:
                if activity.wasBlockedByTextOnlyRetry { notExecuted += 1 }
                else { failed += 1 }
            default: break
            }
        }
        return (running, completed, failed, notExecuted)
    }

    private var isExpanded: Bool {
        if activeFocusedToolRowID != nil { return true }
        if let localExpanded { return localExpanded }
        if let first = activities.first, let saved = ChatPresentationState.shared.expanded(session: sessionID, item: "cluster-" + first.id) { return saved }
        let counts = statusCounts
        let hasAwaiting = activities.contains { ChatToolExecutionState(phase: $0.phase) == .awaitingApproval }
        let tailIsFailedOrBlocked = autoExpandFailure && counts.running == 0
            && (activities.last?.phase == "failed")
        return isCurrentTurn && (hasAwaiting || tailIsFailedOrBlocked)
    }

    private var activeFocusedToolRowID: String? {
        guard let focusedToolRowID, focusedToolRowID != dismissedFocusedToolRowID,
              activities.contains(where: { "tool-\($0.id)" == focusedToolRowID }) else { return nil }
        return focusedToolRowID
    }

    private var localizedBreakdown: String? {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for item in activities {
            let label = ToolIntentPresenter.localizedToolBadge(for: item.toolName).label
            if counts[label] == nil { order.append(label) }
            counts[label, default: 0] += 1
        }
        let parts = order.prefix(3).map { label -> String in
            let c = counts[label] ?? 1
            return c > 1 ? "\(label) ×\(c)" : label
        }
        return parts.count < 2 ? nil : parts.joined(separator: " · ")
    }

    private var totalDurationText: String? {
        let ms = activities.compactMap(\.durationMs).reduce(0, +)
        guard ms > 0 else { return nil }
        return ToolIntentPresenter.formatCompactDuration(ms: ms)
    }

    private func collapsedSummary(counts: (running: Int, completed: Int, failed: Int, notExecuted: Int)) -> String {
        if counts.running > 0, let current = activities.last(where: { ["started", "running"].contains($0.phase) }) {
            return ToolIntentPresenter.present(current).title
        }
        let summary = ToolIntentPresenter.groupSummary(activities)
        if !summary.contains("展开查看各步用途") { return summary }
        return ToolIntentPresenter.receiptTitle(activities)
    }

    var body: some View {
        Group {
            if activities.count == 1, let item = activities.first {
                ChatTimelineProcessTool(
                    activity: item, approval: nil, sessionID: sessionID,
                    isCurrentTurn: isCurrentTurn, autoExpandFailure: autoExpandFailure,
                    onOpen: { onOpen(item) },
                    onOpenFile: item.phase == "completed" ? onOpenFile.flatMap { open in
                        item.fileSummary.map { path in { open(path) } }
                    } : nil
                )
                .equatable()
                .id("burst-item-\(item.id)")
            } else {
                groupedBody
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: focusedToolRowID) { _ in
            dismissedFocusedToolRowID = nil
        }
        .onChange(of: toolFocusRequest) { _ in
            dismissedFocusedToolRowID = nil
        }
    }

    private var groupedBody: some View {
        let counts = statusCounts
        let running = activities.last(where: { ["started", "running"].contains($0.phase) })
        let tailFailedID = (autoExpandFailure && counts.running == 0 && activities.last?.phase == "failed")
            ? activities.last?.id
            : nil
        return VStack(alignment: .leading, spacing: DS.Space.xxs) {
            if !isExpanded && !activities.isEmpty && (counts.completed == activities.count || counts.running == 0 || running != nil) {
                Button {
                    pauseFollow()
                    localExpanded = true
                    if let first = activities.first { ChatPresentationState.shared.setExpanded(true, session: sessionID, item: "cluster-" + first.id) }
                    DSHaptics.impact(.soft)
                } label: {
                    CompactToolReceiptLabel(activities: activities, running: running)
                }.buttonStyle(.plain).accessibilityHint("展开工具记录")
            } else {
                if activities.count >= 2 || !isExpanded {
                    Button {
                        pauseFollow()
                        let next = !isExpanded
                        localExpanded = next
                        if let first = activities.first { ChatPresentationState.shared.setExpanded(next, session: sessionID, item: "cluster-" + first.id) }
                        dismissedFocusedToolRowID = next ? nil : activeFocusedToolRowID
                        DSHaptics.impact(.soft)
                    } label: {
                        Group {
                            if !dynamicType.isAccessibilitySize {
                                HStack(spacing: DS.Space.xs) {
                                    clusterHeaderLeading(counts: counts)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    clusterHeaderTrailing(counts: counts)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .layoutPriority(1)
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 2) {
                                    clusterHeaderLeading(counts: counts)
                                    clusterHeaderTrailing(counts: counts)
                                }
                            }
                        }
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("工具操作，共 \(activities.count) 项")
                    .accessibilityValue("\(counts.completed) 项完成，\(counts.failed) 项失败，\(counts.notExecuted) 项未执行，\(counts.running) 项进行中，\(isExpanded ? "已展开" : "已收起")")
                    .accessibilityHint(isExpanded ? "双击收起工具记录" : "双击展开各步用途与结果")
                    if !isExpanded, let breakdown = localizedBreakdown {
                        Text(breakdown)
                            .font(.caption2)
                            .foregroundStyle(DS.Color.inkTertiary)
                            .padding(.leading, 28)
                            .padding(.bottom, DS.Space.xs)
                    }
                }

            }
            if isExpanded {
                let clusters = ToolIntentPresenter.cluster(activities)
                let recentClusters = Array(clusters.suffix(6))
                let focusedCluster = activeFocusedToolRowID.flatMap { id in
                    clusters.first { $0.activities.contains { "tool-\($0.id)" == id } }
                }
                let visibleClusters: [ToolIntentPresenter.ActivityCluster] = {
                    guard !showAllCompleted, clusters.count > 6 else { return clusters }
                    guard let focusedCluster,
                          !recentClusters.contains(where: { $0.id == focusedCluster.id }) else { return recentClusters }
                    return clusters.filter { candidate in
                        candidate.id == focusedCluster.id || recentClusters.contains { $0.id == candidate.id }
                    }
                }()
                if !showAllCompleted && visibleClusters.count < clusters.count {
                    Button {
                        showAllCompleted = true
                        DSHaptics.impact(.soft)
                    } label: {
                        Label("展开更早的 \(clusters.count - visibleClusters.count) 步操作", systemImage: "ellipsis.circle")
                            .dsFont(.metaMono)
                            .foregroundStyle(DS.Color.accent)
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(visibleClusters) { cluster in
                    if cluster.isAggregatedSameFileRead,
                       !cluster.activities.contains(where: { "tool-\($0.id)" == activeFocusedToolRowID }),
                       let title = cluster.aggregatedTitle {
                        AggregatedSameFileReadRow(
                            cluster: cluster,
                            title: title,
                            sessionID: sessionID,
                            onOpen: onOpen,
                            onOpenFile: onOpenFile
                        )
                    } else {
                        ForEach(cluster.activities) { activity in
                            let isPTCNested = activity.parentCallId != nil
                            HStack(alignment: .top, spacing: DS.Space.xs) {
                                if isPTCNested {
                                    Rectangle()
                                        .fill(DS.Color.hairline)
                                        .frame(width: 1)
                                        .padding(.leading, 10)
                                        .accessibilityHidden(true)
                                }
                                ChatTimelineProcessTool(
                                    activity: activity,
                                    approval: nil,
                                    sessionID: sessionID,
                                    isCurrentTurn: isCurrentTurn,
                                    autoExpandFailure: activity.id == tailFailedID || "tool-\(activity.id)" == activeFocusedToolRowID,
                                    onOpen: { onOpen(activity) },
                                    onOpenFile: activity.phase == "completed" ? onOpenFile.flatMap { open in
                                        activity.fileSummary.map { path in { open(path) } }
                                    } : nil
                                )
                                // Use the same child anchor as settled tool bursts so a
                                // turn summary can locate a failed tool before it commits.
                                .id("burst-item-\(activity.id)")
                            }
                        }
                    }
                }
                .transaction { $0.animation = nil }
            }
        }
    }

    @ViewBuilder
    private func clusterHeaderLeading(counts: (running: Int, completed: Int, failed: Int, notExecuted: Int)) -> some View {
        HStack(spacing: DS.Space.xs) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(counts.running > 0 ? DS.Color.statusRunning.opacity(0.12) : (counts.failed > 0 ? DS.Color.statusDanger.opacity(0.12) : (counts.notExecuted > 0 ? DS.Color.statusWarning.opacity(0.12) : DS.Color.surface)))
                if counts.running > 0 && !reduceMotion {
                    ProgressView().controlSize(.mini).tint(DS.Color.statusRunning)
                } else {
                    Image(systemName: counts.failed > 0 ? "exclamationmark.triangle.fill" : (counts.notExecuted > 0 ? "minus.circle" : "square.stack.3d.up"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(counts.running > 0 ? DS.Color.statusRunning : (counts.failed > 0 ? DS.Color.statusDanger : (counts.notExecuted > 0 ? DS.Color.statusWarning : DS.Color.inkSecondary)))
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)

            Text(collapsedSummary(counts: counts))
                .conversationFont(.streamToolTitle)
                .foregroundStyle(DS.Color.inkSecondary)
                .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
        }
    }

    private func clusterHeaderTrailing(counts: (running: Int, completed: Int, failed: Int, notExecuted: Int)) -> some View {
        HStack(spacing: 4) {
            if counts.failed > 0 {
                Text("\(counts.failed) 项失败")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(DS.Color.statusDanger)
                    .lineLimit(1)
            }
            if counts.notExecuted > 0 {
                Text("\(counts.notExecuted) 项未执行")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(DS.Color.statusWarning)
                    .lineLimit(1)
            }
            if counts.running > 0, let current = activities.last(where: { $0.phase == "started" }) {
                ToolElapsedLabel(startedAt: current.startedAt ?? current.timestamp).monospacedDigit()
            } else if isExpanded, let dur = totalDurationText, counts.running == 0 {
                Text(dur)
                    .conversationFont(.timing)
                    .foregroundStyle(DS.Color.inkTertiary)
            }
            if counts.completed == activities.count {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DS.Color.statusSuccess)
                    .accessibilityHidden(true)
            }
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(DS.Color.inkTertiary)
                .accessibilityHidden(true)
        }
    }
}

private struct AggregatedSameFileReadRow: View {
    let cluster: ToolIntentPresenter.ActivityCluster
    let title: String
    let sessionID: String
    let onOpen: (DSHToolActivity) -> Void
    let onOpenFile: ((String) -> Void)?
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Button {
                expanded.toggle()
                DSHaptics.impact(.soft)
            } label: {
                Group {
                    if !dynamicType.isAccessibilitySize {
                        HStack(spacing: DS.Space.xs) {
                            leadingRow
                                .frame(maxWidth: .infinity, alignment: .leading)
                            trailingRow
                                .fixedSize(horizontal: true, vertical: false)
                                .layoutPriority(1)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            leadingRow
                            trailingRow
                        }
                    }
                }
                .frame(minHeight: DS.Space.minTap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ForEach(cluster.activities) { activity in
                        ChatTimelineCompactTool(
                            activity: activity,
                            approval: nil,
                            onOpen: { onOpen(activity) },
                            onOpenFile: activity.fileSummary.flatMap { path in
                                onOpenFile.map { fn in { fn(path) } }
                            }
                        )
                        .padding(.leading, DS.Space.sm)
                    }
                }
            }
        }
    }

    private var leadingRow: some View {
        HStack(spacing: DS.Space.xs) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(DS.Color.surface)
                Image(systemName: "doc.text")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DS.Color.inkSecondary)
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
            Text(title)
                .conversationFont(.streamToolTitle)
                .foregroundStyle(DS.Color.inkSecondary)
                .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
        }
    }

    private var trailingRow: some View {
        HStack(spacing: 4) {
            if expanded, let ms = cluster.totalDurationMs {
                Text(ToolIntentPresenter.formatCompactDuration(ms: ms))
                    .conversationFont(.timing)
                    .foregroundStyle(DS.Color.inkTertiary)
            }
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(DS.Color.statusSuccess)
                .accessibilityHidden(true)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(DS.Color.inkTertiary)
                .accessibilityHidden(true)
        }
    }
}

/// Step navigation takes up its own row while a trajectory step is selected.
struct ChatTimelineNavigator: View {
    let position: Int
    let count: Int
    let title: String
    let onStep: (Int) -> Void
    let onOpenTrajectory: () -> Void
    let onDismiss: () -> Void
    var isToolRecord = false
    var recordState: ChatToolExecutionState? = nil
    var nextFailure: Int? = nil
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        let layout = dynamicType >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: DS.Space.xs))
        layout {
            Button {
                if isToolRecord { onStep(position) } else { onOpenTrajectory() }
            } label: {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: recordState?.icon ?? "list.bullet.indent")
                        .foregroundStyle(recordState == .failed ? DS.Color.statusDanger :
                            (recordState == .succeeded ? DS.Color.statusSuccess : DS.Color.accent))
                }
                    .conversationFont(.metadata)
                    .lineLimit(dynamicType.isAccessibilitySize ? 2 : 1)
                    .frame(maxWidth: .infinity, minHeight: DS.Space.minTap, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(DS.Color.accent)
            .accessibilityLabel(isToolRecord ? "定位工具，\(title)" : "运行轨迹，\(title)")
            .contextMenu {
                Button("查看运行轨迹", action: onOpenTrajectory)
                if let nextFailure {
                    Button(nextFailure == position ? "定位当前异常" : "定位下一项异常") { onStep(nextFailure) }
                }
            }
            .accessibilityHint(isToolRecord ? (nextFailure == nil ? "轻点定位，长按查看轨迹" : "轻点定位，长按查看轨迹或定位失败或未确认记录") : "打开运行轨迹")
            .accessibilityAction(named: "查看运行轨迹") { onOpenTrajectory() }

            HStack(spacing: 0) {
                if count > 1 {
                    stepButton("上一步", icon: "chevron.left", target: position - 1)
                }
                Text("\(position)/\(count)")
                    .conversationFont(.timing).monospacedDigit()
                    .foregroundStyle(DS.Color.inkSecondary)
                    .fixedSize()
                    .accessibilityLabel(isToolRecord ? "第 \(position) 条，共 \(count) 条工具记录" : "第 \(position) 步，共 \(count) 步")
                if count > 1 {
                    stepButton("下一步", icon: "chevron.right", target: position + 1)
                }
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(isToolRecord ? "收起工具导航" : "退出步骤定位")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(DS.Color.inkSecondary)
        .padding(.leading, DS.Space.s12)
        .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
    }

    private func stepButton(_ label: String, icon: String, target: Int) -> some View {
        Button { onStep(target) } label: {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .disabled(!(1...max(1, count)).contains(target))
    }
}

/// Shared slim identity header keeping provisional and saved answers at identical height.
struct ChatAssistantIdentity: View {
    let name: String
    let timestamp: Date?

    private var spokenLabel: String {
        guard let timestamp else { return "助手 \(name)" }
        return "助手 \(name)，\(timestamp.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: "sparkles")
                .dsFont(.navMeta)
                .padding(4)
                .background(ChatSurface.thought, in: Circle())
                .foregroundStyle(DS.Color.accent)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            Text(name)
                .dsFont(.navMeta)
                .foregroundStyle(DS.Color.inkSecondary)
            if let timestamp {
                Text(timestamp.formatted(date: .omitted, time: .shortened))
                    .conversationFont(.timing)
                    .foregroundStyle(DS.Color.inkTertiary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenLabel)
    }
}

/// Compact collapsible worklog card folding multi-step intermediate thinking + tool chains
/// preceding a final assistant answer into a single scannable 26pt summary pill.
struct ChatProcessWorklogCard: View {
    @Environment(\.pauseChatFollow) private var pauseFollow
    let group: ChatWorklogGroup
    let sessionID: String
    let approvalSummaries: [String: String]
    let focusedToolRowID: String?
    let toolFocusRequest: UUID?
    let onViewToolFull: (DSHToolActivity) -> Void
    let onOpenFile: ((String) -> Void)?
    let onOpenThinking: ((ChatThinkingReaderSnapshot) -> Void)?

    @State private var isExpanded: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var typography = DSTypographySettings.shared

    private var summaryTitle: String {
        var parts: [String] = []
        if group.thinkingCount > 0 { parts.append("思考 \(group.thinkingCount)") }
        if group.toolCount > 0 { parts.append("工具 \(group.toolCount)") }
        if group.totalDurationMs > 0 {
            parts.append(ToolIntentPresenter.formatCompactDuration(ms: group.totalDurationMs))
        }
        let base = parts.isEmpty ? "过程记录 \(group.rows.count) 步" : parts.joined(separator: " · ")
        if group.hasUnresolvedFailure {
            return "\(base) · \(group.failedCount) 项失败"
        }
        return "已完成 \(base)"
    }

    private var containsFocusedTool: Bool {
        guard let focused = focusedToolRowID else { return false }
        return group.activities.contains { "tool-\($0.id)" == focused }
    }

    private var effectiveExpanded: Bool { isExpanded }

    var body: some View {
        let cardHeight = CGFloat(typography.processCardHeight)
        let cardSpacing = CGFloat(typography.processCardSpacing)
        VStack(alignment: .leading, spacing: 3) {
            Button {
                DSHaptics.impact(.soft)
                withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                    pauseFollow()
                    isExpanded.toggle()
                    ChatPresentationState.shared.setExpanded(isExpanded, session: sessionID, item: "worklog-" + group.id)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: group.hasUnresolvedFailure ? "exclamationmark.triangle.fill" : "checklist.checked")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(group.hasUnresolvedFailure ? DS.Color.statusDanger : DS.Color.inkSecondary)
                        .accessibilityHidden(true)

                    Text(summaryTitle)
                        .conversationFont(.streamToolTitle)
                        .foregroundStyle(group.hasUnresolvedFailure ? DS.Color.statusDanger : DS.Color.inkSecondary)
                        .lineLimit(1)

                    if let latest = group.latestToolName, !effectiveExpanded {
                        Text(ToolIntentPresenter.localizedToolBadge(for: latest).label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(DS.Color.inkTertiary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(DS.Color.hairline.opacity(0.45), in: Capsule())
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: effectiveExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(DS.Color.inkTertiary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: cardHeight)
                .background(
                    (group.hasUnresolvedFailure ? DS.Color.statusDanger.opacity(0.08) : DS.Color.surface.opacity(0.7)),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        group.hasUnresolvedFailure ? DS.Color.statusDanger.opacity(0.32) : DS.Color.hairline.opacity(0.8),
                        lineWidth: DS.Border.hairline
                    )
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(summaryTitle)，\(effectiveExpanded ? "点按收起" : "点按展开查看明细")")

            if !effectiveExpanded && !group.unresolvedFailedActivities.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(DS.Color.statusDanger.opacity(0.45))
                        .frame(width: 1.5)
                        .padding(.leading, 8)
                        .padding(.vertical, 2)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: cardSpacing) {
                        ForEach(group.unresolvedFailedActivities) { failedActivity in
                            let fileAction: (() -> Void)? = {
                                guard let open = onOpenFile,
                                      let path = failedActivity.fileSummary ?? failedActivity.actionSummary,
                                      !path.isEmpty else { return nil }
                                return { open(path) }
                            }()
                            ChatTimelineProcessTool(
                                activity: failedActivity,
                                approval: approvalSummaries[failedActivity.id],
                                sessionID: sessionID,
                                isCurrentTurn: true,
                                autoExpandFailure: true,
                                onOpen: { onViewToolFull(failedActivity) },
                                onOpenFile: fileAction
                            )
                            .equatable()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 2)
            }

            if effectiveExpanded {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(DS.Color.hairline)
                        .frame(width: 1.5)
                        .padding(.leading, 8)
                        .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: cardSpacing) {
                        ForEach(group.rows) { inner in
                            worklogRow(inner)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 2)
                .transition(.opacity)
            }
        }
        .onAppear {
            let saved = ChatPresentationState.shared.expanded(session: sessionID, item: "worklog-" + group.id)
            isExpanded = containsFocusedTool || (saved ?? group.activities.contains { activity in
                ChatPresentationState.shared.expanded(session: sessionID, item: activity.id) == true ||
                ChatPresentationState.shared.expanded(session: sessionID, item: "cluster-" + activity.id) == true
            })
        }
        .onChange(of: toolFocusRequest) { _ in
            if containsFocusedTool { isExpanded = true }
        }
    }

    @ViewBuilder
    private func worklogRow(_ inner: ChatTranscriptRow) -> some View {
        switch inner {
        case .message(let msg) where msg.role == "assistant" && !msg.reasoning.isEmpty:
            ChatThinkingDisclosure(
                content: msg.reasoning,
                presentationID: "worklog-\(msg.id)",
                isComplete: true,
                isCurrentTurn: false,
                onOpenReader: onOpenThinking
            )
            .equatable()
        case .tool(let activity):
            let fileAction: (() -> Void)? = {
                guard let open = onOpenFile,
                      activity.phase == "completed",
                      let path = activity.fileSummary ?? activity.actionSummary,
                      !path.isEmpty else { return nil }
                return { open(path) }
            }()
            ChatTimelineCompactTool(
                activity: activity,
                approval: approvalSummaries[activity.id],
                onOpen: { onViewToolFull(activity) },
                onOpenFile: fileAction
            )
            .equatable()
        case .toolBurst(let burst):
            DSHToolBurstCard(
                activities: burst,
                approvalSummaries: approvalSummaries,
                onViewFull: onViewToolFull,
                onOpenFile: onOpenFile,
                focusedToolRowID: focusedToolRowID,
                toolFocusRequest: toolFocusRequest
            )
            .equatable()
        default:
            EmptyView()
        }
    }
}

