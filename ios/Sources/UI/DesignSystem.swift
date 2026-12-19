import LocalAuthentication
import SwiftUI
#if canImport(UIKit)
import UIKit
import UniformTypeIdentifiers
#endif

// MARK: - DesignSystem 4.0 (Retina Precision · Unified Single Source of Truth)

public enum DS {
    public enum Color {
        #if canImport(UIKit)
        public static let accent = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.576, green: 0.773, blue: 0.992, alpha: 1.0) // #93C5FD
                    : UIColor(red: 0.114, green: 0.306, blue: 0.847, alpha: 1.0) // #1D4ED8
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1.0)     // #60A5FA
                : UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0)     // #2563EB
        })

        public static let accentSoft = SwiftUI.Color(UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let isHigh = traits.accessibilityContrast == .high
            let base = isDark
                ? UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1.0)
                : UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0)
            let alpha: CGFloat = isHigh ? (isDark ? 0.24 : 0.18) : (isDark ? 0.14 : 0.08)
            return base.withAlphaComponent(alpha)
        })

        public static let canvas = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark ? .black : .white
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.039, green: 0.051, blue: 0.071, alpha: 1.0)     // #0A0D12
                : .white
        })

        public static let surface = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.114, green: 0.141, blue: 0.196, alpha: 1.0) // #1D2432
                    : UIColor(red: 0.910, green: 0.925, blue: 0.953, alpha: 1.0) // #E8ECF3
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.075, green: 0.094, blue: 0.133, alpha: 1.0)     // #131822
                : UIColor(red: 0.961, green: 0.969, blue: 0.980, alpha: 1.0)     // #F5F7FA
        })

        public static let surfaceElevated = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.141, green: 0.173, blue: 0.239, alpha: 1.0) // #242C3D
                    : .white
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.102, green: 0.125, blue: 0.176, alpha: 1.0)     // #1A202D
                : .white
        })

        public static let surfaceGrouped = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return .systemGroupedBackground
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.039, green: 0.051, blue: 0.071, alpha: 1.0)     // #0A0D12
                : UIColor(red: 0.949, green: 0.957, blue: 0.973, alpha: 1.0)     // #F2F4F8
        })

        public static let inkPrimary = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark ? .white : .black
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.945, green: 0.961, blue: 0.976, alpha: 1.0)     // #F1F5F9
                : UIColor(red: 0.059, green: 0.090, blue: 0.165, alpha: 1.0)     // #0F172A
        })

        public static let inkSecondary = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.796, green: 0.835, blue: 0.882, alpha: 1.0) // #CBD5E1
                    : UIColor(red: 0.118, green: 0.161, blue: 0.231, alpha: 1.0) // #1E293B
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.580, green: 0.639, blue: 0.722, alpha: 1.0)     // #94A3B8
                : UIColor(red: 0.278, green: 0.333, blue: 0.412, alpha: 1.0)     // #475569
        })

        public static let inkTertiary = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.580, green: 0.639, blue: 0.722, alpha: 1.0) // #94A3B8
                    : UIColor(red: 0.200, green: 0.255, blue: 0.333, alpha: 1.0) // #334155
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.639, green: 0.702, blue: 0.788, alpha: 1.0)     // #A3B3C9
                : UIColor(red: 0.392, green: 0.455, blue: 0.545, alpha: 1.0)     // #64748B
        })

        public static let hairline = SwiftUI.Color(UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let isHigh = traits.accessibilityContrast == .high
            if isDark {
                return UIColor(red: 0.973, green: 0.980, blue: 0.988, alpha: isHigh ? 0.28 : 0.09)
            }
            return UIColor(red: 0.059, green: 0.090, blue: 0.165, alpha: isHigh ? 0.24 : 0.07)
        })

        public static let statusSuccess = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.431, green: 0.906, blue: 0.718, alpha: 1.0) // #6EE7B7
                    : UIColor(red: 0.016, green: 0.471, blue: 0.341, alpha: 1.0) // #047857
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1.0)     // #34D399
                : UIColor(red: 0.020, green: 0.588, blue: 0.412, alpha: 1.0)     // #059669
        })

        public static let statusRunning = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.369, green: 0.918, blue: 0.831, alpha: 1.0) // #5EEAD4
                    : UIColor(red: 0.059, green: 0.463, blue: 0.431, alpha: 1.0) // #0F766E
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.176, green: 0.831, blue: 0.749, alpha: 1.0)     // #2DD4BF
                : UIColor(red: 0.051, green: 0.580, blue: 0.533, alpha: 1.0)     // #0D9488
        })

        public static let statusThinking = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.647, green: 0.706, blue: 0.988, alpha: 1.0) // #A5B4FC
                    : UIColor(red: 0.216, green: 0.188, blue: 0.639, alpha: 1.0) // #3730A3
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.506, green: 0.549, blue: 0.973, alpha: 1.0)     // #818CF8
                : UIColor(red: 0.310, green: 0.275, blue: 0.898, alpha: 1.0)     // #4F46E5
        })

        public static let statusWarning = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.992, green: 0.902, blue: 0.541, alpha: 1.0) // #FDE68A
                    : UIColor(red: 0.573, green: 0.251, blue: 0.055, alpha: 1.0) // #92400E
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 1.0)     // #FBBF24
                : UIColor(red: 0.851, green: 0.467, blue: 0.024, alpha: 1.0)     // #D97706
        })

        public static let statusDanger = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.988, green: 0.647, blue: 0.647, alpha: 1.0) // #FCA5A5
                    : UIColor(red: 0.725, green: 0.110, blue: 0.110, alpha: 1.0) // #B91C1C
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.973, green: 0.443, blue: 0.443, alpha: 1.0)     // #F87171
                : UIColor(red: 0.863, green: 0.149, blue: 0.149, alpha: 1.0)     // #DC2626
        })

        public static let userBubble = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0) // #2563EB
                    : UIColor(red: 0.118, green: 0.227, blue: 0.541, alpha: 1.0) // #1E3A8A
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.114, green: 0.306, blue: 0.847, alpha: 1.0)     // #1D4ED8
                : UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0)     // #2563EB
        })

        public static let codeSurface = SwiftUI.Color(UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.031, green: 0.043, blue: 0.063, alpha: 1.0) // #080B10
                    : UIColor(red: 0.945, green: 0.961, blue: 0.976, alpha: 1.0) // #F1F5F9
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.059, green: 0.075, blue: 0.106, alpha: 1.0)     // #0F131B
                : UIColor(red: 0.973, green: 0.980, blue: 0.988, alpha: 1.0)     // #F8FAFC
        })

        public static let shadowAmbient = SwiftUI.Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.0, alpha: 0.38)
                : UIColor(white: 0.0, alpha: 0.07)
        })

        public static let specularHighlight = SwiftUI.Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1.0, alpha: 0.12)
                : UIColor(white: 1.0, alpha: 0.55)
        })
        #else
        public static let accent = SwiftUI.Color.blue
        public static let accentSoft = SwiftUI.Color.blue.opacity(0.10)
        public static let canvas = SwiftUI.Color(.systemBackground)
        public static let surface = SwiftUI.Color(.secondarySystemBackground)
        public static let surfaceElevated = SwiftUI.Color(.systemBackground)
        public static let surfaceGrouped = SwiftUI.Color(.systemGroupedBackground)
        public static let inkPrimary = SwiftUI.Color.primary
        public static let inkSecondary = SwiftUI.Color.secondary
        public static let inkTertiary = SwiftUI.Color.secondary.opacity(0.7)
        public static let hairline = SwiftUI.Color.secondary.opacity(0.14)
        public static let statusSuccess = SwiftUI.Color.green
        public static let statusRunning = SwiftUI.Color.teal
        public static let statusThinking = SwiftUI.Color.indigo
        public static let statusWarning = SwiftUI.Color.orange
        public static let statusDanger = SwiftUI.Color.red
        public static let userBubble = SwiftUI.Color.blue
        public static let codeSurface = SwiftUI.Color(.secondarySystemBackground)
        public static let shadowAmbient = SwiftUI.Color.black.opacity(0.10)
        public static let specularHighlight = SwiftUI.Color.white.opacity(0.25)
        #endif

        public static let onAccent = SwiftUI.Color(.systemBackground)
    }

    public enum Font {
        public static let display: SwiftUI.Font = .title3.weight(.bold)
        public static let navTitle: SwiftUI.Font = .subheadline.weight(.semibold)
        public static let navMeta: SwiftUI.Font = .caption2.weight(.medium)
        public static let chatBody: SwiftUI.Font = .callout
        public static let intentTitle: SwiftUI.Font = .footnote.weight(.medium)
        public static let thinkingBody: SwiftUI.Font = .footnote
        public static let codeBlock: SwiftUI.Font = .caption.monospaced()
        public static let metaMono: SwiftUI.Font = .caption2.monospaced().monospacedDigit()
        public static let microBadge: SwiftUI.Font = .caption2.weight(.semibold).monospacedDigit()
        public static let monoFootnote: SwiftUI.Font = .footnote.monospaced()

        public static func chatHeading(_ level: Int) -> SwiftUI.Font {
            switch level {
            case ...1: return .headline.weight(.bold)
            case 2: return .subheadline.weight(.bold)
            default: return .subheadline.weight(.semibold)
            }
        }
    }

    public enum Space {
        public static let xxs: CGFloat = 3
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 10
        public static let md: CGFloat = 14
        public static let lg: CGFloat = 18
        public static let xl: CGFloat = 22
        public static let minTap: CGFloat = 44
        public static let maxReadingWidth: CGFloat = 740
        public static let s4: CGFloat = 4
        public static let s8: CGFloat = 8
        public static let s12: CGFloat = 12
        public static let s16: CGFloat = 16
        public static let s24: CGFloat = 24
    }

    public enum Radius {
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 10
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 20
        public static let pill: CGFloat = 999

        public static func concentric(outer: CGFloat, padding: CGFloat) -> CGFloat {
            max(6, outer - padding)
        }
    }

    public enum Border {
        public static var hairline: CGFloat {
            #if canImport(UIKit)
            return 1.0 / max(1.0, UIScreen.main.scale)
            #else
            return 0.5
            #endif
        }
    }

    public enum Motion {
        public static let press: Animation = .spring(response: 0.16, dampingFraction: 0.82)
        public static let micro: Animation = .spring(response: 0.20, dampingFraction: 0.86)
        public static let expand: Animation = .spring(response: 0.26, dampingFraction: 0.88)
        public static let dock: Animation = .spring(response: 0.32, dampingFraction: 0.90)
        public static let pulse: Animation = .easeInOut(duration: 1.1).repeatForever(autoreverses: true)
        public static let highlight: Animation = .easeOut(duration: 0.55)
    }

    public enum Style {
        public static func presetColor(_ presetId: String) -> SwiftUI.Color {
            switch presetId {
            case "cordis": return .indigo
            case "ptc-python": return .teal
            case "minimal": return .secondary
            case "redteam": return DS.Color.statusDanger
            default: return DS.Color.accent
            }
        }

        public static func presetIcon(_ presetId: String) -> String {
            switch presetId {
            case "cordis": return "sparkles"
            case "ptc-python": return "terminal.fill"
            case "minimal": return "leaf.fill"
            case "redteam": return "shield.lefthalf.filled"
            default: return "wrench.and.screwdriver.fill"
            }
        }

        public static func botAvatarColor(_ bot: BotProfile) -> SwiftUI.Color {
            if bot.isMain { return DS.Color.accent }
            if bot.isGroup { return .indigo }
            if bot.isPrivate { return DS.Color.statusWarning }
            return presetColor(bot.agentPreset)
        }

        /// Risk-tier semantic color + icon + mandatory text prefix (never color-only)
        public static func riskBadge(for tier: ToolRiskTier) -> (prefix: String, icon: String, color: SwiftUI.Color) {
            switch tier {
            case .l0ReadOnly:
                return ("[L0]", "checkmark.shield.fill", DS.Color.statusRunning)
            case .l1ScopedMutation:
                return ("[L1]", "lock.shield.fill", DS.Color.accent)
            case .l2HighRiskSupplyChain:
                return ("[L2]", "exclamationmark.triangle.fill", DS.Color.statusDanger)
            }
        }
    }
}

