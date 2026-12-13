import Foundation

/// Bounded presentation only. The source reasoning remains intact for reading,
/// selection, copying and export, independently of the inline preview.
enum ChatThinkingPresentation {
    static let previewByteLimit = 1_800

    struct Preview: Equatable {
        let text: String
        let isTail: Bool
    }

    static func inlineCount(_ count: Int) -> String {
        guard (1_000..<10_000).contains(count) else { return compactCount(count) }
        let tenths = count / 100
        return tenths % 10 == 0 ? "\(tenths / 10)k 字" : "\(tenths / 10).\(tenths % 10)k 字"
    }

    static func compactCount(_ characterCount: Int) -> String {
        let count = max(0, characterCount)
        guard count >= 10_000 else { return exactCount(count) }
        let tenths = count / 1_000
        let whole = tenths / 10
        let fraction = tenths % 10
        return fraction == 0 ? "\(whole) 万字" : "\(whole).\(fraction) 万字"
    }

    static func exactCount(_ characterCount: Int) -> String {
        "\(max(0, characterCount).formatted(.number.grouping(.automatic))) 字"
    }

    static func preview(_ text: String, knownByteCount: Int? = nil) -> Preview {
        let utf8 = text.utf8
        guard (knownByteCount ?? utf8.count) > previewByteLimit else {
            return Preview(text: text, isTail: false)
        }
        var start = utf8.index(utf8.endIndex, offsetBy: -previewByteLimit,
                               limitedBy: utf8.startIndex) ?? utf8.startIndex
        // Start at a complete UTF-8 scalar, never a continuation byte.
        while start < utf8.endIndex && utf8[start] & 0xC0 == 0x80 {
            start = utf8.index(after: start)
        }
        return Preview(text: String(decoding: utf8[start...], as: UTF8.self), isTail: true)
    }
}
