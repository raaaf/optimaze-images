import Foundation

/// Lossless JPEG re-optimization via mozjpeg's `jpegtran`.
/// Optimizes Huffman tables and rewrites as progressive without touching pixel data.
public struct JpegtranAdapter: EncoderAdapter {
    public let id: EncoderID = .jpegtran
    public let outputFormat: ImageFormat = .jpeg
    public let qualityRange: ClosedRange<Int>? = nil

    public init() {}

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        source == .jpeg
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard quality == nil else { throw EncoderError.unsupportedQuality }
        let binary = try context.engines.require("jpegtran")
        // -copy all keeps ICC/EXIF (color fidelity + orientation); strip drops everything but ICC
        // (the orientation tag is put back afterwards).
        let copy = context.stripMetadata ? "icc" : "all"
        let args = [
            "-optimize",
            "-progressive",
            "-copy", copy,
            "-outfile", output.path,
            input.path,
        ]
        try await context.runner.run(binary, arguments: args, timeout: context.timeout).checkExit(of: id)
        if context.stripMetadata { try ImageMetadata.restoreOrientation(of: input, in: output) }
    }
}
