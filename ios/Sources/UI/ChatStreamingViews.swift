import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 2c. Isolated High-Frequency Streaming Turn Row

// Purely a presentation filter. No marker dispatches a skill or proves it ran.
enum DSChatControlText {
    static func assistantDisplay(_ raw: String, live: Bool = false) -> String {
        guard raw.contains("<skill") || raw.contains("</skill>") else { return raw }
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

private struct StreamingTextSegmentCard: View {
    let rawText: String
    let fullTurnText: String
    let stableBlocks: [String]
    let liveTail: String
    let isComplete: Bool
    let controlTextFiltered: Bool
    let phaseAccent: Color
    var onSelectToSteer: ((String) -> Void)? = nil

    private func inlineMarkdownText(_ raw: String) -> Text {
        let cursor = isComplete ? Text("") : Text(" ▎").foregroundColor(phaseAccent)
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
            inlineMarkdownText(text)
                .font(DSTypographySettings.shared.chatBodyFont)
                .lineSpacing(DSTypographySettings.shared.lineSpacing)
                .textSelection(.enabled)
        case .plain(let text):
            (Text(verbatim: text) + (isComplete ? Text("") : Text(" ▎").foregroundColor(phaseAccent)))
                .font(DSTypographySettings.shared.chatBodyFont)
                .lineSpacing(DSTypographySettings.shared.lineSpacing)
                .textSelection(.enabled)
        case .code(let code):
            // Zero-jump unified code shell matching DSMarkdownText.codeBlockView
            let lineCount = max(1, code.body.components(separatedBy: .newlines).count)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.caption2)
                        Text(code.language.isEmpty ? "CODE" : code.language.uppercased())
                            .font(.caption2.weight(.semibold))
                        Text("· \(lineCount) 行 · 生成中")
                            .font(DS.Font.microBadge)
                            .foregroundStyle(DS.Color.statusRunning)
                    }
                    .foregroundStyle(DS.Color.inkSecondary)
                    Spacer()
                }
                .frame(minHeight: 20)
                Divider().opacity(0.45)
                if !code.body.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(verbatim: code.body)
                            .font(DSTypographySettings.shared.codeBlockFont)
                            .lineSpacing(2)
                            .textSelection(.enabled)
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
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ForEach(stableBlocks.indices, id: \.self) { index in
                DSMarkdownText(stableBlocks[index]).equatable()
            }
            if !liveTail.isEmpty {
                evolvingTail
                    .foregroundStyle(DS.Color.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        #if canImport(UIKit)
        .contextMenu {
            if let onSelectToSteer, !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    let snippet = String(rawText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
                    onSelectToSteer(snippet)
                    DSHaptics.impact(.soft)
                } label: {
                    Label("引用此句插话", systemImage: "arrow.triangle.turn.up.right.circle")
                }
            }
            Button {
                UIPasteboard.general.string = rawText
                DSHaptics.impact(.light)
            } label: {
                Label("复制本段内容", systemImage: "doc.on.doc")
            }
            if fullTurnText != rawText && !fullTurnText.isEmpty {
                Button {
                    UIPasteboard.general.string = DSChatControlText.assistantDisplay(fullTurnText, live: !isComplete)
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
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                summary(elapsed: max(0, Int(context.date.timeIntervalSince(startedAt))))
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
    let activeTurnActivities: [DSHToolActivity]
    let showsOnlyPendingText: Bool
    let showsBotIdentity: Bool
    let onViewToolFull: ((DSHToolActivity) -> Void)?
    let onOpenFile: ((String) -> Void)?
    let onSelectToSteer: ((String) -> Void)?
    let onStreamGrowth: () -> Void

    @State private var lastProgressDate: Date = Date()

    public init(
        botName: String,
        liveStream: StreamingTurnState,
        activeTurnActivities: [DSHToolActivity] = [],
        showsOnlyPendingText: Bool = false,
        showsBotIdentity: Bool = true,
        onViewToolFull: ((DSHToolActivity) -> Void)? = nil,
        onOpenFile: ((String) -> Void)? = nil,
        onSelectToSteer: ((String) -> Void)? = nil,
        onStreamGrowth: @escaping () -> Void
    ) {
        self.botName = botName
        self.liveStream = liveStream
        self.activeTurnActivities = activeTurnActivities
        self.showsOnlyPendingText = showsOnlyPendingText
        self.showsBotIdentity = showsBotIdentity
        self.onViewToolFull = onViewToolFull
        self.onOpenFile = onOpenFile
        self.onSelectToSteer = onSelectToSteer
        self.onStreamGrowth = onStreamGrowth
    }

    private var phaseAccent: Color {
        switch liveStream.phase {
        case .thinking: return .indigo
        case .preparingTool, .toolRunning: return DS.Color.statusRunning
        case .awaitingApproval, .cancelling: return .orange
        case .connecting, .generating: return DS.Color.accent
        }
    }

    private var streamHeader: some View {
        ChatAssistantIdentity(name: botName, timestamp: liveStream.startedAt)
    }

    public var body: some View {
        if !showsOnlyPendingText || !liveStream.segments.isEmpty {
            provisionalTimeline
        }
    }

    @ViewBuilder
    private func segmentView(_ segment: StreamingSegment, activitiesByID: [String: DSHToolActivity]) -> some View {
        switch segment.kind {
        case .thinking(let text, let isComplete, let durationSeconds):
            ChatThinkingDisclosure(
                content: text,
                presentationID: liveStream.presentationID(for: segment),
                isComplete: isComplete,
                durationSeconds: durationSeconds,
                isCurrentTurn: true
            )
        case .text(let rawText, let blocks, let tail, let isComplete):
            let visible = DSChatControlText.assistantDisplay(rawText, live: !isComplete)
            if !visible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let filtered = visible != rawText
                StreamingTextSegmentCard(
                    rawText: visible,
                    fullTurnText: liveStream.content,
                    stableBlocks: filtered ? (isComplete ? [visible] : []) : blocks,
                    liveTail: filtered ? (isComplete ? "" : visible) : tail,
                    isComplete: isComplete,
                    controlTextFiltered: filtered,
                    phaseAccent: phaseAccent,
                    onSelectToSteer: onSelectToSteer
                )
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
            }
        }
    }

    private var provisionalTimeline: some View {
        let activitiesByID = Dictionary(activeTurnActivities.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return VStack(alignment: .leading, spacing: 9) {
            if let steer = liveStream.recentSteerNote, !steer.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("已插话引导：\(steer)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            }

            if showsBotIdentity { streamHeader }

            // Chronological interleaved timeline: thinking -> speech -> toolGroup -> thinking -> speech ...
            if !liveStream.segments.isEmpty {
                ForEach(liveStream.segments) { segment in
                    segmentView(segment, activitiesByID: activitiesByID)
                }
            }

            // Live tool draft / approval indicator appears at the chronological bottom where the next tool will run,
            // suppressed when an in-place running tool card is already visible in `segments`.
            let hasVisibleRunningToolCard: Bool = {
                guard case .toolRunning = liveStream.phase else { return false }
                return liveStream.segments.contains { segment in
                    guard case .toolGroup(let identifiers) = segment.kind else { return false }
                    return identifiers.contains { activitiesByID[$0]?.phase == "started" }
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
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(phaseAccent.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(phaseAccent.opacity(0.20), lineWidth: 0.65)
                )
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            }
            // Stall & Resume Clarity: isolated 1s timer only shown when >8s silent
            StreamStallNoticeRow(lastProgressDate: lastProgressDate)
        }
        .padding(.vertical, DS.Space.xs)
        .onChange(of: liveStream.contentByteCount) { _ in
            lastProgressDate = Date()
            onStreamGrowth()
        }
        .onChange(of: liveStream.reasoningByteCount) { _ in
            lastProgressDate = Date()
            onStreamGrowth()
        }
        .onChange(of: liveStream.segments.count) { _ in
            onStreamGrowth()
        }
        .onChange(of: liveStream.liveToolSummary) { _ in
            onStreamGrowth()
        }
        .onChange(of: activeTurnActivities.map { $0.id + ":" + $0.phase }) { _ in
            onStreamGrowth()
        }
    }
}


private struct StreamStallNoticeRow: View {
    let lastProgressDate: Date

    var body: some View {
        TimelineView(.periodic(from: lastProgressDate, by: 2)) { context in
            let silent = Int(context.date.timeIntervalSince(lastProgressDate))
            if silent >= 8 {
                HStack(spacing: DS.Space.xs) {
                    Circle()
                        .fill(DS.Color.statusWarning)
                        .frame(width: 5, height: 5)
                    Text(silent >= 20 ? "连接保持中 · 距上次响应 \(silent)s（可检查网络或停止）" : "等待模型响应 · \(silent)s")
                        .font(DS.Font.metaMono)
                        .foregroundStyle(DS.Color.inkTertiary)
                }
                .padding(.top, 2)
                .accessibilityLabel("已等待模型响应 \(silent) 秒")
            }
        }
    }
}

/// DesignSystem 4.0 Thumb-Zone Bottom Approval & Question Dock.
/// Anchored directly above the composer so readers inspecting history can approve/deny
/// without scrolling the transcript or losing context. Zero height when idle.
