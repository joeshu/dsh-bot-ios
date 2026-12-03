import Foundation

public enum PluginPins {
    public enum CatalogStatus: Equatable {
        case ready
        case missing
        case invalid
    }

    struct Pin: Decodable, Equatable {
        let version: String
        let repository: String
        let builtin: Bool
    }

    private static let maxBytes = 16 * 1024

    static func parse(_ bytes: Data) -> [String: Pin]? {
        guard bytes.count <= maxBytes, String(data: bytes, encoding: .utf8) != nil,
              let pins = try? JSONDecoder().decode([String: Pin].self, from: bytes),
              (1...64).contains(pins.count) else { return nil }

        let namePattern = #"\A(?:@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*\z"#
        let versionPattern = #"\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\z"#
        let repositoryPattern = #"\A[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*\z"#
        var origins = Set<String>()
        for (name, pin) in pins {
            let origin = pin.repository.lowercased()
            guard name.utf8.count <= 120, name.range(of: namePattern, options: .regularExpression) != nil,
                  pin.version.utf8.count <= 32, pin.version.range(of: versionPattern, options: .regularExpression) != nil,
                  pin.repository.utf8.count <= 201, pin.repository.range(of: repositoryPattern, options: .regularExpression) != nil,
                  !origin.hasSuffix(".git"), origins.insert(origin).inserted else { return nil }
        }
        return pins
    }

    private static let catalog: (CatalogStatus, [String: Pin]) = {
        guard let base = Bundle.main.resourceURL else { return (.missing, [:]) }
        let manifest = base.appendingPathComponent("DSHRuntime", isDirectory: true)
            .appendingPathComponent("ios-host-package", isDirectory: true)
            .appendingPathComponent("pins.json", isDirectory: false)
        do {
            let file = try FileHandle(forReadingFrom: manifest)
            defer { try? file.close() }
            guard let bytes = try file.read(upToCount: maxBytes + 1),
                  let pins = parse(bytes) else { return (.invalid, [:]) }
            return (.ready, pins)
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain,
               [CocoaError.Code.fileNoSuchFile.rawValue, CocoaError.Code.fileReadNoSuchFile.rawValue].contains(error.code) {
                return (.missing, [:])
            }
            return (.invalid, [:])
        }
    }()

    public static var catalogStatus: CatalogStatus { catalog.0 }

    public static func version(of packageName: String) -> String? {
        catalog.1[packageName]?.version
    }
}
