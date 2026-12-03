import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Routing is based on the display name, never on content sniffing. Executable
/// markup is offered only as a secondary, explicitly selected renderer.
public enum DSBotFileRenderer: Hashable {
    case text, markdown, image, pdf, quickLook
    case webPreview

    public var label: String {
        switch self {
        case .text: return "源码"
        case .markdown: return "Markdown"
        case .image: return "图片"
        case .pdf: return "PDF"
        case .quickLook: return "快速查看"
        case .webPreview: return "网页预览"
        }
    }

    public static func isPicture(_ filename: String) -> Bool {
        candidates(for: filename).first == .image
    }

    public static func candidates(for filename: String) -> [Self] {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "md", "markdown", "mdown", "mkd": return [.markdown, .text]
        case "html", "htm", "xhtml", "svg": return [.text, .webPreview]
        case "pdf": return [.pdf]
        case "doc", "docx", "xls", "xlsx", "xlsm", "ppt", "pptx", "pages", "numbers", "key",
             "rtf", "rtfd", "odt", "ods", "odp", "usdz", "epub":
            return [.quickLook]
        default: break
        }
        if DSCodeLanguage.detect(fileExtension: ext).family != .plain { return [.text] }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return [.text] }
        if type.conforms(to: .image) { return [.image] }
        if type.conforms(to: .audiovisualContent) { return [.quickLook] }
        return [.text]
    }
}

public struct DSCodeLanguage {
    enum Family: Equatable {
        case plain, markup, config, slashComments, hashComments, sql, styling
    }

    public let displayName: String
    public let accent: Color
    public let defaultWrap: Bool
    let family: Family

    public static func detect(fileExtension: String) -> Self {
        let ext = fileExtension.lowercased()
        func code(_ title: String, _ color: Color, _ family: Family = .slashComments) -> Self {
            Self(displayName: title, accent: color, defaultWrap: false, family: family)
        }
        switch ext {
        case "swift": return code("Swift", .orange)
        case "js", "mjs", "cjs", "jsx": return code("JavaScript", .orange)
        case "ts", "mts", "cts", "tsx": return code("TypeScript", .blue)
        case "py", "pyw": return code("Python", .blue, .hashComments)
        case "sh", "bash", "zsh", "fish": return code("Shell", .green, .hashComments)
        case "rb": return code("Ruby", .red, .hashComments)
        case "c", "h": return code("C", .blue)
        case "cc", "cpp", "hpp", "cxx": return code("C++", .blue)
        case "m", "mm": return code("Objective-C", .blue)
        case "cs": return code("C#", .purple)
        case "go": return code("Go", .teal)
        case "rs": return code("Rust", .orange)
        case "kt", "kts": return code("Kotlin", .purple)
        case "java": return code("Java", .orange)
        case "php": return code("PHP", .purple)
        case "sql": return code("SQL", .teal, .sql)
        case "json", "jsonc": return code("JSON", .pink, .config)
        case "yaml", "yml": return code("YAML", .pink, .hashComments)
        case "toml", "ini", "conf", "env": return code(ext.uppercased(), .teal, .hashComments)
        case "html", "htm", "xhtml": return code("HTML", .orange, .markup)
        case "xml", "plist", "svg": return code(ext.uppercased(), .orange, .markup)
        case "css", "scss", "less": return code(ext.uppercased(), .purple, .styling)
        case "csv", "tsv": return code(ext.uppercased(), .teal, .plain)
        case "md", "markdown", "mdown", "mkd":
            return Self(displayName: "Markdown", accent: .blue, defaultWrap: true, family: .plain)
        default: return Self(displayName: "纯文本", accent: .secondary, defaultWrap: true, family: .plain)
        }
    }
}

public enum DSCodeSyntaxHighlighter {
    private static let keywords: Set<String> = Set("""
        let var const static public private internal protected package import from export as default         func function def fn class struct interface protocol enum type extension implements extends         for while if then fi elif else switch case match guard when do try catch except finally throw         throws return yield await async break continue in of new self super this         true false null nil none undefined and or not select where join order group by insert update         delete begin end into values limit with create table union
        """.split(separator: " ").map(String.init))

