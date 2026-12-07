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
            } else if trimmed.hasPrefix("<skill"),
                      trimmed.range(of: #"^<skill tool="[a-zA-Z0-9_.-]+">$"#, options: .regularExpression) != nil {
                if let body = markerBody { output.append(contentsOf: visibleBody(body)) }
                markerBody = []
            } else if trimmed.hasPrefix("<skill"),
                      trimmed.range(of: #"^<skill:\s*[a-zA-Z0-9_.-]+>$"#, options: .regularExpression) != nil {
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

    static func hasVisibleAssistantContent(_ raw: String) -> Bool {
        guard let firstNonWS = raw.first(where: { !$0.isWhitespace }) else { return false }
        if firstNonWS != "<" { return true }
        return assistantDisplay(raw).contains(where: { !$0.isWhitespace })
    }

    private static func visibleBody(_ lines: [String]) -> [String] {
        let prose = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if prose.lowercased().hasPrefix("loading "),
           prose.lowercased().contains(" skill") || prose.count < 20 { return [] }
        return lines
    }
}

private struct StableMarkdownBlocksView: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.blocks == rhs.blocks
    }

    let blocks: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                DSMarkdownText(block, compactSpacing: false).equatable()
            }
        }
    }
}

private struct StreamingTextSegmentCard: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        if lhs.segmentRevision > 0 && rhs.segmentRevision > 0 {
            return lhs.segmentID == rhs.segmentID
                && lhs.segmentRevision == rhs.segmentRevision
                && lhs.isComplete == rhs.isComplete
                && lhs.controlTextFiltered == rhs.controlTextFiltered
                && (lhs.isComplete || lhs.phaseAccent == rhs.phaseAccent)
                && lhs.hasMultipleTextSegments == rhs.hasMultipleTextSegments
        }
        return lhs.segmentID == rhs.segmentID
            && lhs.segmentRevision == rhs.segmentRevision
            && lhs.stableBlocks == rhs.stableBlocks
            && lhs.liveTail == rhs.liveTail
            && lhs.isComplete == rhs.isComplete
            && lhs.controlTextFiltered == rhs.controlTextFiltered
            && (lhs.isComplete || lhs.phaseAccent == rhs.phaseAccent)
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
    @Environment(\.isPrivateSession) private var isPrivateSession
    @State private var copiedLiveCode = false
    @State private var wrapLiveCode = false

    private static func stabilizeUnclosedInlineMarkdown(_ raw: String) -> String {
        let lastLine = raw.split(separator: "\n", omittingEmptySubsequences: false).last ?? raw[...]
        guard !lastLine.isEmpty else { return raw }

        var standaloneBacktickCount = 0
        var lastStandaloneBacktickEnd: Substring.Index?
        var idx = lastLine.startIndex
        while idx < lastLine.endIndex {
            if lastLine[idx] == "`" {
                let isPreceded = idx > lastLine.startIndex && lastLine[lastLine.index(before: idx)] == "`"
                let nextIdx = lastLine.index(after: idx)
                let isFollowed = nextIdx < lastLine.endIndex && lastLine[nextIdx] == "`"
                if !isPreceded && !isFollowed {
                    standaloneBacktickCount += 1
                    lastStandaloneBacktickEnd = nextIdx
                }
            }
            lastLine.formIndex(after: &idx)
        }
        if standaloneBacktickCount % 2 == 1, let openEnd = lastStandaloneBacktickEnd, openEnd < lastLine.endIndex {
            let tail = lastLine[openEnd...]
            if tail.utf8.count < 120 && tail.contains(where: { !$0.isWhitespace }) {
                return raw + "`"
            }
            return raw
        }

        var doubleStarCount = 0
        var lastDoubleStarEnd: Substring.Index?
        var starIdx = lastLine.startIndex
        while starIdx < lastLine.endIndex {
            if lastLine[starIdx] == "*" {
                var runEnd = lastLine.index(after: starIdx)
                var runLength = 1
                while runEnd < lastLine.endIndex && lastLine[runEnd] == "*" {
                    runLength += 1
                    lastLine.formIndex(after: &runEnd)
                }
                if runLength == 2 {
                    doubleStarCount += 1
                    lastDoubleStarEnd = runEnd
                }
                starIdx = runEnd
            } else {
                lastLine.formIndex(after: &starIdx)
            }
        }
        if doubleStarCount % 2 == 1, let openEnd = lastDoubleStarEnd, openEnd < lastLine.endIndex {
            let tail = lastLine[openEnd...]
            if let first = tail.first, !first.isWhitespace, tail.utf8.count < 160 {
                return raw + "**"
            }
        }

        var doubleTildeCount = 0
        var lastDoubleTildeEnd: Substring.Index?
        var tildeIdx = lastLine.startIndex
        while tildeIdx < lastLine.endIndex {
            if lastLine[tildeIdx] == "~" {
                var runEnd = lastLine.index(after: tildeIdx)
                var runLength = 1
                while runEnd < lastLine.endIndex && lastLine[runEnd] == "~" {
                    runLength += 1
                    lastLine.formIndex(after: &runEnd)
                }
                if runLength == 2 {
                    doubleTildeCount += 1
                    lastDoubleTildeEnd = runEnd
                }
                tildeIdx = runEnd
            } else {
                lastLine.formIndex(after: &tildeIdx)
            }
        }
        if doubleTildeCount % 2 == 1, let openEnd = lastDoubleTildeEnd, openEnd < lastLine.endIndex {
            let tail = lastLine[openEnd...]
            if let first = tail.first, !first.isWhitespace, tail.utf8.count < 160 {
                return raw + "~~"
            }
        }
        return raw
    }

    private func inlineMarkdownText(_ raw: String) -> Text {
        let cursor = isComplete ? Text("") : Text("▏").foregroundColor(phaseAccent.opacity(0.85))
        if !DSMarkdownText.mayContainInlineMarkdown(raw) {
            return Text(verbatim: raw) + cursor
        }
        if !isComplete && raw.utf8.count > 1024 {
            return Text(verbatim: raw) + cursor
        }
        let markdownInput = isComplete ? raw : Self.stabilizeUnclosedInlineMarkdown(raw)
        if let attr = try? AttributedString(
            markdown: markdownInput,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(attr) + cursor
        }
        return Text(raw) + cursor
    }

    @ViewBuilder
    private func liveCodeSelectableText(_ text: Text, wrap: Bool) -> some View {
        if isComplete {
            text
                .font(DSTypographySettings.shared.codeBlockFont)
                .lineSpacing(1)
                .fixedSize(horizontal: !wrap, vertical: true)
                .frame(maxWidth: wrap ? .infinity : nil, alignment: .leading)
                .textSelection(.enabled)
        } else {
            text
                .font(DSTypographySettings.shared.codeBlockFont)
                .lineSpacing(1)
                .fixedSize(horizontal: !wrap, vertical: true)
                .frame(maxWidth: wrap ? .infinity : nil, alignment: .leading)
        }
    }

    private static let gutterCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 64
        return cache
    }()

    private static func cachedGutterNumbers(startLine: Int, lineCount: Int) -> String {
        let key = "\(startLine):\(lineCount)" as NSString
        if let hit = gutterCache.object(forKey: key) {
            return hit as String
        }
        let endLine = startLine + lineCount - 1
        let value = (startLine...endLine).map(String.init).joined(separator: "\n")
        gutterCache.setObject(value as NSString, forKey: key)
        return value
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
                (Text(verbatim: text) + Text("▏").foregroundColor(phaseAccent.opacity(0.85)))
                    .font(DSTypographySettings.shared.chatBodyFont)
                    .lineSpacing(DSTypographySettings.shared.lineSpacing)
            }
        case .code(let code):
            // Zero-jump unified code shell matching DSMarkdownText.codeBlockView gutter, highlighting & line rhythm
            let codeLines = code.body.isEmpty ? [] : code.body.components(separatedBy: .newlines)
            let lineCount = max(1, codeLines.count)
            let endLine = code.startLine + lineCount - 1
            let gutterNumbers = Self.cachedGutterNumbers(startLine: code.startLine, lineCount: lineCount)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: DS.Space.xs) {
                    HStack(spacing: 4) {
                        if !isComplete {
                            Circle()
                                .fill(DS.Color.statusRunning)
                                .frame(width: 5, height: 5)
                                .accessibilityHidden(true)
                        }
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.caption2)
                        Text(code.language.isEmpty ? "CODE" : code.language.uppercased())
                            .font(.caption2.weight(.semibold))
                        Text(code.hasOmittedPrefix
                             ? (isComplete ? "· 第 \(code.startLine)–\(endLine) 行" : "· 第 \(code.startLine)–\(endLine) 行 · 生成中")
                             : (isComplete ? "· \(lineCount) 行" : "· \(lineCount) 行 · 生成中"))
                            .font(DS.Font.microBadge)
                            .foregroundStyle(isComplete ? DS.Color.inkTertiary : DS.Color.statusRunning)
                    }
                    .foregroundStyle(DS.Color.inkSecondary)
                    Spacer()
                    if !code.body.isEmpty {
                        Button {
                            wrapLiveCode.toggle()
                            DSHaptics.impact(.light)
                        } label: {
                            Image(systemName: "text.word.spacing")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(wrapLiveCode ? DS.Color.accent : DS.Color.inkSecondary)
                                .frame(minWidth: 24, minHeight: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(wrapLiveCode ? "关闭自动换行" : "开启自动换行")

                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = code.body
                            #endif
                            DSHaptics.impact(.light)
                            copiedLiveCode = true
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 2_000_000_000)
                                copiedLiveCode = false
                            }
                        } label: {
                            Label(
                                copiedLiveCode ? "已复制" : "复制",
                                systemImage: copiedLiveCode ? "checkmark" : "doc.on.doc"
                            )
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(copiedLiveCode ? DS.Color.statusSuccess : DS.Color.accent)
                            .frame(minHeight: 24)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(minHeight: 24)
                Divider().opacity(0.45)
                if !code.body.isEmpty {
                    let baseCodeText: Text = (!isPrivateSession && code.body.utf8.count <= 16_384)
                        ? Text(DSMarkdownText.highlightedLiveCode(codeLines, lang: code.language, useSharedCache: true))
                        : Text(verbatim: code.body)
                    let renderedCodeText = isComplete ? baseCodeText : (baseCodeText + Text("▏").foregroundColor(phaseAccent.opacity(0.85)))
                    if wrapLiveCode {
                        liveCodeSelectableText(renderedCodeText, wrap: true)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 8) {
                                Text(verbatim: gutterNumbers)
                                    .font(DSTypographySettings.shared.codeBlockFont)
                                    .lineSpacing(1)
                                    .foregroundStyle(.tertiary)
                                    .multilineTextAlignment(.trailing)
                                    .frame(minWidth: 22, alignment: .trailing)
                                    .accessibilityHidden(true)
                                liveCodeSelectableText(renderedCodeText, wrap: false)
                            }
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
        VStack(alignment: .leading, spacing: 8) {
            if !stableBlocks.isEmpty {
                StableMarkdownBlocksView(blocks: stableBlocks).equatable()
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
    var phase: StreamTurnPhase? = nil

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
        if let phase {
            switch phase {
            case .preparingTool(let name, _):
                values.append("准备 \(ToolIntentPresenter.localizedToolBadge(for: name).label)")
            case .toolRunning(let name):
                values.append("执行 \(ToolIntentPresenter.localizedToolBadge(for: name).label)")
            case .awaitingApproval: values.append("等待审批")
            case .cancelling: values.append("正在停止")
            case .connecting, .thinking, .generating: break
            }
        }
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

public struct StreamingTurnRow: View, Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.botName == rhs.botName
            && lhs.liveStream === rhs.liveStream
            && lhs.activeTurnActivities == rhs.activeTurnActivities
            && lhs.showsBotIdentity == rhs.showsBotIdentity
            && lhs.hasRunningTurnToolInTimeline == rhs.hasRunningTurnToolInTimeline
            && lhs.awaitingRetry == rhs.awaitingRetry
    }

    let botName: String
    @ObservedObject var liveStream: StreamingTurnState
    let activeTurnActivities: [DSHToolActivity]
    let showsBotIdentity: Bool
    let hasRunningTurnToolInTimeline: Bool
    let awaitingRetry: Bool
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
        awaitingRetry: Bool = false,
        onViewToolFull: ((DSHToolActivity) -> Void)? = nil,
        onOpenFile: ((String) -> Void)? = nil,
        onSelectToSteer: ((String) -> Void)? = nil,
        onStreamGrowth: @escaping () -> Void
    ) {
        self.botName = botName
        self.liveStream = liveStream
        self.activeTurnActivities = activeTurnActivities
        self.showsBotIdentity = showsBotIdentity
        self.hasRunningTurnToolInTimeline = hasRunningTurnToolInTimeline
        self.awaitingRetry = awaitingRetry
        self.onViewToolFull = onViewToolFull
        self.onOpenFile = onOpenFile
        self.onSelectToSteer = onSelectToSteer
        self.onStreamGrowth = onStreamGrowth
    }

    private var activeTurnActivityFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(activeTurnActivities.count)
        for item in activeTurnActivities {
            hasher.combine(item.id)
            hasher.combine(item.phase)
        }
        return hasher.finalize()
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
                startedAt: liveStream.activeThinkingStartedAt ?? liveStream.startedAt,
                isCurrentTurn: true,
                contentRevision: segment.revision,
                contentByteCount: segment.utf8ByteCount,
                contentCharacterCount: segment.characterCount
            )
            .equatable()
        case .text(let rawText, let blocks, let tail, let isComplete):
            let settled = isComplete || isCancelling
            let visible = segment.containsControlMarkers
                ? DSChatControlText.assistantDisplay(
                    rawText,
                    live: !settled,
                    knownToContainControlMarkers: true
                )
                : rawText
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
                    phaseAccent: settled ? DS.Color.accent : phaseAccent,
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
        let needsActivityLookup = !activeTurnActivities.isEmpty && liveStream.segments.contains {
            if case .toolGroup = $0.kind { return true }
            return false
        }
        let activitiesByID: [String: DSHToolActivity] = needsActivityLookup
            ? Dictionary(activeTurnActivities.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            : [:]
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
            } else if !awaitingRetry && (liveStream.liveToolSummary ?? "").isEmpty && !hasRunningTurnToolInTimeline {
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
                    Spacer(minLength: 4)
                    if let startedAt = liveStream.activeStepStartedAt ?? liveStream.startedAt {
                        ToolElapsedLabel(startedAt: startedAt)
                            .font(DS.Font.metaMono)
                            .foregroundStyle(DS.Color.inkTertiary)
                    }
                }
                .padding(.horizontal, DS.Space.sm)
                .padding(.vertical, DS.Space.xxs)
                .frame(minHeight: 26)
                .background(DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(phaseAccent.opacity(0.20), lineWidth: DS.Border.hairline)
                )
                .transition(.opacity)
            }

            // Live tool draft / approval indicator appears at the chronological bottom where the next tool will run,
            // suppressed when an in-place running tool card is already visible in `segments`.
            let hasVisibleRunningToolCard: Bool = {
                guard case .toolRunning = liveStream.phase else { return false }
                if hasRunningTurnToolInTimeline { return true }
                guard !activitiesByID.isEmpty else { return false }
                return liveStream.segments.contains { segment in
                    guard case .toolGroup(let identifiers) = segment.kind else { return false }
                    return identifiers.contains { activitiesByID[$0]?.phase == "started" }
                }
            }()
            if let toolSummary = liveStream.liveToolSummary, !toolSummary.isEmpty, !hasVisibleRunningToolCard {
                HStack(spacing: DS.Space.xs) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(phaseAccent)
                        .frame(width: 2.5, height: 18)
                    if !reduceMotion {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(phaseAccent)
                    } else {
                        Image(systemName: liveStream.phase.icon)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(phaseAccent)
                    }
                    Text(toolSummary)
                        .dsFont(.metaMono)
                        .foregroundStyle(DS.Color.inkPrimary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, DS.Space.sm)
                .padding(.vertical, DS.Space.xxs)
                .frame(minHeight: 28)
                .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(phaseAccent.opacity(0.28), lineWidth: DS.Border.hairline)
                )
            }
            // Keep slow-connection guidance with the live turn; don't show a network warning during tool work or while paused awaiting retry.
            if liveStream.phase != .cancelling && !awaitingRetry {
                StreamStallNoticeRow(phase: liveStream.phase, lastProgressDate: liveStream.lastProgressDate)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .onChange(of: liveStream.contentByteCount) { _ in
            onStreamGrowth()
        }
        .onChange(of: liveStream.reasoningByteCount) { _ in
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
    var awaitingRetry: Bool = false
    let onOpen: () -> Void

    private var inferredContextWindowTokens: Double {
        let model = (metrics?.latestRequestModel ?? "").lowercased()
        if model.contains("gemini") || model.contains("gpt-4.1") {
            return 1_000_000
        }
        if model.contains("claude") || model.contains("o3") || model.contains("o4") || model.contains("gpt-5") {
            return 200_000
        }
        return 128_000
    }

    private var phaseDotColor: Color {
        guard running else { return DS.Color.inkTertiary.opacity(0.45) }
        if awaitingRetry { return DS.Color.statusWarning }
        switch streamMetrics.phase {
        case .thinking: return DS.Color.statusThinking
        case .awaitingApproval, .cancelling: return DS.Color.statusWarning
        case .connecting, .preparingTool, .toolRunning, .generating: return DS.Color.statusRunning
        }
    }

    private var rateLabel: String {
        if running {
            if awaitingRetry {
                return "请求中断 · 等待重试"
            }
            switch streamMetrics.phase {
            case .cancelling:
                return "正在停止…"
            case .awaitingApproval:
                return "等待审批"
            case .toolRunning(let name):
                return "执行 \(ToolIntentPresenter.localizedToolBadge(for: name).label)"
            case .preparingTool(let name, _):
                return "准备 \(ToolIntentPresenter.localizedToolBadge(for: name).label)"
            case .thinking, .connecting, .generating:
                let prefix = streamMetrics.phase == .thinking ? "思考 · " : ""
                if streamMetrics.bytesPerSecond >= 1024 {
                    return prefix + String(format: "%.1f KiB/s", Double(streamMetrics.bytesPerSecond) / 1024)
                }
                if streamMetrics.bytesPerSecond >= 16 {
                    return prefix + "\(streamMetrics.bytesPerSecond) B/s"
                }
                if let first = streamMetrics.firstTokenMs {
                    return prefix + String(format: "首响 %.1fs", Double(first) / 1000)
                }
                return prefix.isEmpty ? "等待首响" : "思考中…"
            }
        }
        if let rate = metrics?.tokensPerSecond {
            return String(format: "均 %.1f tok/s", rate)
        }
        return "速率 —"
    }

    private var contextTokens: Int? {
        metrics?.latestRequestInputTokens
    }

    private var contextRatio: Double {
        guard let tokens = contextTokens, tokens > 0 else { return 0 }
        return min(1.0, Double(tokens) / inferredContextWindowTokens)
    }

    private var contextRingColor: Color {
        if contextRatio >= 0.92 { return DS.Color.statusDanger }
        if contextRatio >= 0.78 { return DS.Color.statusWarning }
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
        if running, streamMetrics.bytesPerSecond >= 1024 {
            values.append(String(format: "当前输出速率 %.1f KiB/s", Double(streamMetrics.bytesPerSecond) / 1024))
        } else if running, streamMetrics.bytesPerSecond >= 16 {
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
                        .fill(phaseDotColor)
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
