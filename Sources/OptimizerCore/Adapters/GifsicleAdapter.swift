import Foundation

/// Lossless GIF optimization via gifsicle (-O3). Handles static and animated GIFs without touching
/// pixel data. Optional metadata stripping removes comments/names/extensions.
public struct GifsicleAdapter: EncoderAdapter {
    public let id: EncoderID = .gifsicle
    public let outputFormat: ImageFormat = .gif
    public let qualityRange: ClosedRange<Int>? = nil

    public init() {}

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        source == .gif
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard quality == nil else { throw EncoderError.unsupportedQuality }
        let binary = try context.engines.require("gifsicle")
        var args = ["-O3"]
        if context.stripMetadata { args += ["--no-comments", "--no-names", "--no-extensions"] }
        args += ["--output", output.path, input.path]
        let result = try await context.runner.run(binary, arguments: args, timeout: context.timeout)
        guard result.exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: result.exitCode, stderr: result.stderrString)
        }
    }
}