    public static func highlightLine(_ line: String, language: DSCodeLanguage) -> AttributedString {
        var result = AttributedString()
        var i = line.startIndex
        func emit(_ end: String.Index, _ color: Color? = nil) {
            var run = AttributedString(line[i..<end])
            if let color { run.foregroundColor = color }
            result.append(run)
            i = end
        }
        if language.family == .plain { return AttributedString(line) }
        while i < line.endIndex {
            let tail = line[i...]
            let char = line[i]
            let next = line.index(after: i)
            let hasSlashComments = language.family == .slashComments || language.family == .config
            if (hasSlashComments && tail.hasPrefix("//"))
                || (language.family == .hashComments && char == "#")
                || (language.family == .sql && tail.hasPrefix("--")) {
                emit(line.endIndex, .secondary)
            } else if ((hasSlashComments || language.family == .styling) && tail.hasPrefix("/*"))
                      || (language.family == .markup && tail.hasPrefix("<!--")) {
                let marker = language.family == .markup ? "-->" : "*/"
                emit(line[next...].range(of: marker)?.upperBound ?? line.endIndex, .secondary)
            } else if char == "\"" || char == "'" || char == "`" {
                var end = next
                while end < line.endIndex {
                    let current = line[end]
                    line.formIndex(after: &end)
                    if current == char { break }
                    if current == "\\" && end < line.endIndex { line.formIndex(after: &end) }
                }
                emit(end, .green)
            } else if char.isLetter || char == "_" || char.isNumber {
                var end = next
                while end < line.endIndex, line[end].isLetter || line[end].isNumber || line[end] == "_" {
                    line.formIndex(after: &end)
                }
                let word = line[i..<end]
                let token = language.family == .sql ? word.lowercased() : String(word)
                if char.isNumber {
                    emit(end, .orange)
                } else if keywords.contains(token) ||
                            (language.family == .hashComments && ["True", "False", "None"].contains(token)) {
                    emit(end, .purple)
                } else {
                    emit(end)
                }
            } else if language.family == .markup && (char == "<" || char == ">") {
                emit(next, .blue)
            } else {
                var end = next
                while end < line.endIndex, line[end].isWhitespace { line.formIndex(after: &end) }
                emit(end)
            }
        }
        return result
    }
}

/// Decodes a prefix/suffix without replacing scalars split by a byte boundary.
enum DSPreviewUTF8 {
    static func prefix<T: Collection>(_ bytes: T, limit: Int) -> String where T.Element == UInt8 {
        let picked = bytes.prefix(limit)
        return String(decoding: droppingIncompleteTail(picked), as: UTF8.self)
    }

    static func suffix<T: Collection>(_ bytes: T, limit: Int) -> String where T.Element == UInt8 {
        let picked = bytes.suffix(limit).drop(while: isContinuation)
        return String(decoding: picked, as: UTF8.self)
    }

    static func droppingIncompleteTail<T: Collection>(_ bytes: T) -> [UInt8] where T.Element == UInt8 {
        var output = Array(bytes)
        guard !output.isEmpty else { return output }
        var lead = output.count - 1
        while lead > 0 && isContinuation(output[lead]) { lead -= 1 }
        let first = output[lead]
        let width: Int
        switch first {
        case 0xC2...0xDF: width = 2
        case 0xE0...0xEF: width = 3
        case 0xF0...0xF4: width = 4
        default: return output
        }
        if output.count - lead < width && output[(lead + 1)...].allSatisfy(isContinuation) {
            output.removeLast(output.count - lead)
        }
        return output
    }

    private static func isContinuation(_ byte: UInt8) -> Bool { byte & 0xC0 == 0x80 }
}

enum DSPreviewLoadError: LocalizedError {
    case notLocalFile, notRegularFile, unreadable, textEncoding, imageUnreadable, imageTooLarge
    var errorDescription: String? {
        switch self {
        case .notLocalFile: return "只能预览工作区中的本地文件。"
        case .notRegularFile: return "这个路径不是可预览的普通文件。"
        case .unreadable: return "无法读取文件。它可能已被移动、删除，或不可访问。"
        case .textEncoding: return "无法按 UTF-8 读取此文件。请使用系统分享或其他编辑器。"
        case .imageUnreadable: return "无法解码图片。请使用系统分享或其他应用打开。"
        case .imageTooLarge: return "图片超过安全预览上限。请先缩小图片再打开或标注。"
        }
    }
}

