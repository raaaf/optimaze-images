import Foundation

/// Lossy WebP via libwebp's `cwebp`. Decodes the source to sRGB PNG first for uniform input.
public struct WebpAdapter: EncoderAdapter {
    public let id: EncoderID = .cwebp
    public let outputFormat: ImageFormat = .webp
    public let qualityRange: ClosedRange<Int>? = 5...100
    let decoder: ImageDecoder

    public init(decoder: ImageDecoder = ImageDecoder()) {
        self.decoder = decoder
    }

    public func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool {
        [.jpeg, .png, .webp, .heic, .tiff].contains(source)
    }

    public func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws {
        guard let quality else { throw EncoderError.unsupportedQuality }
        let binary = try context.engines.require("cwebp")
        let png = output.deletingLastPathComponent().appendingPathComponent("src-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: png) }
        try decoder.decodeToSRGBPNG(input, output: png)

        let args = ["-q", "\(quality)", "-m", "6", "-alpha_q", "100", "-quiet",
                    png.path, "-o", output.path]
        let result = try await context.runner.run(binary, arguments: args, timeout: context.timeout)
        guard result.exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: result.exitCode, stderr: result.stderrString)
        }
    }
}
