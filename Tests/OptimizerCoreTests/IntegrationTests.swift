import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

/// End-to-end tests that drive the REAL bundled binaries in Engines/bin.
/// They self-skip when the binaries are not present (e.g. CI without `fetch-binaries.sh`).
@Suite("Integration, real binaries")
struct IntegrationTests {

    /// Engines/bin resolved relative to this source file: Tests/OptimizerCoreTests/ -> repo root.
    private var enginesBin: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // OptimizerCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent("Engines/bin", isDirectory: true)
    }

    private func locator() -> EngineLocator {
        EngineLocator(searchPaths: [enginesBin])
    }

    private func hasBinaries(_ names: String...) -> Bool {
        let loc = locator()
        return names.allSatisfy { loc.url(for: $0) != nil }
    }

    /// Writes a structured 256x256 JPEG via ImageIO (baseline, non-optimized) so jpegtran can
    /// still improve it. `quality` is 0...100.
    private func makeTestJPEG(quality: Int, at output: URL, context: EncodeContext) async throws {
        let w = 256, h = 256
        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * h)
        for y in 0..<h {
            for x in 0..<w {
                let fx = Double(x) / Double(w), fy = Double(y) / Double(h)
                let o = y * bytesPerRow + x * 4
                pixels[o] = UInt8(255.0 * (0.5 + 0.5 * sin(fx * 20)))
                pixels[o + 1] = UInt8(255.0 * fy)
                pixels[o + 2] = UInt8(255.0 * (0.5 + 0.5 * cos((fx + fy) * 15)))
                pixels[o + 3] = 255
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: bytesPerRow, space: cs,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let cg = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(
            output as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, [
            kCGImageDestinationLossyCompressionQuality: Double(quality) / 100.0
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test("jpegtran shrinks a JPEG losslessly and ssimulacra2 scores it ~100")
    func jpegtranLossless() async throws {
        try #require(hasBinaries("cjpeg", "jpegtran", "ssimulacra2_rs"),
                     "binaries missing; run scripts/fetch-binaries.sh")

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let context = EncodeContext(runner: SystemProcessRunner(), engines: locator())
        let original = tmp.appendingPathComponent("orig.jpg")
        let optimized = tmp.appendingPathComponent("orig.min.jpg")
        try await makeTestJPEG(quality: 92, at: original, context: context)

        let optimizer = LosslessOptimizer(adapter: JpegtranAdapter(), context: context)
        let result = try await optimizer.optimize(input: original, output: optimized)

        #expect(result.didImprove)
        #expect(result.optimizedBytes < result.originalBytes)

        let metric = MetricService(context: context)
        let score = try await metric.score(reference: original, distorted: optimized)
        #expect(score > 99.0)   // lossless re-encode must be visually identical
    }

    @Test("ssimulacra2 score drops for a more aggressively compressed JPEG")
    func metricRespondsToQuality() async throws {
        try #require(hasBinaries("cjpeg", "ssimulacra2_rs"),
                     "binaries missing; run scripts/fetch-binaries.sh")

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let context = EncodeContext(runner: SystemProcessRunner(), engines: locator())
        let reference = tmp.appendingPathComponent("ref.jpg")
        let lowQuality = tmp.appendingPathComponent("low.jpg")
        try await makeTestJPEG(quality: 95, at: reference, context: context)
        try await makeTestJPEG(quality: 35, at: lowQuality, context: context)

        let metric = MetricService(context: context)
        let score = try await metric.score(reference: reference, distorted: lowQuality)
        #expect(score < 90.0)   // q35 is clearly not visually lossless
        #expect(score > 30.0)   // but still recognizably the same image
    }
}
