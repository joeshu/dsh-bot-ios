import Foundation

/// Presentation-only helpers. The turn's original text is kept intact for copying and history.
enum StreamingMarkdownPresentation {
    struct CodeTail: Equatable {
        let language: String
        let body: String
        let hasOmittedPrefix: Bool
        let startLine: Int

        init(language: String, body: String, hasOmittedPrefix: Bool = false, startLine: Int = 1) {
            self.language = language
            self.body = body
            self.hasOmittedPrefix = hasOmittedPrefix
            self.startLine = startLine
        }
    }

    enum Tail: Equatable {
        case inline(String)
        case plain(String)
        case code(CodeTail)
    }

    static let maxInlineParseBytes = 4_096
    private static let maxLiveCodePreviewCharacters = 4_000
    private static let maxLiveCodePreviewLines = 36

    static func classify(_ text: String) -> Tail {
        // A stable fence is rendered by the Markdown renderer. Here a fence at
        // the head of the tail may still be open, including split opener tokens.
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        if let opening = lines.first {
            let header = opening.trimmingCharacters(in: .whitespaces)
            if let marker = header.first, marker == "`" || marker == "~" {
                let count = header.prefix(while: { $0 == marker }).count
                if count >= 3 {
                    let info = header.dropFirst(count)
                    if marker != "`" || !info.contains("`") {
                        let hint = info.split(whereSeparator: \.isWhitespace).first ?? ""
                        let body = lines.count == 2 ? lines[1] : ""
                        let preview = boundedCodePreview(body)
                        return .code(.init(
                            language: String(hint.prefix(24)),
                            body: preview.body,
                            hasOmittedPrefix: preview.hasOmittedPrefix,
                            startLine: preview.startLine
                        ))
                    }
                }
            }
        }
        // Keep long unfinished paragraphs/tables selectable without reparsing
        // all of their inline Markdown on every delta; only the live code view
        // above uses a bounded preview while the complete source stays intact.
        return text.utf8.count <= maxInlineParseBytes ? .inline(text) : .plain(text)
    }

    private static func boundedCodePreview(_ body: Substring) -> (body: String, hasOmittedPrefix: Bool, startLine: Int) {
        let suffix = body.suffix(maxLiveCodePreviewCharacters)
        var omitted = suffix.startIndex != body.startIndex
        var previewStart = suffix.startIndex
        if omitted, let firstLineBreak = suffix.firstIndex(of: "\n") {
            previewStart = suffix.index(after: firstLineBreak)
        }

        let lines = body[previewStart...].split(separator: "\n", omittingEmptySubsequences: false)
        let displayedSlice: ArraySlice<Substring>
        if lines.count > maxLiveCodePreviewLines {
            omitted = true
            displayedSlice = lines.suffix(maxLiveCodePreviewLines)
        } else {
            displayedSlice = lines[...]
        }

        let preview = displayedSlice.joined(separator: "\n")
        var startLine = 1
        if omitted {
            let prefixEnd = displayedSlice.first?.startIndex ?? previewStart
            let prefixUTF8 = body[..<prefixEnd].utf8
            if prefixUTF8.count <= 64 * 1024 {
                var newlines = 0
                for byte in prefixUTF8 where byte == 0x0A {
                    newlines += 1
                }
                startLine = newlines + 1
            } else {
                startLine = max(1, lines.count - displayedSlice.count + 1)
            }
        }
        return (preview, omitted, startLine)
    }

    /// CRLF can arrive across two separate deltas. Normalize only the render
    /// stream and skip the LF already represented by the preceding CR.
    static func normalizeNewlines(_ delta: String, trailingCR: inout Bool) -> String {
        guard !delta.isEmpty else { return "" }
        let scalars = delta.unicodeScalars
        let skipLeadingLF = trailingCR && scalars.first?.value == 10
        trailingCR = scalars.last?.value == 13
        if !skipLeadingLF, !scalars.contains(where: { $0.value == 13 }) { return delta }
        let source = skipLeadingLF ? String(delta.dropFirst()) : delta
        return source.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }
}
