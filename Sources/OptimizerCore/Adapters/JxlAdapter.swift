import Foundation

/// Lossy JPEG XL via libjxl's `cjxl`. Best-in-class photo compression. Decodes to PNG first.
public struct JxlAdapter: EncoderAdapter {
    public let id: EncoderID = .cjxl
    public let outputFormat: ImageFormat = .jxl
    public let qualityRange: ClosedRange<Int>? = 30...100
    let decoder: ImageDecoder

    public init(decoder: ImageDecoder = ImageDecoder()) {
        self.decoder = decoder
    }

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        [.jpeg, .png, .webp, .heic, .tiff, .avif, .jxl].contains(source)
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard let quality else { throw EncoderError.unsupportedQuality }
        let binary = try context.engines.require("cjxl")
        let result = try await context.withSourcePNG(for: input, beside: output, decoder: decoder) { png in
            var args = ["-q", "\(quality)", "-e", "7", "--num_threads=1",
                        png.path, output.path]
            if context.stripMetadata { args += ["-x", "strip=exif", "-x", "strip=xmp"] }
            return try await context.runner.run(binary, arguments: args, timeout: context.timeout)
        }
        guard result.exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: result.exitCode, stderr: result.stderrString)
        }
    }
}
