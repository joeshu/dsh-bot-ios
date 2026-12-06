import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 2c. Isolated High-Frequency Streaming Turn Row

// Purely a presentation filter. No marker dispatches a skill or proves it ran.
enum DSChatControlText {
    static func assistantDisplay(
        _ raw: String,
        live: Bool = false,
        knownToContainControlMarkers: Bool? = nil
    ) -> String {
        let hasMarkers = knownToContainControlMarkers
            ?? (raw.contains("<skill") || raw.contains("</skill>"))
        guard hasMarkers else { return raw }
        var output: [String] = []
        var markerBody: [String]?
        var fence: (Character, Int)?
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = trimmed.first, marker == "`" || marker == "~" {
                let length = trimmed.prefix(while: { $0 == marker }).count
                if length >= 3 {
                    if let current = fence {
                        if current.0 == marker, length >= current.1,
                           String(trimmed.dropFirst(length)).trimmingCharacters(in: .whitespaces).isEmpty { fence = nil }
                    } else {
                        fence = (marker, length)
                    }
                    output.append(line)
                    continue
                }
            }
            if fence != nil {
                output.append(line)
            } else if trimmed == "</skill>" {
                if let body = markerBody { output.append(contentsOf: visibleBody(body)) }
                markerBody = nil
            } else if trimmed.range(of: #"^<skill tool="[a-zA-Z0-9_.-]+">$"#, options: .regularExpression) != nil {
                if let body = markerBody { output.append(contentsOf: visibleBody(body)) }
                markerBody = []
            } else if trimmed.range(of: #"^<skill:\s*[a-zA-Z0-9_.-]+>$"#, options: .regularExpression) != nil {
                continue
            } else if markerBody != nil {
                markerBody?.append(line)
            } else if live, trimmed.hasPrefix("<skill"), !trimmed.contains(">") {
                continue
            } else {
                output.append(line)
            }
        }
        if let body = markerBody { output.append(contentsOf: visibleBody(body)) }
        return output.joined(separator: "\n")
    }

    private static func visibleBody(_ lines: [String]) -> [String] {
        let prose = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if prose.lowercased().hasPrefix("loading "),
           prose.lowercased().contains(" skill") || prose.count < 20 { return [] }
        return lines
    }
}