struct DSPreviewSource {
    static let editableByteLimit = 2 * 1024 * 1024
    let text: String
    let isComplete: Bool
    let byteCount: Int
    let lineCount: Int

    init(complete text: String) {
        self.init(text: text, isComplete: true, byteCount: text.utf8.count)
    }

    private init(text: String, isComplete: Bool, byteCount: Int) {
        self.text = text
        self.isComplete = isComplete
        self.byteCount = byteCount
        self.lineCount = text.isEmpty ? 0 : 1 + text.reduce(0) { $0 + ($1.isNewline ? 1 : 0) }
    }

    static func read(_ url: URL, byteLimit: Int = editableByteLimit) throws -> Self {
        guard url.isFileURL else { throw DSPreviewLoadError.notLocalFile }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else {
            throw DSPreviewLoadError.unreadable
        }
        guard values.isRegularFile == true else { throw DSPreviewLoadError.notRegularFile }
        guard let file = try? FileHandle(forReadingFrom: url) else { throw DSPreviewLoadError.unreadable }
        defer { try? file.close() }

        let limit = max(1, min(byteLimit, editableByteLimit))
        var bytes = Data()
        do {
            while bytes.count <= limit {
                try Task.checkCancellation()
                guard let chunk = try file.read(upToCount: min(64 * 1024, limit + 1 - bytes.count)),
                      !chunk.isEmpty else { break }
                bytes.append(chunk)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DSPreviewLoadError.unreadable
        }

        let isComplete = bytes.count <= limit
        let payload = isComplete ? bytes : Data(DSPreviewUTF8.droppingIncompleteTail(bytes.prefix(limit)))
        guard let text = String(data: payload, encoding: .utf8) else { throw DSPreviewLoadError.textEncoding }
        return Self(text: text, isComplete: isComplete, byteCount: isComplete ? bytes.count : max(bytes.count, values.fileSize ?? 0))
    }
}

/// Bounded initial window. Full editing and copying remain in the sheet.
struct DSFilePreviewWindow {
    static let byteLimit = 512 * 1024
    static let lineLimit = 4_000
    static let lineByteLimit = 4_096

    static let matchLimit = 500
    let lines: [String]
    let wasClipped: Bool
    let matchLineNumbers: [Int]?
    let matchCount: Int?

    init(_ text: String) {
        let bytes = text.utf8
        let prefix = bytes.prefix(Self.byteLimit + 1)
        var clipped = prefix.count > Self.byteLimit
        let initial = DSPreviewUTF8.prefix(prefix, limit: Self.byteLimit)
        let rows = initial.split(maxSplits: Self.lineLimit, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        clipped = clipped || rows.count > Self.lineLimit
        lines = rows.prefix(Self.lineLimit).map { row in
            let part = row.utf8.prefix(Self.lineByteLimit + 1)
            if part.count <= Self.lineByteLimit { return String(row) }
            clipped = true
            return DSPreviewUTF8.prefix(part, limit: Self.lineByteLimit) + "…"
        }
        wasClipped = clipped
        matchLineNumbers = nil
        matchCount = nil
    }

    init(searching text: String, for query: String) {
        var rows: [String] = []
        var numbers: [Int] = []
        var start = text.startIndex
        var lineNumber = 1
        var count = 0
        while start < text.endIndex && !Task.isCancelled {
            let end = text[start...].firstIndex(where: \.isNewline) ?? text.endIndex
            let row = text[start..<end]
            if !query.isEmpty, let hit = row.range(of: query, options: .caseInsensitive, locale: .current) {
                count += 1
                if rows.count < Self.matchLimit {
                    if row.utf8.prefix(Self.lineByteLimit + 1).count <= Self.lineByteLimit {
                        rows.append(String(row))
                    } else {
                        // Keep the match visible even if the hit is far into a long line.
                        let before = row[..<hit.lowerBound].utf8
                        let after = row[hit.lowerBound...].utf8
                        let lead = before.suffix(1_024)
                        let tail = after.prefix(3_072)
                        rows.append((lead.startIndex == before.startIndex ? "" : "…")
                                    + DSPreviewUTF8.suffix(lead, limit: 1_024)
                                    + DSPreviewUTF8.prefix(tail, limit: 3_072)
                                    + (tail.endIndex == after.endIndex ? "" : "…"))
                    }
                    numbers.append(lineNumber)
                }
            }
            start = end == text.endIndex ? end : text.index(after: end)
            lineNumber += 1
        }
        lines = rows
        matchLineNumbers = numbers
        matchCount = count
        wasClipped = true
    }

    func lineNumber(_ index: Int) -> Int { matchLineNumbers?[index] ?? (index + 1) }

    func renderedLine(_ index: Int, language: DSCodeLanguage, query: String) -> AttributedString {
        let line = lines[index]
        var attributed = DSCodeSyntaxHighlighter.highlightLine(line, language: language)
        guard !query.isEmpty else { return attributed }
        var start = line.startIndex
        while start < line.endIndex,
              let match = line.range(of: query, options: [.caseInsensitive], range: start..<line.endIndex, locale: .current),
              let range = Range(match, in: attributed), !range.isEmpty {
            attributed[range].backgroundColor = Color.yellow.opacity(0.72)
            attributed[range].foregroundColor = Color.black
            start = match.upperBound
        }
        return attributed
    }
}

public struct DSBotNumberedTextPreviewView: View {
    private let text: String
    private let language: DSCodeLanguage
    private let showLineNumbers: Bool
    private let wrapLines: Bool
    private let fontSize: CGFloat
    private let searchQuery: String
    private let sourceIsPartial: Bool
    private let onSearchCount: ((Int?) -> Void)?
    @State private var window: DSFilePreviewWindow?
    @State private var renderedQuery = ""

