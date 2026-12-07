import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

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

/// DesignSystem 4.0 Precision Thinking Disclosure.
/// - Current turn: compact header only; open on demand to inspect the reasoning text.
/// - Settled history: ultra-slim 26 pt visual row (44 pt hit target) with a one-line preview.
struct ChatThinkingDisclosure: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        let sameContent: Bool
        if lhs.contentRevision != nil || rhs.contentRevision != nil {
            sameContent = lhs.contentRevision == rhs.contentRevision
        } else {
            sameContent = lhs.content == rhs.content
        }
        return sameContent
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

    @Environment(\.chatPresentationSession) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var presentation: ChatPresentationState { ChatPresentationState.shared }
    @State private var localExpanded: Bool?
    @State private var pulseOpacity: Double = 1.0
    @AppStorage("dsbot.timeline.readingMode") private var readingMode = "standard"
    @State private var showFullThinking = false

    private var expanded: Bool {
        if let localExpanded {
            return localExpanded
        }
        if let explicit = presentation.expanded(session: session, item: presentationID) {
            return explicit
        }
        // Long thinking (> 180 chars) stays collapsed to 2-line cleaned preview unless user or detailed mode opens it.
        if readingMode == "detailed" { return true }
        return false
    }

    private static let countFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    private var formattedCount: String {
        let count = resolvedCharacterCount
        guard count > 0 else { return "" }
        let num = Self.countFormatter.string(from: NSNumber(value: count)) ?? "\(count)"
        return "\(num) 字"
    }

    private var resolvedByteCount: Int { contentByteCount ?? content.utf8.count }
    private var resolvedCharacterCount: Int { contentCharacterCount ?? content.count }

    private var effectiveDuration: Int? {
        durationSeconds ?? presentation.duration(session: session, item: presentationID)
    }

    private static func utf8Suffix(_ text: String, maxBytes: Int) -> String {
        let utf8 = text.utf8
        guard utf8.count > maxBytes else { return text }
        var index = utf8.index(utf8.endIndex, offsetBy: -maxBytes, limitedBy: utf8.startIndex) ?? utf8.startIndex
        while index < utf8.endIndex && (utf8[index] & 0b1100_0000) == 0b1000_0000 {
            index = utf8.index(after: index)
        }
        return String(decoding: utf8[index...], as: UTF8.self)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Button {
                let next = !expanded
                localExpanded = next
                presentation.setExpanded(next, session: session, item: presentationID)
                DSHaptics.impact(.soft)
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "brain.head.profile")
                        .dsFont(.captionSemibold)
                        .foregroundStyle(isComplete ? DS.Color.inkTertiary : DS.Color.statusThinking)
                        .opacity(isComplete || reduceMotion ? 1.0 : pulseOpacity)
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)

                    Text(isComplete ? "已思考" : "深度思考中")
                        .dsFont(.captionSemibold)
                        .foregroundStyle(isComplete ? DS.Color.inkSecondary : DS.Color.statusThinking)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    if let sec = effectiveDuration, sec > 0 {
                        Text("\(sec)s")
                            .font(DS.Font.metaMono)
                            .foregroundStyle(DS.Color.inkTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    } else if !isComplete, let startedAt {
                        ToolElapsedLabel(startedAt: startedAt)
                            .font(DS.Font.metaMono)
                            .foregroundStyle(DS.Color.statusThinking)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }

                    if !formattedCount.isEmpty {
                        Text("· \(formattedCount)")
                            .font(DS.Font.metaMono)
                            .foregroundStyle(DS.Color.inkTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(DS.Color.inkTertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: isComplete ? 26 : 28)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minHeight: DS.Space.minTap)
            .accessibilityLabel(isComplete ? "深度思考过程" : "正在深度思考")
            .accessibilityValue([expanded ? "已展开" : "已折叠", formattedCount].filter { !$0.isEmpty }.joined(separator: "，"))
            .accessibilityHint(expanded ? "双击收起思考过程" : "双击展开思考过程")

            if !expanded && !content.isEmpty && isComplete && readingMode == "standard" && !isCurrentTurn {
                let subtitle = ToolIntentPresenter.cleanedThinkingTail(
                    content, maxChars: 140, knownByteCount: resolvedByteCount
                )
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkTertiary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 26)
                        .padding(.bottom, 2)
                }
            }

            if expanded {
                let isUltraLong = resolvedByteCount > 12_000 && !showFullThinking
                let displayThinking = isUltraLong ? ("…（已折叠前段以保持流畅滚动）\n" + Self.utf8Suffix(content, maxBytes: 8_000)) : content
                HStack(alignment: .top, spacing: DS.Space.xs) {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(DS.Color.statusThinking.opacity(isComplete ? 0.45 : 0.85))
                        .frame(width: 1.5)
                        .padding(.vertical, 3)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        if isComplete {
                            Text(displayThinking)
                                .font(DS.Font.thinkingBody)
                                .lineSpacing(2.5)
                                .foregroundStyle(DS.Color.inkSecondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 2)
                                .padding(.bottom, 4)
                        } else {
                            Text(displayThinking)
                                .font(DS.Font.thinkingBody)
                                .lineSpacing(2.5)
                                .foregroundStyle(DS.Color.inkSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 2)
                                .padding(.bottom, 4)
                        }

                        if isUltraLong {
                            Button {
                                showFullThinking = true
                                DSHaptics.impact(.soft)
                            } label: {
                                Label("展开全部思考（\(formattedCount)）", systemImage: "arrow.up.left.and.arrow.down.right")
                                    .dsFont(.navMeta)
                                    .foregroundStyle(DS.Color.accent)
                                    .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }

                        if resolvedByteCount > 2_000 {
                            Button {
                                localExpanded = false
                                presentation.setExpanded(false, session: session, item: presentationID)
                                DSHaptics.impact(.soft)
                            } label: {
                                Label("收起思考", systemImage: "chevron.up")
                                    .dsFont(.navMeta)
                                    .foregroundStyle(DS.Color.inkTertiary)
                                    .frame(minHeight: DS.Space.minTap)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 0)
        .onReceive(ChatPresentationState.shared.programmaticExpansion) { key, value in
            if key.session == session && key.item == presentationID {
                localExpanded = value
            }
        }
        .contextMenu {
            Button {
                let next = !expanded
                localExpanded = next
                presentation.setExpanded(next, session: session, item: presentationID)
                DSHaptics.impact(.soft)
            } label: {
                Label(expanded ? "收起思考" : "展开思考", systemImage: expanded ? "chevron.up" : "chevron.down")
            }
            #if canImport(UIKit)
            if !content.isEmpty {
                Button {
                    UIPasteboard.general.string = content
                    DSHaptics.notify(.success)
                } label: {
                    Label("复制思考内容", systemImage: "doc.on.doc")
                }
            }
            #endif
        }
        .onAppear {
            guard !isComplete && !reduceMotion else {
                pulseOpacity = 1.0
                return
            }
            withAnimation(DS.Motion.pulse) {
                pulseOpacity = 0.45
            }
        }
        .onChange(of: isComplete) { complete in
            if complete {
                withAnimation(nil) {
                    pulseOpacity = 1.0
                }
            } else if !reduceMotion {
                withAnimation(DS.Motion.pulse) {
                    pulseOpacity = 0.45
                }
            }
        }
    }
}

/// DesignSystem 4.0 Intent-First Tool Card.
/// - Running: slim hairline-bordered live card with real-time timer & bounded output.
/// - Succeeded (collapsed): borderless 28-30 pt high-density intent row with clickable file pill & outcome micro-metric.
/// - Expanded: shows #step badge, inline bounded micro-diff for edits, bounded I/O preview, and 44 pt actions.
struct ChatTimelineProcessTool: View {
    let activity: DSHToolActivity
    let approval: String?
    let sessionID: String
    let isCurrentTurn: Bool
    let onOpen: () -> Void
    let onOpenFile: (() -> Void)?

    private var presentation: ChatPresentationState { ChatPresentationState.shared }
    @State private var localExpanded: Bool?
    @State private var showRawArguments = false
    @State private var copiedPayloadSection: String?
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chatStepNumber) private var stepNumber

    private var execState: ChatToolExecutionState {
        ChatToolExecutionState(phase: activity.phase)
    }

    private var expanded: Bool {
        if let localExpanded {
            return localExpanded
        }
        if let explicit = presentation.expanded(session: sessionID, item: activity.id) {
            return explicit
        }
        return execState == .failed || execState == .awaitingApproval
    }

    private func toggleExpanded() {
        let next = !expanded
        localExpanded = next
        presentation.setExpanded(next, session: sessionID, item: activity.id)
        DSHaptics.impact(.soft)
    }

    private var tint: Color {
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

    private var showsCardSurface: Bool {
        expanded || execState == .running || execState == .failed || execState == .awaitingApproval
    }

    var body: some View {
        let intent = ToolIntentPresenter.present(activity)
        VStack(alignment: .leading, spacing: 0) {
            headerRow(intent: intent)

            if let err = intent.errorSnippet, execState == .failed, !expanded {
                Text(err)
                    .font(DS.Font.metaMono)
                    .foregroundStyle(DS.Color.statusDanger)
                    .lineLimit(1)
                    .padding(.horizontal, DS.Space.sm)
                    .padding(.bottom, DS.Space.xs)
            }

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
                    .padding(.bottom, DS.Space.sm)
                    .transition(.opacity)
            }
        }
        .background(
            showsCardSurface ? DS.Color.surfaceElevated : Color.clear,
            in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
        )
        .overlay {
            if showsCardSurface {
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(
                        (execState == .running || execState == .failed || execState == .awaitingApproval)
                            ? tint.opacity(0.38)
                            : DS.Color.hairline,
                        lineWidth: DS.Border.hairline
                    )
            }
        }
        .dsElevation(showsCardSurface ? .card : .flat)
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
                    if !dynamicType.isAccessibilitySize {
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
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minHeight: DS.Space.minTap)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(intent.title)
            .accessibilityValue([intent.outcomeSummary, approval].compactMap { $0 }.joined(separator: "，"))
            .accessibilityHint(expanded ? "双击收起详情" : "双击展开详情")
            .accessibilityAction(named: "打开文件") {
                onOpenFile?()
            }
        }
        .padding(.horizontal, showsCardSurface ? DS.Space.sm : 0)
        .padding(.vertical, showsCardSurface ? 2 : 0)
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
                Image(systemName: execState == .succeeded ? intent.icon : execState.icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(execState == .succeeded ? DS.Color.inkSecondary : tint)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func intentTextAndPill(intent: ToolIntentPresenter.IntentPresentation) -> some View {
        Text(intent.title)
            .font(DS.Font.intentTitle)
            .foregroundStyle(execState == .succeeded ? DS.Color.inkSecondary : DS.Color.inkPrimary)
            .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
            .lineSpacing(1.5)
    }

    private func trailingStatus(intent: ToolIntentPresenter.IntentPresentation) -> some View {
        HStack(spacing: 4) {
            if execState == .succeeded,
               !dynamicType.isAccessibilitySize,
               intent.addedLines > 0 || intent.removedLines > 0 {
                HStack(spacing: 3) {
                    if intent.addedLines > 0 {
                        Text("+\(intent.addedLines)")
                            .font(DS.Font.metaMono)
                            .foregroundStyle(DS.Color.statusSuccess)
                    }
                    if intent.removedLines > 0 {
                        Text("-\(intent.removedLines)")
                            .font(DS.Font.metaMono)
                            .foregroundStyle(DS.Color.statusDanger)
                    }
                }
            }

            if execState == .running {
                ToolElapsedLabel(startedAt: activity.startedAt ?? activity.timestamp)
                    .font(DS.Font.metaMono)
                    .foregroundStyle(DS.Color.statusRunning)
            } else if let outcome = intent.outcomeSummary {
                Text(outcome)
                    .font(DS.Font.metaMono)
                    .foregroundStyle(execState == .failed ? DS.Color.statusDanger : DS.Color.inkTertiary)
            }

            if execState == .succeeded {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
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

    @ViewBuilder
    private func expandedBody(intent: ToolIntentPresenter.IntentPresentation) -> some View {
        let trimmedResult = activity.result.trimmingCharacters(in: .whitespacesAndNewlines)
        let isInlineShortFailure = execState == .failed
            && !trimmedResult.isEmpty
            && trimmedResult.count <= 320
            && trimmedResult.components(separatedBy: .newlines).count <= 4
        let isLongPayload = activity.result.utf8.count > 1_200 || activity.arguments.utf8.count > 1_200

        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ToolIntentExplanation(activity: activity, precomputedIntent: intent)
            if execState == .failed {
                let bannerText = isInlineShortFailure ? trimmedResult : (intent.errorSnippet ?? intent.outcomeSummary ?? "")
                if !bannerText.isEmpty {
                    let isCopied = copiedPayloadSection == "errorBanner"
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: DS.Space.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DS.Color.statusDanger)
                            Text(bannerText)
                                .dsFont(.captionRegular)
                                .foregroundStyle(DS.Color.statusDanger)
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
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if trimmedResult.contains("故障恢复只生成文字") {
                            Text("提示：重试恢复步骤仅生成文字以防重复执行副作用；发送一条新消息即可恢复工具调用。")
                                .dsFont(.navMeta)
                                .foregroundStyle(DS.Color.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, DS.Space.xs)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Color.statusDanger.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                            .strokeBorder(DS.Color.statusDanger.opacity(0.24), lineWidth: DS.Border.hairline)
                    )
                }
            }
            if let diff = ToolIntentPresenter.microDiff(for: activity) {
                microDiffView(diff)
            }
            if !activity.result.isEmpty && !isInlineShortFailure {
                payloadSection(execState == .running ? "已收到的输出" : "结果", value: activity.result, limit: 1_200)
            } else if execState == .running {
                Label("等待工具结果…", systemImage: "ellipsis")
                    .font(DS.Font.metaMono)
                    .foregroundStyle(DS.Color.inkTertiary)
            } else if execState == .unknown {
                Label("结果回执未知", systemImage: "questionmark.circle")
                    .font(DS.Font.metaMono)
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
                .frame(minHeight: 32)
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
                .padding(.vertical, 5)
                .background(DS.Color.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
            }
            .buttonStyle(.plain)
        }
        if let onOpenFile {
            Button(action: onOpenFile) {
                HStack(spacing: DS.Space.xxs) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10, weight: .semibold))
                    Text("打开文件")
                        .dsFont(.captionRegular)
                }
                .foregroundStyle(DS.Color.accent)
                .padding(.horizontal, DS.Space.xs)
                .padding(.vertical, 5)
                .background(DS.Color.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        Button(action: onOpen) {
            HStack(spacing: DS.Space.xxs) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                Text(isLongPayload ? "分页记录" : "记录详情")
                    .dsFont(.captionRegular)
            }
            .foregroundStyle(DS.Color.accent)
            .padding(.horizontal, DS.Space.xs)
            .padding(.vertical, 5)
            .background(DS.Color.accentSoft, in: Capsule())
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
        let preview = String(bounded.prefix(limit))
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
            && (lhs.onOpenFile == nil) == (rhs.onOpenFile == nil)
    }
}

/// Compact settled tool row for historical turns (zero heavy gray box, intent-first).
struct ChatTimelineCompactTool: View {
    let activity: DSHToolActivity
    let approval: String?
    let onOpen: () -> Void
    let onOpenFile: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicType

    private var execState: ChatToolExecutionState {
        ChatToolExecutionState(phase: activity.phase)
    }

    private var intent: ToolIntentPresenter.IntentPresentation {
        ToolIntentPresenter.present(activity)
    }

    private var tint: Color {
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
            Group {
                if !dynamicType.isAccessibilitySize {
                    HStack(alignment: .center, spacing: DS.Space.xs) {
                        leadingContent
                            .frame(maxWidth: .infinity, alignment: .leading)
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
            }
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: DS.Space.minTap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(intent.title)
        .accessibilityValue([intent.outcomeSummary, approval].compactMap { $0 }.joined(separator: "，"))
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
                    .fill(execState == .succeeded ? DS.Color.surface : tint.opacity(0.12))
                Image(systemName: execState == .succeeded ? intent.icon : execState.icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(execState == .succeeded ? DS.Color.inkSecondary : tint)
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)

            Text(intent.title)
                .font(DS.Font.intentTitle)
                .foregroundStyle(execState == .failed ? DS.Color.statusDanger : DS.Color.inkSecondary)
                .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
                .lineSpacing(1.5)
        }
    }

    private var trailingStatus: some View {
        HStack(spacing: 4) {
            if execState == .succeeded,
               !dynamicType.isAccessibilitySize,
               intent.addedLines > 0 || intent.removedLines > 0 {
                HStack(spacing: 3) {
                    if intent.addedLines > 0 {
                        Text("+\(intent.addedLines)")
                            .font(DS.Font.metaMono)
                            .foregroundStyle(DS.Color.statusSuccess)
                    }
                    if intent.removedLines > 0 {
                        Text("-\(intent.removedLines)")
                            .font(DS.Font.metaMono)
                            .foregroundStyle(DS.Color.statusDanger)
                    }
                }
            }
            if let outcome = intent.outcomeSummary {
                Text(outcome)
                    .font(DS.Font.metaMono)
                    .foregroundStyle(execState == .failed ? DS.Color.statusDanger : DS.Color.inkTertiary)
            }
            Image(systemName: execState.icon)
                .font(.system(size: 11))
                .foregroundStyle(tint)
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
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.activities == rhs.activities
            && lhs.sessionID == rhs.sessionID
            && lhs.isCurrentTurn == rhs.isCurrentTurn
    }

    let activities: [DSHToolActivity]
    let sessionID: String
    let isCurrentTurn: Bool
    let onOpen: (DSHToolActivity) -> Void
    let onOpenFile: ((String) -> Void)?

    @State private var isExpanded = true
    @State private var showAllCompleted = false
    @State private var userChoseExpansion = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicType

    private var statusCounts: (running: Int, completed: Int, failed: Int) {
        var running = 0
        var completed = 0
        var failed = 0
        for activity in activities {
            switch ChatToolExecutionState(phase: activity.phase) {
            case .preparing, .awaitingApproval, .running: running += 1
            case .succeeded: completed += 1
            case .failed: failed += 1
            default: break
            }
        }
        return (running, completed, failed)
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
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var totalDurationText: String? {
        let ms = activities.compactMap(\.durationMs).reduce(0, +)
        guard ms > 0 else { return nil }
        return ToolIntentPresenter.formatCompactDuration(ms: ms)
    }

    private func collapsedSummary(counts: (running: Int, completed: Int, failed: Int)) -> String {
        if counts.running > 0 {
            return "正在处理 \(activities.count) 项工具 · \(counts.running) 项进行中"
        }
        if counts.failed > 0 {
            return "已完成 \(activities.count) 项工具 · \(counts.failed) 项失败"
        }
        if counts.completed == activities.count {
            if isExpanded {
                return "已完成 \(activities.count) 项工具 · 点击收起"
            }
            let summary = ToolIntentPresenter.groupSummary(activities)
            if !summary.contains("展开查看各步用途") {
                return summary
            }
            if let breakdown = localizedBreakdown {
                return "已完成 \(activities.count) 项工具 · \(breakdown)"
            }
            return "已完成 \(activities.count) 项工具"
        }
        return "已折叠 \(activities.count) 项工具操作"
    }

    var body: some View {
        let counts = statusCounts
        let runningCount = counts.running
        let failedCount = counts.failed
        let clusters = ToolIntentPresenter.cluster(activities)
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            if activities.count >= 2 || !isExpanded {
                Button {
                    isExpanded.toggle()
                    userChoseExpansion = true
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
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                let visibleClusters = (showAllCompleted || clusters.count <= 6 || failedCount > 0) ? clusters : Array(clusters.suffix(6))
                if !showAllCompleted && clusters.count > 6 {
                    Button {
                        showAllCompleted = true
                        DSHaptics.impact(.soft)
                    } label: {
                        Label("展开更早的 \(clusters.count - 6) 步操作", systemImage: "ellipsis.circle")
                            .dsFont(.metaMono)
                            .foregroundStyle(DS.Color.accent)
                            .frame(minHeight: 28)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(visibleClusters) { cluster in
                    if cluster.isAggregatedSameFileRead, let title = cluster.aggregatedTitle {
                        AggregatedSameFileReadRow(
                            cluster: cluster,
                            title: title,
                            sessionID: sessionID,
                            onOpen: onOpen,
                            onOpenFile: onOpenFile
                        )
                    } else if let activity = cluster.activities.first {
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
                                onOpen: { onOpen(activity) },
                                onOpenFile: activity.phase == "completed" ? onOpenFile.flatMap { open in
                                    activity.fileSummary.map { path in { open(path) } }
                                } : nil
                            )
                        }
                    }
                }
                .animation(nil, value: activities)
            }
        }
        .onAppear {
            guard !userChoseExpansion else { return }
            if activities.count >= 2 && runningCount == 0 { isExpanded = failedCount > 0 }
        }
        .onChange(of: activities.count) { _ in
            guard !userChoseExpansion else { return }
            if runningCount > 0 || failedCount > 0 { isExpanded = true }
            else if activities.count >= 2 { isExpanded = failedCount > 0 }
        }
        .onChange(of: runningCount) { count in
            guard !userChoseExpansion else { return }
            if count > 0 || failedCount > 0 { isExpanded = true }
            else if activities.count >= 2 { isExpanded = failedCount > 0 }
        }
    }

    @ViewBuilder
    private func clusterHeaderLeading(counts: (running: Int, completed: Int, failed: Int)) -> some View {
        HStack(spacing: DS.Space.xs) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(counts.running >= 2 ? DS.Color.statusRunning.opacity(0.12) : (counts.failed > 0 ? DS.Color.statusDanger.opacity(0.12) : DS.Color.surface))
                if counts.running >= 2 && !reduceMotion {
                    ProgressView().controlSize(.mini).tint(DS.Color.statusRunning)
                } else {
                    Image(systemName: counts.failed > 0 ? "exclamationmark.triangle.fill" : "square.stack.3d.up")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(counts.running >= 2 ? DS.Color.statusRunning : (counts.failed > 0 ? DS.Color.statusDanger : DS.Color.inkSecondary))
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)

            if counts.running >= 2 {
                Text("正在处理 \(activities.count) 项工具")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.statusRunning)
                    .lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
            } else {
                Text(collapsedSummary(counts: counts))
                    .dsFont(.captionSemibold)
                    .foregroundStyle(counts.failed > 0 ? DS.Color.statusDanger : DS.Color.inkSecondary)
                    .lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
            }
        }
    }

    private func clusterHeaderTrailing(counts: (running: Int, completed: Int, failed: Int)) -> some View {
        HStack(spacing: 4) {
            if let dur = totalDurationText, counts.running == 0 {
                Text(dur)
                    .font(DS.Font.metaMono)
                    .foregroundStyle(DS.Color.inkTertiary)
            }
            if counts.completed == activities.count {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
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
                .font(DS.Font.intentTitle)
                .foregroundStyle(DS.Color.inkSecondary)
                .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
        }
    }

    private var trailingRow: some View {
        HStack(spacing: 4) {
            if let ms = cluster.totalDurationMs {
                Text(ToolIntentPresenter.formatCompactDuration(ms: ms))
                    .font(DS.Font.metaMono)
                    .foregroundStyle(DS.Color.inkTertiary)
            }
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(DS.Color.statusSuccess)
                .accessibilityHidden(true)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(DS.Color.inkTertiary)
                .accessibilityHidden(true)
        }
    }
}

/// Floating compact locating pill (only shown when actively stepping through trajectory).
struct ChatTimelineNavigator: View {
    let position: Int
    let count: Int
    let onStep: (Int) -> Void
    let onOpenTrajectory: () -> Void
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 4) {
            if count > 1 {
                Button { onStep(position - 1) } label: {
                    Image(systemName: "chevron.left")
                        .dsFont(.navMeta)
                        .frame(minWidth: 32, minHeight: DS.Space.minTap)
                }
                .accessibilityLabel("上一步")
                .disabled(position <= 1)

                Text("\(position)/\(count)")
                    .font(DS.Font.metaMono.weight(.semibold))
                    .foregroundStyle(DS.Color.inkPrimary)
                    .accessibilityLabel("第 \(position) 步，共 \(count) 步")

                Button { onStep(position + 1) } label: {
                    Image(systemName: "chevron.right")
                        .dsFont(.navMeta)
                        .frame(minWidth: 32, minHeight: DS.Space.minTap)
                }
                .accessibilityLabel("下一步")
                .disabled(position >= count)
            }
            Spacer(minLength: 6)
            Button(action: onOpenTrajectory) {
                Label("运行轨迹", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .dsFont(.captionSemibold)
                    .foregroundStyle(DS.Color.accent)
                    .padding(.horizontal, 8)
                    .frame(minHeight: DS.Space.minTap)
            }
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(DS.Color.inkTertiary)
                        .frame(minWidth: 32, minHeight: DS.Space.minTap)
                }
                .accessibilityLabel("退出步骤定位")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(DS.Color.inkSecondary)
        .padding(.horizontal, 8)
        .frame(height: 34)
        .dsLiquidGlass(in: Capsule())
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
                .foregroundStyle(DS.Color.accent)
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            Text(name)
                .dsFont(.navMeta)
                .foregroundStyle(DS.Color.inkSecondary)
            if let timestamp {
                Text(timestamp.formatted(date: .omitted, time: .shortened))
                    .font(DS.Font.metaMono)
                    .foregroundStyle(DS.Color.inkTertiary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenLabel)
    }
}