private struct StreamingTextSegmentCard: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        if lhs.segmentRevision > 0 && rhs.segmentRevision > 0 {
            return lhs.segmentID == rhs.segmentID
                && lhs.segmentRevision == rhs.segmentRevision
                && lhs.isComplete == rhs.isComplete
                && lhs.controlTextFiltered == rhs.controlTextFiltered
                && lhs.phaseAccent == rhs.phaseAccent
                && lhs.hasMultipleTextSegments == rhs.hasMultipleTextSegments
        }
        return lhs.segmentID == rhs.segmentID
            && lhs.segmentRevision == rhs.segmentRevision
            && lhs.stableBlocks == rhs.stableBlocks
            && lhs.liveTail == rhs.liveTail
            && lhs.isComplete == rhs.isComplete
            && lhs.controlTextFiltered == rhs.controlTextFiltered
            && lhs.phaseAccent == rhs.phaseAccent
            && lhs.hasMultipleTextSegments == rhs.hasMultipleTextSegments
    }

    let segmentID: String
    let segmentRevision: Int
    let segmentTextProvider: () -> String
    let hasSelectableText: Bool
    let stableBlocks: [String]
    let liveTail: String
    let isComplete: Bool
    let controlTextFiltered: Bool
    let phaseAccent: Color
    var hasMultipleTextSegments: Bool = false
    var fullTurnTextProvider: (() -> String)? = nil
    var onSelectToSteer: ((String) -> Void)? = nil

    private func inlineMarkdownText(_ raw: String) -> Text {
        let cursor = isComplete ? Text("") : Text(" ▎").foregroundColor(phaseAccent)
        if !isComplete && raw.utf8.count > 1024 {
            return Text(verbatim: raw) + cursor
        }
        if let attr = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(attr) + cursor
        }
        return Text(raw) + cursor
    }

    @ViewBuilder
    private var evolvingTail: some View {
        switch controlTextFiltered ? StreamingMarkdownPresentation.Tail.plain(liveTail)
                                   : StreamingMarkdownPresentation.classify(liveTail) {
        case .inline(let text):
            if isComplete {
                inlineMarkdownText(text)
                    .font(DSTypographySettings.shared.chatBodyFont)
                    .lineSpacing(DSTypographySettings.shared.lineSpacing)
                    .textSelection(.enabled)
            } else {
                inlineMarkdownText(text)
                    .font(DSTypographySettings.shared.chatBodyFont)
                    .lineSpacing(DSTypographySettings.shared.lineSpacing)
            }
        case .plain(let text):
            if isComplete {
                Text(verbatim: text)
                    .font(DSTypographySettings.shared.chatBodyFont)
                    .lineSpacing(DSTypographySettings.shared.lineSpacing)
                    .textSelection(.enabled)
            } else {
                (Text(verbatim: text) + Text(" ▎").foregroundColor(phaseAccent))
                    .font(DSTypographySettings.shared.chatBodyFont)
                    .lineSpacing(DSTypographySettings.shared.lineSpacing)
            }
        case .code(let code):
            // Zero-jump unified code shell matching DSMarkdownText.codeBlockView gutter & line rhythm
            let codeLines = code.body.isEmpty ? [] : code.body.components(separatedBy: .newlines)
            let lineCount = max(1, codeLines.count)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                HStack(spacing: DS.Space.xs) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.caption2)
                        Text(code.language.isEmpty ? "CODE" : code.language.uppercased())
                            .font(.caption2.weight(.semibold))
                        Text(code.hasOmittedPrefix
                             ? "· 预览末尾 \(lineCount) 行"
                             : (isComplete ? "· \(lineCount) 行" : "· \(lineCount) 行 · 生成中"))
                            .font(DS.Font.microBadge)
                            .foregroundStyle(isComplete ? DS.Color.inkTertiary : DS.Color.statusRunning)
                    }
                    .foregroundStyle(DS.Color.inkSecondary)
                    Spacer()
                }
                .frame(minHeight: 20)
                Divider().opacity(0.45)
                if !code.body.isEmpty {
                    let gutterNumbers = (1...lineCount).map(String.init).joined(separator: "\n")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 8) {
                            Text(verbatim: gutterNumbers)
                                .font(DSTypographySettings.shared.codeBlockFont)
                                .lineSpacing(1)
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.trailing)
                                .frame(minWidth: 22, alignment: .trailing)
                                .accessibilityHidden(true)
                            Text(verbatim: code.body)
                                .font(DSTypographySettings.shared.codeBlockFont)
                                .lineSpacing(1)
                                .fixedSize(horizontal: true, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(DS.Space.sm)
            .background(DS.Color.codeSurface)
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
            )
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            ForEach(stableBlocks.indices, id: \.self) { index in
                DSMarkdownText(stableBlocks[index], compactSpacing: true).equatable()
            }
            if !liveTail.isEmpty {
                evolvingTail
                    .foregroundStyle(DS.Color.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        #if canImport(UIKit)
        .contextMenu {
            if let onSelectToSteer, hasSelectableText {
                Button {
                    let selectedText = segmentTextProvider().trimmingCharacters(in: .whitespacesAndNewlines)
                    let snippet = String(selectedText.prefix(120))
                    onSelectToSteer(snippet)
                    DSHaptics.impact(.soft)
                } label: {
                    Label("引用此句插话", systemImage: "arrow.triangle.turn.up.right.circle")
                }
            }
            Button {
                UIPasteboard.general.string = segmentTextProvider()
                DSHaptics.impact(.light)
            } label: {
                Label("复制本段内容", systemImage: "doc.on.doc")
            }
            if hasMultipleTextSegments, let provider = fullTurnTextProvider {
                Button {
                    let full = provider()
                    let target = full.isEmpty
                        ? segmentTextProvider()
                        : DSChatControlText.assistantDisplay(full, live: !isComplete)
                    UIPasteboard.general.string = target
                    DSHaptics.impact(.light)
                } label: {
                    Label("复制整轮已生成内容", systemImage: "doc.on.doc.fill")
                }
            }
        }
        #endif
    }
}

