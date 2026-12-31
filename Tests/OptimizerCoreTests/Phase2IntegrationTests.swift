import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

@Suite("Phase 2 integration: perceptual binary search")
struct Phase2IntegrationTests {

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
        let score = try #require(outcome.score)
        #expect(score >= 88.0)  // met target within tolerance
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