/// Legacy compatibility facade forwarding to DesignSystem 4.0 (`DS.*`).
public enum DSTheme {
    public static let brand = DS.Color.accent
    public static let success = DS.Color.statusSuccess
    public static let warning = DS.Color.statusWarning
    public static let danger = DS.Color.statusDanger
    public static let brandSoft = DS.Color.accentSoft
    public static let surfacePrimary = DS.Color.canvas
    public static let surfaceSecondary = DS.Color.surface
    public static let surfaceGrouped = DS.Color.surfaceGrouped

    public static let cornerCard: CGFloat = DS.Radius.md
    public static let cornerBubble: CGFloat = DS.Radius.md
    public static let cornerPill: CGFloat = DS.Radius.pill

    public static func presetColor(_ presetId: String) -> Color {
        switch presetId {
        case "cordis": return .indigo
        case "ptc-python": return .teal
        case "minimal": return .secondary
        case "redteam": return danger
        default: return brand
        }
    }

    public static func presetIcon(_ presetId: String) -> String {
        switch presetId {
        case "cordis": return "sparkles"
        case "ptc-python": return "terminal.fill"
        case "minimal": return "leaf.fill"
        case "redteam": return "shield.lefthalf.filled"
        default: return "wrench.and.screwdriver.fill"
        }
    }

    public static func botAvatarColor(_ bot: BotProfile) -> Color {
        if bot.isMain { return brand }
        if bot.isGroup { return .indigo }
        if bot.isPrivate { return warning }
        return presetColor(bot.agentPreset)
    }
}

public enum DSHaptics {
    public static func impact(_ style: ImpactStyle = .light) {
        #if canImport(UIKit)
        let run = {
            let uiStyle: UIImpactFeedbackGenerator.FeedbackStyle
            switch style {
            case .light: uiStyle = .light
            case .medium: uiStyle = .medium
            case .soft: uiStyle = .soft
            }
            UIImpactFeedbackGenerator(style: uiStyle).impactOccurred()
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.async(execute: run) }
        #endif
    }

    public static func notify(_ kind: NotifyKind) {
        #if canImport(UIKit)
        let run = {
            let gen = UINotificationFeedbackGenerator()
            switch kind {
            case .success: gen.notificationOccurred(.success)
            case .warning: gen.notificationOccurred(.warning)
            case .error: gen.notificationOccurred(.error)
            }
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.async(execute: run) }
        #endif
    }

    public enum ImpactStyle { case light, medium, soft }
    public enum NotifyKind { case success, warning, error }
}

private final class DSMarkdownBlockCache: @unchecked Sendable {
    static let shared = DSMarkdownBlockCache()
    private let cache: NSCache<NSString, NSAttributedString> = {
        let c = NSCache<NSString, NSAttributedString>()
        c.countLimit = 400
        c.totalCostLimit = 6 * 1024 * 1024
        return c
    }()

    func attributedString(for markdown: String, useSharedCache: Bool) -> AttributedString? {
        let bytes = markdown.utf8.count
        let canCache = useSharedCache && bytes <= 64 * 1024
        let key = canCache ? markdown as NSString : nil
        if let key, let cached = cache.object(forKey: key) {
            return AttributedString(cached)
        }
        guard let parsed = try? AttributedString(
            markdown: markdown,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return nil
        }
        if let key { cache.setObject(NSAttributedString(parsed), forKey: key, cost: 256 + bytes * 4) }
        return parsed
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

/// Renders Markdown natively with styled fenced code blocks (with one-tap copy confirmation),
/// Markdown headings, and cached inline `AttributedString(markdown:)` formatting.
private final class DSMarkdownSegmentCache {
    private final class Box {
        let segments: [DSMarkdownSegment]
        init(_ segments: [DSMarkdownSegment]) { self.segments = segments }
    }
    static let shared = DSMarkdownSegmentCache()
    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 256
        c.totalCostLimit = 8 * 1024 * 1024
        return c
    }()

    func segments(for key: String, build: () -> [DSMarkdownSegment]) -> [DSMarkdownSegment] {
        let bytes = key.utf8.count
        guard bytes <= 256 * 1024 else { return build() }
        let nsKey = key as NSString
        if let hit = cache.object(forKey: nsKey) {
            return hit.segments
        }
        let built = build()
        cache.setObject(Box(built), forKey: nsKey, cost: 512 + bytes * 3 + built.count * 96)
        return built
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

private final class DSCodeBlockHighlightCache {
    private final class Box {
        let attributed: AttributedString
        init(_ attributed: AttributedString) { self.attributed = attributed }
    }
    static let shared = DSCodeBlockHighlightCache()
    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 128
        c.totalCostLimit = 4 * 1024 * 1024
        return c
    }()

    func highlightedBlock(for body: String, lang: String, useSharedCache: Bool, build: () -> AttributedString) -> AttributedString {
        let bytes = body.utf8.count
        guard useSharedCache, bytes <= 64 * 1024 else { return build() }
        let key = "\(lang)\u{001F}\(body)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit.attributed
        }
        let built = build()
        cache.setObject(Box(built), forKey: key, cost: 256 + bytes * 4)
        return built
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

private final class DSCodeLineHighlightCache {
    private final class Box {
        let attributed: AttributedString
        init(_ attributed: AttributedString) { self.attributed = attributed }
    }
    static let shared = DSCodeLineHighlightCache()
    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 1024
        c.totalCostLimit = 2 * 1024 * 1024
        return c
    }()

    func highlightedLine(for line: String, lang: String, useSharedCache: Bool, build: () -> AttributedString) -> AttributedString {
        let bytes = line.utf8.count
        guard useSharedCache, bytes <= 1024 else { return build() }
        let key = "\(lang)\u{001F}\(line)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit.attributed
        }
        let built = build()
        cache.setObject(Box(built), forKey: key, cost: 64 + bytes * 3)
        return built
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

enum DSMarkdownSegment: Identifiable {
    case prose(id: Int, text: String)
    case heading(id: Int, level: Int, text: String)
    case quote(id: Int, text: String)
    case list(id: Int, items: [(indent: Int, marker: String, checked: Bool?, text: String)])
    case table(id: Int, headers: [String], rows: [[String]])
    case divider(id: Int)
    case code(id: Int, language: String, body: String)

    var id: Int {
        switch self {
        case .prose(let id, _), .heading(let id, _, _), .quote(let id, _),
             .list(let id, _), .table(let id, _, _), .divider(let id), .code(let id, _, _):
            return id
        }
    }
}

private struct PrivateSessionEnvironmentKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    public var isPrivateSession: Bool {
        get { self[PrivateSessionEnvironmentKey.self] }
        set { self[PrivateSessionEnvironmentKey.self] = newValue }
    }
}

struct DSMarkdownHeadingAnchor: Hashable {
    let messageID: String
    let segmentID: Int
}

private struct DSRequestedHeadingKey: EnvironmentKey {
    static let defaultValue: DSMarkdownHeadingAnchor? = nil
}

extension EnvironmentValues {
    var requestedChatHeading: DSMarkdownHeadingAnchor? {
        get { self[DSRequestedHeadingKey.self] }
        set { self[DSRequestedHeadingKey.self] = newValue }
    }
}

struct DSRenderedHeadingPreference: PreferenceKey {
    static var defaultValue: DSMarkdownHeadingAnchor? { nil }
    static func reduce(value: inout DSMarkdownHeadingAnchor?, nextValue: () -> DSMarkdownHeadingAnchor?) {
        if let requested = nextValue() { value = requested }
    }
}

struct ChatParagraphReader {
    let target: String
    let viewportHeight: CGFloat
    let enabled: Bool

    static func parentMessage(of anchor: String) -> String? {
        guard anchor.hasPrefix("paragraph|") else { return nil }
        let fields = anchor.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count == 3 else { return nil }
        let namespace = String(fields[1])
        if let part = namespace.range(of: ":part:", options: .backwards) {
            return String(namespace[..<part.lowerBound])
        }
        return namespace
    }
}

private struct ChatParagraphReaderKey: EnvironmentKey {
    static let defaultValue: ChatParagraphReader? = nil
}

extension EnvironmentValues {
    var chatParagraphReader: ChatParagraphReader? {
        get { self[ChatParagraphReaderKey.self] }
        set { self[ChatParagraphReaderKey.self] = newValue }
    }
}

private struct ReportTableCell: ViewModifier {
    @ScaledMetric private var width: CGFloat
    let compact: Bool

    init(width: CGFloat, compact: Bool) {
        _width = ScaledMetric(wrappedValue: width, relativeTo: .body)
        self.compact = compact
    }

    func body(content: Content) -> some View {
        content
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .topLeading)
            .padding(.horizontal, DS.Space.sm)
            .padding(.vertical, compact ? DS.Space.xs : DS.Space.sm)
    }
}

public struct DSMarkdownText: View, Equatable {
    @Environment(\.pauseChatFollow) private var pauseFollow
    public static func == (lhs: DSMarkdownText, rhs: DSMarkdownText) -> Bool {
        lhs.raw == rhs.raw && lhs.headingMessageID == rhs.headingMessageID
            && lhs.compactSpacing == rhs.compactSpacing
    }

