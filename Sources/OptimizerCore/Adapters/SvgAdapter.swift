import Foundation

/// Lossless SVG minification via oxvg. SVG is XML, not raster, so it does not go through the
/// raster probe/metric pipeline; the optimizer routes SVG here directly.
public struct SvgAdapter: EncoderAdapter {
    public let id: EncoderID = .oxvg
    public let outputFormat: ImageFormat = .svg
    public let qualityRange: ClosedRange<Int>? = nil

    public init() {}

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        source == .svg
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard quality == nil else { throw EncoderError.unsupportedQuality }
        let binary = try context.engines.require("oxvg")
        let args = ["optimise", input.path, "-o", output.path]
        let result = try await context.runner.run(binary, arguments: args, timeout: context.timeout)
        guard result.exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: result.exitCode, stderr: result.stderrString)
        }
    }
}
