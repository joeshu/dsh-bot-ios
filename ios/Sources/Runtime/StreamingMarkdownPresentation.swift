import Foundation

/// Presentation-only helpers. The turn's original text is kept intact for copying and history.
enum StreamingMarkdownPresentation {
    struct CodeTail: Equatable {
        let language: String
        let body: String
    }

    enum Tail: Equatable {
        case inline(String)
        case plain(String)
        case code(CodeTail)
    }

    static let maxInlineParseBytes = 4_096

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
                        return .code(.init(language: String(hint.prefix(24)), body: lines.count == 2 ? String(lines[1]) : ""))
                    }
                }
            }
        }
        // Keep long unfinished paragraphs/tables selectable without reparsing
        // all of their inline Markdown on every delta. Nothing is clipped.
        return text.utf8.count <= maxInlineParseBytes ? .inline(text) : .plain(text)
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