    public static func clearRenderCache() {
        ToolIntentPresenter.clearCache()
        DSMarkdownBlockCache.shared.removeAll()
        DSMarkdownSegmentCache.shared.removeAll()
        DSCodeBlockHighlightCache.shared.removeAll()
        DSCodeLineHighlightCache.shared.removeAll()
    }

    static func mayContainInlineMarkdown(_ text: String) -> Bool {
        for byte in text.utf8 {
            switch byte {
            case 0x2A, 0x5F, 0x60, 0x5B, 0x21, 0x7E, 0x5C, 0x26, 0x3C, 0x3A:
                return true
            default:
                continue
            }
        }
        return false
    }

    static func styleInlineMarkdown(_ attr: AttributedString, typography: DSTypographySettings) -> AttributedString {
        guard attr.runs.contains(where: { $0.inlinePresentationIntent?.contains(.code) == true }) else {
            return attr
        }
        var styled = AttributedString()
        for run in attr.runs {
            var segment = AttributedString(attr[run.range])
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                segment.font = typography.inlineCodeFont
                segment.foregroundColor = ChatSurface.inlineCodeInk
                segment.backgroundColor = ChatSurface.inlineCodeBg
            }
            styled.append(segment)
        }
        return styled
    }

    let raw: String
    let headingMessageID: String?
    let compactSpacing: Bool
    @Environment(\.isPrivateSession) private var isPrivateSession
    @Environment(\.requestedChatHeading) private var requestedChatHeading
    @Environment(\.chatParagraphReader) private var chatParagraphReader
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var typography = DSTypographySettings.shared
    @State private var copiedBlockId: Int?
    @State private var savedBlockId: Int?
    @State private var expandedCodeIds: Set<Int> = []
    @AppStorage("dsbot.chat.wrapCode") private var wrapsCode = false
    @Environment(\.dynamicTypeSize) private var dynamicType

    public init(_ raw: String, headingMessageID: String? = nil, compactSpacing: Bool = false) {
        self.raw = raw
        self.headingMessageID = headingMessageID
        self.compactSpacing = compactSpacing
    }

    static func outline(in text: String, useSharedCache: Bool) -> [MarkdownHeading] {
        // Outline is ancillary. Don't parse exceptionally large results just to
        // fill navigation chrome before their normal renderer is on screen.
        guard text.utf8.count <= 256 * 1024 else { return [] }
        return Array(segments(for: text, useSharedCache: useSharedCache).lazy.compactMap { segment in
            guard case let .heading(id, level, title) = segment else { return nil as MarkdownHeading? }
            return MarkdownHeading(segmentID: id, level: level, title: title)
        }.prefix(64))
    }

    private static func segments(for text: String, useSharedCache: Bool) -> [DSMarkdownSegment] {
        if !useSharedCache { return parseSegments(text) }
        return DSMarkdownSegmentCache.shared.segments(for: text) { parseSegments(text) }
    }

    public var body: some View {
        let segments = Self.segments(for: raw, useSharedCache: !isPrivateSession)
        VStack(alignment: .leading, spacing: compactSpacing ? DS.Space.xxs : 8) {
            ForEach(segments) { seg in
                if let headingMessageID, let reader = chatParagraphReader {
                    let anchor = "paragraph|\(headingMessageID)|\(seg.id)"
                    segmentView(seg)
                        .background {
                            if reader.enabled {
                                GeometryReader { geometry in
                                    let frame = geometry.frame(in: .named("chat-reader-\(reader.target)"))
                                    Color.clear.preference(key: ChatVisibleMessage.self,
                                        value: ChatReadingAnchor.visible(anchor, frame: frame, height: reader.viewportHeight))
                                }
                            }
                        }
                        .id(anchor)
                } else {
                    segmentView(seg)
                }
            }
        }
    }

