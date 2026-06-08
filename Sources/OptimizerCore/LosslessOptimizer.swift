import Foundation

public struct OptimizationResult: Sendable {
    public let originalBytes: Int
    public let optimizedBytes: Int
    public let usedEncoder: EncoderID?
    /// True when a smaller file was produced and written to `output`.
    public let didImprove: Bool

    public var savings: Double {
        guard originalBytes > 0 else { return 0 }
        return 1.0 - Double(optimizedBytes) / Double(originalBytes)
    }
}

/// Phase 0/1 optimizer: runs a single lossless adapter and keeps the result only if it is smaller.
/// The full encoder competition + perceptual binary search lands in Phase 2.
public struct LosslessOptimizer: Sendable {
    let adapter: EncoderAdapter
    let context: EncodeContext

    public init(adapter: EncoderAdapter, context: EncodeContext) {
        self.adapter = adapter
        self.context = context
    }

    /// Optimizes `input`, writing the candidate to `output`. Never produces a larger file:
    /// if the encoder output is not smaller, `didImprove` is false and `output` is removed.
    public func optimize(input: URL, output: URL) async throws -> OptimizationResult {
        let originalBytes = try fileSize(input)
        try await adapter.encode(input: input, quality: nil, output: output, context: context)
        let optimizedBytes = try fileSize(output)

        if optimizedBytes > 0, optimizedBytes < originalBytes {
            return OptimizationResult(
                originalBytes: originalBytes,
                optimizedBytes: optimizedBytes,
                usedEncoder: adapter.id,
                didImprove: true
            )
        } else {
            try? FileManager.default.removeItem(at: output)
            return OptimizationResult(
                originalBytes: originalBytes,
                optimizedBytes: originalBytes,
                usedEncoder: nil,
                didImprove: false
            )
        }
    }

    private func fileSize(_ url: URL) throws -> Int {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        return values.fileSize ?? 0
    }
}
