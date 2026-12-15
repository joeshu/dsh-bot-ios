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
            ForEach(blocks.indices, id: \.self) { index in
                let block = blocks[index]
                DSMarkdownText(block, compactSpacing: false).equatable()
            }
        }
    }
}

private struct StreamingTextSegmentCard: View, Equatable {
    @ObservedObject private var typography = DSTypographySettings.shared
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
    var onSelectGeneratedText: ((String) -> Void)? = nil
    @Environment(\.isPrivateSession) private var isPrivateSession
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var copiedLiveCode = false
    @AppStorage("dsbot.chat.wrapCode") private var wrapLiveCode = false
    @State private var codeCopyGeneration = UUID()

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
        if !DSMarkdownText.mayContainInlineMarkdown(raw) {
            return Text(verbatim: raw)
        }
        if !isComplete && raw.utf8.count > StreamingMarkdownPresentation.maxInlineParseBytes {
            return Text(verbatim: raw)
        }
        let markdownInput = isComplete ? raw : Self.stabilizeUnclosedInlineMarkdown(raw)
        if let attr = try? AttributedString(
            markdown: markdownInput,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(DSMarkdownText.styleInlineMarkdown(attr, typography: typography))
        }
        return Text(raw)
    }

    @ViewBuilder
    private func liveCodeSelectableText(_ text: Text, wrap: Bool) -> some View {
        if isComplete {
            text
                .font(typography.codeBlockFont)
                .lineSpacing(1)
                .fixedSize(horizontal: !wrap, vertical: true)
                .frame(maxWidth: wrap ? .infinity : nil, alignment: .leading)
                .textSelection(.enabled)
        } else {
            text
                .font(typography.codeBlockFont)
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

    // Only commit complete table rows. A partially received row must not resize earlier cells.
    private var tableTail: (complete: String, pending: String)? {
        guard !controlTextFiltered, liveTail.utf8.count <= 32_768,
              liveTail.utf8.prefix(256).contains(124),
              let first = liveTail.firstIndex(of: "\n"), let last = liveTail.lastIndex(of: "\n"),
              first < last, liveTail[..<first].contains("|"),
              !liveTail[..<first].contains("```"), !liveTail[..<first].contains("~~~") else { return nil }
        let rest = liveTail[liveTail.index(after: first)...]
        guard let second = rest.firstIndex(of: "\n"),
              DSMarkdownText.isTableSeparator(String(rest[..<second])) else { return nil }
        return (String(liveTail[..<last]), String(liveTail[liveTail.index(after: last)...]))
    }

    @ViewBuilder
    private var evolvingTail: some View {
        switch controlTextFiltered ? StreamingMarkdownPresentation.Tail.plain(liveTail)
                                   : StreamingMarkdownPresentation.classify(liveTail) {
        case .inline(let text):
            if isComplete {
                inlineMarkdownText(text)
                    .font(typography.chatBodyFont)
                    .lineSpacing(typography.lineSpacing)
                    .textSelection(.enabled)
            } else {
                inlineMarkdownText(text)
                    .font(typography.chatBodyFont)
                    .lineSpacing(typography.lineSpacing)
            }
        case .plain(let text):
            if isComplete {
                Text(verbatim: text)
                    .font(typography.chatBodyFont)
                    .lineSpacing(typography.lineSpacing)
                    .textSelection(.enabled)
            } else {
                Text(verbatim: text)
                    .font(typography.chatBodyFont)
                    .lineSpacing(typography.lineSpacing)
            }
        case .code(let code):
            // Keep the code shell and actions stable while the bounded preview grows.
            let codeLines = code.body.isEmpty ? [] : code.body.components(separatedBy: .newlines)
            let lineCount = max(1, codeLines.count)
            let endLine = code.startLine + lineCount - 1
            let gutterNumbers = Self.cachedGutterNumbers(startLine: code.startLine, lineCount: lineCount)
            let headerLayout = dynamicType.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: DS.Space.xs))
            VStack(alignment: .leading, spacing: 6) {
                headerLayout {
                    VStack(alignment: .leading, spacing: 2) {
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
                            .lineLimit(1)
                    }
                    .foregroundStyle(DS.Color.inkSecondary)
                        Text(code.hasOmittedPrefix
                             ? (code.hasExactLineNumbers ? "· 第 \(code.startLine)–\(endLine) 行" : "· 最近 \(lineCount) 行")
                             : (isComplete ? "· \(lineCount) 行" : "· \(lineCount) 行 · 生成中"))
                            .font(DS.Font.microBadge)
                            .foregroundStyle(isComplete ? DS.Color.inkTertiary : DS.Color.statusRunning)
                            .lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !code.body.isEmpty {
                        HStack(spacing: 0) {
                        Button {
                            wrapLiveCode.toggle()
                            DSHaptics.impact(.light)
                        } label: {
                            Image(systemName: "text.word.spacing")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(wrapLiveCode ? DS.Color.accent : DS.Color.inkSecondary)
                                .frame(minWidth: 32, minHeight: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(wrapLiveCode ? "关闭自动换行" : "开启自动换行")
                        .accessibilityLabel(wrapLiveCode ? "关闭代码自动换行" : "开启代码自动换行")

                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = StreamingMarkdownPresentation.fullCodeBody(in: liveTail) ?? code.body
                            #endif
                            DSHaptics.impact(.light)
                            copiedLiveCode = true
                            codeCopyGeneration = UUID()
                        } label: {
                            Label(
                                "复制",
                                systemImage: copiedLiveCode ? "checkmark" : "doc.on.doc"
                            )
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(copiedLiveCode ? DS.Color.statusSuccess : DS.Color.accent)
                            .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(copiedLiveCode ? "已复制完整代码" : "复制完整代码")
                        .accessibilityHint(code.hasOmittedPrefix ? "包含预览中省略的前段" : "")
                        }
                    }
                }
                .frame(minHeight: 28)
                Divider().opacity(0.45)
                if !code.body.isEmpty {
                    let baseCodeText: Text = (!isPrivateSession && code.body.utf8.count <= 16_384)
                        ? Text(DSMarkdownText.highlightedLiveCode(codeLines, lang: code.language, useSharedCache: true))
                        : Text(verbatim: code.body)
                    let renderedCodeText = baseCodeText
                    if wrapLiveCode {
                        liveCodeSelectableText(renderedCodeText, wrap: true)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 8) {
                                if code.hasExactLineNumbers {
                                Text(verbatim: gutterNumbers)
                                    .font(typography.codeBlockFont)
                                    .lineSpacing(1)
                                    .foregroundStyle(.tertiary)
                                    .multilineTextAlignment(.trailing)
                                    .frame(minWidth: 22, alignment: .trailing)
                                    .accessibilityHidden(true)
                                }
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
        VStack(alignment: .leading, spacing: 6) {
            if !stableBlocks.isEmpty {
                StableMarkdownBlocksView(blocks: stableBlocks).equatable()
            }
            if !liveTail.isEmpty {
                Group {
                    if let table = tableTail {
                        DSMarkdownText(table.complete).equatable()
                        if !table.pending.isEmpty {
                            Text(verbatim: table.pending).font(typography.chatBodyFont)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        evolvingTail
                    }
                }
                    .foregroundStyle(DS.Color.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        #if canImport(UIKit)
        .contextMenu {
            if onSelectToSteer != nil, hasSelectableText {
                Button {
                    let segment = segmentTextProvider().trimmingCharacters(in: .whitespacesAndNewlines)
                    let snippet = String(segment.prefix(120))
                    if !snippet.isEmpty { onSelectToSteer?(snippet) }
                    DSHaptics.impact(.soft)
                } label: {
                    Label("引用本段开头", systemImage: "arrow.triangle.turn.up.right.circle")
                }
            }
            if let onSelectGeneratedText {
                Button {
                    onSelectGeneratedText(segmentTextProvider())
                } label: {
                    Label("选取已生成文字", systemImage: "text.cursor")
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
        .task(id: codeCopyGeneration) {
            guard copiedLiveCode else { return }
            do { try await Task.sleep(nanoseconds: 2_000_000_000) }
            catch { return }
            copiedLiveCode = false
        }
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

private struct ChatProvisionalTimelineGroup: Identifiable {
    let id: String
    let segments: [StreamingSegment]
}

public struct StreamingTurnRow: View, Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.botName == rhs.botName
            && lhs.liveStream === rhs.liveStream
            && lhs.activeTurnActivities == rhs.activeTurnActivities
            && lhs.focusedToolRowID == rhs.focusedToolRowID
            && lhs.toolFocusRequest == rhs.toolFocusRequest
            && lhs.showsBotIdentity == rhs.showsBotIdentity
            && lhs.hasRunningTurnToolInTimeline == rhs.hasRunningTurnToolInTimeline
            && lhs.awaitingRetry == rhs.awaitingRetry
            && lhs.foldProcessDuringStreaming == rhs.foldProcessDuringStreaming
    }

    let botName: String
    @ObservedObject var liveStream: StreamingTurnState
    let activeTurnActivities: [DSHToolActivity]
    private let indexedActivities: [String: DSHToolActivity]
    private let activityFingerprint: Int
    let focusedToolRowID: String?
    let toolFocusRequest: UUID?
    let showsBotIdentity: Bool
    let hasRunningTurnToolInTimeline: Bool
    let awaitingRetry: Bool
    let foldProcessDuringStreaming: Bool
    let onViewToolFull: ((DSHToolActivity) -> Void)?
    let onOpenFile: ((String) -> Void)?
    let onSelectToSteer: ((String) -> Void)?
    let onSelectGeneratedText: ((String) -> Void)?
    let onOpenThinking: ((ChatThinkingReaderSnapshot) -> Void)?
    let onStreamGrowth: () -> Void

    @State private var expandedStreamingWorklog: Bool = false
    @State private var manualFoldInCurrentTurn: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var typography = DSTypographySettings.shared

    public init(
        botName: String,
        liveStream: StreamingTurnState,
        activeTurnActivities: [DSHToolActivity] = [],
        focusedToolRowID: String? = nil,
        toolFocusRequest: UUID? = nil,
        showsBotIdentity: Bool = true,
        hasRunningTurnToolInTimeline: Bool = false,
        awaitingRetry: Bool = false,
        foldProcessDuringStreaming: Bool = false,
        onViewToolFull: ((DSHToolActivity) -> Void)? = nil,
        onOpenFile: ((String) -> Void)? = nil,
        onSelectToSteer: ((String) -> Void)? = nil,
        onSelectGeneratedText: ((String) -> Void)? = nil,
        onOpenThinking: ((ChatThinkingReaderSnapshot) -> Void)? = nil,
        onStreamGrowth: @escaping () -> Void
    ) {
        self.botName = botName
        self.liveStream = liveStream
        self.activeTurnActivities = activeTurnActivities
        self.indexedActivities = Dictionary(activeTurnActivities.lazy.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        self.activityFingerprint = Self.fingerprint(activeTurnActivities)
        self.focusedToolRowID = focusedToolRowID
        self.toolFocusRequest = toolFocusRequest
        self.showsBotIdentity = showsBotIdentity
        self.hasRunningTurnToolInTimeline = hasRunningTurnToolInTimeline
        self.awaitingRetry = awaitingRetry
        self.foldProcessDuringStreaming = foldProcessDuringStreaming
        self.onViewToolFull = onViewToolFull
        self.onOpenFile = onOpenFile
        self.onSelectToSteer = onSelectToSteer
        self.onSelectGeneratedText = onSelectGeneratedText
        self.onOpenThinking = onOpenThinking
        self.onStreamGrowth = onStreamGrowth
    }

    private var activeTurnActivityFingerprint: Int { activityFingerprint }

    private static func fingerprint(_ activeTurnActivities: [DSHToolActivity]) -> Int {
        var hasher = Hasher()
        hasher.combine(activeTurnActivities.count)
        for item in activeTurnActivities {
            hasher.combine(item.id)
            hasher.combine(item.phase)
        }
        return hasher.finalize()
    }

    private func groupSegments(_ segments: [StreamingSegment]) -> [ChatProvisionalTimelineGroup] {
        var groups: [ChatProvisionalTimelineGroup] = []
        var pendingModelSegments: [StreamingSegment] = []
        for segment in segments {
            if case .toolGroup = segment.kind {
                if let first = pendingModelSegments.first {
                    groups.append(.init(id: first.id, segments: pendingModelSegments))
                    pendingModelSegments.removeAll(keepingCapacity: true)
                }
                groups.append(.init(id: segment.id, segments: [segment]))
            } else {
                pendingModelSegments.append(segment)
            }
        }
        if let first = pendingModelSegments.first {
            groups.append(.init(id: first.id, segments: pendingModelSegments))
        }
        return groups
    }

    private var streamingWorklogSplit: (folded: [StreamingSegment], live: [StreamingSegment]) {
        Self.splitStreamingWorklog(
            segments: liveStream.segments,
            activitiesByID: indexedActivities,
            enabled: foldProcessDuringStreaming || manualFoldInCurrentTurn
        )
    }

    private var manualFoldableStepCount: Int {
        guard !foldProcessDuringStreaming && !manualFoldInCurrentTurn else { return 0 }
        return Self.splitStreamingWorklog(
            segments: liveStream.segments,
            activitiesByID: indexedActivities,
            enabled: true
        ).folded.count
    }

    private var groupedTimelineSegments: [ChatProvisionalTimelineGroup] {
        groupSegments(streamingWorklogSplit.live)
    }

    /// Splits leading completed thinking/tool segments into a collapsible worklog prefix
    /// when `foldProcessDuringStreaming` is enabled and at least 4 completed intermediate
    /// steps precede the active frontier.
    static func splitStreamingWorklog(
        segments: [StreamingSegment],
        activitiesByID: [String: DSHToolActivity],
        enabled: Bool,
        minimumSteps: Int = 4,
        keepTrailingCount: Int = 2
    ) -> (folded: [StreamingSegment], live: [StreamingSegment]) {
        guard enabled, segments.count > minimumSteps else { return ([], segments) }
        let maxFoldableCount = max(0, segments.count - keepTrailingCount)
        var foldablePrefix = 0
        prefixLoop: for segment in segments.prefix(maxFoldableCount) {
            switch segment.kind {
            case .thinking(_, let isComplete, _):
                if isComplete { foldablePrefix += 1 } else { break prefixLoop }
            case .toolGroup(let ids):
                let allSettled = !ids.isEmpty && ids.allSatisfy { id in
                    if let act = activitiesByID[id] { return act.phase != "started" }
                    return false
                }
                if allSettled { foldablePrefix += 1 } else { break prefixLoop }
            case .text:
                // Stop folding at the first visible assistant speech segment.
                break prefixLoop
            }
        }
        guard foldablePrefix >= minimumSteps else { return ([], segments) }
        return (Array(segments.prefix(foldablePrefix)), Array(segments.dropFirst(foldablePrefix)))
    }

    @ViewBuilder
    private func timelineGroupView(_ group: ChatProvisionalTimelineGroup,
                                   activitiesByID: [String: DSHToolActivity],
                                   hasMultipleTextSegments: Bool,
                                   focusedToolRowID: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(group.segments) { segment in
                segmentView(segment, activitiesByID: activitiesByID,
                            hasMultipleTextSegments: hasMultipleTextSegments,
                            focusedToolRowID: focusedToolRowID)
            }
        }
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
    private func segmentView(_ segment: StreamingSegment, activitiesByID: [String: DSHToolActivity],
                             hasMultipleTextSegments: Bool, focusedToolRowID: String?) -> some View {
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
                contentCharacterCount: segment.characterCount,
                possibleRepetition: segment.possibleRepetition,
                onOpenReader: onOpenThinking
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
                    onSelectToSteer: onSelectToSteer,
                    onSelectGeneratedText: onSelectGeneratedText
                )
                .equatable()
            }
        case .toolGroup(let callIds):
            LiveToolGroup(
                ids: callIds, receipts: activitiesByID, session: liveStream.sessionId ?? "",
                isTailSegment: segment.id == liveStream.segments.last?.id,
                focus: focusedToolRowID, request: toolFocusRequest, open: onViewToolFull, openFile: onOpenFile
            ).equatable()
        }
    }

    // A token flush changes the observed stream, not the tool receipts. Compare revisions
    // before reconstructing groups or inspecting large arguments and results.
    private struct LiveToolGroup: View, Equatable {
        let ids: [String]
        let receipts: [String: DSHToolActivity]
        let session: String
        let isTailSegment: Bool
        let focus: String?
        let request: UUID?
        let open: ((DSHToolActivity) -> Void)?
        let openFile: ((String) -> Void)?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.ids == rhs.ids && lhs.session == rhs.session &&
            lhs.isTailSegment == rhs.isTailSegment &&
            lhs.focus == rhs.focus &&
            lhs.request == rhs.request && (lhs.open == nil) == (rhs.open == nil) &&
            (lhs.openFile == nil) == (rhs.openFile == nil) &&
            lhs.ids.allSatisfy { id in
                let old = lhs.receipts[id]
                let new = rhs.receipts[id]
                return old?.presentationRevision == new?.presentationRevision &&
                    old?.timestamp == new?.timestamp && old?.startedAt == new?.startedAt &&
                    old?.finishedAt == new?.finishedAt && old?.sequence == new?.sequence &&
                    old?.callSequence == new?.callSequence
            }
        }

        var body: some View {
            let items = ids.compactMap { receipts[$0] }
            let groups = ChatTranscriptProjection.groupReceipts(items)
            ForEach(groups) { group in
                ChatParallelToolClusterView(
                    activities: group.items, sessionID: session, isCurrentTurn: true,
                    autoExpandFailure: isTailSegment && group.id == groups.last?.id,
                    focusedToolRowID: focus, toolFocusRequest: request,
                    onOpen: { activity in open?(activity) }, onOpenFile: openFile
                )
                .equatable()
                .transaction { $0.animation = nil }
            }
        }
    }

    private var isToolPhase: Bool {
        switch liveStream.phase {
        case .preparingTool, .toolRunning: return true
        default: return false
        }
    }

    private var activeToolTitle: String? {
        switch liveStream.phase {
        case .preparingTool(let name, _), .toolRunning(let name):
            return liveStream.liveToolSummary ?? ToolIntentPresenter.localizedToolBadge(for: name).label
        default:
            return nil
        }
    }

    private var provisionalTimeline: some View {
        let hasMultipleTextSegments = liveStream.textSegmentCount > 1
        let activitiesByID = indexedActivities
        return VStack(alignment: .leading, spacing: CGFloat(typography.processCardSpacing)) {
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
                let foldedSegments = streamingWorklogSplit.folded
                if !foldedSegments.isEmpty {
                    streamingWorklogSection(
                        foldedSegments: foldedSegments,
                        activitiesByID: activitiesByID,
                        hasMultipleTextSegments: hasMultipleTextSegments,
                        focusedToolRowID: focusedToolRowID
                    )
                } else if manualFoldableStepCount >= 4 {
                    let foldable = manualFoldableStepCount
                    Button {
                        DSHaptics.impact(.soft)
                        withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                            manualFoldInCurrentTurn = true
                            expandedStreamingWorklog = false
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "rectangle.compress.vertical")
                                .font(.system(size: 10, weight: .semibold))
                            Text("收起已完成前序 \(foldable) 步")
                                .conversationFont(.streamToolTitle)
                        }
                        .foregroundStyle(DS.Color.inkSecondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: CGFloat(typography.processCardHeight))
                        .background(DS.Color.surface.opacity(0.65), in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.Color.hairline.opacity(0.75), lineWidth: DS.Border.hairline))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起本轮已完成的 \(foldable) 步思考与工具")
                }
                ForEach(groupedTimelineSegments) { group in
                    timelineGroupView(group, activitiesByID: activitiesByID,
                                      hasMultipleTextSegments: hasMultipleTextSegments,
                                      focusedToolRowID: focusedToolRowID)
                }
                .animation(nil, value: liveStream.contentByteCount)
                .animation(nil, value: liveStream.reasoningByteCount)
            }

            if !awaitingRetry {
                let hasActiveTextOrThinking = liveStream.segments.last.map { segment in
                    switch segment.kind {
                    case .thinking(_, false, _): return true
                    case .text(_, _, _, false): return segment.hasVisibleCharacters
                    default: return false
                    }
                } ?? false
                let runningReceiptIsVisible = hasRunningTurnToolInTimeline || activitiesByID.values.contains { $0.phase == "started" }
                switch liveStream.phase {
                case .awaitingApproval, .cancelling:
                    EmptyView()
                case .toolRunning where runningReceiptIsVisible,
                     .preparingTool where runningReceiptIsVisible,
                     .connecting where runningReceiptIsVisible:
                    EmptyView()
                default:
                    ChatStreamStatusRow(
                        phase: liveStream.phase,
                        lastProgressDate: liveStream.lastProgressDate,
                        startedAt: liveStream.phaseStartedAt,
                        resumed: liveStream.hasCommittedStepInTurn,
                        showsActivePhase: !hasActiveTextOrThinking || isToolPhase,
                        toolTitle: activeToolTitle,
                        onBecomeVisible: onStreamGrowth
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        .onChange(of: liveStream.turnId) { _ in
            manualFoldInCurrentTurn = false
            expandedStreamingWorklog = false
        }
    }

    @ViewBuilder
    private func streamingWorklogSection(
        foldedSegments: [StreamingSegment],
        activitiesByID: [String: DSHToolActivity],
        hasMultipleTextSegments: Bool,
        focusedToolRowID: String?
    ) -> some View {
        let thinkingCount = foldedSegments.reduce(0) { acc, seg in
            if case .thinking = seg.kind { return acc + 1 }
            return acc
        }
        let toolCount = foldedSegments.reduce(0) { acc, seg in
            if case .toolGroup(let ids) = seg.kind { return acc + ids.count }
            return acc
        }
        let summaryParts: [String] = {
            var p: [String] = []
            if thinkingCount > 0 { p.append("思考 \(thinkingCount)") }
            if toolCount > 0 { p.append("工具 \(toolCount)") }
            return p
        }()
        let title = summaryParts.isEmpty
            ? "已完成前序 \(foldedSegments.count) 步"
            : "已完成前序 \(summaryParts.joined(separator: " · "))"

        VStack(alignment: .leading, spacing: 3) {
            Button {
                DSHaptics.impact(.soft)
                withAnimation(reduceMotion ? nil : DS.Motion.micro) {
                    expandedStreamingWorklog.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checklist.checked")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(DS.Color.inkSecondary)
                        .accessibilityHidden(true)
                    Text(title)
                        .conversationFont(.streamToolTitle)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: expandedStreamingWorklog ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(DS.Color.inkTertiary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: CGFloat(typography.processCardHeight))
                .background(DS.Color.surface.opacity(0.7), in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Color.hairline.opacity(0.8), lineWidth: DS.Border.hairline))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title)，\(expandedStreamingWorklog ? "点按收起" : "点按展开")")

            if expandedStreamingWorklog {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(DS.Color.hairline)
                        .frame(width: 1.5)
                        .padding(.leading, 8)
                        .padding(.vertical, 2)
                    VStack(alignment: .leading, spacing: CGFloat(typography.processCardSpacing)) {
                        ForEach(groupSegments(foldedSegments)) { group in
                            timelineGroupView(group, activitiesByID: activitiesByID,
                                              hasMultipleTextSegments: hasMultipleTextSegments,
                                              focusedToolRowID: focusedToolRowID)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 2)
                .transition(.opacity)
            }
        }
    }
}


private struct ChatStreamStatusRow: View {
    let phase: StreamTurnPhase
    let lastProgressDate: Date
    let startedAt: Date
    let resumed: Bool
    let showsActivePhase: Bool
    let toolTitle: String?
    let onBecomeVisible: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        ChatActivityClockView { now in
            if let status = ChatStreamStatusPresentation.resolve(
                phase: phase,
                silentSeconds: Int(now.timeIntervalSince(lastProgressDate)),
                elapsedSeconds: Int(now.timeIntervalSince(startedAt)),
                resumed: resumed,
                showsActivePhase: showsActivePhase,
                toolTitle: toolTitle
            ) {
                let layout = dynamicType.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xxs))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                layout {
                    Label {
                        Text(status.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
                    } icon: {
                        Circle()
                            .fill(status.isDelayed ? DS.Color.statusWarning : DS.Color.statusRunning)
                            .frame(width: 6, height: 6)
                    }
                    if let detail = status.detail {
                        Text(detail)
                            .font(.system(size: 10.5, weight: .regular).monospacedDigit())
                            .foregroundStyle(DS.Color.inkTertiary)
                    }
                }
                .foregroundStyle(status.isDelayed ? DS.Color.statusWarning : DS.Color.inkSecondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 24)
                .background(
                    (status.isDelayed ? DS.Color.statusWarning.opacity(0.08) : DS.Color.surface.opacity(0.72)),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        status.isDelayed ? DS.Color.statusWarning.opacity(0.30) : DS.Color.hairline.opacity(0.8),
                        lineWidth: DS.Border.hairline
                    )
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([status.title, status.detail].compactMap { $0 }.joined(separator: "，"))
                .transaction { $0.animation = nil }
                .onAppear(perform: onBecomeVisible)
            }
        }
    }
}

/// DesignSystem 4.0 Thumb-Zone Bottom Approval & Question Dock.
/// Anchored directly above the composer so readers inspecting history can approve/deny
/// without scrolling the transcript or losing context. Zero height when idle.

/// Show measured telemetry or an active phase as a fixed-height 22pt integrated strip
/// so starting/stopping a turn never causes a 44pt composer height jump.
struct ChatSessionMetricsButton: View {
    @ObservedObject var streamMetrics: StreamingTurnState.LiveMetrics
    let metrics: SessionLiveTelemetry?
    let running: Bool
    var awaitingRetry: Bool = false
    let onOpen: () -> Void
    var jumpTitle: String? = nil
    var onJumpToLatest: (() -> Void)? = nil
    var showInlineJump: Bool = true

    private var phaseDotColor: Color {
        guard running && !awaitingRetry else { return DS.Color.inkTertiary.opacity(0.45) }
        switch streamMetrics.phase {
        case .thinking: return DS.Color.statusThinking
        case .awaitingApproval, .cancelling: return DS.Color.statusWarning
        case .connecting, .preparingTool, .toolRunning, .generating: return DS.Color.statusRunning
        }
    }

    private var rateLabel: String {
        if running && !awaitingRetry {
            switch streamMetrics.phase {
            case .cancelling: return "正在停止"
            case .awaitingApproval: return "等待审批"
            case .preparingTool: return "准备工具"
            case .toolRunning: return "执行工具"
            case .thinking, .generating, .connecting: break
            }
            if streamMetrics.bytesPerSecond >= 1024 {
                return String(format: "实时 %.1f KiB/s", Double(streamMetrics.bytesPerSecond) / 1024)
            }
            if streamMetrics.bytesPerSecond >= 16 { return "实时 \(streamMetrics.bytesPerSecond) B/s" }
            if let first = streamMetrics.firstTokenMs {
                return String(format: "首响 %.1fs", Double(first) / 1000)
            }
            return "等待首字"
        }
        if let rate = metrics?.tokensPerSecond { return String(format: "会话均速 %.1f tok/s", rate) }
        return "会话统计"
    }

    private var hasRate: Bool {
        (running && !awaitingRetry)
            || metrics?.tokensPerSecond != nil
    }

    private var hasCache: Bool { (metrics?.cacheHitPercent ?? 0) > 0 }

    private var hasVisibleMetrics: Bool {
        (running && (hasRate || contextTokens != nil || hasCache))
            || contextTokens != nil
            || hasCache
    }

    private var contextTokens: Int? {
        metrics?.latestRequestInputTokens
    }

    private var isHighContextFootprint: Bool {
        (contextTokens ?? 0) >= 96_000
    }

    private var contextLabel: String {
        if let input = contextTokens {
            return "上下文 \(Self.compactCount(input))"
        }
        return "上下文"
    }

    private var accessibleSummary: String {
        var values: [String] = []
        if hasRate { values.append(rateLabel) }
        if let input = contextTokens {
            values.append("最近一次上下文输入 \(input.formatted()) tokens")
        }
        if let hit = metrics?.cacheHitPercent, hit > 0 { values.append("缓存命中 \(hit)%") }
        return values.joined(separator: "，")
    }

    private static func compactCount(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000) }
        return count.formatted()
    }

    @ViewBuilder
    private func metricLabels(showRate: Bool, showCache: Bool) -> some View {
        if showRate && hasRate && (running || contextTokens == nil) {
            HStack(spacing: 4) {
                Circle().fill(phaseDotColor).frame(width: 5, height: 5).accessibilityHidden(true)
                Text(rateLabel)
            }
        }
        if contextTokens != nil {
            Label(contextLabel, systemImage: "text.alignleft")
                .foregroundStyle(isHighContextFootprint ? DS.Color.statusWarning : DS.Color.inkSecondary)
        }
        if showCache, let hit = metrics?.cacheHitPercent, hit > 0 {
            Text("缓存 \(hit)%")
        }
    }

    private var metricsButton: some View {
        Button(action: onOpen) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.sm) {
                    metricLabels(showRate: true, showCache: true)
                }.fixedSize()
                HStack(spacing: DS.Space.sm) {
                    metricLabels(showRate: true, showCache: false)
                }.fixedSize()
                HStack(spacing: DS.Space.xs) {
                    metricLabels(showRate: contextTokens == nil, showCache: false)
                }.fixedSize()
            }
            .font(DS.Font.metaMono)
            .foregroundStyle(DS.Color.inkTertiary)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibleSummary)
        .accessibilityHint("查看上下文用量、缓存命中和速度明细")
    }

    @ViewBuilder
    private var jumpButton: some View {
        if showInlineJump, let onJumpToLatest, let jumpTitle {
            Button(action: onJumpToLatest) {
                HStack(spacing: 4) {
                    if running {
                        Circle().fill(DS.Color.statusRunning).frame(width: 5, height: 5)
                    }
                    Image(systemName: "arrow.down")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(DS.Color.accent)
                .padding(.horizontal, 8)
                .frame(minHeight: 22)
                .background(DS.Color.accentSoft, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(DSPressableButtonStyle())
            .accessibilityLabel(jumpTitle)
            .accessibilityHint("跳到底部并继续跟随新回复")
        }
    }

    var body: some View {
        let showsJump = showInlineJump && jumpTitle != nil && onJumpToLatest != nil
        if hasVisibleMetrics || showsJump {
            HStack(spacing: 4) {
                if hasVisibleMetrics { metricsButton }
                else { Spacer(minLength: 0) }
                jumpButton
            }
            .padding(.horizontal, 4)
            .padding(.top, 1)
        }
    }
}