    @ViewBuilder
    private func segmentView(_ seg: DSMarkdownSegment) -> some View {
        switch seg {
        case .heading(let id, let level, let text):
            let title = Text(text)
                .font(typography.headingFont(level: level))
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, compactSpacing ? 2 : (level <= 2 ? DS.Space.sm : DS.Space.xs))
            if let headingMessageID {
                let anchor = DSMarkdownHeadingAnchor(messageID: headingMessageID, segmentID: id)
                title.id(anchor)
                    .background {
                        if anchor == requestedChatHeading {
                            Color.clear.preference(key: DSRenderedHeadingPreference.self, value: anchor)
                        }
                    }
            } else {
                title
            }
        case .divider:
            Divider().padding(.vertical, 2)
        case .quote(_, let text):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(DSTheme.brand.opacity(0.75))
                    .frame(width: 3)
                inlineMarkdownText(text)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, compactSpacing ? DS.Space.xxs : 6)
            .background(DSTheme.surfaceSecondary.opacity(0.65))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .list(_, let items):
            VStack(alignment: .leading, spacing: compactSpacing ? DS.Space.xxs : 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        if let checked = item.checked {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.caption)
                                .foregroundStyle(checked ? DSTheme.success : .secondary)
                        } else if item.marker == "•" {
                            Text(item.marker)
                                .font(typography.chatBodyFont.weight(.bold))
                                .foregroundStyle(DSTheme.brand)
                        } else {
                            Text(item.marker)
                                .font(typography.metaCaptionFont.weight(.semibold).monospacedDigit())
                                .foregroundStyle(DSTheme.brand)
                        }
                        inlineMarkdownText(item.text)
                    }
                    .padding(.leading, CGFloat(4 + min(item.indent, 4) * 12))
                }
            }
        case .table(_, let headers, let rows):
            // Freeze widths from the header and first completed row. Later rows wrap in place.
            let widths = headers.indices.map { column -> CGFloat in
                let sample = rows.first.flatMap { $0.indices.contains(column) ? $0[column] : nil } ?? ""
                let units = max(Self.tableUnits(headers[column]), Self.tableUnits(sample))
                let minimum: CGFloat = column == 0 ? 76 : (headers.count == 2 ? 200 : 96)
                return min(column == 0 ? 156 : 248, max(minimum, CGFloat(units) * 8 + 8))
            }
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(headers.enumerated()), id: \.offset) { column, cell in
                            Text(verbatim: cell)
                                .conversationFont(.streamToolTitle)
                                .fontWeight(.semibold)
                                .accessibilityAddTraits(.isHeader)
                                .modifier(ReportTableCell(width: widths[column], compact: compactSpacing))
                        }
                    }
                    .background(DS.Color.surface)
                    ForEach(rows.indices, id: \.self) { rowIndex in
                        let row = rows[rowIndex]
                        Rectangle()
                            .fill(DS.Color.hairline)
                            .frame(height: DS.Border.hairline)
                            .accessibilityHidden(true)
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(headers.indices, id: \.self) { column in
                                inlineMarkdownText(column < row.count ? row[column] : "")
                                    .modifier(ReportTableCell(width: widths[column], compact: compactSpacing))
                            }
                        }
                        .background(rowIndex.isMultiple(of: 2) ? DS.Color.canvas : DS.Color.surface.opacity(0.46))
                    }
                }
            }
            .background(DS.Color.canvas)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                    .allowsHitTesting(false)
            }
        case .code(let id, let lang, let body):
            codeBlockView(id: id, lang: lang, body: body)
        case .prose(_, let text):
            inlineMarkdownText(text)
        }
    }

    @ViewBuilder
    private func inlineMarkdownText(_ text: String) -> some View {
        if !Self.mayContainInlineMarkdown(text) {
            Text(verbatim: text)
                .font(typography.chatBodyFont)
                .lineSpacing(compactSpacing ? 1 : typography.lineSpacing)
                .textSelection(.enabled)
        } else if let attr = DSMarkdownBlockCache.shared.attributedString(for: text, useSharedCache: !isPrivateSession) {
            Text(Self.styleInlineMarkdown(attr, typography: typography))
                .font(typography.chatBodyFont)
                .lineSpacing(compactSpacing ? 1 : typography.lineSpacing)
                .textSelection(.enabled)
        } else {
            Text(text)
                .font(typography.chatBodyFont)
                .lineSpacing(compactSpacing ? 1 : typography.lineSpacing)
                .textSelection(.enabled)
        }
    }

    private func codeBlockView(id: Int, lang: String, body: String) -> some View {
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }).map(String.init)
        let isLong = lines.count > 42
        let isExpanded = expandedCodeIds.contains(id)
        let isWrapped = wrapsCode
        let displayedLines = (isLong && !isExpanded) ? Array(lines.prefix(36)) : lines
        let lowerLang = lang.lowercased()
        let isDiff = lowerLang == "diff" || lowerLang == "patch"

        @ViewBuilder
        func codeLinesStack() -> some View {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(displayedLines.indices, id: \.self) { idx in
                    let line = displayedLines[idx]
                    let diffBg: Color = {
                        guard isDiff else { return .clear }
                        if line.hasPrefix("+") && !line.hasPrefix("+++") { return Color.green.opacity(0.10) }
                        if line.hasPrefix("-") && !line.hasPrefix("---") { return Color.red.opacity(0.10) }
                        return .clear
                    }()
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(idx + 1)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .frame(minWidth: 22, alignment: .trailing)
                        Text(Self.highlightCodeLineCached(line, lang: lang, useSharedCache: !isPrivateSession))
                            .font(typography.codeBlockFont)
                            .fixedSize(horizontal: !isWrapped, vertical: true)
                            .frame(maxWidth: isWrapped ? .infinity : nil, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 0.5)
                    .background(diffBg)
                }
            }
        }

        @ViewBuilder
        func codeMetadata() -> some View {
            let layout = dynamicType.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 4))
            layout {
                Label(lang.isEmpty ? "CODE" : lang.uppercased(), systemImage: "chevron.left.forwardslash.chevron.right")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("\(lines.count) 行")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
        }

        @ViewBuilder
        func codeActions(compact: Bool) -> some View {
            HStack(spacing: 2) {
                Button {
                    pauseFollow()
                    wrapsCode.toggle()
                    DSHaptics.impact(.light)
                } label: {
                    Image(systemName: "text.word.spacing")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isWrapped ? DSTheme.brand : Color.secondary)
                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DSPressableButtonStyle())
                .help(isWrapped ? "关闭自动换行" : "开启自动换行")
                .accessibilityLabel("代码自动换行")
                .accessibilityValue(isWrapped ? "已开启" : "已关闭")
                .accessibilityHint("应用到流式输出和历史消息中的代码块")
                if !isPrivateSession {
                    Button {
                        saveCodeSnippetToWorkspace(lang: lang, body: body, blockId: id)
                    } label: {
                        Group {
                            if compact {
                                Image(systemName: savedBlockId == id ? "checkmark.circle.fill" : "folder.badge.plus")
                            } else {
                                Label("存工作区", systemImage: savedBlockId == id ? "checkmark.circle.fill" : "folder.badge.plus")
                            }
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(savedBlockId == id ? DSTheme.success : Color.secondary)
                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DSPressableButtonStyle())
                    .accessibilityLabel("保存代码到工作区")
                    .accessibilityValue(savedBlockId == id ? "已存入" : "")
                }
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = body
                    #endif
                    DSHaptics.impact(.light)
                    copiedBlockId = id
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        if copiedBlockId == id { copiedBlockId = nil }
                    }
                } label: {
                    Group {
                        if compact {
                            Image(systemName: copiedBlockId == id ? "checkmark" : "doc.on.doc")
                        } else {
                            Label("复制", systemImage: copiedBlockId == id ? "checkmark" : "doc.on.doc")
                        }
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(copiedBlockId == id ? DSTheme.success : DSTheme.brand)
                    .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPressableButtonStyle())
                .accessibilityLabel("复制代码")
                .accessibilityValue(copiedBlockId == id ? "已复制" : "")
            }
        }

        @ViewBuilder
        func compactCodeToolbar() -> some View {
            VStack(alignment: .leading, spacing: 0) {
                codeMetadata()
                HStack {
                    Spacer(minLength: 0)
                    codeActions(compact: true)
                }
            }
        }

        return VStack(alignment: .leading, spacing: 6) {
            if dynamicType.isAccessibilitySize {
                compactCodeToolbar()
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        codeMetadata().fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 4)
                        codeActions(compact: false).fixedSize(horizontal: true, vertical: false)
                    }
                    compactCodeToolbar()
                }
            }
            Divider().opacity(0.45)
            if isWrapped || isDiff {
                if isWrapped {
                    codeLinesStack()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        codeLinesStack()
                    }
                }
            } else if !displayedLines.isEmpty {
                let lineCount = max(1, displayedLines.count)
                let gutterNumbers = (1...lineCount).map(String.init).joined(separator: "\n")
                let joinedBody = displayedLines.joined(separator: "\n")
                let highlightedCode = DSCodeBlockHighlightCache.shared.highlightedBlock(
                    for: joinedBody,
                    lang: lang,
                    useSharedCache: !isPrivateSession
                ) {
                    var combined = AttributedString()
                    for (index, line) in displayedLines.enumerated() {
                        if index > 0 { combined.append(AttributedString("\n")) }
                        combined.append(Self.highlightCodeLineCached(line, lang: lang, useSharedCache: !isPrivateSession))
                    }
                    return combined
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(verbatim: gutterNumbers)
                            .font(typography.codeBlockFont)
                            .lineSpacing(1)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.trailing)
                            .frame(minWidth: 22, alignment: .trailing)
                            .accessibilityHidden(true)
                        Text(highlightedCode)
                            .font(typography.codeBlockFont)
                            .lineSpacing(1)
                            .fixedSize(horizontal: true, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            if isLong {
                Button {
                    withAnimation(reduceMotion ? nil : DS.Motion.expand) {
                        pauseFollow()
                        if isExpanded { expandedCodeIds.remove(id) } else { expandedCodeIds.insert(id) }
                    }
                } label: {
                    Text(isExpanded ? "收起代码" : "展开全部 \(lines.count) 行")
                        .dsFont(.captionSemibold)
                        .foregroundStyle(DS.Color.accent)
                        .frame(maxWidth: .infinity, minHeight: DS.Space.minTap, alignment: .center)
                        .padding(.top, 2)
                }
                .buttonStyle(DSPressableButtonStyle())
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

    private func saveCodeSnippetToWorkspace(lang: String, body: String, blockId: Int) {
        let ext: String = {
            switch lang.lowercased() {
            case "swift": return "swift"
            case "python", "py": return "py"
            case "javascript", "js", "mjs": return "mjs"
            case "typescript", "ts": return "ts"
            case "json": return "json"
            case "html": return "html"
            case "css": return "css"
            case "sh", "bash", "zsh": return "sh"
            case "md", "markdown": return "md"
            default: return "txt"
            }
        }()
        let dir = LocalAgentTransport.defaultWorkspace.appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("code-\(Int(Date().timeIntervalSince1970)).\(ext)")
        if (try? body.write(to: dest, atomically: true, encoding: .utf8)) != nil {
            DSHaptics.notify(.success)
            savedBlockId = blockId
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if savedBlockId == blockId { savedBlockId = nil }
            }
        }
    }

    private static func normalizedHighlightExt(for lang: String) -> String {
        switch lang.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "python", "py", "py3": return "py"
        case "javascript", "js", "mjs", "cjs", "jsx": return "js"
        case "typescript", "ts", "tsx": return "ts"
        case "shell", "bash", "zsh", "sh": return "sh"
        case "yaml", "yml": return "yml"
        case "markdown", "md": return "md"
        case "rust", "rs": return "rs"
        case "golang", "go": return "go"
        case "c++", "cpp", "cxx", "cc", "c": return "cpp"
        case "": return "js"
        default: return lang.lowercased()
        }
    }

    private static func highlightCodeLine(_ line: String, lang: String) -> AttributedString {
        let lowerLang = lang.lowercased()
        if lowerLang == "diff" || lowerLang == "patch" {
            var attr = AttributedString(line)
            if line.hasPrefix("+") && !line.hasPrefix("+++") {
                attr.foregroundColor = .green
                return attr
            }
            if line.hasPrefix("-") && !line.hasPrefix("---") {
                attr.foregroundColor = .red
                return attr
            }
            if line.hasPrefix("@@") {
                attr.foregroundColor = .blue
                return attr
            }
            return attr
        }
        return DSCodeSyntaxHighlighter.highlightLine(line, language: DSCodeLanguage.detect(fileExtension: normalizedHighlightExt(for: lang)))
    }

    private static func highlightCodeLineCached(_ line: String, lang: String, useSharedCache: Bool) -> AttributedString {
        guard line.utf8.count <= 8192 else { return AttributedString(line) }
        return DSCodeLineHighlightCache.shared.highlightedLine(for: line, lang: lang, useSharedCache: useSharedCache) {
            highlightCodeLine(line, lang: lang)
        }
    }

    static func highlightedLiveCode(_ lines: [String], lang: String, useSharedCache: Bool) -> AttributedString {
        var combined = AttributedString()
        let lastIndex = lines.count - 1
        for (index, line) in lines.enumerated() {
            if index > 0 { combined.append(AttributedString("\n")) }
            if index < lastIndex {
                combined.append(highlightCodeLineCached(line, lang: lang, useSharedCache: useSharedCache))
            } else {
                combined.append(highlightCodeLine(line, lang: lang))
            }
        }
        return combined
    }

    private static func orderedListMarkerSplit(_ trimmed: String) -> (marker: String, body: String)? {
        var idx = trimmed.startIndex
        var digitCount = 0
        while idx < trimmed.endIndex,
              trimmed[idx].unicodeScalars.count == 1,
              let scalar = trimmed[idx].unicodeScalars.first,
              scalar.value >= 0x30 && scalar.value <= 0x39 {
            digitCount += 1
            trimmed.formIndex(after: &idx)
        }
        guard digitCount > 0, idx < trimmed.endIndex, trimmed[idx] == "." else { return nil }
        let afterDot = trimmed.index(after: idx)
        var bodyStart = afterDot
        while bodyStart < trimmed.endIndex, trimmed[bodyStart].isWhitespace {
            trimmed.formIndex(after: &bodyStart)
        }
        guard bodyStart > afterDot else { return nil }
        return (String(trimmed[..<afterDot]), String(trimmed[bodyStart...]))
    }

    private static func tableUnits(_ value: String) -> Int {
        value.unicodeScalars.prefix(32).reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
    }

    static func splitTableRow(_ line: String) -> [String] {
        var remaining = line.trimmingCharacters(in: .whitespaces)[...]
        if remaining.first == "|" { remaining.removeFirst() }
        var cells: [String] = []
        var cell = ""
        var fence = 0
        while let c = remaining.popFirst() {
            if c == "\\", let next = remaining.first, next == "|" || next == "\\" {
                cell.append(next)
                remaining.removeFirst()
            } else if c == "`" {
                let run = 1 + remaining.prefix(while: { $0 == "`" }).count
                remaining.removeFirst(run - 1)
                if fence == 0 { fence = run } else if fence == run { fence = 0 }
                cell += String(repeating: "`", count: run)
            } else if c == "|" && fence == 0 {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(c)
            }
        }
        if !cell.isEmpty || cells.isEmpty { cells.append(cell.trimmingCharacters(in: .whitespaces)) }
        return cells
    }

    static func isTableSeparator(_ line: String) -> Bool {
        let cells = splitTableRow(line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let stripped = cell.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "").trimmingCharacters(in: .whitespaces)
            return stripped.isEmpty && cell.contains("-")
        }
    }

    private static func parseSegments(_ input: String) -> [DSMarkdownSegment] {
        var result: [DSMarkdownSegment] = []
        var nextId = 0
        var proseLines: [String] = []
        var quoteLines: [String] = []
        var listItems: [(indent: Int, marker: String, checked: Bool?, text: String)] = []
        var fence: (marker: Character, length: Int)?
        var codeLang = ""
        var codeLines: [String] = []

        func flushProse() {
            let joined = proseLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                result.append(.prose(id: nextId, text: joined))
                nextId += 1
            }
            proseLines.removeAll()
        }
        func flushQuote() {
            let joined = quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                result.append(.quote(id: nextId, text: joined))
                nextId += 1
            }
            quoteLines.removeAll()
        }
        func flushList() {
            if !listItems.isEmpty {
                result.append(.list(id: nextId, items: listItems))
                nextId += 1
                listItems.removeAll()
            }
        }
        func flushAllNonCode() {
            flushProse()
            flushQuote()
            flushList()
        }

        let allLines = input.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { String($0) }
        var i = 0
        while i < allLines.count {
            let rawLine = allLines[i]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            // A real close matches marker and length and has no trailing text.
            // A shorter fence or another language-looking fence remains code.
            let indentation = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            let marker = trimmed.first
            let run: Int = (marker == "`" || marker == "~") ? trimmed.prefix(while: { $0 == marker }).count : 0
            let fenceInfo = run >= 3 ? trimmed.dropFirst(run).trimmingCharacters(in: .whitespaces) : ""
            if let active = fence {
                if indentation <= 3, marker == active.marker, run >= active.length, fenceInfo.isEmpty {
                    result.append(.code(id: nextId, language: codeLang, body: codeLines.joined(separator: "\n")))
                    nextId += 1
                    fence = nil
                    codeLang = ""
                    codeLines.removeAll()
                } else {
                    codeLines.append(rawLine)
                }
                i += 1
                continue
            } else if indentation <= 3, let marker, run >= 3, marker != "`" || !fenceInfo.contains("`") {
                flushAllNonCode()
                fence = (marker, run)
                codeLang = fenceInfo
                codeLines.removeAll()
                i += 1
                continue
            }

            // Markdown table detection
            if trimmed.contains("|"), i + 1 < allLines.count, isTableSeparator(allLines[i + 1]) {
                flushAllNonCode()
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < allLines.count {
                    let rowTrim = allLines[i].trimmingCharacters(in: .whitespaces)
                    if rowTrim.isEmpty || !rowTrim.contains("|") { break }
                    rows.append(splitTableRow(rowTrim))
                    i += 1
                }
                result.append(.table(id: nextId, headers: headers, rows: rows))
                nextId += 1
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushAllNonCode()
                result.append(.divider(id: nextId))
                nextId += 1
                i += 1
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                flushProse()
                flushList()
                let content = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                quoteLines.append(content)
                i += 1
                continue
            } else if !quoteLines.isEmpty {
                flushQuote()
            }

            // Lists (task, bullet, ordered)
            let leadingSpaces = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            let indent = leadingSpaces / 2
            if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                flushProse()
                listItems.append((indent: indent, marker: "", checked: true, text: String(trimmed.dropFirst(6))))
                i += 1
                continue
            } else if trimmed.hasPrefix("- [ ] ") {
                flushProse()
                listItems.append((indent: indent, marker: "", checked: false, text: String(trimmed.dropFirst(6))))
                i += 1
                continue
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushProse()
                listItems.append((indent: indent, marker: "•", checked: nil, text: String(trimmed.dropFirst(2))))
                i += 1
                continue
            } else if let ordered = Self.orderedListMarkerSplit(trimmed) {
                flushProse()
                listItems.append((indent: indent, marker: ordered.marker, checked: nil, text: ordered.body))
                i += 1
                continue
            } else if !listItems.isEmpty {
                flushList()
            }

            // Use the exact same rendered segment IDs for the chapter outline.
            let headingLevel = trimmed.prefix(while: { $0 == "#" }).count
            let rest = trimmed.dropFirst(headingLevel)
            if indentation <= 3, (1...6).contains(headingLevel), rest.first?.isWhitespace == true {
                let rawTitle = rest.trimmingCharacters(in: .whitespaces)
                let title = rawTitle.hasSuffix("#")
                    ? rawTitle.replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
                    : rawTitle
                if !title.isEmpty {
                    flushProse()
                    result.append(.heading(id: nextId, level: headingLevel, text: title))
                    nextId += 1
                } else {
                    proseLines.append(rawLine)
                }
            } else {
                proseLines.append(rawLine)
            }
            i += 1
        }
        if fence != nil {
            result.append(.code(id: nextId, language: codeLang, body: codeLines.joined(separator: "\n")))
        } else {
            flushAllNonCode()
        }
        return result.isEmpty ? [.prose(id: 0, text: input)] : result
    }
}