/// Keeps a periodic clock's invalidations out of the streaming message and
/// its interleaved timeline of text, reasoning, and tool cards.
struct StreamingTurnTelemetry: View {
    let startedAt: Date?
    let firstResponseMs: Int?
    let outputBytes: Int
    let reasoningBytes: Int
    let bytesPerSecond: Int

    var body: some View {
        if let startedAt {
            ChatActivityClockView { now in
                summary(elapsed: max(0, Int(now.timeIntervalSince(startedAt))))
            }
        } else {
            summary(elapsed: 0)
        }
    }

    @ViewBuilder
    private func summary(elapsed: Int) -> some View {
        let parts = parts(elapsed: elapsed)
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(parts.joined(separator: "，"))
        }
    }

    private func parts(elapsed: Int) -> [String] {
        var values: [String] = []
        if let firstResponseMs {
            values.append(firstResponseMs >= 1_000
                ? String(format: "首响应 %.1f 秒", Double(firstResponseMs) / 1_000)
                : "首响应 \(firstResponseMs) 毫秒")
        }
        if bytesPerSecond > 0 { values.append("平均 \(size(bytesPerSecond))/秒") }
        if outputBytes > 0 { values.append("正文 \(size(outputBytes))") }
        else if reasoningBytes > 0 { values.append("思考 \(size(reasoningBytes))") }
        if elapsed >= 2 { values.append("已用 \(elapsed) 秒") }
        return values
    }

    private func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        return String(format: "%.1f KiB", Double(bytes) / 1024)
    }
}

