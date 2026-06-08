import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

@Suite("Phase 3 integration: maximal mode (format change)")
struct Phase3IntegrationTests {

    private var enginesBin: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Engines/bin", isDirectory: true)
    }
    private func locator() -> EngineLocator { EngineLocator(searchPaths: [enginesBin]) }
    private func has(_ names: String...) -> Bool {
        let loc = locator(); return names.allSatisfy { loc.url(for: $0) != nil }
    }
    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func makePhotoJPEG(at url: URL, size: Int = 320) throws {
        let bpr = size * 4
        var px = [UInt8](repeating: 0, count: bpr * size)
        for y in 0..<size {
            for x in 0..<size {
                let fx = Double(x) / Double(size), fy = Double(y) / Double(size)
                let o = y * bpr + x * 4
                px[o] = UInt8(255 * (0.5 + 0.5 * sin(fx * 25)))
                px[o + 1] = UInt8(255 * (0.5 + 0.5 * sin((fx + fy) * 18)))
                px[o + 2] = UInt8(255 * fy); px[o + 3] = 255
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: &px, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: bpr, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!,
            [kCGImageDestinationLossyCompressionQuality: 0.97] as CFDictionary)
        _ = CGImageDestinationFinalize(dest)
    }

    @Test("Maximal mode on a photo produces a smaller, decodable result")
    func maximalPhoto() async throws {
        try #require(has("cjpeg", "jpegtran", "avifenc", "cjxl", "ssimulacra2_rs"),
                     "run scripts/fetch-binaries.sh")
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let jpg = dir.appendingPathComponent("photo.jpg")
        try makePhotoJPEG(at: jpg)
        let originalBytes = try jpg.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0

        let context = EncodeContext(runner: SystemProcessRunner(), engines: locator())
        let optimizer = ImageOptimizer(context: context)
        let outcome = try await optimizer.optimize(
            input: jpg, destination: .suffix("min"),
            settings: OptimizeSettings(targetScore: 90, mode: .maximal)
        )

        #expect(outcome.didImprove)
        #expect(outcome.optimizedBytes < originalBytes)
        let out = try #require(outcome.outputURL)
        // The result is decodable and keeps dimensions (validated).
        let p = try ImageProbe().probe(out)
        #expect(p.width == 320 && p.height == 320)
        // Winner is one of the competing encoders.
        let allowed: Set<EncoderID> = [.mozjpeg, .jpegtran, .avifenc, .cjxl, .cwebp]
        #expect(allowed.contains(try #require(outcome.usedEncoder)))
    }
}