/// Real Face ID / Touch ID / Passcode gate protecting Private Bots (`isPrivate == true`).
public struct PrivateBotLockOverlay: View {
    let botName: String
    let onUnlock: () -> Void
    @State private var authError = ""

    public init(botName: String, onUnlock: @escaping () -> Void) {
        self.botName = botName
        self.onUnlock = onUnlock
    }

    public var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(DSTheme.warning.opacity(0.14))
                    .frame(width: 84, height: 84)
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 40))
                    .foregroundColor(DSTheme.warning)
            }
            Text("隐私 Bot 已锁定")
                .font(.title3.weight(.semibold))
            Text("「\(botName)」受设备硬件级认证保护，切后台或离开页面后会自动上锁并清空内存。")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                authenticate()
            } label: {
                Label("使用面容 / 密码解锁", systemImage: "faceid")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            if !authError.isEmpty {
                Text(authError).font(.caption2).foregroundColor(DSTheme.danger)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DSTheme.surfacePrimary)
    }

    private func authenticate() {
        let context = LAContext()
        var err: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁隐私 Bot「\(botName)」") { ok, evalErr in
                DispatchQueue.main.async {
                    if ok {
                        DSHaptics.notify(.success)
                        onUnlock()
                    } else {
                        authError = evalErr?.localizedDescription ?? "验证未通过"
                    }
                }
            }
        } else {
            authError = "请先在设备设置中启用锁屏密码。"
        }
    }
}