public struct StreamingTurnRow: View {
    let botName: String
    @ObservedObject var liveStream: StreamingTurnState
    private let activitiesByID: [String: DSHToolActivity]
    private let activeTurnActivityFingerprint: [String]
    private let runningActivityIDs: Set<String>
    let showsBotIdentity: Bool
    let hasRunningTurnToolInTimeline: Bool
    let onViewToolFull: ((DSHToolActivity) -> Void)?
    let onOpenFile: ((String) -> Void)?
    let onSelectToSteer: ((String) -> Void)?
    let onStreamGrowth: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        botName: String,
        liveStream: StreamingTurnState,
        activeTurnActivities: [DSHToolActivity] = [],
        showsBotIdentity: Bool = true,
        hasRunningTurnToolInTimeline: Bool = false,
        onViewToolFull: ((DSHToolActivity) -> Void)? = nil,
        onOpenFile: ((String) -> Void)? = nil,
        onSelectToSteer: ((String) -> Void)? = nil,
        onStreamGrowth: @escaping () -> Void
    ) {
        self.botName = botName
        self.liveStream = liveStream
        self.activitiesByID = Dictionary(
            activeTurnActivities.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        self.activeTurnActivityFingerprint = activeTurnActivities.map { $0.id + ":" + $0.phase }
        self.runningActivityIDs = Set(activeTurnActivities.lazy.filter { $0.phase == "started" }.map(\.id))
        self.showsBotIdentity = showsBotIdentity
        self.hasRunningTurnToolInTimeline = hasRunningTurnToolInTimeline
        self.onViewToolFull = onViewToolFull
        self.onOpenFile = onOpenFile
        self.onSelectToSteer = onSelectToSteer
        self.onStreamGrowth = onStreamGrowth
    }

    private var phaseAccent: Color {
        switch liveStream.phase {
        case .thinking: return DS.Color.statusThinking
        case .preparingTool, .toolRunning: return DS.Color.statusRunning
        case .awaitingApproval, .cancelling: return DS.Color.statusWarning
        case .connecting, .generating: return DS.Color.accent
        }
    }

    private var streamHeader: some View {
        ChatAssistantIdentity(name: botName, timestamp: liveStream.startedAt)
    }

    public var body: some View {
        // Keep connection and phase feedback in the conversation timeline from
        // the start of a turn; the fixed composer dock is reserved for actions.
        provisionalTimeline
    }

    @ViewBuilder
    private func segmentView(_ segment: StreamingSegment, activitiesByID: [String: DSHToolActivity], hasMultipleTextSegments: Bool) -> some View {
        let isCancelling = liveStream.phase == .cancelling
        switch segment.kind {
        case .thinking(let text, let isComplete, let durationSeconds):
            ChatThinkingDisclosure(
                content: text,
                presentationID: liveStream.presentationID(for: segment),
                isComplete: isComplete || isCancelling,
                durationSeconds: durationSeconds,
                startedAt: liveStream.startedAt,
                isCurrentTurn: true,
                contentRevision: segment.revision,
                contentByteCount: segment.utf8ByteCount,
                contentCharacterCount: segment.characterCount
            )
            .equatable()
        case .text(let rawText, let blocks, let tail, let isComplete):
            let settled = isComplete || isCancelling
            let visible = DSChatControlText.assistantDisplay(
                rawText,
                live: !settled,
                knownToContainControlMarkers: segment.containsControlMarkers
            )
            let filtered = segment.containsControlMarkers && visible != rawText
            let hasVisibleText = filtered
                ? !visible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                : segment.hasVisibleCharacters
            if hasVisibleText {
                StreamingTextSegmentCard(
                    segmentID: segment.id,
                    segmentRevision: segment.revision,
                    segmentTextProvider: { visible },
                    hasSelectableText: hasVisibleText,
                    stableBlocks: filtered ? (settled ? [visible] : []) : blocks,
                    liveTail: filtered ? (settled ? "" : visible) : tail,
                    isComplete: settled,
                    controlTextFiltered: filtered,
                    phaseAccent: phaseAccent,
                    hasMultipleTextSegments: hasMultipleTextSegments,
                    fullTurnTextProvider: { [liveStream] in liveStream.content },
                    onSelectToSteer: onSelectToSteer
                )
                .equatable()
            }
        case .toolGroup(let callIds):
            let items = callIds.compactMap { activitiesByID[$0] }
            if !items.isEmpty {
                ChatParallelToolClusterView(
                    activities: items,
                    sessionID: liveStream.sessionId ?? "",
                    isCurrentTurn: true,
                    onOpen: { activity in onViewToolFull?(activity) },
                    onOpenFile: onOpenFile
                )
                .equatable()
            }
        }
    }

    private var provisionalTimeline: some View {
        let hasMultipleTextSegments = liveStream.textSegmentCount > 1
        return VStack(alignment: .leading, spacing: DS.Space.xxs) {
            if let steer = liveStream.recentSteerNote, !steer.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                        .dsFont(.captionSemibold)
                        .foregroundStyle(DS.Color.statusWarning)
                    Text("已插话引导：\(steer)")
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, DS.Space.xxs)
                .background(DS.Color.statusWarning.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }

            if showsBotIdentity { streamHeader }

            // Chronological interleaved timeline: thinking -> speech -> toolGroup -> thinking -> speech ...
            if !liveStream.segments.isEmpty {
                ForEach(liveStream.segments) { segment in
                    segmentView(segment, activitiesByID: activitiesByID, hasMultipleTextSegments: hasMultipleTextSegments)
                }
                .animation(nil, value: liveStream.contentByteCount)
                .animation(nil, value: liveStream.reasoningByteCount)
            } else if (liveStream.liveToolSummary ?? "").isEmpty && !hasRunningTurnToolInTimeline {
                HStack(spacing: DS.Space.xs) {
                    if !reduceMotion {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(phaseAccent)
                    } else {
                        Circle()
                            .fill(phaseAccent)
                            .frame(width: 6, height: 6)
                    }
                    let phaseText = (liveStream.hasCommittedStepInTurn && liveStream.phase == .connecting)
                        ? "正在继续处理…"
                        : liveStream.phase.label
                    Text(phaseText)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, DS.Space.sm)
                .padding(.vertical, DS.Space.xxs)
                .frame(minHeight: 24)
                .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                )
                .transition(.opacity)
            }

            // Live tool draft / approval indicator appears at the chronological bottom where the next tool will run,
            // suppressed when an in-place running tool card is already visible in `segments`.
            let hasVisibleRunningToolCard: Bool = {
                guard case .toolRunning = liveStream.phase else { return false }
                if hasRunningTurnToolInTimeline { return true }
                return liveStream.segments.contains { segment in
                    guard case .toolGroup(let identifiers) = segment.kind else { return false }
                    return identifiers.contains(where: runningActivityIDs.contains)
                }
            }()
            if let toolSummary = liveStream.liveToolSummary, !toolSummary.isEmpty, !hasVisibleRunningToolCard {
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(phaseAccent)
                        .frame(width: 2.5, height: 18)
                    Image(systemName: liveStream.phase.icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(phaseAccent)
                    Text(toolSummary)
                        .dsFont(.metaMono)
                        .foregroundStyle(.primary.opacity(0.88))
                        .lineLimit(2)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, DS.Space.xs)
                .padding(.vertical, DS.Space.xxs)
                .background(phaseAccent.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(phaseAccent.opacity(0.20), lineWidth: 0.65)
                )
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            }
            // Keep slow-connection guidance with the live turn; don't show a network warning during tool work.
            if liveStream.phase != .cancelling {
                StreamStallNoticeRow(phase: liveStream.phase, lastProgressDate: liveStream.lastProgressDate)
            }
        }
        .padding(.vertical, DS.Space.xxs)
        .onChange(of: liveStream.contentByteCount) { _ in
            onStreamGrowth()
        }
        .onChange(of: liveStream.segments.count) { _ in
            onStreamGrowth()
        }
        .onChange(of: liveStream.liveToolSummary) { _ in
            onStreamGrowth()
        }
        .onChange(of: activeTurnActivityFingerprint) { _ in
            onStreamGrowth()
        }
    }
}


