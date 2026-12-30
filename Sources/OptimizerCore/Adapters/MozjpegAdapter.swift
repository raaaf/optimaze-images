import Foundation
import ImageIO

/// Lossy JPEG via mozjpeg's `cjpeg` (trellis quantization). `cjpeg` takes pixel input, so the
/// source is first decoded to an upright PNG in its own RGB color space.
///
/// `keepFullChroma` forces 4:4:4 subsampling, which the optimizer enables for graphics/text where
/// 4:2:0 would smear color edges that SSIMULACRA2 underweights.
public struct MozjpegAdapter: EncoderAdapter {
    public let id: EncoderID = .mozjpeg
    public let outputFormat: ImageFormat = .jpeg
    public let qualityRange: ClosedRange<Int>? = 5...95
    public let keepFullChroma: Bool
    let decoder: ImageDecoder

    public init(keepFullChroma: Bool = false, decoder: ImageDecoder = ImageDecoder()) {
        self.keepFullChroma = keepFullChroma
        self.decoder = decoder
    }

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        // JPEG has no alpha; never use it for images that carry real transparency.
        !hasAlpha && [.jpeg, .png, .heic, .tiff, .webp, .avif, .jxl].contains(source)
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard let quality else { throw EncoderError.unsupportedQuality }
        let binary = try context.engines.require("cjpeg")

        // cjpeg reads the upright PNG and takes over its ICC profile, but no other metadata.
        let result = try await context.withSourcePNG(for: input, beside: output, decoder: decoder) { png in
            var args = ["-quality", "\(quality)", "-optimize", "-progressive"]
            if keepFullChroma { args += ["-sample", "1x1"] }
            args += ["-outfile", output.path, png.path]
            return try await context.runner.run(binary, arguments: args, timeout: context.timeout)
        }
        guard result.exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: result.exitCode, stderr: result.stderrString)
        }
        if !context.stripMetadata,
           let source = CGImageSourceCreateWithURL(input as CFURL, nil),
           let metadata = ImageMetadata.upright(from: source) {
            try ImageMetadata.rewrite(output, metadata: metadata, merge: true)
        }
    }
}
