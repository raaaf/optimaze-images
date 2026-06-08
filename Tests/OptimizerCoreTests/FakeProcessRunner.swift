import Foundation
@testable import OptimizerCore

/// Records invocations and returns scripted results, so the core can be tested without binaries.
final class FakeProcessRunner: ProcessRunner, @unchecked Sendable {
    struct Invocation: Sendable {
        let executable: URL
        let arguments: [String]
    }

    private let lock = NSLock()
    private(set) var invocations: [Invocation] = []

    /// Returns a result for a given executable name. Optionally writes bytes to the path that
    /// follows `writeOutputAfterFlag` in the arguments (mimicking an encoder writing a file).
    var handler: (@Sendable (URL, [String]) -> ProcessResult)?

    init(handler: (@Sendable (URL, [String]) -> ProcessResult)? = nil) {
        self.handler = handler
    }

    func run(_ executable: URL, arguments: [String], timeout: Duration) async throws -> ProcessResult {
        lock.withLock { invocations.append(Invocation(executable: executable, arguments: arguments)) }
        if let handler { return handler(executable, arguments) }
        return ProcessResult(exitCode: 0, stdout: Data(), stderr: Data())
    }

    var lastInvocation: Invocation? {
        lock.withLock { invocations.last }
    }
}
