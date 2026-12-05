// DS-Bot output preview: designed from the chat result and numbered file preview contracts.
import Foundation

/// Keep the Jobs screen bounded even when it polls a long-running worker for
/// hours. The runtime's retained window does not bound a client's accumulated log.
struct JobOutputBuffer {
    private(set) var text = ""
    private(set) var lossy = false

    mutating func append(_ delta: String, remoteLoss: Bool) {
        let cut = OutputCut(text + delta)
        text = cut.full
        lossy = lossy || remoteLoss || cut.clipped
    }
}

/// A bounded view of the end of an output. The underlying output is not changed.
struct OutputCut: Equatable, Sendable {
    static let expandedByteLimit = 50_000
    static let collapsedByteLimit = 4_096
    static let collapsedLineLimit = 16

    let full: String
    let folded: String
    let lines: Int
    let originalByteCount: Int
    let clipped: Bool
    let folds: Bool
    let fullFirstLine: Int
    let foldedFirstLine: Int

    init(_ output: String) {
        let bytes = output.utf8
        originalByteCount = bytes.count
        // Match the file preview's LF separator, including a blank row after a final LF.
        lines = Self.lineCount(bytes)
        let expandedCandidate = Self.tailStart(bytes, byteLimit: Self.expandedByteLimit)
        let collapsedCandidate = Self.tailStart(
            bytes, byteLimit: Self.collapsedByteLimit, lineLimit: Self.collapsedLineLimit
        )
        var characterBoundary = output.startIndex
        let expandedStart = Self.alignedStart(expandedCandidate, in: output, cursor: &characterBoundary)
        let collapsedStart = Self.alignedStart(collapsedCandidate, in: output, cursor: &characterBoundary)
        let expanded = bytes[expandedStart...]
        let collapsed = bytes[collapsedStart...]

        let expandedWasCut = expanded.startIndex != bytes.startIndex
        let previewsDiffer = collapsed.startIndex != expanded.startIndex
        let expandedText = expandedWasCut ? String(decoding: expanded, as: UTF8.self) : output
        let expandedStartLine = expandedWasCut ? lines - Self.lineCount(expanded) + 1 : 1

        full = expandedText
        folded = previewsDiffer ? String(decoding: collapsed, as: UTF8.self) : expandedText
        fullFirstLine = expandedStartLine
        foldedFirstLine = previewsDiffer ? lines - Self.lineCount(collapsed) + 1 : expandedStartLine
        clipped = expandedWasCut
        folds = previewsDiffer
    }

    private static func lineCount<Bytes: Sequence>(_ bytes: Bytes) -> Int where Bytes.Element == UInt8 {
        bytes.reduce(into: 1) { count, byte in
            if byte == 0x0A { count += 1 }
        }
    }

    private static func tailStart(
        _ bytes: String.UTF8View, byteLimit: Int, lineLimit: Int? = nil
    ) -> String.Index {
        let end = bytes.endIndex
        let start = bytes.index(end, offsetBy: -min(byteLimit, bytes.count))

        if let lineLimit {
            var boundary = end
            var remaining = lineLimit
            while boundary != start {
                bytes.formIndex(before: &boundary)
                if bytes[boundary] == 0x0A {
                    remaining -= 1
                    if remaining == 0 { return bytes.index(after: boundary) }
                }
            }
        }

        guard start != bytes.startIndex else { return start }
        if bytes[bytes.index(before: start)] == 0x0A { return start }

        // Prefer complete source lines. When there isn't another nonempty slice to
        // start at (e.g. one enormous line), align the partial row separately.
        if let firstLF = bytes[start...].firstIndex(of: 0x0A) {
            let nextLine = bytes.index(after: firstLF)
            if nextLine != end { return nextLine }
        }
        return start
    }

    private static func alignedStart(
        _ candidate: String.Index, in text: String, cursor: inout String.Index
    ) -> String.Index {
        guard candidate != text.startIndex, candidate != text.endIndex else { return candidate }
        let utf8 = text.utf8
        let preceding = utf8[utf8.index(before: candidate)]
        let next = utf8[candidate]
        // After LF (including CRLF) or between two ASCII scalars other than CRLF,
        // the boundary is guaranteed. Avoid Unicode segmentation for normal logs.
        if preceding == 0x0A || (preceding < 0x80 && next < 0x80 && !(preceding == 0x0D && next == 0x0A)) {
            cursor = max(cursor, candidate)
            return candidate
        }
        // In a clipped Unicode line, decode forward from a known Character boundary.
        // Share the cursor across previews; regional flags, ZWJ and combining runs
        // cannot be segmented correctly by inspecting a fixed number of bytes.
        while cursor < candidate {
            text.formIndex(after: &cursor)
        }
        return cursor
    }
}