    public init(text: String, fileExtension: String, showLineNumbers: Bool, wrapLines: Bool, fontSize: CGFloat, searchQuery: String, sourceIsPartial: Bool = false, onSearchCount: ((Int?) -> Void)? = nil) {
        self.text = text
        language = .detect(fileExtension: fileExtension)
        self.showLineNumbers = showLineNumbers
        self.wrapLines = wrapLines
        self.fontSize = fontSize
        self.searchQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceIsPartial = sourceIsPartial
        self.onSearchCount = onSearchCount
    }

    private func clippingMessage(_ window: DSFilePreviewWindow) -> String {
        if window.matchLineNumbers != nil {
            return sourceIsPartial ? "显示已加载内容中前 500 条匹配行；超长行只显示匹配附近。"
                                   : "显示全文中前 500 条匹配行；超长行只显示匹配附近。"
        }
        return sourceIsPartial ? "此处只显示开头；可搜索已加载的内容。"
                               : "仅显示文件开头；搜索、编辑和复制可使用全文。"
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let window, renderedQuery == searchQuery {
                if window.wasClipped {
                    Text(clippingMessage(window))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                if window.lines.isEmpty {
                    Text(window.matchLineNumbers == nil ? "没有可显示的文字" : "没有找到匹配行")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if wrapLines {
                    ScrollView { rows(window) }
                } else {
                    ScrollView([.horizontal, .vertical]) { rows(window) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: PreviewRequest(text: text, query: searchQuery)) {
            let source = text
            let query = searchQuery
            onSearchCount?(nil)
            if !query.isEmpty {
                do { try await Task.sleep(nanoseconds: 150_000_000) }
                catch { return }
            }
            let worker = Task.detached(priority: .userInitiated) { () -> (DSFilePreviewWindow, Int?) in
                let opening = DSFilePreviewWindow(source)
                guard !query.isEmpty && !Task.isCancelled else { return (opening, nil) }
                let matches = DSFilePreviewWindow(searching: source, for: query)
                return (opening.wasClipped ? matches : opening, matches.matchCount)
            }
            let (preview, count) = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            if !Task.isCancelled {
                window = preview
                renderedQuery = query
                onSearchCount?(count)
            }
        }
    }

    private struct PreviewRequest: Equatable {
        let text: String
        let query: String
    }

    private func rows(_ window: DSFilePreviewWindow) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(window.lines.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if showLineNumbers {
                        Text("\(window.lineNumber(index))")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: fontSize * 3, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                    Text(window.lines[index].isEmpty
                         ? AttributedString(" ")
                         : window.renderedLine(index, language: language, query: searchQuery))
                        .fixedSize(horizontal: !wrapLines, vertical: true)
                        .textSelection(.enabled)
                        .frame(maxWidth: wrapLines ? .infinity : nil, alignment: .leading)
                }
                .padding(.vertical, 2)
            }
        }
        .font(.system(size: fontSize, design: .monospaced))
        .padding(12)
    }
}

public struct DSBotMarkdownPreviewView: View {
    private let markdown: String

    public init(markdown: String) { self.markdown = markdown }

    public var body: some View {
        ScrollView {
            if markdown.utf8.prefix(96 * 1024 + 1).count <= 96 * 1024 {
                DSMarkdownText(markdown)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Markdown 过长，仅渲染前 96 KB。").font(.caption).foregroundStyle(.secondary)
                    DSMarkdownText(DSPreviewUTF8.prefix(markdown.utf8, limit: 96 * 1024))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        }
    }
}

#if canImport(QuickLook) && canImport(UIKit)
import QuickLook
import UIKit

public struct DSBotQuickLookView: UIViewControllerRepresentable {
    let url: URL

    public init(url: URL) { self.url = url }

    public static func canPreview(_ url: URL) -> Bool {
        url.isFileURL && QLPreviewController.canPreview(url as NSURL)
    }

    public final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        public func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        public func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }

    public func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    public func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    public func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        controller.reloadData()
    }
}
#endif

#if canImport(WebKit) && canImport(UIKit)
import WebKit

enum DSLocalWebDocument {
    static let limit = 2 * 1024 * 1024
    static let ruleIdentifier = "io.dsbot.offline-file-preview.v1"

