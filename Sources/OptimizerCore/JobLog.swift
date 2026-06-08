import Foundation

/// Append-only debug log of every encoder attempt, so a silently-wrong score can be diagnosed.
public protocol JobLogging: Sendable {
    func log(_ line: String)
}

/// No-op log (default).
public struct NullJobLog: JobLogging {
    public init() {}
    public func log(_ line: String) {}
}

/// Writes lines to a file (e.g. ~/Library/Application Support/<App>/jobs.log).
public struct FileJobLog: JobLogging {
    let url: URL
    let lock = NSLock()

    public init(url: URL) {
        self.url = url
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    public func log(_ line: String) {
        let entry = line + "\n"
        lock.lock(); defer { lock.unlock() }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(entry.utf8))
        } else {
            try? Data(entry.utf8).write(to: url)
        }
    }
}

extension FileJobLog: @unchecked Sendable {}
