import Foundation

/// Result of running an external binary.
public struct ProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public var stdoutString: String { String(decoding: stdout, as: UTF8.self) }
    public var stderrString: String { String(decoding: stderr, as: UTF8.self) }

    public init(exitCode: Int32, stdout: Data, stderr: Data) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum ProcessRunnerError: Error, Sendable {
    case launchFailed(String)
    case timedOut
    case nonZeroExit(code: Int32, stderr: String)
}

/// Abstraction over running a CLI binary so the core is testable without real binaries.
public protocol ProcessRunner: Sendable {
    /// Runs `executable` with `arguments`. Arguments are passed as an array, never via a shell,
    /// so filenames with spaces or special characters cannot inject anything.
    func run(_ executable: URL, arguments: [String], timeout: Duration) async throws -> ProcessResult
}

public extension ProcessRunner {
    func run(_ executable: URL, arguments: [String]) async throws -> ProcessResult {
        try await run(executable, arguments: arguments, timeout: .seconds(120))
    }
}

/// Real implementation backed by `Foundation.Process`.
///
/// `libraryFallbackPaths` are added to the child's `DYLD_FALLBACK_LIBRARY_PATH`, which lets
/// engine binaries that link Homebrew dylibs resolve them by leaf name even when copied out of
/// their original location. Proper standalone bundling (install_name_tool rewrite) is a
/// distribution-phase task; this keeps everything working on a dev machine with Homebrew.
public struct SystemProcessRunner: ProcessRunner {
    public let libraryFallbackPaths: [String]

    public init(libraryFallbackPaths: [String] = ["/opt/homebrew/lib", "/opt/homebrew/opt/mozjpeg/lib"]) {
        self.libraryFallbackPaths = libraryFallbackPaths
    }

    /// Builds the child's `DYLD_FALLBACK_LIBRARY_PATH`: configured fallback dirs first, then any
    /// value already present in the environment. Returns nil when there are no fallback paths, so
    /// the caller leaves the environment untouched. (The actual hand-off to the child is subject to
    /// SIP, which strips `DYLD_*` for protected binaries; this is the deterministic part.)
    static func mergedFallbackPath(_ fallbacks: [String], existing: String?) -> String? {
        guard !fallbacks.isEmpty else { return nil }
        return (fallbacks + [existing].compactMap { $0 }).joined(separator: ":")
    }

    public func run(_ executable: URL, arguments: [String], timeout: Duration) async throws -> ProcessResult {
        try Task.checkCancellation()

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        if let merged = Self.mergedFallbackPath(libraryFallbackPaths, existing: env["DYLD_FALLBACK_LIBRARY_PATH"]) {
            env["DYLD_FALLBACK_LIBRARY_PATH"] = merged
            process.environment = env
        }
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // Read pipes concurrently to avoid deadlock when output exceeds the pipe buffer.
        let stdoutTask = Task.detached { stdoutPipe.fileHandleForReading.readDataToEndOfFile() }
        let stderrTask = Task.detached { stderrPipe.fileHandleForReading.readDataToEndOfFile() }

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.launchFailed(error.localizedDescription)
        }

        let timedOut = LockedFlag()
        let timeoutTask = Task {
            try? await Task.sleep(for: timeout)
            guard process.isRunning else { return }
            timedOut.set()
            process.terminate()                 // SIGTERM
            try? await Task.sleep(for: .seconds(2))
            if process.isRunning {              // escalate if it ignores SIGTERM
                kill(process.processIdentifier, SIGKILL)
            }
        }
        defer {
            timeoutTask.cancel()
            if process.isRunning { process.terminate() }
        }

        await withTaskCancellationHandler {
            await waitForExit(process)
        } onCancel: {
            process.terminate()
        }

        timeoutTask.cancel()
        // Ensure the process is fully reaped before reading terminationStatus (avoids a trap in
        // the narrow window where the termination handler resumed us before reaping completed).
        process.waitUntilExit()
        let out = await stdoutTask.value
        let err = await stderrTask.value

        if timedOut.isSet { throw ProcessRunnerError.timedOut }
        try Task.checkCancellation()
        return ProcessResult(exitCode: process.terminationStatus, stdout: out, stderr: err)
    }

    private func waitForExit(_ process: Process) async {
        let resumed = LockedFlag()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in
                if resumed.setIfUnset() { continuation.resume() }
            }
            // Guard against the race where the process exited before the handler was installed.
            if !process.isRunning, resumed.setIfUnset() {
                continuation.resume()
            }
        }
    }
}

/// Minimal thread-safe boolean.
final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
    /// Sets the flag and returns true only the first time.
    func setIfUnset() -> Bool {
        lock.withLock {
            if value { return false }
            value = true
            return true
        }
    }
}
