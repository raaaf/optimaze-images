import Foundation

/// Lossy JPEG via mozjpeg's `cjpeg` (trellis quantization). `cjpeg` takes pixel input, so the
/// source is first decoded to an sRGB PNG (also normalizing color space).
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
        !hasAlpha && [.jpeg, .png, .heic, .tiff, .webp].contains(source)
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard let quality else { throw EncoderError.unsupportedQuality }
        let binary = try context.engines.require("cjpeg")

        // Decode to a normalized sRGB PNG that cjpeg can read.
        let pngInput = output.deletingLastPathComponent()
            .appendingPathComponent("src-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: pngInput) }
        try decoder.decodeToSRGBPNG(input, output: pngInput)

        var args = ["-quality", "\(quality)", "-optimize", "-progressive"]
        if keepFullChroma { args += ["-sample", "1x1"] }
        args += ["-outfile", output.path, pngInput.path]

        let result = try await context.runner.run(binary, arguments: args, timeout: context.timeout)
        guard result.exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: result.exitCode, stderr: result.stderrString)
        }
    }
}