public struct DSStatusBadge: View {
    let text: String
    let color: Color
    var icon: String? = nil

    public init(_ text: String, color: Color, icon: String? = nil) {
        self.text = text
        self.color = color
        self.icon = icon
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(color.opacity(0.14))
        .foregroundColor(color)
        .clipShape(Capsule())
    }
}

public struct DSPresetBadge: View {
    let presetId: String
    let label: String

    public init(presetId: String, label: String) {
        self.presetId = presetId
        self.label = label
    }

    public var body: some View {
        DSStatusBadge(
            label,
            color: DSTheme.presetColor(presetId),
            icon: DSTheme.presetIcon(presetId)
        )
    }
}

public struct DSBannerCard: View {
    let icon: String
    let tint: Color
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    public init(icon: String, tint: Color, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.icon = icon
        self.tint = tint
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon)
                .foregroundColor(tint)
                .font(.subheadline.weight(.semibold))
            Text(message)
                .font(.caption)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(tint)
            }
        }
        .padding(12)
        .background(tint.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: DSTheme.cornerCard, style: .continuous))
    }
}

public struct DSBotAvatar: View {
    let initials: String
    let color: Color
    var isPrivate: Bool = false
    var size: CGFloat = 40

    public init(initials: String, color: Color, isPrivate: Bool = false, size: CGFloat = 40) {
        self.initials = initials
        self.color = color
        self.isPrivate = isPrivate
        self.size = size
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(color.gradient)
                .frame(width: size, height: size)
                .overlay(
                    Text(String(initials.prefix(2)).uppercased())
                        .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                )
            if isPrivate {
                Image(systemName: "lock.fill")
                    .font(.system(size: size * 0.24, weight: .bold))
                    .foregroundColor(.white)
                    .padding(3)
                    .background(Circle().fill(DSTheme.warning))
                    .offset(x: 2, y: 2)
            }
        }
    }
}

/// Standardized empty state component for lists and sections (compatible with iOS 16.4+).
public struct DSEmptyStateView: View {
    let icon: String
    let title: String
    let subtitle: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    public init(icon: String, title: String, subtitle: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.secondary.opacity(0.10))
                    .frame(width: 54, height: 54)
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .font(.caption.weight(.semibold))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
    }
}

/// Compact runtime status banner shown at the top of primary tabs.
public struct DSRuntimeStatusBanner: View {
    @ObservedObject var host: LocalAgentHost

    public init(host: LocalAgentHost) {
        self.host = host
    }

    private var statusBadge: String {
        switch host.state {
        case .ready: return "就绪"
        case .failed: return "异常"
        default: return "启动中"
        }
    }

    private var statusIcon: String {
        switch host.state {
        case .ready: return "cpu.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "clock.fill"
        }
    }

    private var statusColor: Color {
        switch host.state {
        case .ready: return DSTheme.success
        case .failed: return DSTheme.danger
        default: return .secondary
        }
    }

    private var statusDescription: String {
        switch host.state {
        case .idle, .starting:
            if !host.startupWaitingPlugins.isEmpty {
                return "正在启动本机 DSH 运行时…（仍在初始化的插件：\(host.startupWaitingPlugins.joined(separator: "、"))）"
            }
            return "正在启动本机 DSH 运行时…"
        case .ready: return "v\(host.appVersion) · SQLite WAL 已就绪"
        case .failed(let message): return message
        }
    }

    public var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill((host.isDSHRecoveryMode ? DSTheme.warning : statusColor).opacity(0.14))
                    .frame(width: 36, height: 36)
                Image(systemName: statusIcon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(host.isDSHRecoveryMode ? DSTheme.warning : statusColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(host.embeddedRuntimeLabel ?? "Node.js + DSH 0.2.3-alpha.2")
                        .font(.subheadline.weight(.semibold))
                    DSStatusBadge(
                        host.isDSHRecoveryMode ? "恢复模式" : statusBadge,
                        color: host.isDSHRecoveryMode ? DSTheme.warning : statusColor
                    )
                }
                Text(host.workspaceError ?? statusDescription)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            if case .failed = host.state {
                Button("重试") {
                    Task { await host.boot() }
                }
                .buttonStyle(.borderedProminent)
                .font(.caption.weight(.semibold))
            }
        }
        .padding(12)
        .background(DSTheme.surfacePrimary)
        .clipShape(RoundedRectangle(cornerRadius: DSTheme.cornerCard, style: .continuous))
        .shadow(color: .black.opacity(0.04), radius: 5, y: 2)
    }
}

/// Shared Model Selection Picker / Input used across Bot creation, editing, and chat toolbar.
public struct ModelSelectionView: View {
    @ObservedObject var host: LocalAgentHost
    @Binding var model: String
    var allowsTyping: Bool
    var endpointURL: String?
    @State private var showPickerSheet = false

    public init(host: LocalAgentHost, model: Binding<String>, allowsTyping: Bool = true, endpointURL: String? = nil) {
        self.host = host
        self._model = model
        self.allowsTyping = allowsTyping
        self.endpointURL = endpointURL
    }

    private var isOfficial: Bool {
        host.isOfficialEndpoint(endpointURL)
    }

    private func displayName(for id: String) -> String {
        let base: String
        switch id {
        case ModelProvider.defaultModel: base = isOfficial ? "DeepSeek Flash" : id
        case ModelProvider.thinkingModel: base = isOfficial ? "DeepSeek Flash · 思考" : id
        case "deepseek-v4-pro": base = isOfficial ? "DeepSeek V4 Pro" : id
        default: base = id
        }
        return host.isFavoriteModel(id) ? "★ \(base)" : base
    }

