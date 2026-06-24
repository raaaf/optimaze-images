import Foundation
import OptimizerCore

/// Shared engine locator + optimizer factory, used by both the drop UI and the folder watcher.
@MainActor
enum AppEngines {
    static let locator: EngineLocator = {
        if let resourceURL = Bundle.main.resourceURL {
            return EngineLocator(searchPaths: [resourceURL.appendingPathComponent("bin", isDirectory: true)])
        }
        return EngineLocator(searchPaths: [])
    }()

    static var ready: Bool {
        locator.url(for: "jpegtran") != nil && locator.url(for: "oxipng") != nil
    }

    private static var logURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            .map { $0.appendingPathComponent("OptimazeImages/jobs.log") }
    }

    static func makeOptimizer() -> ImageOptimizer {
        let context = EncodeContext(runner: SystemProcessRunner(), engines: locator)
        let log: JobLogging = logURL.map { FileJobLog(url: $0) } ?? NullJobLog()
        return ImageOptimizer(context: context, log: log)
    }

    static func isSupported(_ url: URL) -> Bool { ImageFormat.isSupportedInput(url) }
}
