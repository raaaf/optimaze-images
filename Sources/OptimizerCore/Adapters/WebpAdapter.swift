import Foundation

/// Lossy WebP via libwebp's `cwebp`. Decodes the source to PNG first for uniform input.
public struct WebpAdapter: EncoderAdapter {
    public let id: EncoderID = .cwebp
    public let outputFormat: ImageFormat = .webp
    public let qualityRange: ClosedRange<Int>? = 5...100

    public init() {}

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        [.jpeg, .png, .webp, .heic, .tiff, .avif, .jxl].contains(source)
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard let quality else { throw EncoderError.unsupportedQuality }
        try await encodeFromPNG("cwebp", input: input, output: output, context: context) { png in
            ["-q", "\(quality)", "-m", "6", "-alpha_q", "100", "-quiet",
             "-metadata", context.stripMetadata ? "icc" : "all",
             png.path, "-o", output.path]
        }
    }
}