    public var body: some View {
        let _ = host.modelsCatalogRevision
        let options = host.orderedAvailableModels(for: endpointURL)
        if !options.isEmpty {
            Picker("模型：\(model.isEmpty ? "未选择" : displayName(for: model))", selection: $model) {
                if !model.isEmpty && !options.contains(model) {
                    Text("\(model)（当前）").tag(model)
                }
                ForEach(options, id: \.self) { id in
                    Text(displayName(for: id)).tag(id)
                }
            }
        } else if !allowsTyping {
            Text("当前模型：\(model.isEmpty ? "未设置" : model)（可在设置中拉取列表）")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if allowsTyping {
            HStack(spacing: 8) {
                TextField("手动输入或搜索模型 ID", text: $model)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    showPickerSheet = true
                } label: {
                    Label(options.isEmpty ? "拉取" : "浏览(\(options.count))", systemImage: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .sheet(isPresented: $showPickerSheet) {
                EndpointModelPickerSheet(host: host, model: $model, endpointURL: endpointURL)
            }
        }
    }
}

/// Searchable full-list model picker with favorite pinning, live refresh, and manual ID entry.
public struct EndpointModelPickerSheet: View {
    @ObservedObject var host: LocalAgentHost
    @Binding var model: String
    var title: String
    var endpointURL: String?
    var onApplyAll: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var isRefreshing = false
    @State private var refreshMessage = ""

    public init(
        host: LocalAgentHost,
        model: Binding<String>,
        title: String = "选择模型",
        endpointURL: String? = nil,
        onApplyAll: ((String) -> Void)? = nil
    ) {
        self.host = host
        self._model = model
        self.title = title
        self.endpointURL = endpointURL
        self.onApplyAll = onApplyAll
    }

    private var availableForEndpoint: [String] {
        _ = host.modelsCatalogRevision
        return host.orderedAvailableModels(for: endpointURL)
    }

    private var filteredModels: [String] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = availableForEndpoint
        guard !query.isEmpty else { return all }
        return all.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    public var body: some View {
        NavigationStack {
            List {
                if let ep = endpointURL, !ep.isEmpty, ep != host.apiBaseURL {
                    Section {
                        Label(ep, systemImage: "server.rack")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                if !refreshMessage.isEmpty {
                    Section {
                        Text(refreshMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedQuery.isEmpty && !availableForEndpoint.contains(trimmedQuery) {
                    Section("使用自定义模型 ID") {
                        Button {
                            model = trimmedQuery
                            DSHaptics.notify(.success)
                            dismiss()
                        } label: {
                            Label("使用「\(trimmedQuery)」", systemImage: "plus.circle.fill")
                                .font(.subheadline.monospaced())
                        }
                    }
                }

                Section {
                    if filteredModels.isEmpty {
                        Text(availableForEndpoint.isEmpty
                             ? "当前端点尚未拉取模型列表，点击右上角刷新或直接在搜索框输入模型 ID。"
                             : "未找到匹配「\(searchText)」的模型。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredModels, id: \.self) { id in
                            let selected = model == id
                            let fav = host.isFavoriteModel(id)
                            HStack(spacing: 10) {
                                Button {
                                    host.toggleFavoriteModel(id)
                                    DSHaptics.impact(.light)
                                } label: {
                                    Image(systemName: fav ? "star.fill" : "star")
                                        .foregroundStyle(fav ? .orange : .secondary.opacity(0.6))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    model = id
                                    DSHaptics.notify(.success)
                                    dismiss()
                                } label: {
                                    HStack {
                                        Text(id)
                                            .font(.subheadline.monospaced())
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        Spacer()
                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(DSTheme.brand)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .swipeActions(edge: .trailing) {
                                if let onApplyAll {
                                    Button("应用全部") {
                                        model = id
                                        onApplyAll(id)
                                        DSHaptics.notify(.success)
                                        dismiss()
                                    }
                                    .tint(DSTheme.brand)
                                }
                            }
                        }
                    }
                } header: {
                    Text("可用模型（\(filteredModels.count) 个 · 星标置顶）")
                }
            }
            .searchable(text: $searchText, prompt: "搜索或输入模型 ID")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        guard !isRefreshing else { return }
                        isRefreshing = true
                        refreshMessage = "正在拉取当前端点模型列表…"
                        Task {
                            defer { isRefreshing = false }
                            do {
                                let res = try await host.refreshModels(for: endpointURL)
                                refreshMessage = "已刷新：共 \(res.count) 个模型（\(res.latency) ms）。"
                                DSHaptics.notify(.success)
                            } catch {
                                refreshMessage = "拉取失败：\(error.localizedDescription)"
                                DSHaptics.notify(.warning)
                            }
                        }
                    } label: {
                        if isRefreshing {
                            ProgressView()
                        } else {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                    }
                }
            }
        }
    }
}

#if canImport(UIKit)
/// Reliable UIKit document picker presenter that never conflicts with SwiftUI sheets/alerts
/// and uses `asCopy: true` with `[.item]` so iOS copies any selected file cleanly into the sandbox.
@MainActor
public final class NativeDocumentPicker: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private static var activePresenter: NativeDocumentPicker?
    private let onComplete: ([URL]) -> Void
    private var didComplete = false

    private init(onComplete: @escaping ([URL]) -> Void) {
        self.onComplete = onComplete
    }

    public static func present(
        contentTypes: [UTType] = [.item],
        allowsMultipleSelection: Bool = true,
        onComplete: @escaping ([URL]) -> Void
    ) {
        guard activePresenter == nil else {
            onComplete([])
            return
        }
        let coordinator = NativeDocumentPicker(onComplete: onComplete)
        activePresenter = coordinator
        // Defer one main-queue turn so any triggering SwiftUI Menu/Popover finishes
        // tearing down its presentation transition before UIKit presents the picker.
        DispatchQueue.main.async {
            Self.presentWhenReady(
                coordinator: coordinator,
                contentTypes: contentTypes,
                allowsMultipleSelection: allowsMultipleSelection,
                attempt: 0
            )
        }
    }

    private static func presentWhenReady(
        coordinator: NativeDocumentPicker,
        contentTypes: [UTType],
        allowsMultipleSelection: Bool,
        attempt: Int
    ) {
        guard activePresenter === coordinator, !coordinator.didComplete else { return }
        guard let root = topViewController() else {
            coordinator.finish([], from: nil)
            return
        }
        if let existing = root.presentedViewController, existing.isBeingDismissed {
            if attempt < 8 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    Self.presentWhenReady(
                        coordinator: coordinator,
                        contentTypes: contentTypes,
                        allowsMultipleSelection: allowsMultipleSelection,
                        attempt: attempt + 1
                    )
                }
                return
            }
            coordinator.finish([], from: nil)
            return
        }
        let includesDirectory = contentTypes.contains(.folder) || contentTypes.contains(.directory)
        let picker: UIDocumentPickerViewController
        if includesDirectory {
            picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes)
        } else {
            picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        }
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = coordinator
        picker.presentationController?.delegate = coordinator
        root.present(picker, animated: true)
    }

    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(urls, from: controller)
    }

    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish([], from: controller)
    }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish([], from: nil)
    }

    private func finish(_ urls: [URL], from controller: UIDocumentPickerViewController?) {
        guard !didComplete else { return }
        didComplete = true
        let cb = onComplete
        if Self.activePresenter === self {
            Self.activePresenter = nil
        }
        let deliver: @MainActor () -> Void = {
            DispatchQueue.main.async {
                cb(urls)
            }
        }
        guard let controller else {
            deliver()
            return
        }
        if let transition = controller.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { _ in
                deliver()
            }
        } else if controller.presentingViewController != nil && !controller.isBeingDismissed {
            controller.dismiss(animated: true) {
                deliver()
            }
        } else {
            deliver()
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let window = activeScene?.windows.first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? activeScene?.windows.first
            ?? scenes.flatMap(\.windows).first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
#endif


// MARK: - DesignSystem 3.0 (iOS 26 Liquid Glass · Concentric Geometry · 5x5 Button States · Accessibility)

public enum DSTheme3 {
    // Spatial grid forwarded to DesignSystem 4.0
    public static let s4: CGFloat = 4
    public static let s8: CGFloat = 8
    public static let s12: CGFloat = 12
    public static let s16: CGFloat = 16
    public static let s24: CGFloat = 24
    public static let minTapTarget: CGFloat = DS.Space.minTap

    // Unified semantic tokens forwarded to DS.Color
    public static let brandAdaptive = DS.Color.accent
    public static let activeTeal = DS.Color.statusRunning
    public static let warningAmber = DS.Color.statusWarning
    public static let dangerCrimson = DS.Color.statusDanger

    // Strictly opaque high-contrast surfaces for Content Layer (never glass-on-content)
    public static let contentSurface = DS.Color.canvas
    public static let contentSecondary = DS.Color.surface
    public static let onAccent = DS.Color.onAccent

    /// Concentric corner radius formula: R_inner = max(6, R_outer - padding)
    public static func concentricRadius(outer: CGFloat, padding: CGFloat) -> CGFloat {
        DS.Radius.concentric(outer: outer, padding: padding)
    }

    // Dynamic Type semantic typography (scales cleanly from xSmall to AX5)
    public static let titleFont: Font = .title2.weight(.bold)
    public static let bodyFont: Font = .body
    public static let subheadlineFont: Font = .subheadline
    public static let monoFootnote: Font = .footnote.monospaced()

    /// Risk-tier semantic color + icon + mandatory text prefix (never color-only)
    public static func riskBadge(for tier: ToolRiskTier) -> (prefix: String, icon: String, color: Color) {
        switch tier {
        case .l0ReadOnly:
            return ("[L0]", "checkmark.shield.fill", activeTeal)
        case .l1ScopedMutation:
            return ("[L1]", "lock.shield.fill", brandAdaptive)
        case .l2HighRiskSupplyChain:
            return ("[L2]", "exclamationmark.triangle.fill", dangerCrimson)
        }
    }
}

/// Restrained iOS 26 Liquid Glass container grouping sibling glass controls into one optical layer.
public struct DSGlassContainer<Content: View>: View {
    private let spacing: CGFloat
    private let content: () -> Content

    public init(spacing: CGFloat = DSTheme3.s8, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

/// Applies Apple iOS 26 `.glassEffect(.regular)` strictly to floating Control Layer elements,
/// automatically degrading to opaque high-contrast surfaces under Reduce Transparency or Increased Contrast.
public struct DSLiquidGlassModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private let shape: S

    public init(shape: S) {
        self.shape = shape
    }

    public func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content
                .background(DS.Color.surfaceElevated, in: shape)
                .overlay(shape.strokeBorder(DS.Color.inkPrimary.opacity(0.26), lineWidth: 1))
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                content
                    .glassEffect(.regular, in: shape)
            } else {
                content
                    .background(.ultraThinMaterial, in: shape)
                    .overlay(shape.strokeBorder(DS.Color.specularHighlight, lineWidth: DS.Border.hairline))
                    .shadow(color: DS.Color.shadowAmbient, radius: 12, y: 4)
            }
            #else
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(DS.Color.specularHighlight, lineWidth: DS.Border.hairline))
                .shadow(color: DS.Color.shadowAmbient, radius: 12, y: 4)
            #endif
        }
    }
}

/// DesignSystem 4.0 unified elevation hierarchy for surfaces, floating pills, and bottom docks.
public enum DSElevationLevel: Sendable {
    case flat
    case card
    case floating
    case dock
}

private struct DSElevationModifier: ViewModifier {
    let level: DSElevationLevel

