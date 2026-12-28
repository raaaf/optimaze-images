import Foundation

/// Lossy PNG via pngquant (palette quantization). `quality` sets the upper bound of pngquant's
/// `--quality=0-Q`; the lower bound is 0 so it always produces output.
public struct PngquantAdapter: EncoderAdapter {
    public let id: EncoderID = .pngquant
    public let outputFormat: ImageFormat = .png
    public let qualityRange: ClosedRange<Int>? = 10...100

    public init() {}

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        source == .png
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard let quality else { throw EncoderError.unsupportedQuality }
        let binary = try context.engines.require("pngquant")
        let run: (URL) async throws -> ProcessResult = { source in
            var args = ["--quality=0-\(quality)", "--speed", "1", "--force"]
            if context.stripMetadata { args.append("--strip") }
            args += ["--output", output.path, "--", source.path]
            return try await context.runner.run(binary, arguments: args, timeout: context.timeout)
        }
        // pngquant drops the orientation tag, so an oriented PNG goes in with rotated pixels.
        let result = ImageProbe.orientation(of: input) == 1
            ? try await run(input)
            : try await context.withSourcePNG(for: input, beside: output, decoder: ImageDecoder(), run)
        // pngquant exit 0 = ok. 99 = quality too low to save: a benign "no result", not a failure.
        if result.exitCode == 99 { throw EncoderError.qualityTooLow(id) }
        guard result.exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: result.exitCode, stderr: result.stderrString)
        }
    }
}