private struct StreamStallNoticeRow: View {
    let phase: StreamTurnPhase
    let lastProgressDate: Date

    var body: some View {
        ChatActivityClockView { now in
            let silent = Int(now.timeIntervalSince(lastProgressDate))
            if silent >= 8, let message = message(for: silent) {
                HStack(spacing: DS.Space.xs) {
                    Circle()
                        .fill(DS.Color.statusWarning)
                        .frame(width: 5, height: 5)
                    Text(message)
                        .font(DS.Font.metaMono)
                        .foregroundStyle(DS.Color.statusWarning)
                }
                .padding(.top, 2)
                .accessibilityLabel(message)
            }
        }
    }

    private func message(for silent: Int) -> String? {
        switch phase {
        case .connecting:
            return silent >= 20
                ? "连接较慢 · 已等待 \(silent)s（可检查网络或停止）"
                : "连接中 · \(silent)s"
        case .thinking, .generating:
            return silent >= 20
                ? "模型仍在处理 · \(silent)s 无新输出（可停止）"
                : "模型处理中 · \(silent)s 无新输出"
        case .preparingTool, .toolRunning, .awaitingApproval, .cancelling:
            return nil
        }
    }
}

/// DesignSystem 4.0 Thumb-Zone Bottom Approval & Question Dock.
/// Anchored directly above the composer so readers inspecting history can approve/deny
/// without scrolling the transcript or losing context. Zero height when idle.

