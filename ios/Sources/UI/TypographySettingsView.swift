import SwiftUI
import Combine
#if canImport(UIKit)
import UIKit
#endif

/// Font family style selectable for UI components.
public enum DSFontDesignOption: String, CaseIterable, Identifiable, Sendable {
    case `default` = "default"
    case rounded = "rounded"
    case serif = "serif"
    case monospaced = "monospaced"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .default: return "系统默认"
        case .rounded: return "圆润现代"
        case .serif: return "优雅衬线"
        case .monospaced: return "等宽极客"
        }
    }

    public var swiftUIDesign: Font.Design {
        switch self {
        case .default: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
}

/// Global per-component typography preferences persisted in UserDefaults.
/// Controls chat body, code blocks, tool cards, composer input, headings, and metadata captions independently.
@MainActor
public final class DSTypographySettings: ObservableObject {
    public static let shared = DSTypographySettings()

    private enum Keys {
        static let chatBodySize = "dsbot.typography.chatBodySize"
        static let codeBlockSize = "dsbot.typography.codeBlockSize"
        static let toolCardSize = "dsbot.typography.toolCardSize"
        static let composerSize = "dsbot.typography.composerSize"
        static let headingSize = "dsbot.typography.headingSize"
        static let metaCaptionSize = "dsbot.typography.metaCaptionSize"
        static let lineSpacing = "dsbot.typography.lineSpacing"
        static let fontDesign = "dsbot.typography.fontDesign"
        static let followDynamicType = "dsbot.typography.followDynamicType"
    }

    @Published public var chatBodySize: Double {
        didSet { UserDefaults.standard.set(chatBodySize, forKey: Keys.chatBodySize) }
    }
    @Published public var codeBlockSize: Double {
        didSet { UserDefaults.standard.set(codeBlockSize, forKey: Keys.codeBlockSize) }
    }
    @Published public var toolCardSize: Double {
        didSet { UserDefaults.standard.set(toolCardSize, forKey: Keys.toolCardSize) }
    }
    @Published public var composerSize: Double {
        didSet { UserDefaults.standard.set(composerSize, forKey: Keys.composerSize) }
    }
    @Published public var headingSize: Double {
        didSet { UserDefaults.standard.set(headingSize, forKey: Keys.headingSize) }
    }
    @Published public var metaCaptionSize: Double {
        didSet { UserDefaults.standard.set(metaCaptionSize, forKey: Keys.metaCaptionSize) }
    }
    @Published public var lineSpacing: Double {
        didSet { UserDefaults.standard.set(lineSpacing, forKey: Keys.lineSpacing) }
    }
    @Published public var fontDesign: DSFontDesignOption {
        didSet { UserDefaults.standard.set(fontDesign.rawValue, forKey: Keys.fontDesign) }
    }
    @Published public var followDynamicType: Bool {
        didSet { UserDefaults.standard.set(followDynamicType, forKey: Keys.followDynamicType) }
    }

    private var contentSizeChanges: AnyCancellable?

    private init() {
        let d = UserDefaults.standard
        let load: (String, Double, ClosedRange<Double>) -> Double = { key, fallback, range in
            let v = d.object(forKey: key) as? Double ?? fallback
            return v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : fallback
        }
        self.chatBodySize = load(Keys.chatBodySize, 14.5, 12.0...22.0)
        self.codeBlockSize = load(Keys.codeBlockSize, 12.5, 10.0...18.0)
        self.toolCardSize = load(Keys.toolCardSize, 12.5, 10.0...16.0)
        self.composerSize = load(Keys.composerSize, 14.5, 13.0...20.0)
        self.headingSize = load(Keys.headingSize, 15.5, 14.0...22.0)
        self.metaCaptionSize = load(Keys.metaCaptionSize, 11.0, 9.0...14.0)
        self.lineSpacing = load(Keys.lineSpacing, 3.0, 1.0...9.0)
        let rawDesign = d.string(forKey: Keys.fontDesign) ?? DSFontDesignOption.default.rawValue
        self.fontDesign = DSFontDesignOption(rawValue: rawDesign) ?? .default
        self.followDynamicType = d.object(forKey: Keys.followDynamicType) as? Bool ?? true
        // UIFontMetrics creates fixed point sizes. Refresh cached rows on a
        // system size change even if no new message or token arrives.
        contentSizeChanges = NotificationCenter.default.publisher(for: UIContentSizeCategory.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.followDynamicType else { return }
                self.objectWillChange.send()
            }
    }

    private func scaledPointSize(_ base: Double, for textStyle: UIFont.TextStyle) -> CGFloat {
        guard followDynamicType else { return CGFloat(base) }
        #if canImport(UIKit)
        return UIFontMetrics(forTextStyle: textStyle).scaledValue(for: CGFloat(base))
        #else
        return CGFloat(base)
        #endif
    }

    public var chatBodyFont: Font {
        .system(size: scaledPointSize(chatBodySize, for: .body), weight: .regular, design: fontDesign.swiftUIDesign)
    }

    public var codeBlockFont: Font {
        .system(size: scaledPointSize(codeBlockSize, for: .footnote), weight: .regular, design: .monospaced)
    }

    public var inlineCodeFont: Font {
        .system(size: scaledPointSize(max(10.5, chatBodySize - 1.5), for: .body), weight: .medium, design: .monospaced)
    }

    public var toolCardFont: Font {
        .system(size: scaledPointSize(toolCardSize, for: .subheadline), weight: .semibold, design: fontDesign.swiftUIDesign)
    }

    // Keep the original 12 / 11.5 pt hierarchy at the default card and caption sizes.
    var reasoningTitleFont: Font {
        .system(size: scaledPointSize(max(10, toolCardSize - 1), for: .caption1),
                weight: .semibold, design: fontDesign.swiftUIDesign)
    }

    var diagnosticFont: Font {
        .system(size: scaledPointSize(metaCaptionSize + 0.5, for: .caption1),
                design: fontDesign.swiftUIDesign)
    }

    var timingFont: Font {
        .system(size: scaledPointSize(metaCaptionSize, for: .caption2), design: .monospaced).monospacedDigit()
    }

    private var reasoningPointSize: CGFloat {
        scaledPointSize(max(10, chatBodySize - 2), for: .footnote)
    }

    var reasoningReaderFont: UIFont {
        let design: UIFontDescriptor.SystemDesign
        switch fontDesign {
        case .default: design = .default
        case .rounded: design = .rounded
        case .serif: design = .serif
        case .monospaced: design = .monospaced
        }
        let base = UIFont.systemFont(ofSize: reasoningPointSize)
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return UIFont(descriptor: descriptor, size: base.pointSize)
    }

    var reasoningBodyFont: Font {
        .system(size: reasoningPointSize,
                design: fontDesign.swiftUIDesign)
    }

    public var toolPillFont: Font {
        .system(size: scaledPointSize(max(10.0, toolCardSize - 1.0), for: .caption1), weight: .medium, design: .monospaced)
    }

    public var composerFont: Font {
        .system(size: scaledPointSize(composerSize, for: .body), weight: .regular, design: fontDesign.swiftUIDesign)
    }

    public func headingFont(level: Int) -> Font {
        let delta: Double = level <= 1 ? 2.0 : (level == 2 ? 0.75 : 0.0)
        return .system(size: scaledPointSize(headingSize + min(delta, 1), for: .body), weight: level <= 2 ? .bold : .semibold, design: fontDesign.swiftUIDesign)
    }

    public var metaCaptionFont: Font {
        .system(size: scaledPointSize(metaCaptionSize, for: .caption1), weight: .regular, design: fontDesign.swiftUIDesign)
    }

    public var summaryLabel: String {
        "正文 \(String(format: "%.1f", chatBodySize))pt · 代码 \(String(format: "%.1f", codeBlockSize))pt · \(fontDesign.label)"
    }

    public func applyPrecisionPreset() {
        chatBodySize = 14.5
        codeBlockSize = 12.5
        toolCardSize = 12.5
        composerSize = 14.5
        headingSize = 15.5
        metaCaptionSize = 11.0
        lineSpacing = 3.0
        fontDesign = .default
    }

    func restoreDefaults() {
        applyPrecisionPreset()
        followDynamicType = true
    }

    public func applyCompactPreset() {
        applyPrecisionPreset()
    }

    public func applyStandardPreset() {
        chatBodySize = 15.0
        codeBlockSize = 12.5
        toolCardSize = 12.0
        composerSize = 15.0
        headingSize = 16.5
        metaCaptionSize = 11.0
        lineSpacing = 4.0
        fontDesign = .default
    }

    public func applyLargePreset() {
        chatBodySize = 17.5
        codeBlockSize = 14.0
        toolCardSize = 13.5
        composerSize = 17.0
        headingSize = 19.0
        metaCaptionSize = 12.5
        lineSpacing = 5.5
        fontDesign = .default
    }
}

/// Settings page allowing independent font size, spacing, and family customization
/// for every major UI component with a live interactive chat preview.
public struct TypographySettingsView: View {
    @ObservedObject private var settings = DSTypographySettings.shared

    public init() {}

    public var body: some View {
        List {
            Section("实时效果预览") {
                livePreviewCard
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    .listRowBackground(Color.clear)
            }

            Section {
                presetLayout {
                    presetButton(title: "紧凑高密", subtitle: "14.5pt", tint: DS.Color.statusThinking) {
                        settings.applyCompactPreset()
                    }
                    presetButton(title: "标准均衡", subtitle: "15pt", tint: DS.Color.accent) {
                        settings.applyStandardPreset()
                    }
                    presetButton(title: "大字护眼", subtitle: "17.5pt", tint: DS.Color.statusSuccess) {
                        settings.applyLargePreset()
                    }
                }
                .padding(.vertical, 4)

                Picker("会话字体风格", selection: $settings.fontDesign) {
                    ForEach(DSFontDesignOption.allCases) { opt in
                        Text(opt.label).tag(opt)
                    }
                }

                Toggle(isOn: $settings.followDynamicType) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("跟随系统动态字体（Dynamic Type）")
                            .dsFont(.intentTitle)
                        Text("开启后，聊天正文、长回复报告与工具卡均基于下方基准字号随 iOS 系统字号实时缩放。")
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                    }
                }
            } header: {
                Text("一键排版预设与动态字号")
            } footer: {
                Text("预设调整会话排版。系统菜单和设置控件跟随 iOS 字号，终端可单独调整。")
            }

            Section("各构件字体大小") {
                fontSliderRow(
                    title: "聊天正文",
                    subtitle: "对话气泡与 Markdown 段落",
                    icon: "text.bubble.fill",
                    tint: DS.Color.accent,
                    value: $settings.chatBodySize,
                    range: 12...22,
                    step: 0.5
                )
                fontSliderRow(
                    title: "标题与章节",
                    subtitle: "Markdown 各级标题，以三级标题为基准",
                    icon: "textformat.size.larger",
                    tint: .purple,
                    value: $settings.headingSize,
                    range: 14...22,
                    step: 0.5
                )
                fontSliderRow(
                    title: "会话代码块",
                    subtitle: "等宽代码与命令示例，终端字号在终端内调整",
                    icon: "chevron.left.forwardslash.chevron.right",
                    tint: .teal,
                    value: $settings.codeBlockSize,
                    range: 10...18,
                    step: 0.5
                )
                fontSliderRow(
                    title: "工具与思考卡片",
                    subtitle: "工具标题、运行轨迹与思考标题",
                    icon: "wrench.and.screwdriver.fill",
                    tint: .orange,
                    value: $settings.toolCardSize,
                    range: 10...16,
                    step: 0.5
                )
                fontSliderRow(
                    title: "底部输入框",
                    subtitle: "消息输入与插话引导编辑框",
                    icon: "keyboard",
                    tint: .indigo,
                    value: $settings.composerSize,
                    range: 13...20,
                    step: 0.5
                )
                fontSliderRow(
                    title: "次要标签与时间",
                    subtitle: "思考耗时、字数和工具错误说明",
                    icon: "clock",
                    tint: .secondary,
                    value: $settings.metaCaptionSize,
                    range: 9...14,
                    step: 0.5
                )
                fontSliderRow(
                    title: "正文行间距",
                    subtitle: "多行文本纵向呼吸感",
                    icon: "line.3.horizontal",
                    tint: .blue,
                    value: $settings.lineSpacing,
                    range: 1...9,
                    step: 0.5,
                    unit: "pt"
                )
            }

            Section {
                Button(role: .destructive) {
                    settings.restoreDefaults()
                    DSHaptics.impact(.light)
                } label: {
                    HStack {
                        Spacer()
                        Label("恢复全部构件默认字体", systemImage: "arrow.counterclockwise")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                    }
                }
            }
        }
        .navigationTitle("外观与各构件字体")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @Environment(\.dynamicTypeSize) private var dynamicType

    private var presetLayout: AnyLayout {
        dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
    }

    private var livePreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(DS.Color.accent.gradient)
                    .frame(width: 18, height: 18)
                    .overlay(
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(DS.Color.onAccent)
                    )
                Text("Chief")
                    .font(settings.metaCaptionFont.weight(.semibold))
                Text("07:25")
                    .font(settings.metaCaptionFont)
                    .foregroundStyle(.tertiary)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("一、自检结果与修复摘要")
                    .font(settings.headingFont(level: 2))
                Text("所有核心工具链均已就绪，工作区文件与持久化运行环境正常。")
                    .font(settings.chatBodyFont)
                    .lineSpacing(settings.lineSpacing)
                Text("python3 -c \"print('ready', 42)\"")
                    .font(settings.codeBlockFont)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Color.canvas.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
            }
            .padding(12)
            .background(DS.Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )

            HStack(spacing: 8) {
                Label("深度思考", systemImage: "brain.head.profile")
                    .font(settings.reasoningTitleFont)
                    .foregroundStyle(DS.Color.statusThinking)
                Spacer(minLength: 4)
                Text("2.4s  128 字")
                    .font(settings.timingFont)
                    .foregroundStyle(DS.Color.inkSecondary)
            }
            .padding(10)
            .background(DS.Color.statusThinking.opacity(0.16), in: RoundedRectangle(cornerRadius: DS.Radius.sm))

            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(DS.Color.statusSuccess)
                Text("执行了 2 项工具调用 · 全部成功")
                    .font(settings.toolCardFont)
                Spacer()
                Text("node_exec")
                    .font(settings.toolPillFont)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(DS.Color.canvas)
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(DS.Color.surface.opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))

            HStack {
                Text("给 Chief 发消息…")
                    .font(settings.composerFont)
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title3)
                    .foregroundStyle(DS.Color.accent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(DS.Color.surface.opacity(0.65))
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        }
        .padding(12)
        .background(DS.Color.canvas)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 0.75)
        )
    }

    private func presetButton(title: String, subtitle: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            action()
            DSHaptics.impact(.light)
        } label: {
            VStack(spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(tint)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(tint.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(tint.opacity(0.25), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func fontSliderRow(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        unit: String = "pt"
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22, height: 22)
                    .background(tint.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(String(format: "%.1f", value.wrappedValue)) \(unit)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.10))
                    .clipShape(Capsule())
            }
            Slider(value: value, in: range, step: step)
                .tint(tint)
                .accessibilityLabel(title)
                .accessibilityValue("\(String(format: "%.1f", value.wrappedValue)) \(unit)")
        }
        .padding(.vertical, 2)
    }
}

// Observe inside each label so equatable timeline rows can stay cached while
// typography changes, even when no new text is streaming.
enum ConversationFontRole {
    case toolTitle, streamToolTitle, reasoningTitle, reasoningBody, diagnostic, timing, metadata
}

private struct ConversationFont: ViewModifier {
    @ObservedObject private var settings = DSTypographySettings.shared
    let role: ConversationFontRole

    func body(content: Content) -> some View {
        switch role {
        case .toolTitle: content.font(settings.toolCardFont)
        case .streamToolTitle: content.font(settings.reasoningTitleFont.weight(.medium))
        case .reasoningTitle: content.font(settings.reasoningTitleFont)
        case .reasoningBody: content.font(settings.reasoningBodyFont)
        case .diagnostic: content.font(settings.diagnosticFont)
        case .timing: content.font(settings.timingFont)
        case .metadata: content.font(settings.metaCaptionFont)
        }
    }
}

extension View {
    func conversationFont(_ role: ConversationFontRole) -> some View {
        modifier(ConversationFont(role: role))
    }
}
