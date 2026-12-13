import Foundation

/// Presentation-only helpers. The turn's original text is kept intact for copying and history.
enum StreamingMarkdownPresentation {
    struct CodeTail: Equatable {
        let language: String
        let body: String
        let hasOmittedPrefix: Bool
        let startLine: Int
        let hasExactLineNumbers: Bool

        init(language: String, body: String, hasOmittedPrefix: Bool = false, startLine: Int = 1,
             hasExactLineNumbers: Bool = true) {
            self.language = language
            self.body = body
            self.hasOmittedPrefix = hasOmittedPrefix
            self.startLine = startLine
            self.hasExactLineNumbers = hasExactLineNumbers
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
        // Avoid walking a megabyte of unbroken prose just to rule out a fence.
        let prefix = text.utf8.prefix(4).drop(while: { $0 == 32 || $0 == 9 })
        guard prefix.first == 96 || prefix.first == 126 else {
            return text.utf8.count <= maxInlineParseBytes ? .inline(text) : .plain(text)
        }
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
                            startLine: preview.startLine,
                            hasExactLineNumbers: preview.hasExactLineNumbers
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

    /// Called on explicit copy, independently of the bounded live preview. Keep
    /// every code byte, including indentation and line endings before a closing
    /// fence; a shorter fence or one with trailing content is still code.
    static func fullCodeBody(in text: String) -> String? {
        func line(in source: Substring) -> (body: Substring, next: String.Index?) {
            let scalars = source.unicodeScalars
            guard let end = scalars.firstIndex(where: { $0.value == 10 || $0.value == 13 }) else {
                return (source, nil)
            }
            var next = scalars.index(after: end)
            if scalars[end].value == 13, next < scalars.endIndex, scalars[next].value == 10 {
                next = scalars.index(after: next)
            }
            return (source[..<end], next)
        }

        let opening = line(in: text[...])
        let indentation = opening.body.prefix(while: { $0 == " " }).count
        guard indentation <= 3 else { return nil }
        let header = opening.body.dropFirst(indentation)
        guard let marker = header.first, marker == "`" || marker == "~" else { return nil }
        let fenceLength = header.prefix(while: { $0 == marker }).count
        guard fenceLength >= 3 else { return nil }
        let info = header.dropFirst(fenceLength)
        guard marker != "`" || !info.contains("`") else { return nil }
        guard let bodyStart = opening.next else { return "" }

        var cursor = bodyStart
        while cursor < text.endIndex {
            let current = line(in: text[cursor...])
            let spaces = current.body.prefix(while: { $0 == " " }).count
            if spaces <= 3 {
                let candidate = current.body.dropFirst(spaces)
                let count = candidate.prefix(while: { $0 == marker }).count
                if count >= fenceLength,
                   candidate.dropFirst(count).allSatisfy({ $0 == " " || $0 == "\t" }) {
                    return String(text[bodyStart..<cursor])
                }
            }
            guard let next = current.next else { break }
            cursor = next
        }
        return String(text[bodyStart...])
    }

    private static func boundedCodePreview(_ body: Substring) -> (body: String, hasOmittedPrefix: Bool, startLine: Int, hasExactLineNumbers: Bool) {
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
        var hasExactLineNumbers = true
        if omitted {
            let prefixEnd = displayedSlice.first?.startIndex ?? previewStart
            let prefixUTF8 = body[..<prefixEnd].utf8
            // Bound the inspection itself: counting a giant omitted prefix
            // must not scan the complete source on every streaming delta.
            if prefixUTF8.prefix(64 * 1024 + 1).count <= 64 * 1024 {
                var newlines = 0
                for byte in prefixUTF8 where byte == 0x0A {
                    newlines += 1
                }
                startLine = newlines + 1
            } else {
                hasExactLineNumbers = false
            }
        }
        return (preview, omitted, startLine, hasExactLineNumbers)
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
