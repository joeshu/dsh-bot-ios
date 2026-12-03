import Foundation

/// A finite-memory JSON transport for the app's localhost services. The
/// caller owns authentication, timeouts, status interpretation and decoding.
enum DSBoundedLoopbackResponse {
    enum Failure: LocalizedError, Equatable {
        case invalidLimit
        case invalidRequest
        case invalidResponse
        case tooLarge(limit: Int)

        var errorDescription: String? {
            switch self {
            case .invalidLimit, .invalidRequest, .invalidResponse:
                return "本机服务未返回可用响应。"
            case .tooLarge:
                return "本机服务返回的数据超出安全上限，已停止读取。"
            }
        }
    }

    private static let maxPermittedLimit = 16 * 1024 * 1024
    private static let chunkSize = 4 * 1024
    private static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1", "[::1]"]

    static func read(session: URLSession, request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        try checkLimit(maxBytes)
        guard let url = request.url, isLoopbackURL(url) else { throw Failure.invalidRequest }
        try Task.checkCancellation()
        let (stream, rawResponse) = try await session.bytes(for: request, delegate: NoRedirect())
        var fullyRead = false
        defer { if !fullyRead { stream.task.cancel() } }
        guard let response = rawResponse as? HTTPURLResponse,
              let finalURL = response.url, isLoopbackURL(finalURL),
              finalURL.host?.lowercased() == url.host?.lowercased(), finalURL.port == url.port else {
            throw Failure.invalidResponse
        }
        // Retain the status for callers' authentication handling. Error pages
        // are never buffered and redirects never forward authenticated headers.
        guard (200..<300).contains(response.statusCode) else { return (Data(), response) }
        let data = try await collect(stream, expectedLength: response.expectedContentLength, maxBytes: maxBytes)
        fullyRead = true
        return (data, response)
    }

    static func collect<Body: AsyncSequence>(_ body: Body, expectedLength: Int64, maxBytes: Int) async throws -> Data
        where Body.Element == UInt8 {
        try checkLimit(maxBytes)
        try Task.checkCancellation()
        // A declared size may be unavailable or underreported. Check it before
        // reading when possible, but always enforce the cap on delivered bytes.
        guard expectedLength <= Int64(maxBytes) else { throw Failure.tooLarge(limit: maxBytes) }
        var data = Data()
        data.reserveCapacity(min(chunkSize, maxBytes))
        var chunk: [UInt8] = []
        chunk.reserveCapacity(min(chunkSize, maxBytes))
        var remaining = maxBytes
        for try await byte in body {
            guard remaining > 0 else { throw Failure.tooLarge(limit: maxBytes) }
            chunk.append(byte)
            remaining -= 1
            if chunk.count == chunkSize {
                try Task.checkCancellation()
                data.append(contentsOf: chunk)
                chunk.removeAll(keepingCapacity: true)
            }
        }
        try Task.checkCancellation()
        data.append(contentsOf: chunk)
        return data
    }

    private static func checkLimit(_ maxBytes: Int) throws {
        guard (1...maxPermittedLimit).contains(maxBytes) else { throw Failure.invalidLimit }
    }

    static func isLoopbackURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", let host = url.host?.lowercased(),
              loopbackHosts.contains(host), let port = url.port, (1...65535).contains(port),
              url.user == nil, url.password == nil, url.fragment == nil else { return false }
        return true
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
