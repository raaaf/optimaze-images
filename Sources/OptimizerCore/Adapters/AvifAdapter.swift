import Foundation

/// Lossy AVIF via libavif's `avifenc`, encoded with the libaom backend. For still images libaom's
/// `tune=iq` (default for non-RGB stills in this build) is the quality leader; 10-bit reduces banding.
/// `keepFullChroma` selects 4:4:4 for graphics/text.
public struct AvifAdapter: EncoderAdapter {
    public let id: EncoderID = .avifenc
    public let outputFormat: ImageFormat = .avif
    public let qualityRange: ClosedRange<Int>? = 30...100
    public let keepFullChroma: Bool
    let decoder: ImageDecoder

    public init(keepFullChroma: Bool = false, decoder: ImageDecoder = ImageDecoder()) {
        self.keepFullChroma = keepFullChroma
        self.decoder = decoder
    }

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        [.jpeg, .png, .webp, .heic, .tiff, .avif, .jxl].contains(source)
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard let quality else { throw EncoderError.unsupportedQuality }
        let binary = try context.engines.require("avifenc")
        let result = try await context.withSourcePNG(for: input, beside: output, decoder: decoder) { png in
            var args = [
                "-q", "\(quality)",
                "-s", "6",
                "-d", "10",
                "-y", keepFullChroma ? "444" : "420",
                "-j", "1",
                png.path, output.path,
            ]
            if context.stripMetadata { args = ["--ignore-exif", "--ignore-xmp"] + args }
            return try await context.runner.run(binary, arguments: args, timeout: context.timeout)
        }
        guard result.exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: result.exitCode, stderr: result.stderrString)
        }
    }
}