    func body(content: Content) -> some View {
        // Keep the content in one structural branch. The composer changes this
        // level when it gains focus; branching around content destroys/recreates
        // the text input while UIKit is making it first responder.
        content.shadow(color: DS.Color.shadowAmbient.opacity(level == .flat ? 0 : 1),
                       radius: shadowRadius, y: shadowOffset)
    }

    private var shadowRadius: CGFloat {
        switch level {
        case .flat: return 0
        case .card: return 4
        case .floating: return 10
        case .dock: return 16
        }
    }

    private var shadowOffset: CGFloat {
        switch level {
        case .flat: return 0
        case .card: return 1.5
        case .floating: return 3
        case .dock: return 5
        }
    }
}

/// Reusable tactile press style for DS 4.0 buttons and interactive cards.
public struct DSPressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    public let scale: CGFloat
    public let pressedOpacity: Double

    public init(scale: CGFloat = 0.96, pressedOpacity: Double = 0.88) {
        self.scale = scale
        self.pressedOpacity = pressedOpacity
    }

    public func makeBody(configuration: Configuration) -> some View {
        let activePress = configuration.isPressed && isEnabled
        configuration.label
            .scaleEffect(activePress && !reduceMotion ? scale : 1.0)
            .opacity(!isEnabled ? 0.52 : (activePress ? pressedOpacity : 1.0))
            .animation(reduceMotion ? nil : DS.Motion.press, value: activePress)
    }
}

public extension View {
    func dsLiquidGlass<S: InsettableShape>(in shape: S) -> some View {
        modifier(DSLiquidGlassModifier(shape: shape))
    }

    func dsElevation(_ level: DSElevationLevel) -> some View {
        modifier(DSElevationModifier(level: level))
    }
}

/// Five canonical DesignSystem 3.0 button variants.
public enum DSButtonVariant: Sendable {
    case prominent
    case glass
    case chip
    case dangerL2
    case ghost
}

/// Complete 5-state button (Default / Hover / Pressed 0.96x / Disabled / Loading) with DSHaptics
/// and minimum 44x44 pt hit area.
public struct DSActionButton: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private let title: String
    private let icon: String?
    private let variant: DSButtonVariant
    private let isLoading: Bool
    private let action: () -> Void

    public init(
        _ title: String,
        icon: String? = nil,
        variant: DSButtonVariant = .prominent,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.variant = variant
        self.isLoading = isLoading
        self.action = action
    }

    public var body: some View {
        Button {
            guard !isLoading else { return }
            switch variant {
            case .prominent, .dangerL2: DSHaptics.impact(.medium)
            case .glass, .ghost: DSHaptics.impact(.light)
            case .chip: DSHaptics.impact(.soft)
            }
            action()
        } label: {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(foregroundColor)
                } else if let icon {
                    Image(systemName: icon)
                        .font(variant == .chip ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                }
                Text(title)
                    .font(variant == .chip ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, variant == .chip ? DSTheme3.s12 : DSTheme3.s16)
            .frame(minHeight: DSTheme3.minTapTarget)
            .contentShape(Capsule())
        }
        .buttonStyle(DSInteractivePressStyle(
            variant: variant,
            isHovered: isHovered,
            isDisabled: !isEnabled,
            isLoading: isLoading,
            reduceMotion: reduceMotion
        ))
        .disabled(isLoading || !isEnabled)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isLoading ? "加载中" : "")
    }

    private var foregroundColor: Color {
        if !isEnabled { return .secondary }
        switch variant {
        case .prominent, .dangerL2: return DSTheme3.onAccent
        case .glass, .chip, .ghost: return .primary
        }
    }
}

private struct DSInteractivePressStyle: ButtonStyle {
    let variant: DSButtonVariant
    let isHovered: Bool
    let isDisabled: Bool
    let isLoading: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && !isDisabled && !isLoading
        styledBackground(configuration.label, pressed: pressed)
            .scaleEffect(pressed ? 0.96 : 1.0)
            .opacity(isDisabled ? 0.55 : (isLoading ? 0.88 : 1.0))
            .overlay(
                Capsule()
                    .strokeBorder(
                        isHovered && !isDisabled ? DSTheme3.brandAdaptive.opacity(0.65) : .clear,
                        lineWidth: 2
                    )
            )
            .animation(
                reduceMotion ? nil : DS.Motion.micro,
                value: pressed
            )
    }

    @ViewBuilder
    private func styledBackground(_ label: Configuration.Label, pressed: Bool) -> some View {
        switch variant {
        case .prominent:
            label.background(
                (isDisabled ? Color.secondary.opacity(0.25) : DSTheme3.brandAdaptive.opacity(pressed ? 0.85 : 1.0)),
                in: Capsule()
            )
        case .dangerL2:
            label.background(
                (isDisabled ? Color.secondary.opacity(0.25) : DSTheme3.dangerCrimson.opacity(pressed ? 0.85 : 1.0)),
                in: Capsule()
            )
        case .glass:
            label.dsLiquidGlass(in: Capsule())
        case .chip:
            label
                .dsLiquidGlass(in: Capsule())
                .overlay(Capsule().strokeBorder(DSTheme3.brandAdaptive.opacity(0.28), lineWidth: 1))
        case .ghost:
            label.background(pressed ? Color.primary.opacity(0.08) : Color.clear, in: Capsule())
        }
    }
}


/// Dynamic Type-aware precision font styles anchored to DesignSystem 4.0 baselines.
/// Scales smoothly from xSmall through AX5 using `@ScaledMetric(relativeTo:)`.
public enum DSFontStyle: Sendable {
    case display       // 19 pt bold
    case navTitle      // 15 pt semibold
    case navMeta       // 11 pt medium
    case chatBody      // 14.5 pt regular
    case intentTitle   // 13 pt medium
    case thinkingBody  // 12.5 pt regular
    case codeBlock     // 12 pt monospaced
    case metaMono      // 11 pt monospaced
    case microBadge    // 10 pt semibold monospacedDigit
    case captionSemibold // 12 pt semibold
    case captionRegular  // 11.5 pt regular
}

private struct DSScaledFontModifier: ViewModifier {
    let style: DSFontStyle
    @ScaledMetric private var scaledSize: CGFloat

    init(style: DSFontStyle) {
        self.style = style
        switch style {
        case .display:
            _scaledSize = ScaledMetric(wrappedValue: 19, relativeTo: .title2)
        case .navTitle:
            _scaledSize = ScaledMetric(wrappedValue: 15, relativeTo: .headline)
        case .navMeta:
            _scaledSize = ScaledMetric(wrappedValue: 11, relativeTo: .caption)
        case .chatBody:
            _scaledSize = ScaledMetric(wrappedValue: 14.5, relativeTo: .body)
        case .intentTitle:
            _scaledSize = ScaledMetric(wrappedValue: 13, relativeTo: .subheadline)
        case .thinkingBody:
            _scaledSize = ScaledMetric(wrappedValue: 12.5, relativeTo: .footnote)
        case .codeBlock:
            _scaledSize = ScaledMetric(wrappedValue: 12, relativeTo: .footnote)
        case .metaMono:
            _scaledSize = ScaledMetric(wrappedValue: 11, relativeTo: .caption)
        case .microBadge:
            _scaledSize = ScaledMetric(wrappedValue: 10, relativeTo: .caption2)
        case .captionSemibold:
            _scaledSize = ScaledMetric(wrappedValue: 12, relativeTo: .caption)
        case .captionRegular:
            _scaledSize = ScaledMetric(wrappedValue: 11.5, relativeTo: .caption)
        }
    }

    func body(content: Content) -> some View {
        switch style {
        case .display:
            content.font(.system(size: scaledSize, weight: .bold))
        case .navTitle:
            content.font(.system(size: scaledSize, weight: .semibold))
        case .navMeta:
            content.font(.system(size: scaledSize, weight: .medium))
        case .chatBody:
            content.font(.system(size: scaledSize, weight: .regular))
        case .intentTitle:
            content.font(.system(size: scaledSize, weight: .medium))
        case .thinkingBody:
            content.font(.system(size: scaledSize, weight: .regular))
        case .codeBlock:
            content.font(.system(size: scaledSize, weight: .regular, design: .monospaced))
        case .metaMono:
            content.font(.system(size: scaledSize, weight: .regular, design: .monospaced).monospacedDigit())
        case .microBadge:
            content.font(.system(size: scaledSize, weight: .semibold).monospacedDigit())
        case .captionSemibold:
            content.font(.system(size: scaledSize, weight: .semibold))
        case .captionRegular:
            content.font(.system(size: scaledSize, weight: .regular))
        }
    }
}

public extension View {
    /// Applies a DesignSystem 4.0 precision font that scales cleanly with Dynamic Type (xSmall -> AX5).
    func dsFont(_ style: DSFontStyle) -> some View {
        modifier(DSScaledFontModifier(style: style))
    }
}
