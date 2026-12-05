import Foundation

/// Shared by the workspace's type picker and its filename search.
enum WorkspaceFileCategory {
    private static let code: Set<String> = [
        "swift", "py", "js", "mjs", "ts", "tsx", "jsx", "json", "yml", "yaml", "sh",
        "html", "htm", "css", "sql", "go", "rs", "c", "cpp", "h", "xml", "toml"
    ]
    private static let documents: Set<String> = [
        "txt", "md", "markdown", "rtf", "csv", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "pages", "numbers", "key", "odt", "ods", "odp"
    ]
    private static let media: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "bmp", "tif", "tiff", "svg", "pdf"
    ]

    static func matches(_ filter: String, url: URL, isDirectory: Bool) -> Bool {
        // Directories remain visible so narrowing the file type never hides entry points.
        if isDirectory || filter == "all" { return true }
        let ext = url.pathExtension.lowercased()
        switch filter {
        case "code": return code.contains(ext)
        case "doc": return documents.contains(ext)
        case "media": return media.contains(ext)
        default: return true
        }
    }
}
