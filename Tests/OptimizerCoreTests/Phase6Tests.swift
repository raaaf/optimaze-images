import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import OptimizerCore

@Suite("Cancellation and decode-only inputs")
struct CancellationAndInputTests {

    /// Writes the smaller result like a finished encoder, then cancels the job.
    private struct CancellingRunner: ProcessRunner {
        let result: Data

        func run(_ executable: URL, arguments: [String], timeout: Duration) async throws -> ProcessResult {
            let out = try #require(arguments.firstIndex(of: "--out"))
            try result.write(to: URL(fileURLWithPath: arguments[out + 1]))
            withUnsafeCurrentTask { $0?.cancel() }
            return ProcessResult(exitCode: 0, stdout: Data(), stderr: Data())
        }
    }

    @Test("A cancelled job writes nothing, even with a smaller candidate at hand")
    func cancelKeepsOriginal() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = dir.appendingPathComponent("oxipng")
        try Data("#!/bin/sh\n".utf8).write(to: engine)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: engine.path)

        let input = dir.appendingPathComponent("a.png")
        let ctx = try #require(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let dest = try #require(CGImageDestinationCreateWithURL(input as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), nil)
        try #require(CGImageDestinationFinalize(dest))
        let png = try Data(contentsOf: input)
        let original = png + Data(count: 500)   // padding the "encoder" drops
        try original.write(to: input)

        let optimizer = ImageOptimizer(context: EncodeContext(
            runner: CancellingRunner(result: png), engines: EngineLocator(searchPaths: [dir])))
        let job = Task { try await optimizer.optimize(input: input, destination: .overwrite) }

        await #expect(throws: CancellationError.self) { _ = try await job.value }
        #expect(try Data(contentsOf: input) == original)
    }

    @Test("AVIF and JXL inputs have cross-format encoders", arguments: [ImageFormat.avif, .jxl])
    func decodeOnlyInputs(format: ImageFormat) {
        let adapters: [EncoderAdapter] = [MozjpegAdapter(), AvifAdapter(), JxlAdapter(), WebpAdapter()]
        #expect(adapters.allSatisfy { $0.canEncode(from: format, hasAlpha: false) })
    }
}
