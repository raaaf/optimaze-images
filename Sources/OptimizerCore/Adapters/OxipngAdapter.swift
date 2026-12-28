import Foundation

/// Lossless PNG optimization via oxipng at maximum effort. Preserves metadata (ICC) by default.
/// Single-threaded so the coordinator controls overall parallelism.
public struct OxipngAdapter: EncoderAdapter {
    public let id: EncoderID = .oxipng
    public let outputFormat: ImageFormat = .png
    public let qualityRange: ClosedRange<Int>? = nil

    public init() {}

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        source == .png
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard quality == nil else { throw EncoderError.unsupportedQuality }
        // oxipng strips eXIf, and ImageIO can only add the orientation back as XMP without re-encoding.
        if context.stripMetadata, ImageProbe.orientation(of: input) != 1 {
            throw EncoderError.orientationNotPreservable(id)
        }
        let binary = try context.engines.require("oxipng")
        var args = ["-o", "max", "--threads", "1"]
        // "safe" strips metadata that does not affect rendering, keeping ICC/gamma.
        if context.stripMetadata { args += ["--strip", "safe"] }
        args += ["--out", output.path, input.path]
        let result = try await context.runner.run(binary, arguments: args, timeout: context.timeout)
        guard result.exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: result.exitCode, stderr: result.stderrString)
        }
    }
}
