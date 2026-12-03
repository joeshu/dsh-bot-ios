import Foundation

/// Local transcript fragments only. Never dispatches a retry, a prompt, or a tool.
enum InterruptedTurnCheckpointStore {
    static func read(in directory: URL, legacyURL: URL) -> [(URL, StreamingDraftRecord)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        )) ?? []
        let candidates = Set(entries.filter { $0.pathExtension == "json" } + [legacyURL])
        return candidates.compactMap { url -> (URL, StreamingDraftRecord)? in
            guard let info = try? url.resourceValues(forKeys: keys),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size <= 2 * 1_024 * 1_024,
                  let data = try? Data(contentsOf: url),
                  let record = try? JSONDecoder().decode(StreamingDraftRecord.self, from: data) else { return nil }
            return (url, record)
        }.sorted {
            if $0.1.updatedAt != $1.1.updatedAt { return $0.1.updatedAt < $1.1.updatedAt }
            return $0.0.path < $1.0.path
        }
    }

    static func write(_ draft: StreamingDraftRecord, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(draft).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