    // Enforced both in the document and by the WebKit content rule layer.
    static let networkBlockRules = "[" + ["http:", "https:", "ws:", "wss:", "ftp:", "file:", "blob:"]
        .map { scheme in
            """
            {"trigger":{"url-filter":"^\(scheme)"},"action":{"type":"block"}}
            """
        }
        .joined(separator: ",") + "]"
    static let policy = """
        default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src data:;
        font-src data:; connect-src 'none'; frame-src 'none'; object-src 'none';
        media-src 'none'; form-action 'none'; base-uri 'none'
        """

    static func document(from url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        guard url.isFileURL, ["html", "htm", "xhtml", "svg"].contains(ext),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let bytes = try? file.read(upToCount: limit + 1), bytes.count <= limit,
              let source = String(data: bytes, encoding: .utf8) else { return nil }
        let start = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        """
        if ext == "svg" {
            // Decode as an image, not as an active SVG document with its own origin.
            return start + """
            <style>img {display:block;max-width:100%;height:auto;margin:auto}</style>
            </head><body><img alt="SVG" src="data:image/svg+xml;base64,\(bytes.base64EncodedString())"></body></html>
            """
        }
        // The CSP precedes every byte supplied by the file. No original directory
        // is ever exposed to the web process as a read-access URL or base URL.
        return start + source
    }
}

public struct DSBotSandboxedWebPreviewView: View {
    private let url: URL
    @State private var failed = false
    @State private var document: String?
    @State private var rules: WKContentRuleList?

    public init(url: URL) { self.url = url }

    public var body: some View {
        Group {
            if failed {
                Text("无法安全预览此文件。请改用源码查看。")
                    .foregroundStyle(.secondary)
                    .padding()
            } else if let document, let rules {
                IsolatedWebPage(document: document, rules: rules) {
                    failed = true
                }
                .id(url)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            failed = false
            document = nil
            rules = nil
            let fileURL = url
            let reader = Task.detached(priority: .userInitiated) { DSLocalWebDocument.document(from: fileURL) }
            guard let source = await reader.value, !Task.isCancelled else {
                if !Task.isCancelled { failed = true }
                return
            }
            let compiled: WKContentRuleList? = await withCheckedContinuation { continuation in
                WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: DSLocalWebDocument.ruleIdentifier,
                    encodedContentRuleList: DSLocalWebDocument.networkBlockRules
                ) { list, _ in continuation.resume(returning: list) }
            }
            guard !Task.isCancelled else { return }
            guard let compiled else { failed = true; return }
            rules = compiled
            document = source
        }
    }
}

/// Only the initial in-memory document may start a navigation. Failures for
/// that navigation and WebContent process death are visible, not a blank view.
@MainActor
final class DSOfflineWebNavigationGate: NSObject, WKNavigationDelegate {
    private enum Phase: Equatable { case initializing, loading, loaded, failed, stopped }
    private var phase: Phase = .initializing
    private var initialNavigation: WKNavigation?
    let onFinished: (Bool) -> Void

    init(onFinished: @escaping (Bool) -> Void) {
        self.onFinished = onFinished
    }

    func makeView(document: String, rules: WKContentRuleList) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.userContentController.add(rules)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.allowsLinkPreview = false
        initialNavigation = view.loadHTMLString(document, baseURL: nil)
        if initialNavigation == nil {
            // UIViewRepresentable is still constructing the view. Defer any
            // associated SwiftUI state mutation until after it returns.
            Task { @MainActor [weak self] in self?.fail() }
        }
        return view
    }

    func stop(_ view: WKWebView) {
        phase = .stopped
        initialNavigation = nil
        view.navigationDelegate = nil
        view.stopLoading()
    }

    func permitInitialNavigation(isMainFrame: Bool, type: WKNavigationType, url: URL?) -> Bool {
        guard phase == .initializing, isMainFrame, type == .other, url?.absoluteString == "about:blank" else {
            return false
        }
        phase = .loading
        return true
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let allowed = permitInitialNavigation(isMainFrame: action.targetFrame?.isMainFrame == true,
                                              type: action.navigationType, url: action.request.url)
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard phase == .loading, let navigation, navigation === initialNavigation else { return }
        phase = .loaded
        initialNavigation = nil
        onFinished(true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failInitialNavigation(navigation)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failInitialNavigation(navigation)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail() }

    private func failInitialNavigation(_ navigation: WKNavigation?) {
        guard let navigation, navigation === initialNavigation else { return }
        fail()
    }

    private func fail() {
        guard phase != .stopped, phase != .failed else { return }
        phase = .failed
        initialNavigation = nil
        onFinished(false)
    }
}

private struct IsolatedWebPage: UIViewRepresentable {
    let document: String
    let rules: WKContentRuleList
    let onFailure: () -> Void

    func makeCoordinator() -> DSOfflineWebNavigationGate {
        DSOfflineWebNavigationGate { success in
            if !success { onFailure() }
        }
    }

    func makeUIView(context: Context) -> WKWebView {
        context.coordinator.makeView(document: document, rules: rules)
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: DSOfflineWebNavigationGate) {
        coordinator.stop(view)
    }
}

#endif

#if canImport(UIKit)
import ImageIO
import UIKit

enum DSPreviewImage {
    static let maxSide = 2_048
    static let maxPixels = maxSide * maxSide
    static let maxRasterBytes = maxPixels * 4
    static let maxSourceBytes = 32 * 1024 * 1024
    static let maxSourcePixels = 24 * 1024 * 1024

    static func read(_ url: URL) throws -> UIImage {
        guard url.isFileURL else { throw DSPreviewLoadError.notLocalFile }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else {
            throw DSPreviewLoadError.unreadable
        }
        guard values.isRegularFile == true else { throw DSPreviewLoadError.notRegularFile }
        guard let byteCount = values.fileSize, byteCount <= maxSourceBytes else {
            throw DSPreviewLoadError.imageTooLarge
        }
        try Task.checkCancellation()
        let uncached = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, uncached),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { throw DSPreviewLoadError.imageUnreadable }
        guard width <= maxSourcePixels / height else { throw DSPreviewLoadError.imageTooLarge }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary),
              thumbnail.width <= maxSide, thumbnail.height <= maxSide,
              thumbnail.width <= maxPixels / max(1, thumbnail.height) else {
            throw DSPreviewLoadError.imageUnreadable
        }
        try Task.checkCancellation()
        if fitsRasterBudget(thumbnail) { return UIImage(cgImage: thumbnail) }
        // Wide-gamut or 16-bit sources may still produce a heavy thumbnail.
        // Convert the already bounded thumbnail, never the original-size raster.
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: thumbnail.width, height: thumbnail.height,
                                      bitsPerComponent: 8, bytesPerRow: thumbnail.width * 4, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw DSPreviewLoadError.imageUnreadable
        }
        context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: CGFloat(thumbnail.width), height: CGFloat(thumbnail.height)))
        guard let normalized = context.makeImage(), fitsRasterBudget(normalized) else {
            throw DSPreviewLoadError.imageUnreadable
        }
        return UIImage(cgImage: normalized)
    }

    static func fitsRasterBudget(_ image: CGImage) -> Bool {
        image.bitsPerPixel <= 32 && image.bytesPerRow <= maxRasterBytes / max(1, image.height)
    }
}
#endif
