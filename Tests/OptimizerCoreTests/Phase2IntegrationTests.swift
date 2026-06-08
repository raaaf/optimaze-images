import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

@Suite("Phase 2 integration: perceptual binary search")
struct Phase2IntegrationTests {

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

    private func makePhotoJPEG(at url: URL, quality: Double = 0.97, size: Int = 320) throws {
        let bpr = size * 4
        var px = [UInt8](repeating: 0, count: bpr * size)
        for y in 0..<size {
            for x in 0..<size {
                let fx = Double(x) / Double(size), fy = Double(y) / Double(size)
                let o = y * bpr + x * 4
                px[o] = UInt8(255 * (0.5 + 0.5 * sin(fx * 25)))
                px[o + 1] = UInt8(255 * (0.5 + 0.5 * sin((fx + fy) * 18)))
                px[o + 2] = UInt8(255 * fy)
                px[o + 3] = 255
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: &px, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: bpr, space: cs,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test("JPEG lossy search hits the target score and shrinks the file")
    func jpegPerceptual() async throws {
        try #require(has("cjpeg", "jpegtran", "ssimulacra2_rs"), "run scripts/fetch-binaries.sh")
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let jpg = dir.appendingPathComponent("photo.jpg")
        try makePhotoJPEG(at: jpg)
        let originalBytes = try jpg.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0

        let context = EncodeContext(runner: SystemProcessRunner(), engines: locator())
        let optimizer = ImageOptimizer(context: context)
        let outcome = try await optimizer.optimize(
            input: jpg, destination: .suffix("min"),
            settings: OptimizeSettings(targetScore: 90)
        )

        #expect(outcome.didImprove)
        #expect(outcome.optimizedBytes < originalBytes)
        if let score = outcome.score {
            #expect(score >= 88.0)  // met target within tolerance
        }
        // Original untouched (suffix destination).
        #expect(FileManager.default.fileExists(atPath: jpg.path))
    }

    @Test("Lower target score yields a smaller file than a higher target")
    func lowerTargetSmaller() async throws {
        try #require(has("cjpeg", "jpegtran", "ssimulacra2_rs"), "run scripts/fetch-binaries.sh")
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let high = dir.appendingPathComponent("h.jpg")
        let low = dir.appendingPathComponent("l.jpg")
        try makePhotoJPEG(at: high)
        try FileManager.default.copyItem(at: high, to: low)

        let context = EncodeContext(runner: SystemProcessRunner(), engines: locator())
        let optimizer = ImageOptimizer(context: context)
        let hi = try await optimizer.optimize(input: high, destination: .overwrite,
                                              settings: OptimizeSettings(targetScore: 95))
        let lo = try await optimizer.optimize(input: low, destination: .overwrite,
                                              settings: OptimizeSettings(targetScore: 75))
        // A more aggressive target should not produce a larger file than a stricter one.
        #expect(lo.optimizedBytes <= hi.optimizedBytes)
    }
}