/// Web-parity below-composer `.dock` combining StatsPills (speed/cache) on the left
/// and ContextMeter (14pt ring gauge + context token count) on the right.
struct ChatSessionMetricsButton: View {
    @ObservedObject var streamMetrics: StreamingTurnState.LiveMetrics
    let metrics: SessionLiveTelemetry?
    let running: Bool
    let onOpen: () -> Void

    private static let defaultContextWindowTokens: Double = 128_000

    private var rateLabel: String {
        if running, streamMetrics.bytesPerSecond >= 51 {
            return String(format: "%.1f KiB/s", Double(streamMetrics.bytesPerSecond) / 1024)
        }
        if running, streamMetrics.bytesPerSecond > 0 {
            return "\(streamMetrics.bytesPerSecond) B/s"
        }
        if !running, let rate = metrics?.tokensPerSecond {
            return String(format: "均 %.1f tok/s", rate)
        }
        if running, let first = streamMetrics.firstTokenMs {
            return String(format: "首响 %.1fs", Double(first) / 1000)
        }
        if running {
            return "等待首响"
        }
        return "速率 —"
    }

    private var contextTokens: Int? {
        metrics?.latestRequestInputTokens
    }

    private var contextRatio: Double {
        guard let tokens = contextTokens, tokens > 0 else { return 0 }
        return min(1.0, Double(tokens) / Self.defaultContextWindowTokens)
    }

    private var contextRingColor: Color {
        if contextRatio >= 0.85 { return DS.Color.statusDanger }
        if contextRatio >= 0.65 { return DS.Color.statusWarning }
        return DS.Color.accent
    }

    private var contextLabel: String {
        if let input = contextTokens {
            return "上下文 \(Self.compactCount(input))"
        }
        return "上下文 —"
    }

    private var accessibleSummary: String {
        var values: [String] = []
        if let input = contextTokens {
            values.append("最近一次上下文输入 \(input.formatted()) tokens")
        }
        if running, streamMetrics.bytesPerSecond >= 51 {
            values.append(String(format: "当前输出速率 %.1f KiB/s", Double(streamMetrics.bytesPerSecond) / 1024))
        } else if running, streamMetrics.bytesPerSecond > 0 {
            values.append("当前输出速率 \(streamMetrics.bytesPerSecond) B/s")
        } else if !running, let rate = metrics?.tokensPerSecond {
            values.append(String(format: "平均输出速率 %.1f tokens 每秒", rate))
        }
        if let hit = metrics?.cacheHitPercent, hit > 0 {
            values.append("缓存命中 \(hit)%")
        }
        if running, let first = streamMetrics.firstTokenMs {
            values.append(String(format: "首响应 %.1f 秒", Double(first) / 1000))
        }
        return values.joined(separator: "，")
    }

    private static func compactCount(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000) }
        return count.formatted()
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: DS.Space.sm) {
                HStack(spacing: DS.Space.xs) {
                    Circle()
                        .fill(running ? DS.Color.statusRunning : DS.Color.inkTertiary.opacity(0.45))
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                    Text(rateLabel)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                    if let hit = metrics?.cacheHitPercent, hit > 0 {
                        Text("· 缓存 \(hit)%")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(DS.Color.inkTertiary)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(DS.Color.inkSecondary)

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    ZStack {
                        Circle()
                            .stroke(DS.Color.hairline, lineWidth: 1.8)
                        Circle()
                            .trim(from: 0, to: max(contextTokens == nil ? 0 : 0.04, contextRatio))
                            .stroke(contextRingColor, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 12, height: 12)
                    .accessibilityHidden(true)

                    Text(contextLabel)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(DS.Color.inkSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 22)
            .padding(.horizontal, DS.Space.md)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibleSummary.isEmpty ? "\(rateLabel)，\(contextLabel)" : accessibleSummary)
        .accessibilityHint("查看上下文用量、缓存命中和速度明细")
    }
}
