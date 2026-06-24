import Foundation
import OptimizerCore

/// Synthetic optimize outcome for model tests (no real encoder/binaries).
@Sendable
func auditOutcome(input: URL, didImprove: Bool) -> OptimizeOutcome {
    let probe = ImageProbeResult(format: .jpeg, width: 10, height: 10, hasAlpha: false, hasTransparency: false,
                                 bitDepth: 8, colorModel: .rgb, frameCount: 1, isAnimated: false, imageClass: .photo)
    return OptimizeOutcome(input: input, outputURL: didImprove ? input : nil,
                           originalBytes: 1000, optimizedBytes: didImprove ? 600 : 1000,
                           usedEncoder: didImprove ? .mozjpeg : nil, score: nil, didImprove: didImprove, probe: probe)
}

/// Injectable optimizer: returns a canned outcome or throws a canned error, so `OptimizeModel`'s
/// batch behaviour can be tested deterministically without the encoder competition.
struct FakeOptimizer: ImageOptimizing {
    var outcome: @Sendable (URL) -> OptimizeOutcome = { auditOutcome(input: $0, didImprove: true) }
    var error: (any Error & Sendable)? = nil

    func optimize(input: URL, destination: OutputDestination, settings: OptimizeSettings) async throws -> OptimizeOutcome {
        if let error { throw error }
        return outcome(input)
    }
}
