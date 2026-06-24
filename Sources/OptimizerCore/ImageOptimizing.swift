import Foundation

/// Abstraction over "optimize one image", so callers (e.g. the app's batch model) can be tested
/// against a fake instead of the real encoder competition. `ImageOptimizer` is the production
/// conformer.
public protocol ImageOptimizing: Sendable {
    func optimize(input: URL, destination: OutputDestination, settings: OptimizeSettings) async throws -> OptimizeOutcome
}

extension ImageOptimizer: ImageOptimizing {}
