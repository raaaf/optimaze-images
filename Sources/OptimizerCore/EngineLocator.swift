import Foundation

/// Resolves the on-disk location of a bundled engine binary by name.
///
/// In the shipping app the binaries live in `Contents/Resources/bin`. During development and
/// in tests they live in the repo's `Engines/bin`. Construct with the search paths that fit
/// the context; the first existing match wins.
public struct EngineLocator: Sendable {
    public let searchPaths: [URL]

    public init(searchPaths: [URL]) {
        self.searchPaths = searchPaths
    }

    /// Locator for the app bundle's `Resources/bin`.
    public static func bundle(resourceURL: URL) -> EngineLocator {
        EngineLocator(searchPaths: [resourceURL.appendingPathComponent("bin", isDirectory: true)])
    }

    public func url(for name: String) -> URL? {
        for dir in searchPaths {
            let candidate = dir.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    public func require(_ name: String) throws -> URL {
        guard let url = url(for: name) else {
            throw EngineLocatorError.notFound(name)
        }
        return url
    }
}

public enum EngineLocatorError: Error, Sendable, CustomStringConvertible {
    case notFound(String)
    public var description: String {
        switch self {
        case .notFound(let name): "Engine binary not found: \(name)"
        }
    }
}
