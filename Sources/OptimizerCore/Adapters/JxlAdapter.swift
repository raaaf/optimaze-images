import Foundation

/// Lossy JPEG XL via libjxl's `cjxl`. Best-in-class photo compression. Decodes to PNG first.
public struct JxlAdapter: EncoderAdapter {
    public let id: EncoderID = .cjxl
    public let outputFormat: ImageFormat = .jxl
    public let qualityRange: ClosedRange<Int>? = 30...100

    public init() {}

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        [.jpeg, .png, .webp, .heic, .tiff, .avif, .jxl].contains(source)
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard let quality else { throw EncoderError.unsupportedQuality }
        try await encodeFromPNG("cjxl", input: input, output: output, context: context) { png in
            var args = ["-q", "\(quality)", "-e", "7", "--num_threads=1",
                        png.path, output.path]
            if context.stripMetadata { args += ["-x", "strip=exif", "-x", "strip=xmp"] }
            return args
        }
    }
}
